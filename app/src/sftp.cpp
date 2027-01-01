#include "sftp.h"

#include <QCoreApplication>
#include <QFile>
#include <QFileInfo>
#include <QtEndian>
#include <algorithm>
#include <cerrno>
#include <chrono>
#include <csignal>
#include <fcntl.h>
#include <poll.h>
#include <spawn.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#include <vector>

extern char **environ;

namespace {

enum Type {
    Init = 1, Version = 2, OpenFile = 3, Close = 4, ReadFile = 5, WriteFile = 6, Lstat = 7, Setstat = 9, Fsetstat = 10, Opendir = 11,
    Readdir = 12, Remove = 13, Mkdir = 14, Rmdir = 15, Stat = 17, Rename = 18, Readlink = 19, Symlink = 20,
    Status = 101, Handle = 102, Data = 103, Name = 104, Attrs = 105, Extended = 200
};
enum Has { HasSize = 1, HasOwner = 2, HasMode = 4, HasTimes = 8, HasMore = int(0x80000000) };

constexpr qsizetype MostPacket = 1 << 20;

qint64 now() {
    return std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

thread_local int hurry = 0;
thread_local Sftp::Stop unwanted;

QByteArray u32(quint32 v) {
    QByteArray out(4, Qt::Uninitialized);
    qToBigEndian(v, out.data());
    return out;
}
QByteArray u64(quint64 v) {
    QByteArray out(8, Qt::Uninitialized);
    qToBigEndian(v, out.data());
    return out;
}
QByteArray text(const QByteArray &s) { return u32(quint32(s.size())) + s; }
QByteArray text(const QString &path) { return text(QFile::encodeName(path)); }

// What came, read from the front; not ok once more is asked of it than there is.
struct Reader {
    const QByteArray &from;
    qsizetype at = 0;
    bool ok = true;
    bool has(qsizetype n) { return ok = ok && n >= 0 && from.size() - at >= n; }
    quint32 u32() {
        if (!has(4))
            return 0;
        at += 4;
        return qFromBigEndian<quint32>(from.constData() + at - 4);
    }
    quint64 u64() {
        if (!has(8))
            return 0;
        at += 8;
        return qFromBigEndian<quint64>(from.constData() + at - 8);
    }
    QByteArray text() {
        const qsizetype n = u32();
        if (!has(n))
            return {};
        at += n;
        return from.mid(at - n, n);
    }
};

void attributes(Reader &in, Sftp::Entry *entry) {
    const quint32 has = in.u32();
    if (has & HasSize)
        entry->size = qint64(in.u64());
    if (has & HasOwner) {
        entry->uid = in.u32();
        in.u32();
    }
    if (has & HasMode) {
        const quint32 mode = in.u32();
        entry->mode = mode & 07777;
        entry->dir = S_ISDIR(mode);
        entry->link = S_ISLNK(mode);
    }
    if (has & HasTimes) {
        in.u32();
        entry->modified = QDateTime::fromSecsSinceEpoch(in.u32());
    }
    if (has & quint32(HasMore))
        for (quint32 n = in.u32(); n > 0 && in.ok; --n) {
            in.text();
            in.text();
        }
}

QString said(Sftp::Code code, const QByteArray &message) {
    const auto tr = [](const char *s) { return QCoreApplication::translate("Sftp", s); };
    switch (code) {
    case Sftp::Code::NoFile: return tr("it isn't there");
    case Sftp::Code::Denied: return tr("the server doesn't allow it");
    case Sftp::Code::Lost: return tr("the connection to the server was lost");
    case Sftp::Code::Silent: return tr("the server isn't answering");
    case Sftp::Code::Unsupported: return tr("the server can't do that");
    default: return message.isEmpty() ? tr("the server said no") : QString::fromUtf8(message);
    }
}

Sftp::Reply failed(Sftp::Code code) { return {code, 0, {}, said(code, {})}; }

// The connections, and those that couldn't be made lately.
struct Known {
    std::shared_ptr<Sftp> sftp;
    Sftp::Server server;
    qint64 refused = 0;
};
std::mutex knownMutex;
std::vector<Known> &known() {
    // (Never taken down: threads may be at it as the program ends.)
    static auto *all = new std::vector<Known>;
    return *all;
}
constexpr qint64 AgainAfter = 30000;
constexpr qint64 ShareWithin = 3000; // a channel of a login there is comes at once

} // namespace

Sftp::Hurry::Hurry(int ms) : m_was(hurry) { hurry = ms; }
Sftp::Hurry::~Hurry() { hurry = m_was; }
bool Sftp::Hurry::on() { return hurry > 0; }

Sftp::Until::Until(Stop stop) : m_was(std::move(unwanted)) { unwanted = std::move(stop); }
Sftp::Until::~Until() { unwanted = std::move(m_was); }

bool Sftp::unwantedNow() { return unwanted && unwanted(); }

bool Sftp::anySilent() {
    std::vector<std::shared_ptr<Sftp>> all;
    {
        std::lock_guard lock(knownMutex);
        for (const Known &k : known())
            if (k.sftp && !k.sftp->m_lost)
                all.push_back(k.sftp);
    }
    return std::any_of(all.begin(), all.end(), [](const std::shared_ptr<Sftp> &sftp) {
        if (!sftp->m_ready)
            return now() - sftp->m_began > 3000;
        std::lock_guard lock(sftp->m_mutex);
        return now() - sftp->m_heard > 3000 && std::any_of(sftp->m_asked.cbegin(), sftp->m_asked.cend(), [](const Asked &asked) {
            return !asked.reply && now() - asked.since > 3000;
        });
    });
}

std::shared_ptr<Sftp> Sftp::to(const Server &server) {
    if (server.host.isEmpty() || server.host.startsWith('-') || server.user.startsWith('-') || qEnvironmentVariableIsSet("OWL_NO_SFTP"))
        return nullptr;
    const qint64 until = now() + (hurry > 0 ? hurry : 15000);
    while (true) {
        std::shared_ptr<Sftp> sftp, old; // (old: let go of once nobody is held up by it)
        {
            std::lock_guard lock(knownMutex);
            auto &all = known();
            auto mine = std::find_if(all.begin(), all.end(), [&](const Known &k) { return k.server == server; });
            if (mine == all.end())
                mine = all.insert(all.end(), Known{nullptr, server, 0});
            bool alone = false;
            if (mine->sftp && mine->sftp->m_lost) {
                // One that worked is made again at once; one that never did, later.
                mine->refused = mine->sftp->m_ready ? 0 : now();
                old = std::move(mine->sftp);
            } else if (mine->sftp && !mine->sftp->m_ready && !mine->sftp->m_alone && now() - mine->sftp->m_began > ShareWithin) {
                // gvfs's login is stuck as well.
                old = std::move(mine->sftp);
                alone = true;
            }
            if (!mine->sftp) {
                if (mine->refused && now() - mine->refused < AgainAfter)
                    return nullptr;
                mine->sftp = std::shared_ptr<Sftp>(new Sftp(server, alone));
            }
            sftp = mine->sftp;
        }
        old.reset();
        std::unique_lock lock(sftp->m_mutex);
        while (!sftp->m_ready && !sftp->m_lost && now() < until && !(unwanted && unwanted()) && (sftp->m_alone || now() - sftp->m_began <= ShareWithin))
            sftp->m_came.wait_for(lock, std::chrono::milliseconds(50));
        if (sftp->m_ready && !sftp->m_lost)
            return sftp;
        if (sftp->m_lost || now() >= until || (unwanted && unwanted()))
            return nullptr;
    }
}

Sftp::Sftp(const Server &server, bool alone) : m_server(server), m_alone(alone), m_began(now()) {
    int in[2], out[2];
    // (A socket for what it is told: writing to a pipe nobody reads any more
    // ends the program.)
    if (::socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, in) != 0) {
        m_lost = true;
        return;
    }
    if (::pipe2(out, O_CLOEXEC) != 0) {
        ::close(in[0]);
        ::close(in[1]);
        m_lost = true;
        return;
    }
    // As gvfs has it, for its ControlPath to come out the same; but never a
    // question, and never the one that others depend on.
    const QByteArray control = "-oControlPath=" + (alone ? QByteArray("none") : qgetenv("XDG_RUNTIME_DIR") + "/gvfsd-sftp/%C");
    std::vector<QByteArray> words{"ssh", "-oForwardX11=no", "-oForwardAgent=no", "-oPermitLocalCommand=no", "-oClearAllForwardings=yes",
                                  "-oNoHostAuthenticationForLocalhost=yes", "-oBatchMode=yes", "-oConnectTimeout=8", "-oServerAliveInterval=10",
                                  "-oServerAliveCountMax=2", "-oControlMaster=no", control};
    if (!server.user.isEmpty())
        words.insert(words.end(), {"-l", server.user.toUtf8()});
    if (server.port > 0)
        words.insert(words.end(), {"-p", QByteArray::number(server.port)});
    words.insert(words.end(), {"-s", "--", server.host.toUtf8(), "sftp"});
    std::vector<char *> argv;
    for (QByteArray &word : words)
        argv.push_back(word.data());
    argv.push_back(nullptr);
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, in[0], 0);
    posix_spawn_file_actions_adddup2(&actions, out[1], 1);
    posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0);
    const int wrong = ::posix_spawnp(&m_pid, "ssh", &actions, nullptr, argv.data(), environ);
    posix_spawn_file_actions_destroy(&actions);
    ::close(in[0]);
    ::close(out[1]);
    m_in = in[1];
    m_out = out[0];
    if (wrong != 0) {
        m_pid = -1;
        m_lost = true;
        return;
    }
    // (A server that stops taking what it is sent holds nobody up for good.)
    ::fcntl(m_in, F_SETFL, O_NONBLOCK);
    m_heard = now();
    put(u32(5) + char(Init) + u32(3));
    m_reader = std::thread([this] { run(); });
}

