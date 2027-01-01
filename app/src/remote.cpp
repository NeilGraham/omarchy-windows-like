// GLib's headers first: Qt's "signals" is a word of theirs.
#include <gio/gio.h>

#include "remote.h"
#include "sftp.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QRandomGenerator>
#include <QRegularExpression>
#include <QSet>
#include <QThread>
#include <QUrl>
#include <algorithm>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <sys/stat.h>
#include <cstdio>
#include <deque>
#include <fcntl.h>
#include <memory>
#include <mutex>
#include <optional>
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

// ---------- An SFTP server's, by File Explorer's own connection ----------

// Names and paths are gvfs's all the same ("…/gvfs/sftp:host=home/srv/a"), as
// everything else here goes by those; the path on the server is what follows.
struct Server {
    QString scheme, user, host, top; // top: what the address has before the path
    int port = 0;
};

// Enough for an address to stay in one piece, and readable: not every letter
// that isn't English.
QString encoded(const QString &path) {
    QString out;
    for (const QChar c : path) {
        if (c <= u' ' || c == u'%' || c == u'#' || c == u'?' || c == u'"' || c == u'<' || c == u'>' || c == u'\\' || c == u'\x7f')
            out += QString::asprintf("%%%02X", c.unicode());
        else
            out += c;
    }
    return out;
}

// "sftp:host=home,user=bob,port=2222", "smb-share:server=nas,share=media"
Server serverNamed(const QString &mount) {
    Server s;
    s.scheme = mount.section(':', 0, 0);
    for (const QString &pair : mount.section(':', 1).split(',', Qt::SkipEmptyParts)) {
        const QString key = pair.section('=', 0, 0), value = QUrl::fromPercentEncoding(pair.section('=', 1).toUtf8());
        if (key == "host" || key == "server")
            s.host = value;
        else if (key == "user")
            s.user = value;
        else if (key == "port")
            s.port = value.toInt();
        else if (key == "share")
            s.top = "/" + value;
    }
    if (s.scheme == "smb-share")
        s.scheme = "smb";
    return s;
}

QString inside(const QString &path) {
    const QString rest = path.mid(Remote::mountOf(path).size());
    return rest.isEmpty() ? QStringLiteral("/") : rest;
}

bool isSftp(const QString &path) { return QStringView(path).mid(Remote::root().size() + 1).startsWith(u"sftp:") && Remote::is(path); }

std::shared_ptr<Sftp> direct(const QString &path) {
    if (!isSftp(path))
        return nullptr;
    const Server server = serverNamed(Remote::mountOf(path).mid(Remote::root().size() + 1));
    return Sftp::to({server.host, server.user, server.port});
}

// Does it over that connection: once more over a new one where it is lost on
// the way (gvfs's login ends, and this with it). Null where there is none: then
// it is gvfs's to do.
template <typename Work> std::optional<Sftp::Reply> directly(const QString &path, Work work) {
    for (int tries = 0; tries < 3; ++tries) {
        const auto sftp = direct(path);
        if (!sftp)
            break;
        const Sftp::Reply reply = work(*sftp);
        if (reply.code != Sftp::Code::Lost)
            return reply;
    }
    // (Nor does the window wait for a gvfs that is stuck.)
    if (Sftp::unwantedNow())
        return Sftp::Reply{Sftp::Code::Stopped, 0, {}, {}};
    if (Sftp::Hurry::on() && !Remote::answers(path))
        return Sftp::Reply{Sftp::Code::Silent, 0, {}, Remote::silence()};
    return std::nullopt;
}

Remote::Item itemOf(const Sftp::Entry &entry) {
    Remote::Item item;
    item.name = entry.name;
    item.dir = entry.dir;
    item.link = entry.link;
    item.size = entry.size;
    item.modified = entry.modified;
    item.mode = entry.mode;
    item.uid = entry.uid;
    return item;
}

// ---------- One thing at a path, wherever that is ----------

bool query(const QString &path, Remote::Item *item, QString *why = nullptr, bool follow = false) {
    Sftp::Entry entry;
    if (const auto reply = directly(path, [&](Sftp &sftp) { return sftp.stat(inside(path), &entry, follow); })) {
        if (!*reply) {
            if (why)
                *why = reply->message;
            return false;
        }
        *item = itemOf(entry);
        item->link = item->link && !follow;
        return true;
    }
    GError *error = nullptr;
    const bool ok = query(fileAt(path).get(), item, &error, follow);
    const QString message = messageOf(error);
    if (why)
        *why = message;
    return ok;
}

