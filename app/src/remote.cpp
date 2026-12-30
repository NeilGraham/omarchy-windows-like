// GLib's headers first: Qt's "signals" is a word of theirs.
#include <gio/gio.h>

#include "remote.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QRandomGenerator>
#include <QSet>
#include <QThread>
#include <algorithm>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <fcntl.h>
#include <memory>
#include <mutex>
#include <poll.h>
#include <spawn.h>
#include <sys/pidfd.h>
#include <sys/wait.h>
#include <thread>
#include <unistd.h>
#include <vector>

namespace {

struct Unref {
    void operator()(void *object) const { if (object) g_object_unref(object); }
};
template <typename T> using Ref = std::unique_ptr<T, Unref>;

QString tr(const char *text) { return QCoreApplication::translate("Remote", text); }

Ref<GFile> fileAt(const QString &path) { return Ref<GFile>(g_file_new_for_path(QFile::encodeName(path).constData())); }

// Takes the error with it.
QString messageOf(GError *&error) {
    const QString message = error ? QString::fromUtf8(error->message) : QString();
    g_clear_error(&error);
    return message;
}

constexpr const char *Wanted = "standard::name,standard::type,standard::is-symlink,standard::size,time::modified,"
                               "time::created,unix::mode,unix::uid";

Remote::Item itemOf(GFileInfo *info) {
    Remote::Item item;
    item.name = QFile::decodeName(g_file_info_get_name(info));
    item.link = g_file_info_get_attribute_boolean(info, "standard::is-symlink")
                || g_file_info_get_attribute_uint32(info, "standard::type") == G_FILE_TYPE_SYMBOLIC_LINK;
    item.dir = !item.link && g_file_info_get_attribute_uint32(info, "standard::type") == G_FILE_TYPE_DIRECTORY;
    item.size = qint64(g_file_info_get_attribute_uint64(info, "standard::size"));
    if (const quint64 at = g_file_info_get_attribute_uint64(info, "time::modified"))
        item.modified = QDateTime::fromSecsSinceEpoch(qint64(at));
    if (const quint64 at = g_file_info_get_attribute_uint64(info, "time::created"))
        item.created = QDateTime::fromSecsSinceEpoch(qint64(at));
    item.mode = g_file_info_get_attribute_uint32(info, "unix::mode");
    item.uid = g_file_info_get_attribute_uint32(info, "unix::uid");
    return item;
}

bool query(GFile *file, Remote::Item *item, GError **error, bool follow = false) {
    Ref<GFileInfo> info(g_file_query_info(file, Wanted, follow ? G_FILE_QUERY_INFO_NONE : G_FILE_QUERY_INFO_NOFOLLOW_SYMLINKS,
                                          nullptr, error));
    if (!info)
        return false;
    *item = itemOf(info.get());
    // (Followed, it still says that there was a link.)
    if (follow)
        item->dir = g_file_info_get_attribute_uint32(info.get(), "standard::type") == G_FILE_TYPE_DIRECTORY;
    return true;
}

bool children(GFile *folder, QList<Remote::Item> *items, GError **error) {
    Ref<GFileEnumerator> all(g_file_enumerate_children(folder, Wanted, G_FILE_QUERY_INFO_NOFOLLOW_SYMLINKS, nullptr, error));
    if (!all)
        return false;
    while (GFileInfo *info = g_file_enumerator_next_file(all.get(), nullptr, error)) {
        *items << itemOf(info);
        g_object_unref(info);
    }
    g_file_enumerator_close(all.get(), nullptr, nullptr);
    return !(error && *error);
}

Ref<GFile> childOf(GFile *folder, const QString &name) {
    return Ref<GFile>(g_file_get_child(folder, QFile::encodeName(name).constData()));
}

// ---------- Copying ----------

constexpr qint64 Big = 8 << 20;       // from here a file goes by itself
constexpr int Together = 6;           // small files at once
constexpr int Requests = 16;          // parts of a big one at once (a download)
constexpr qint64 Piece = 1 << 20;

struct Task {
    QString from, to;
    qint64 size = 0;
    uint mode = 0;
    QDateTime modified;
    bool link = false, there = false; // something has its name already
};

class Copier {
public:
    explicit Copier(Explorer::Job &job) : m_job(job) {
        // A server that has stopped answering is let go of too: this asks a
        // few times a second whether anybody still wants it.
        m_watch = std::thread([this] {
            while (!m_over) {
                if (m_job.cancel || m_job.paused || m_failed) {
                    std::lock_guard lock(m_mutex);
                    for (GCancellable *c : m_waiting)
                        g_cancellable_cancel(c);
                }
                std::this_thread::sleep_for(std::chrono::milliseconds(80));
            }
        });
    }
    ~Copier() {
        m_over = true;
        m_watch.join();
    }