Sftp::~Sftp() {
    m_ending = true;
    lose();
    if (m_reader.joinable())
        m_reader.join();
    if (m_in >= 0)
        ::close(m_in);
    if (m_out >= 0)
        ::close(m_out);
    if (m_pid > 0) {
        ::kill(m_pid, SIGKILL);
        ::waitpid(m_pid, nullptr, 0);
    }
}

void Sftp::lose() {
    {
        std::lock_guard lock(m_mutex);
        m_lost = true;
    }
    m_came.notify_all();
}

// The thread that reads.
void Sftp::run() {
    QByteArray in;
    QByteArray buffer(256 << 10, Qt::Uninitialized);
    while (!m_lost) {
        pollfd ready{m_out, POLLIN, 0};
        if (::poll(&ready, 1, 200) == 0) {
            // (Ended, and nobody says so: gvfs's ssh has hold of the pipe too.)
            if (::waitpid(m_pid, nullptr, WNOHANG) == m_pid) {
                m_pid = -1;
                break;
            }
            continue;
        }
        const ssize_t n = ::read(m_out, buffer.data(), size_t(buffer.size()));
        if (n < 0 && (errno == EINTR || errno == EAGAIN))
            continue;
        if (n <= 0)
            break;
        m_heard = now();
        in.append(buffer.constData(), n);
        qsizetype at = 0;
        while (in.size() - at >= 4) {
            const quint32 length = qFromBigEndian<quint32>(in.constData() + at);
            // (A shell that greets everybody isn't an SFTP server.)
            if (length == 0 || length > quint32(MostPacket)) {
                lose();
                return;
            }
            if (in.size() - at - 4 < qsizetype(length))
                break;
            receive(in.mid(at + 4, length));
            at += 4 + length;
        }
        in.remove(0, at);
    }
    lose();
}