bool children(const QString &path, QList<Remote::Item> *items, QString *why = nullptr) {
    QList<Sftp::Entry> entries;
    if (const auto reply = directly(path, [&](Sftp &sftp) {
            entries.clear();
            return sftp.list(inside(path), &entries);
        })) {
        for (const Sftp::Entry &entry : std::as_const(entries))
            *items << itemOf(entry);
        if (!*reply && why)
            *why = reply->message;
        return bool(*reply);
    }
    GError *error = nullptr;
    const bool ok = children(fileAt(path).get(), items, &error);
    const QString message = messageOf(error);
    if (why)
        *why = message;
    return ok;
}

// On a disk of one's own, by itself: GIO would tell gvfs of it, and wait for it.
bool plainly(int result, QString *why) {
    if (result != 0 && why)
        *why = QString::fromLocal8Bit(std::strerror(errno));
    return result == 0;
}

bool makeFolder(const QString &path, QString *why = nullptr) {
    if (!Remote::is(path))
        return plainly(::mkdir(QFile::encodeName(path).constData(), 0777), why);
    if (const auto reply = directly(path, [&](Sftp &sftp) { return sftp.makeDir(inside(path)); })) {
        if (!*reply && why)
            *why = reply->message;
        return bool(*reply);
    }
    GError *error = nullptr;
    const bool ok = g_file_make_directory(fileAt(path).get(), nullptr, &error);
    const QString message = messageOf(error);
    if (why)
        *why = message;
    return ok;
}

// A file, a link, or an empty folder (dir).
bool removeOne(const QString &path, bool dir = false, QString *why = nullptr) {
    if (!Remote::is(path))
        return plainly(std::remove(QFile::encodeName(path).constData()), why);
    if (const auto reply = directly(path, [&](Sftp &sftp) { return sftp.remove(inside(path), dir); })) {
        if (!*reply && why)
            *why = reply->message;
        return bool(*reply);
    }
    GError *error = nullptr;
    const bool ok = g_file_delete(fileAt(path).get(), nullptr, &error);
    const QString message = messageOf(error);
    if (why)
        *why = message;
    return ok;
}

// On one drive, or one disk. over: in place of what is there.
bool renameOne(const QString &from, const QString &to, bool over, QString *why = nullptr) {
    if (!Remote::is(from) && !Remote::is(to) && over)
        return plainly(::rename(QFile::encodeName(from).constData(), QFile::encodeName(to).constData()), why);
    if (const auto reply = directly(from, [&](Sftp &sftp) { return sftp.rename(inside(from), inside(to), over); })) {
        if (!*reply && why)
            *why = reply->message;
        return bool(*reply);
    }
    GError *error = nullptr;
    const bool ok = g_file_move(fileAt(from).get(), fileAt(to).get(),
                                GFileCopyFlags((over ? G_FILE_COPY_OVERWRITE : G_FILE_COPY_NONE) | G_FILE_COPY_NO_FALLBACK_FOR_MOVE), nullptr,
                                nullptr, nullptr, &error);
    const QString message = messageOf(error);
    if (why)
        *why = message;
    return ok;
}

// ---------- Copying ----------