    bool copy(const QString &from, const QString &to, bool replace) {
        return plan(from, to, replace) && run();
    }

    bool remove(const QString &path) {
        QStringList files, folders;
        if (!gather(path, &files, &folders))
            return false;
        const bool ok = together(files.size(), [&](qsizetype i) { return drop(files.at(i)); });
        // The innermost first.
        for (auto it = folders.crbegin(); ok && it != folders.crend(); ++it)
            if (!drop(*it))
                return false;
        return ok;
    }

private:
    bool stopped() {
        while (m_job.paused && !m_job.cancel && !m_failed)
            QThread::msleep(40);
        return m_job.cancel || m_failed;
    }

    bool fail(const QString &message) {
        QMutexLocker lock(&m_job.mutex);
        if (m_job.error.isEmpty() && !m_job.cancel)
            m_job.error = message;
        m_failed = true;
        return false;
    }

    void at(const QString &path) {
        QMutexLocker lock(&m_job.mutex);
        m_job.current = QFileInfo(path).fileName();
    }

    // Something that waits, and can be told to stop.
    struct Waiting {
        Copier &copier;
        GCancellable *c = g_cancellable_new();
        explicit Waiting(Copier &of) : copier(of) {
            std::lock_guard lock(copier.m_mutex);
            copier.m_waiting.insert(c);
        }
        ~Waiting() {
            std::lock_guard lock(copier.m_mutex);
            copier.m_waiting.remove(c);
            g_object_unref(c);
        }
    };

    // ---------- What there is to do ----------

    bool plan(const QString &from, const QString &to, bool replace) {
        if (stopped())
            return false;
        GError *error = nullptr;
        Remote::Item item;
        if (!query(fileAt(from).get(), &item, &error))
            return fail(tr("Couldn't read %1: %2").arg(QFileInfo(from).fileName(), messageOf(error)));
        Remote::Item other;
        const bool there = query(fileAt(to).get(), &other, nullptr);
        return add(item, from, to, there ? &other : nullptr, replace);
    }

    bool add(const Remote::Item &item, const QString &from, const QString &to, const Remote::Item *there, bool replace) {
        if (stopped())
            return false;
        if (!item.dir) {
            if (there && !replace) {
                m_job.done += item.link ? 0 : item.size;
                ++m_job.itemsDone;
                return true;
            }
            if (there && there->dir)
                return fail(tr("Couldn't write %1: there is a folder called that.").arg(QFileInfo(to).fileName()));
            m_tasks << Task{from, to, item.link ? 0 : item.size, item.mode, item.modified, item.link, there != nullptr};
            return true;
        }
        at(from);
        GError *error = nullptr;
        if (there && !there->dir && !there->link)
            return fail(tr("Couldn't make the folder %1: there is a file called that.").arg(QFileInfo(to).fileName()));
        QHash<QString, Remote::Item> taken;
        if (!there) {
            if (!g_file_make_directory(fileAt(to).get(), nullptr, &error))
                return fail(tr("Couldn't make the folder %1: %2").arg(QFileInfo(to).fileName(), messageOf(error)));
        } else {
            QList<Remote::Item> already;
            if (!children(fileAt(to).get(), &already, &error))
                return fail(tr("Couldn't read %1: %2").arg(QFileInfo(to).fileName(), messageOf(error)));
            for (const Remote::Item &one : std::as_const(already))
                taken.insert(one.name, one);
        }
        QList<Remote::Item> inside;
        if (!children(fileAt(from).get(), &inside, &error))
            return fail(tr("Couldn't read %1: %2").arg(QFileInfo(from).fileName(), messageOf(error)));
        for (const Remote::Item &one : std::as_const(inside)) {
            const auto it = taken.constFind(one.name);
            if (!add(one, from + "/" + one.name, to + "/" + one.name, it == taken.constEnd() ? nullptr : &*it, replace))
                return false;
        }
        return true;
    }