void Sftp::receive(const QByteArray &packet) {
    Reader in{packet, 1};
    const int type = quint8(packet.at(0));
    if (type == Version) {
        in.u32();
        while (in.ok && in.at < packet.size()) {
            const QByteArray name = in.text();
            in.text();
            m_copyData = m_copyData || name == "copy-data";
            m_posixRename = m_posixRename || name == "posix-rename@openssh.com";
        }
        {
            std::lock_guard lock(m_mutex);
            m_ready = true;
        }
        m_came.notify_all();
        return;
    }
    const quint32 id = in.u32();
    if (!in.ok)
        return;
    Reply reply{Code::Ok, type, packet.mid(5), {}};
    if (type == Status) {
        const quint32 code = in.u32();
        const QByteArray message = in.text();
        reply.code = code == 0 ? Code::Ok : code == 1 ? Code::End : code == 2 ? Code::NoFile : code == 3 ? Code::Denied
                     : code == 8 ? Code::Unsupported : code == 6 || code == 7 ? Code::Lost : Code::Failed;
        if (reply.code != Code::Ok)
            reply.message = said(reply.code, message);
    }
    {
        std::lock_guard lock(m_mutex);
        const auto it = m_asked.find(id);
        if (it == m_asked.end())
            return; // nobody wants it any more
        it->reply = std::move(reply);
    }
    m_came.notify_all();
}