constexpr qint64 Big = 8 << 20;       // from here a file goes by itself
constexpr int Together = 6;           // small files at once
constexpr int Requests = 16;          // parts of a big one at once (a download)
constexpr qint64 Piece = 1 << 20;
constexpr size_t Ahead = 128;         // and by the connection of our own (4 MB)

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
                    for (GCancellable *c : m_job.cancel || m_failed ? m_waiting : m_restarts)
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
            if (!drop(*it, true))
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
        // restarts: a pause stops it as well, and it begins again after.
        explicit Waiting(Copier &of, bool restarts = false) : copier(of) {
            std::lock_guard lock(copier.m_mutex);
            copier.m_waiting.insert(c);
            if (restarts)
                copier.m_restarts.insert(c);
        }
        ~Waiting() {
            std::lock_guard lock(copier.m_mutex);
            copier.m_waiting.remove(c);
            copier.m_restarts.remove(c);
            g_object_unref(c);
        }
    };

    // Closes what was read from at the end. Given up half way, that is waited
    // for by nobody: gvfs's FTP now and then never says that it has.
    struct Shut {
        GFileInputStream *in;
        GCancellable *c;
        bool whole = false; // it was read to its end
        ~Shut() {
            if (whole) {
                g_input_stream_close(G_INPUT_STREAM(in), c, nullptr);
                return;
            }
            std::thread([in = Ref<GFileInputStream>(G_FILE_INPUT_STREAM(g_object_ref(in)))] {
                g_input_stream_close(G_INPUT_STREAM(in.get()), nullptr, nullptr);
            }).detach();
        }
    };

    // ---------- What there is to do ----------

    bool plan(const QString &from, const QString &to, bool replace) {
        if (stopped())
            return false;
        QString why;
        Remote::Item item;
        if (!query(from, &item, &why))
            return fail(tr("Couldn't read %1: %2").arg(QFileInfo(from).fileName(), why));
        Remote::Item other;
        const bool there = query(to, &other);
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
        QString why;
        if (there && !there->dir && !there->link)
            return fail(tr("Couldn't make the folder %1: there is a file called that.").arg(QFileInfo(to).fileName()));
        QHash<QString, Remote::Item> taken;
        if (!there) {
            if (!makeFolder(to, &why))
                return fail(tr("Couldn't make the folder %1: %2").arg(QFileInfo(to).fileName(), why));
        } else {
            QList<Remote::Item> already;
            if (!children(to, &already, &why))
                return fail(tr("Couldn't read %1: %2").arg(QFileInfo(to).fileName(), why));
            for (const Remote::Item &one : std::as_const(already))
                taken.insert(one.name, one);
        }
        QList<Remote::Item> inside;
        if (!children(from, &inside, &why))
            return fail(tr("Couldn't read %1: %2").arg(QFileInfo(from).fileName(), why));
        for (const Remote::Item &one : std::as_const(inside)) {
            const auto it = taken.constFind(one.name);
            if (!add(one, from + "/" + one.name, to + "/" + one.name, it == taken.constEnd() ? nullptr : &*it, replace))
                return false;
        }
        return true;
    }

    bool gather(const QString &path, QStringList *files, QStringList *folders) {
        QString why;
        Remote::Item item;
        if (!query(path, &item, &why))
            return fail(tr("Couldn't delete %1: %2").arg(QFileInfo(path).fileName(), why));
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
        QString why;
        QList<Remote::Item> inside;
        if (!children(path, &inside, &why))
            return fail(tr("Couldn't read %1: %2").arg(item.name, why));
        for (const Remote::Item &one : std::as_const(inside))
            if (!gather(path + "/" + one.name, one, files, folders))
                return false;
        return true;
    }

    bool drop(const QString &path, bool dir = false) {
        if (stopped())
            return false;
        at(path);
        QString why;
        if (!removeOne(path, dir, &why))
            return fail(tr("Couldn't delete %1: %2").arg(QFileInfo(path).fileName(), why));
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
                QString why;
                Remote::Item whole;
                // What arrived is as long as what was sent.
                if (query(to, &whole) && whole.size != task.size) {
                    removeOne(to);
                    return fail(tr("Couldn't copy %1: not all of it arrived.").arg(QFileInfo(task.from).fileName()));
                }
                if (!renameOne(to, task.to, true, &why)) {
                    removeOne(to);
                    return fail(tr("Couldn't write %1: %2").arg(QFileInfo(task.to).fileName(), why));
                }
            }
            ++m_job.itemsDone;
            return true;
        }
    }

    bool link(const Task &task) {
        const QString target = linkTarget(task.from);
        if (task.there)
            removeOne(task.to);
        if (!target.isEmpty() && makeLink(task.to, target)) {
            ++m_job.itemsDone;
            return true;
        }
        // FTP has no links: the file it leads to instead, if it is one.
        Remote::Item real;
        if (!query(task.from, &real, nullptr, true) || real.dir) {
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

public:
    static QString linkTarget(const QString &path) {
        QString target;
        if (const auto reply = directly(path, [&](Sftp &sftp) { return sftp.readLink(inside(path), &target); }))
            return *reply ? target : QString();
        Ref<GFileInfo> info(g_file_query_info(fileAt(path).get(), "standard::symlink-target", G_FILE_QUERY_INFO_NOFOLLOW_SYMLINKS, nullptr, nullptr));
        return info ? QFile::decodeName(g_file_info_get_attribute_byte_string(info.get(), "standard::symlink-target")) : QString();
    }
private:
    static bool makeLink(const QString &path, const QString &target) {
        if (const auto reply = directly(path, [&](Sftp &sftp) { return sftp.makeLink(inside(path), target); }))
            return bool(*reply);
        return g_file_make_symbolic_link(fileAt(path).get(), QFile::encodeName(target).constData(), nullptr, nullptr);
    }

    enum Result { Done, Failed, Again };

    // ---------- Over the connection of our own ----------

    // What is under way is let go of by this: cancelled, or another failed.
    // (A pause isn't: nothing more is asked for, and what is there is kept.)
    Sftp::Stop given() {
        return [this] { return m_job.cancel || m_failed; };
    }

    // A connection that is lost in the middle: that file again, a few times.
    Result cut(const Task &task, const QString &to, qint64 counted, const Sftp::Reply &reply, bool reading) {
        if (reply.code == Sftp::Code::Lost && !m_job.cancel && !m_failed && ++m_lost <= 3) {
            m_job.done -= counted;
            return Again;
        }
        return interrupted(task, to, counted, reply.message, reading);
    }

    Result get(Sftp &sftp, const Task &task, const QString &to) {
        QFile out(to);
        if (!out.open(QIODevice::WriteOnly | QIODevice::Truncate))
            return interrupted(task, to, 0, out.errorString());
        QByteArray handle;
        if (const Sftp::Reply reply = sftp.open(inside(task.from), Sftp::Read, &handle, given()); !reply)
            return cut(task, to, 0, reply, true);
        struct Part { quint32 id; qint64 at; quint32 length; };
        std::deque<Part> parts;
        qint64 next = 0, counted = 0;
        const auto over = [&](Result result) {
            for (const Part &part : parts)
                sftp.forget(part.id);
            sftp.close(handle);
            return result;
        };
        while (next < task.size || !parts.empty()) {
            if (stopped())
                return over(interrupted(task, to, counted, {}));
            while (next < task.size && parts.size() < Ahead && !m_job.paused) {
                const quint32 length = quint32(std::min<qint64>(Sftp::Chunk, task.size - next));
                parts.push_back({sftp.askRead(handle, next, length), next, length});
                next += length;
            }
            if (parts.empty())
                continue;
            const Part part = parts.front();
            parts.pop_front();
            const Sftp::Reply reply = sftp.wait(part.id, given());
            if (reply.code == Sftp::Code::End)
                return over(interrupted(task, to, counted, tr("it is shorter than it was."), true));
            if (!reply)
                return over(cut(task, to, counted, reply, true));
            const char *data = reply.data.constData() + 4;
            const qint64 n = std::min<qint64>(reply.data.size() - 4, part.length);
            if (n <= 0)
                return over(interrupted(task, to, counted, tr("it is shorter than it was."), true));
            for (qint64 put = 0; put < n;) {
                const ssize_t w = ::pwrite(out.handle(), data + put, size_t(n - put), part.at + put);
                if (w < 0 && errno == EINTR)
                    continue;
                if (w <= 0)
                    return over(interrupted(task, to, counted, QString::fromLocal8Bit(std::strerror(errno))));
                put += w;
            }
            counted += n;
            m_job.done += n;
            // Less than was asked for: the rest of it.
            if (n < part.length)
                parts.push_front({sftp.askRead(handle, part.at + n, quint32(part.length - n)), part.at + n, quint32(part.length - n)});
        }
        sftp.close(handle);
        out.close();
        return Done;
    }

    Result put(Sftp &sftp, const Task &task, const QString &to) {
        QFile in(task.from);
        if (!in.open(QIODevice::ReadOnly))
            return interrupted(task, to, 0, in.errorString(), true);
        QByteArray handle;
        if (const Sftp::Reply reply = sftp.open(inside(to), Sftp::Write | Sftp::Create | Sftp::Truncate, &handle, given()); !reply)
            return cut(task, to, 0, reply, false);
        std::deque<std::pair<quint32, qint64>> parts;
        qint64 next = 0, counted = 0;
        const auto over = [&](const auto &result) {
            for (const auto &part : parts)
                sftp.forget(part.first);
            sftp.close(handle);
            return result();
        };
        while (next < task.size || !parts.empty()) {
            if (stopped())
                return over([&] { return interrupted(task, to, counted, {}); });
            while (next < task.size && parts.size() < Ahead && !m_job.paused && !m_job.cancel) {
                const QByteArray data = in.read(std::min<qint64>(Sftp::Chunk, task.size - next));
                if (data.isEmpty())
                    return over([&] {
                        return interrupted(task, to, counted, in.error() == QFile::NoError ? tr("it is shorter than it was.") : in.errorString(), true);
                    });
                parts.push_back({sftp.askWrite(handle, next, data), data.size()});
                next += data.size();
            }
            if (parts.empty())
                continue;
            const auto part = parts.front();
            parts.pop_front();
            if (const Sftp::Reply reply = sftp.wait(part.first, given()); !reply)
                return over([&] { return cut(task, to, counted, reply, false); });
            counted += part.second;
            m_job.done += part.second;
        }
        // (A server may not let its times or rights be set: the file is there.)
        sftp.setAfter(handle, task.mode, task.modified);
        if (const Sftp::Reply reply = sftp.finish(handle); !reply)
            return cut(task, to, counted, reply, false);
        return Done;
    }

    // From one place on a server to another: there, where it knows how.
    Result within(Sftp &sftp, const Task &task, const QString &to) {
        QByteArray from, into;
        if (const Sftp::Reply reply = sftp.open(inside(task.from), Sftp::Read, &from, given()); !reply)
            return cut(task, to, 0, reply, true);
        if (const Sftp::Reply reply = sftp.open(inside(to), Sftp::Write | Sftp::Create | Sftp::Truncate, &into, given()); !reply) {
            sftp.close(from);
            return cut(task, to, 0, reply, false);
        }
        qint64 counted = 0;
        const auto over = [&](const Sftp::Reply &reply, bool reading) {
            sftp.close(from);
            sftp.close(into);
            return reply.code == Sftp::Code::Stopped ? interrupted(task, to, counted, {}) : cut(task, to, counted, reply, reading);
        };
        const qint64 step = sftp.copiesThere() ? 16 << 20 : Sftp::Chunk;
        while (counted < task.size) {
            if (stopped())
                return over({Sftp::Code::Stopped, 0, {}, {}}, true);
            const qint64 length = std::min(step, task.size - counted);
            if (sftp.copiesThere()) {
                if (const Sftp::Reply reply = sftp.wait(sftp.askCopy(from, counted, length, into), given(), 120000); !reply)
                    return over(reply, false);
                counted += length;
                m_job.done += length;
                continue;
            }
            // A window of it read, and written as it comes.
            std::vector<std::pair<quint32, qint64>> reads;
            std::vector<quint32> writes;
            for (qint64 at = counted; at < task.size && reads.size() < Ahead / 2; at += Sftp::Chunk)
                reads.push_back({sftp.askRead(from, at, quint32(std::min<qint64>(Sftp::Chunk, task.size - at))), at});
            qint64 got = 0;
            Sftp::Reply wrong{Sftp::Code::Ok, 0, {}, {}};
            for (const auto &[id, at] : reads) {
                const Sftp::Reply reply = wrong ? sftp.wait(id, given()) : wrong;
                if (!wrong) {
                    sftp.forget(id);
                    continue;
                }
                const QByteArray data = reply.data.mid(4);
                if (!reply || data.size() != std::min<qint64>(Sftp::Chunk, task.size - at)) {
                    wrong = reply ? Sftp::Reply{Sftp::Code::Failed, 0, {}, tr("it is shorter than it was.")} : reply;
                    continue;
                }
                writes.push_back(sftp.askWrite(into, at, data));
                got += data.size();
            }
            for (const quint32 id : writes) {
                const Sftp::Reply reply = sftp.wait(id, given());
                if (wrong && !reply)
                    wrong = reply;
            }
            if (!wrong)
                return over(wrong, true);
            counted += got;
            m_job.done += got;
        }
        sftp.close(from);
        sftp.setAfter(into, task.mode, task.modified);
        if (const Sftp::Reply reply = sftp.finish(into); !reply)
            return cut(task, to, counted, reply, false);
        return Done;
    }

    Result bytes(const Task &task, const QString &to) {
        const QString there = Remote::mountOf(to), here = Remote::mountOf(task.from);
        if (here.isEmpty())
            if (const auto sftp = direct(to))
                return put(*sftp, task, to);
        if (!here.isEmpty() && here == there)
            if (const auto sftp = direct(to))
                return within(*sftp, task, to);
        const bool upload = here.isEmpty() && QFileInfo(there).fileName().startsWith("sftp:");
        if (upload)
            return send(task, to);
        const bool parts = there.isEmpty() && task.size >= Big && QFileInfo(here).fileName().startsWith("sftp:");
        const auto own = there.isEmpty() ? direct(task.from) : nullptr;
        const Result result = own ? get(*own, task, to) : parts ? fetch(task, to) : stream(task, to);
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
        removeOne(to);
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
        Waiting waiting(*this, true);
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
        Waiting waiting(*this);
        std::vector<std::thread> threads;
        for (int t = 0; t < std::min<qint64>(Requests, (task.size + Piece - 1) / Piece); ++t)
            threads.emplace_back([&] {
                GError *error = nullptr;
                Ref<GFileInputStream> in(g_file_read(fileAt(task.from).get(), waiting.c, &error));
                if (!in)
                    return wrong(messageOf(error), true);
                Shut shut{in.get(), waiting.c};
                QByteArray buffer(256 << 10, Qt::Uninitialized);
                while (!bad) {
                    qint64 at = next.fetch_add(Piece);
                    if (at >= task.size) {
                        shut.whole = true;
                        break;
                    }
                    const qint64 end = std::min(at + Piece, task.size);
                    if (!g_seekable_seek(G_SEEKABLE(in.get()), at, G_SEEK_SET, waiting.c, &error))
                        return wrong(messageOf(error), true);
                    while (at < end && !bad) {
                        // (Held here while paused: nothing is lost.)
                        if (stopped())
                            return wrong({}, true);
                        const gssize n = g_input_stream_read(G_INPUT_STREAM(in.get()), buffer.data(), std::min<qint64>(buffer.size(), end - at), waiting.c, &error);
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
        Waiting waiting(*this);
        GError *error = nullptr;
        Ref<GFileInputStream> in(g_file_read(fileAt(task.from).get(), waiting.c, &error));
        if (!in)
            return interrupted(task, to, 0, messageOf(error), true);
        Shut shut{in.get(), waiting.c};
        Ref<GFileOutputStream> out(g_file_replace(fileAt(to).get(), nullptr, FALSE, G_FILE_CREATE_REPLACE_DESTINATION, waiting.c, &error));
        if (!out)
            return interrupted(task, to, 0, messageOf(error));
        QByteArray buffer(256 << 10, Qt::Uninitialized);
        qint64 counted = 0;
        while (true) {
            if (stopped()) {
                g_output_stream_close(G_OUTPUT_STREAM(out.get()), waiting.c, nullptr);
                return interrupted(task, to, counted, {});
            }
            const gssize n = g_input_stream_read(G_INPUT_STREAM(in.get()), buffer.data(), gsize(buffer.size()), waiting.c, &error);
            if (n == 0) {
                shut.whole = true;
                break;
            }
            if (n < 0) {
                g_output_stream_close(G_OUTPUT_STREAM(out.get()), waiting.c, nullptr);
                return interrupted(task, to, counted, messageOf(error), true);
            }
            if (!g_output_stream_write_all(G_OUTPUT_STREAM(out.get()), buffer.constData(), gsize(n), nullptr, waiting.c, &error)) {
                const QString why = messageOf(error);
                g_output_stream_close(G_OUTPUT_STREAM(out.get()), waiting.c, nullptr);
                return interrupted(task, to, counted, why);
            }
            counted += n;
            m_job.done += n;
        }
        // An error the server only says at the end counts too.
        if (!g_output_stream_close(G_OUTPUT_STREAM(out.get()), waiting.c, &error))
            return interrupted(task, to, counted, messageOf(error));
        return Done;
    }

    Explorer::Job &m_job;
    QList<Task> m_tasks;
    std::atomic_bool m_failed{false}, m_over{false};
    std::atomic_int m_lost{0};
    std::mutex m_mutex;
    QSet<GCancellable *> m_waiting, m_restarts;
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

int usualPort(const QString &scheme) { return scheme == "sftp" ? 22 : scheme == "ftpis" ? 990 : scheme.startsWith("ftp") ? 21 : 0; }

QString written(const Server &s) {
    const QString host = s.host.contains(':') && !s.host.startsWith('[') ? "[" + s.host + "]" : s.host;
    return s.scheme + "://" + (s.user.isEmpty() ? QString() : QString::fromLatin1(QUrl::toPercentEncoding(s.user)) + "@") + host
           + (s.port > 0 && s.port != usualPort(s.scheme) ? ":" + QString::number(s.port) : QString()) + encoded(s.top);
}

// An address, and the path in it.
std::optional<std::pair<Server, QString>> taken(const QString &address) {
    static const QRegularExpression form(R"(^([A-Za-z][A-Za-z0-9+.-]*)://(?:([^/@]*)@)?(\[[^\]/]*\]|[^/:]*)(?::(\d+))?(/.*)?$)");
    const auto match = form.match(address.trimmed());
    if (!match.hasMatch() || match.captured(3).isEmpty())
        return std::nullopt;
    Server s;
    s.scheme = match.captured(1).toLower();
    // (Without a password, should somebody write one.)
    s.user = QUrl::fromPercentEncoding(match.captured(2).section(':', 0, 0).toUtf8());
    s.host = QUrl::fromPercentEncoding(match.captured(3).toUtf8());
    if (s.host.startsWith('['))
        s.host = s.host.mid(1, s.host.size() - 2);
    s.port = match.captured(4).toInt();
    return std::pair{s, QDir::cleanPath(QUrl::fromPercentEncoding(match.captured(5).toUtf8()) + "/")};
}

bool same(const Server &asked, const Server &there) {
    const auto port = [](const Server &s) { return s.port > 0 ? s.port : usualPort(s.scheme); };
    QString host = there.host;
    if (host.startsWith('['))
        host = host.mid(1, host.size() - 2);
    return asked.scheme == there.scheme && asked.host.compare(host, Qt::CaseInsensitive) == 0 && port(asked) == port(there)
           && (asked.user.isEmpty() || asked.user == there.user);
}

} // namespace

QString addressOf(const QString &path) {
    const QString mount = mountOf(path);
    if (mount.isEmpty())
        return path;
    const QString rest = path.mid(mount.size());
    return written(serverNamed(mount.mid(root().size() + 1))) + (rest.isEmpty() ? QStringLiteral("/") : encoded(rest));
}

QString pathOf(const QString &address, const QString &root) {
    const auto asked = taken(address);
    const QString mount = mountOf(root);
    if (!asked || mount.isEmpty())
        return {};
    const Server there = serverNamed(mount.mid(Remote::root().size() + 1));
    if (!same(asked->first, there))
        return {};
    QString path = asked->second;
    if (!there.top.isEmpty()) {
        if (path != there.top && !path.startsWith(there.top + "/"))
            return {};
        path = path.mid(there.top.size());
    }
    return path == "/" || path.isEmpty() ? mount : mount + path;
}

bool sameServer(const QString &address, const QString &other) {
    const auto asked = taken(address), there = taken(other);
    return asked && there && same(asked->first, there->first);
}

QVariantList versionsOf(const QStringList &paths) {
    const auto all = [&](const auto &as) {
        QStringList lines;
        for (const QString &path : paths)
            lines << as(path);
        return lines.join('\n');
    };
    // (In quotes, as Windows' Copy as path.)
    const QString local = all([](const QString &path) { return "\"" + path + "\""; });
    if (paths.isEmpty() || !std::all_of(paths.begin(), paths.end(), is))
        return {QVariantMap{{"id", "path"}, {"label", tr("Path")}, {"text", local}}};
    const Server server = serverNamed(mountOf(paths.first()).mid(root().size() + 1));
    const auto inside = [](const QString &path) {
        const QString rest = path.mid(mountOf(path).size());
        return rest.isEmpty() ? QStringLiteral("/") : rest;
    };
    // A path of letters a shell leaves alone, or in quotes.
    const auto shell = [](const QString &word) {
        static const QRegularExpression plain(R"(^[\w@%+=:,./\[\]-]+$)", QRegularExpression::UseUnicodePropertiesOption);
        return plain.match(word).hasMatch() ? word : "'" + QString(word).replace("'", "'\\''") + "'";
    };
    QVariantList out{QVariantMap{{"id", "address"}, {"label", tr("Address (%1://…)").arg(server.scheme)}, {"text", all(addressOf)}}};
    if (server.scheme == "sftp" && (server.port == 0 || server.port == 22)) {
        const QString host = (server.user.isEmpty() ? QString() : server.user + "@") + (server.host.contains(':') ? "[" + server.host + "]" : server.host) + ":";
        out << QVariantMap{{"id", "scp"}, {"label", tr("For scp and rsync (%1…)").arg(host)},
                           {"text", all([&](const QString &path) { return shell(host + inside(path)); })}};
    }
    if (server.top.isEmpty() && (server.scheme == "sftp" || server.scheme.startsWith("ftp")))
        out << QVariantMap{{"id", "server"}, {"label", tr("Path on the server")}, {"text", all(inside)}};
    out << QVariantMap{{"id", "local"}, {"label", tr("Path on this PC")}, {"text", local}};
    return out;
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
    if (Sftp::anySilent())
        return true;
    QStringList mounts;
    {
        std::lock_guard lock(looksMutex);
        mounts = looks.keys();
    }
    return !std::all_of(mounts.begin(), mounts.end(), answers);
}

QString silence() { return tr("The network drive isn't answering."); }

bool list(const QString &path, QList<Item> *items, QString *error) {
    if (!children(path, items, error))
        return false;
    // What a link leads to says how it is shown.
    if (const auto sftp = direct(path)) {
        QList<Sftp::Entry> links;
        for (const Item &item : std::as_const(*items))
            if (item.link) {
                links << Sftp::Entry{};
                links.last().name = item.name;
                links.last().size = item.size;
            }
        sftp->follow(inside(path), &links);
        qsizetype next = 0;
        for (Item &item : *items)
            if (item.link) {
                item.dir = links.at(next).dir;
                item.size = links.at(next++).size;
            }
        return true;
    }
    const Ref<GFile> folder = fileAt(path);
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
    if (!query(path, &item))
        return 0;
    if (all)
        ++*all;
    if (!item.dir) {
        if (files)
            ++*files;
        return item.link ? 0 : item.size;
    }
    QList<Item> inside;
    children(path, &inside);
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

Hurry::Hurry() : m_held(new Sftp::Hurry(Patience)) {}
Hurry::~Hurry() { delete static_cast<Sftp::Hurry *>(m_held); }

Until::Until(std::function<bool()> stop) : m_held(new Sftp::Until(std::move(stop))) {}
Until::~Until() { delete static_cast<Sftp::Until *>(m_held); }

Found find(const QString &path, Item *item, bool follow) {
    Item mine;
    Item &into = item ? *item : mine;
    Sftp::Entry entry;
    if (const auto reply = directly(path, [&](Sftp &sftp) { return sftp.stat(inside(path), &entry, follow); })) {
        if (reply->code == Sftp::Code::Silent)
            return Found::Silent;
        if (!*reply)
            return Found::Gone;
        into = itemOf(entry);
        into.link = into.link && !follow;
        return Found::There;
    }
    if (!answers(path))
        return Found::Silent;
    return ::query(fileAt(path).get(), &into, nullptr, follow) ? Found::There : Found::Gone;
}

QString makeDir(const QString &path) {
    QString why;
    return makeFolder(path, &why) ? QString() : why;
}

QString makeFile(const QString &path) {
    if (const auto reply = directly(path, [&](Sftp &sftp) {
            QByteArray handle;
            const Sftp::Reply made = sftp.open(inside(path), Sftp::Write | Sftp::Create | Sftp::Exclusive, &handle);
            if (made)
                sftp.close(handle);
            return made;
        }))
        return *reply ? QString() : reply->message;
    GError *error = nullptr;
    const Ref<GFileOutputStream> out(g_file_create(fileAt(path).get(), G_FILE_CREATE_NONE, nullptr, &error));
    return out ? QString() : messageOf(error);
}

QString rename(const QString &from, const QString &to) {
    QString why;
    return renameOne(from, to, false, &why) ? QString() : why;
}

QString setMode(const QString &path, uint mode) {
    if (const auto reply = directly(path, [&](Sftp &sftp) { return sftp.setMode(inside(path), mode); }))
        return *reply ? QString() : reply->message;
    GError *error = nullptr;
    return g_file_set_attribute_uint32(fileAt(path).get(), "unix::mode", mode & 07777, G_FILE_QUERY_INFO_NONE, nullptr, &error) ? QString() : messageOf(error);
}

QString linkTarget(const QString &path) { return Copier::linkTarget(path); }

bool copy(Explorer::Job &job, const QString &from, const QString &to, bool replace) { return Copier(job).copy(from, to, replace); }
bool remove(Explorer::Job &job, const QString &path) { return Copier(job).remove(path); }

} // namespace Remote