    bool gather(const QString &path, QStringList *files, QStringList *folders) {
        GError *error = nullptr;
        Remote::Item item;
        if (!query(fileAt(path).get(), &item, &error))
            return fail(tr("Couldn't delete %1: %2").arg(QFileInfo(path).fileName(), messageOf(error)));
        return gather(path, item, files, folders);
    }
    bool gather(const QString &path, const Remote::Item &item, QStringList *files, QStringList *folders) {
        if (stopped())
            return false;
        if (!item.dir) {
            *files << path;
            return true;
        }
        *folders << path;
        GError *error = nullptr;
        QList<Remote::Item> inside;
        if (!children(fileAt(path).get(), &inside, &error))
            return fail(tr("Couldn't read %1: %2").arg(item.name, messageOf(error)));
        for (const Remote::Item &one : std::as_const(inside))
            if (!gather(path + "/" + one.name, one, files, folders))
                return false;
        return true;
    }

    bool drop(const QString &path) {
        if (stopped())
            return false;
        at(path);
        GError *error = nullptr;
        if (!g_file_delete(fileAt(path).get(), nullptr, &error))
            return fail(tr("Couldn't delete %1: %2").arg(QFileInfo(path).fileName(), messageOf(error)));
        m_job.done += 1;
        m_job.itemsDone += 1;
        return true;
    }

    // ---------- Doing it ----------

    // The same for each of n, several at once.
    template <typename Work> bool together(qsizetype n, Work work) {
        std::atomic<qsizetype> next{0};
        std::atomic_bool ok{true};
        std::vector<std::thread> threads;
        for (int t = 0; t < std::min<qsizetype>(Together, n); ++t)
            threads.emplace_back([&] {
                for (qsizetype i = next++; i < n && ok; i = next++)
                    if (!work(i))
                        ok = false;
            });
        for (std::thread &thread : threads)
            thread.join();
        return ok;
    }

    bool run() {
        QList<Task> small, big;
        for (const Task &task : std::as_const(m_tasks))
            (task.size >= Big ? big : small) << task;
        m_tasks.clear();
        if (!together(small.size(), [&](qsizetype i) { return one(small.at(i)); }))
            return false;
        for (const Task &task : std::as_const(big))
            if (!one(task))
                return false;
        return true;
    }

    bool one(const Task &task) {
        if (stopped())
            return false;
        at(task.from);
        if (task.link)
            return link(task);
        // Under a name of its own until it is whole, where a half would do
        // harm: over a file that is there, and a big one.
        const bool aside = task.there || task.size >= Big;
        while (true) {
            const QString to = aside ? QFileInfo(task.to).path() + "/." + QFileInfo(task.to).fileName().left(200) + ".part-"
                                           + QString::number(QRandomGenerator::global()->bounded(0x1000, 0xffff), 16)
                                     : task.to;
            const Result result = bytes(task, to);
            if (result == Again)
                continue;
            if (result == Failed)
                return false;
            if (aside) {
                GError *error = nullptr;
                Remote::Item whole;
                // What arrived is as long as what was sent.
                if (query(fileAt(to).get(), &whole, nullptr) && whole.size != task.size) {
                    g_file_delete(fileAt(to).get(), nullptr, nullptr);
                    return fail(tr("Couldn't copy %1: not all of it arrived.").arg(QFileInfo(task.from).fileName()));
                }
                if (!g_file_move(fileAt(to).get(), fileAt(task.to).get(), GFileCopyFlags(G_FILE_COPY_OVERWRITE | G_FILE_COPY_NO_FALLBACK_FOR_MOVE),
                                 nullptr, nullptr, nullptr, &error)) {
                    const QString why = messageOf(error);
                    g_file_delete(fileAt(to).get(), nullptr, nullptr);
                    return fail(tr("Couldn't write %1: %2").arg(QFileInfo(task.to).fileName(), why));
                }
            }
            ++m_job.itemsDone;
            return true;
        }
    }