bool Sftp::put(const QByteArray &bytes) {
    std::lock_guard lock(m_writing);
    const qint64 since = now();
    for (qsizetype at = 0; at < bytes.size();) {
        if (m_lost)
            return false;
        const ssize_t n = ::send(m_in, bytes.constData() + at, size_t(bytes.size() - at), MSG_NOSIGNAL);
        if (n > 0) {
            at += n;
            continue;
        }
        if (n < 0 && errno == EINTR)
            continue;
        if (n < 0 && errno != EAGAIN)
            return false;
        pollfd room{m_in, POLLOUT, 0};
        ::poll(&room, 1, 200);
        if (now() - std::max<qint64>(m_heard, since) > 30000)
            return false;
    }
    return true;
}

quint32 Sftp::ask(int type, const QByteArray &body) {
    quint32 id;
    {
        std::lock_guard lock(m_mutex);
        if (m_lost)
            return 0;
        do
            id = m_next++;
        while (id == 0 || m_asked.contains(id));
        m_asked.insert(id, Asked{now(), std::nullopt});
    }
    if (put(u32(quint32(body.size()) + 5) + char(type) + u32(id) + body))
        return id;
    lose();
    forget(id);
    return 0;
}

void Sftp::forget(quint32 id) {
    std::lock_guard lock(m_mutex);
    m_asked.remove(id);
}

Sftp::Reply Sftp::wait(quint32 id, const Stop &stop, int patience) {
    if (id == 0)
        return failed(Code::Lost);
    const qint64 until = hurry > 0 ? now() + hurry : 0;
    std::unique_lock lock(m_mutex);
    while (true) {
        const auto it = m_asked.find(id);
        if (it == m_asked.end())
            return failed(Code::Lost);
        if (it->reply) {
            Reply reply = std::move(*it->reply);
            m_asked.erase(it);
            return reply;
        }
        if (m_lost) {
            m_asked.erase(it);
            return failed(Code::Lost);
        }
        // Silence counts from when this was asked: before, nothing was owed
        // (a copy that was paused).
        const qint64 since = it->since;
        m_came.wait_for(lock, std::chrono::milliseconds(60));
        if (const auto now = m_asked.constFind(id); now == m_asked.constEnd() || now->reply)
            continue;
        if (until && now() > until) {
            m_asked.remove(id);
            return failed(Code::Silent);
        }
        if (now() - std::max<qint64>(m_heard, since) > patience) {
            m_asked.remove(id);
            lock.unlock();
            lose();
            return failed(Code::Lost);
        }
        if (stop || unwanted) {
            lock.unlock();
            const bool given = (stop && stop()) || (unwanted && unwanted());
            lock.lock();
            if (given) {
                m_asked.remove(id);
                return failed(Code::Stopped);
            }
        }
    }
}

Sftp::Reply Sftp::call(int type, const QByteArray &body, const Stop &stop) { return wait(ask(type, body), stop); }

Sftp::Reply Sftp::stat(const QString &path, Entry *entry, bool follow, const Stop &stop) {
    Reply reply = call(follow ? Stat : Lstat, text(path), stop);
    if (reply && reply.type == Attrs) {
        Reader in{reply.data};
        *entry = {};
        entry->name = QFileInfo(path).fileName();
        attributes(in, entry);
    } else if (reply)
        reply.code = Code::Failed;
    return reply;
}

Sftp::Reply Sftp::list(const QString &path, QList<Entry> *entries, const Stop &stop) {
    Reply reply = call(Opendir, text(path), stop);
    if (!reply || reply.type != Handle)
        return reply ? failed(Code::Failed) : reply;
    Reader in{reply.data};
    const QByteArray handle = in.text();
    // A server tells a hundred or so at a time: a few times at once.
    std::vector<quint32> asked;
    bool end = false;
    while (true) {
        while (!end && asked.size() < 4)
            asked.push_back(ask(Readdir, text(handle)));
        if (asked.empty())
            break;
        const Reply some = wait(asked.front(), stop);
        asked.erase(asked.begin());
        if (some.code == Code::End) {
            end = true;
            continue;
        }
        if (!some || some.type != Name) {
            for (const quint32 id : asked)
                forget(id);
            close(handle);
            return some ? failed(Code::Failed) : some;
        }
        Reader names{some.data};
        for (quint32 n = names.u32(); n > 0 && names.ok; --n) {
            Entry entry;
            entry.name = QFile::decodeName(names.text());
            names.text(); // as ls -l has it
            attributes(names, &entry);
            if (names.ok && entry.name != "." && entry.name != ".." && !entry.name.contains('/'))
                *entries << entry;
        }
    }
    close(handle);
    return {Code::Ok, 0, {}, {}};
}