    bool link(const Task &task) {
        GError *error = nullptr;
        Ref<GFileInfo> info(g_file_query_info(fileAt(task.from).get(), "standard::symlink-target", G_FILE_QUERY_INFO_NOFOLLOW_SYMLINKS, nullptr, &error));
        const char *target = info ? g_file_info_get_attribute_byte_string(info.get(), "standard::symlink-target") : nullptr;
        g_clear_error(&error);
        if (task.there)
            g_file_delete(fileAt(task.to).get(), nullptr, nullptr);
        if (target && g_file_make_symbolic_link(fileAt(task.to).get(), target, nullptr, &error)) {
            ++m_job.itemsDone;
            return true;
        }
        g_clear_error(&error);
        // FTP has no links: the file it leads to instead, if it is one.
        Remote::Item real;
        if (!query(fileAt(task.from).get(), &real, nullptr, true) || real.dir) {
            ++m_job.itemsDone;
            return true;
        }
        Task file = task;
        file.link = false;
        file.there = false;
        file.size = real.size;
        m_job.total += real.size;
        return one(file);
    }

    enum Result { Done, Failed, Again };

    Result bytes(const Task &task, const QString &to) {
        const QString there = Remote::mountOf(to), here = Remote::mountOf(task.from);
        const bool upload = here.isEmpty() && QFileInfo(there).fileName().startsWith("sftp:");
        if (upload)
            return send(task, to);
        const bool parts = there.isEmpty() && task.size >= Big && QFileInfo(here).fileName().startsWith("sftp:");
        const Result result = parts ? fetch(task, to) : stream(task, to);
        if (result == Done && there.isEmpty()) {
            if (task.mode & 0777)
                QFile::setPermissions(to, QFile::Permissions(QFile::ReadOwner | QFile::WriteOwner) | permissions(task.mode));
            QFile file(to);
            if (task.modified.isValid() && file.open(QIODevice::ReadWrite))
                file.setFileTime(task.modified, QFileDevice::FileModificationTime);
        }
        return result;
    }

    static QFile::Permissions permissions(uint mode) {
        QFile::Permissions out;
        const std::pair<uint, QFile::Permission> bits[] = {
            {0400, QFile::ReadOwner}, {0200, QFile::WriteOwner}, {0100, QFile::ExeOwner}, {040, QFile::ReadGroup}, {020, QFile::WriteGroup},
            {010, QFile::ExeGroup}, {04, QFile::ReadOther}, {02, QFile::WriteOther}, {01, QFile::ExeOther}};
        for (const auto &[bit, permission] : bits)
            if (mode & bit)
                out |= permission;
        return out;
    }

    // Whether what stopped was only a pause.
    Result interrupted(const Task &task, const QString &to, qint64 counted, const QString &why, bool reading = false) {
        g_file_delete(fileAt(to).get(), nullptr, nullptr);
        m_job.done -= counted;
        if (m_job.cancel || m_failed)
            return Failed;
        if (m_job.paused)
            return stopped() ? Failed : Again;
        if (reading)
            fail(tr("Couldn't read %1: %2").arg(QFileInfo(task.from).fileName(), why));
        else
            fail(tr("Couldn't write %1: %2").arg(QFileInfo(task.to).fileName(), why));
        return Failed;
    }

    // To an SFTP server: gvfs sends it itself, with many requests under way.
    // That can't be held half way: paused, this file starts over.
    Result send(const Task &task, const QString &to) {
        Waiting waiting(*this);
        struct Told {
            Explorer::Job &job;
            qint64 counted = 0;
        } told{m_job};
        GError *error = nullptr;
        const bool ok = g_file_copy(fileAt(task.from).get(), fileAt(to).get(), GFileCopyFlags(G_FILE_COPY_OVERWRITE | G_FILE_COPY_NOFOLLOW_SYMLINKS), waiting.c,
                                    [](goffset now, goffset, gpointer data) {
                                        auto *told = static_cast<Told *>(data);
                                        told->job.done += now - told->counted;
                                        told->counted = now;
                                    }, &told, &error);
        if (!ok)
            return interrupted(task, to, told.counted, messageOf(error));
        m_job.done += task.size - told.counted;
        return Done;
    }

    // From an SFTP server, a big one: its parts by several readers at once.
    Result fetch(const Task &task, const QString &to) {
        QFile out(to);
        if (!out.open(QIODevice::WriteOnly | QIODevice::Truncate))
            return interrupted(task, to, 0, out.errorString());
        std::atomic<qint64> next{0}, counted{0};
        std::atomic_bool bad{false}, reading{true};
        std::mutex mutex;
        QString why;
        auto wrong = [&](const QString &message, bool read) {
            std::lock_guard lock(mutex);
            if (!bad.exchange(true)) {
                why = message;
                reading = read;
            }
        };
        std::vector<std::thread> threads;
        for (int t = 0; t < std::min<qint64>(Requests, (task.size + Piece - 1) / Piece); ++t)
            threads.emplace_back([&] {
                GError *error = nullptr;
                Ref<GFileInputStream> in(g_file_read(fileAt(task.from).get(), nullptr, &error));
                if (!in)
                    return wrong(messageOf(error), true);
                QByteArray buffer(256 << 10, Qt::Uninitialized);
                while (!bad) {
                    qint64 at = next.fetch_add(Piece);
                    if (at >= task.size)
                        break;
                    const qint64 end = std::min(at + Piece, task.size);
                    if (!g_seekable_seek(G_SEEKABLE(in.get()), at, G_SEEK_SET, nullptr, &error))
                        return wrong(messageOf(error), true);
                    while (at < end && !bad) {
                        // (Held here while paused: nothing is lost.)
                        if (stopped())
                            return wrong({}, true);
                        const gssize n = g_input_stream_read(G_INPUT_STREAM(in.get()), buffer.data(), std::min<qint64>(buffer.size(), end - at), nullptr, &error);
                        if (n <= 0)
                            return wrong(n < 0 ? messageOf(error) : tr("it is shorter than it was."), true);
                        for (gssize put = 0; put < n;) {
                            const ssize_t w = ::pwrite(out.handle(), buffer.constData() + put, size_t(n - put), at + put);
                            if (w <= 0)
                                return wrong(QString::fromLocal8Bit(std::strerror(errno)), false);
                            put += w;
                        }
                        at += n;
                        counted += n;
                        m_job.done += n;
                    }
                }
            });
        for (std::thread &thread : threads)
            thread.join();
        out.close();
        if (bad || counted != task.size)
            return interrupted(task, to, counted, why, reading);
        return Done;
    }

    // One after another: FTP, shares, small ones, and from one drive to another.
    Result stream(const Task &task, const QString &to) {
        GError *error = nullptr;
        Ref<GFileInputStream> in(g_file_read(fileAt(task.from).get(), nullptr, &error));
        if (!in)
            return interrupted(task, to, 0, messageOf(error), true);
        Ref<GFileOutputStream> out(g_file_replace(fileAt(to).get(), nullptr, FALSE, G_FILE_CREATE_REPLACE_DESTINATION, nullptr, &error));
        if (!out)
            return interrupted(task, to, 0, messageOf(error));
        QByteArray buffer(256 << 10, Qt::Uninitialized);
        qint64 counted = 0;
        while (true) {
            if (stopped()) {
                g_output_stream_close(G_OUTPUT_STREAM(out.get()), nullptr, nullptr);
                return interrupted(task, to, counted, {});
            }
            const gssize n = g_input_stream_read(G_INPUT_STREAM(in.get()), buffer.data(), gsize(buffer.size()), nullptr, &error);
            if (n == 0)
                break;
            if (n < 0) {
                g_output_stream_close(G_OUTPUT_STREAM(out.get()), nullptr, nullptr);
                return interrupted(task, to, counted, messageOf(error), true);
            }
            if (!g_output_stream_write_all(G_OUTPUT_STREAM(out.get()), buffer.constData(), gsize(n), nullptr, nullptr, &error)) {
                const QString why = messageOf(error);
                g_output_stream_close(G_OUTPUT_STREAM(out.get()), nullptr, nullptr);
                return interrupted(task, to, counted, why);
            }
            counted += n;
            m_job.done += n;
        }
        // An error the server only says at the end counts too.
        if (!g_output_stream_close(G_OUTPUT_STREAM(out.get()), nullptr, &error))
            return interrupted(task, to, counted, messageOf(error));
        return Done;
    }

    Explorer::Job &m_job;
    QList<Task> m_tasks;
    std::atomic_bool m_failed{false}, m_over{false};
    std::mutex m_mutex;
    QSet<GCancellable *> m_waiting;
    std::thread m_watch;
};

} // namespace