void Sftp::follow(const QString &folder, QList<Entry> *links, const Stop &stop) {
    std::vector<quint32> asked;
    for (const Entry &link : std::as_const(*links))
        asked.push_back(ask(Stat, text(folder + "/" + link.name)));
    for (qsizetype i = 0; i < links->size(); ++i) {
        const Reply reply = wait(asked[size_t(i)], stop);
        if (!reply || reply.type != Attrs)
            continue;
        Reader in{reply.data};
        Entry real;
        attributes(in, &real);
        (*links)[i].dir = real.dir;
        (*links)[i].size = real.size;
    }
}

Sftp::Reply Sftp::makeDir(const QString &path) { return call(Mkdir, text(path) + u32(0)); }
Sftp::Reply Sftp::remove(const QString &path, bool dir) { return call(dir ? Rmdir : Remove, text(path)); }

Sftp::Reply Sftp::rename(const QString &from, const QString &to, bool over) {
    if (over && m_posixRename)
        return call(Extended, text(QByteArray("posix-rename@openssh.com")) + text(from) + text(to));
    if (over) {
        // Without that: out of the way, and back should it not go.
        const QString aside = to + ".before";
        const Reply away = call(Rename, text(to) + text(aside));
        const Reply reply = call(Rename, text(from) + text(to));
        if (away)
            reply ? remove(aside, false) : call(Rename, text(aside) + text(to));
        return reply;
    }
    return call(Rename, text(from) + text(to));
}

Sftp::Reply Sftp::readLink(const QString &path, QString *target) {
    Reply reply = call(Readlink, text(path));
    if (reply && reply.type == Name) {
        Reader in{reply.data};
        in.u32();
        *target = QFile::decodeName(in.text());
    } else if (reply)
        reply.code = Code::Failed;
    return reply;
}

// (The target first, as OpenSSH has it and everybody since; not the standard.)
Sftp::Reply Sftp::makeLink(const QString &path, const QString &target) { return call(Symlink, text(target) + text(path)); }

Sftp::Reply Sftp::setMode(const QString &path, uint mode) { return call(Setstat, text(path) + u32(HasMode) + u32(mode & 07777)); }

Sftp::Reply Sftp::open(const QString &path, int how, QByteArray *handle, const Stop &stop) {
    Reply reply = call(OpenFile, text(path) + u32(quint32(how)) + u32(0), stop);
    if (reply && reply.type == Handle) {
        Reader in{reply.data};
        *handle = in.text();
    } else if (reply)
        reply.code = Code::Failed;
    return reply;
}

void Sftp::close(const QByteArray &handle) {
    // (Its answer is nobody's business.)
    forget(ask(Close, text(handle)));
}
Sftp::Reply Sftp::finish(const QByteArray &handle, const Stop &stop) { return call(Close, text(handle), stop); }

Sftp::Reply Sftp::setAfter(const QByteArray &handle, uint mode, const QDateTime &modified) {
    const quint32 has = (mode ? HasMode : 0) | (modified.isValid() ? HasTimes : 0);
    QByteArray body = text(handle) + u32(has);
    if (mode)
        body += u32(mode & 07777);
    if (modified.isValid())
        body += u32(quint32(modified.toSecsSinceEpoch())) + u32(quint32(modified.toSecsSinceEpoch()));
    return call(Fsetstat, body);
}

quint32 Sftp::askRead(const QByteArray &handle, qint64 at, quint32 length) { return ask(ReadFile, text(handle) + u64(quint64(at)) + u32(length)); }
quint32 Sftp::askWrite(const QByteArray &handle, qint64 at, const QByteArray &data) { return ask(WriteFile, text(handle) + u64(quint64(at)) + text(data)); }
quint32 Sftp::askCopy(const QByteArray &from, qint64 at, qint64 length, const QByteArray &to) {
    return ask(Extended, text(QByteArray("copy-data")) + text(from) + u64(quint64(at)) + u64(quint64(length)) + text(to) + u64(quint64(at)));
}