namespace Remote {

QString root() {
    const QString runtime = qEnvironmentVariable("XDG_RUNTIME_DIR");
    return runtime.isEmpty() ? QString() : runtime + "/gvfs";
}

bool is(const QString &path) {
    const QString in = root();
    return !in.isEmpty() && path.startsWith(in + "/");
}

QString mountOf(const QString &path) {
    if (!is(path))
        return {};
    const QString in = root();
    return in + "/" + path.mid(in.size() + 1).section('/', 0, 0);
}

namespace {

// A look at a drive by a process of its own.
struct Look {
    pid_t pid = -1;
    int fd = -1; // while it is out
    std::chrono::steady_clock::time_point answered;
};
std::mutex looksMutex;
QHash<QString, Look> looks; // by the drive

constexpr int Patience = 1500; // ms
constexpr std::chrono::seconds Trusted{2};

// Asks for something that isn't there: what was seen before would be told
// again without asking the server.
bool lookAt(const QString &mount, Look *look) {
    static int count = 0;
    const QByteArray file = QFile::encodeName(mount) + "/.windows-like-look-" + QByteArray::number(::getpid()) + "-"
                            + QByteArray::number(++count);
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_adddup2(&actions, 1, 2);
    const char *arguments[] = {"stat", "--", file.constData(), nullptr};
    const int wrong = ::posix_spawnp(&look->pid, "stat", &actions, nullptr, const_cast<char **>(arguments), environ);
    posix_spawn_file_actions_destroy(&actions);
    if (wrong != 0)
        return false;
    look->fd = ::pidfd_open(look->pid, 0);
    return look->fd >= 0;
}

} // namespace

bool answers(const QString &path) {
    const QString mount = path == root() ? path : mountOf(path);
    if (mount.isEmpty())
        return true;
    std::lock_guard lock(looksMutex);
    Look &look = looks[mount];
    int patience = 0; // silent the last time: only whether it has answered since
    if (look.fd < 0) {
        if (look.answered.time_since_epoch().count() && std::chrono::steady_clock::now() - look.answered < Trusted)
            return true;
        if (!lookAt(mount, &look))
            return true; // it can't be told
        patience = Patience;
    }
    pollfd ended{look.fd, POLLIN, 0};
    int got;
    while ((got = ::poll(&ended, 1, patience)) < 0 && errno == EINTR) {}
    if (got <= 0)
        return false;
    ::waitpid(look.pid, nullptr, 0);
    ::close(look.fd);
    look.fd = -1;
    look.answered = std::chrono::steady_clock::now();
    return true;
}

bool anySilent() {
    QStringList mounts;
    {
        std::lock_guard lock(looksMutex);
        mounts = looks.keys();
    }
    return !std::all_of(mounts.begin(), mounts.end(), answers);
}

QString silence() { return tr("The network drive isn't answering."); }

bool list(const QString &path, QList<Item> *items, QString *error) {
    GError *wrong = nullptr;
    const Ref<GFile> folder = fileAt(path);
    if (!children(folder.get(), items, &wrong)) {
        *error = messageOf(wrong);
        return false;
    }
    // What a link leads to says how it is shown.
    for (Item &item : *items)
        if (item.link) {
            Item real;
            if (query(childOf(folder.get(), item.name).get(), &real, nullptr, true)) {
                item.dir = real.dir;
                item.size = real.size;
            }
        }
    return true;
}

qint64 measure(const QString &path, qint64 *files, qint64 *all) {
    Item item;
    const Ref<GFile> file = fileAt(path);
    if (!query(file.get(), &item, nullptr))
        return 0;
    if (all)
        ++*all;
    if (!item.dir) {
        if (files)
            ++*files;
        return item.link ? 0 : item.size;
    }
    QList<Item> inside;
    children(file.get(), &inside, nullptr);
    qint64 bytes = 0;
    for (const Item &one : std::as_const(inside)) {
        if (one.dir) {
            bytes += measure(path + "/" + one.name, files, all);
            continue;
        }
        bytes += one.link ? 0 : one.size;
        if (files)
            ++*files;
        if (all)
            ++*all;
    }
    return bytes;
}

bool copy(Explorer::Job &job, const QString &from, const QString &to, bool replace) { return Copier(job).copy(from, to, replace); }
bool remove(Explorer::Job &job, const QString &path) { return Copier(job).remove(path); }

} // namespace Remote
