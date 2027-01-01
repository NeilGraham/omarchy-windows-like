#pragma once

#include <QByteArray>
#include <QDateTime>
#include <QHash>
#include <QList>
#include <QString>
#include <atomic>
#include <condition_variable>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <thread>

// File Explorer's own connection to an SFTP server.
//
// gvfs has one for everybody: the folders every program sees under
// $XDG_RUNTIME_DIR/gvfs, and File Explorer too, until now. Whatever goes
// through those (a search of the whole computer did) is ahead of everybody
// else, and it can lock up for good with the server as well as ever. This one
// is File Explorer's alone: SFTP (version 3, which all speak) over ssh's own
// program, so ~/.ssh/config, keys and jumps are as they are for ssh. Where
// gvfs is signed in already it is another channel of the same login, so a
// password isn't asked for again (ControlPath).
//
// Any number of threads use one connection, with many requests under way each.
// Everything here waits for the server.
class Sftp {
public:
    enum class Code { Ok, End, NoFile, Denied, Failed, Unsupported, Lost, Silent, Stopped };
    struct Reply {
        Code code = Code::Lost;
        int type = 0;
        QByteArray data;
        QString message;
        explicit operator bool() const { return code == Code::Ok; }
    };
    struct Entry {
        QString name;
        bool dir = false, link = false;
        qint64 size = 0;
        uint mode = 0, uid = 0;
        QDateTime modified;
    };
    struct Server {
        QString host, user;
        int port = 0;
        bool operator==(const Server &o) const { return host == o.host && user == o.user && port == o.port; }
    };
    // Asked now and then while waiting: true gives up (Stopped).
    using Stop = std::function<bool()>;

    // The connection to a server, made if there is none: null where there can't
    // be one without asking somebody (gvfs is the way then), or not yet.
    static std::shared_ptr<Sftp> to(const Server &server);
    // For as long as one is there, this thread waits no longer than that for
    // any answer: the window's. What comes too late is Silent.
    class Hurry {
    public:
        explicit Hurry(int ms);
        ~Hurry();
        static bool on();
    private:
        int m_was;
    };

    // And for as long as one of these is, it waits no longer than anybody wants
    // what it asks for (a search that is over).
    class Until {
    public:
        explicit Until(Stop stop);
        ~Until();
    private:
        Stop m_was;
    };
    static bool unwantedNow();
    // Whether one owes an answer, and has said nothing for seconds.
    static bool anySilent();

    ~Sftp();

    // ---------- Whole things ----------

    Reply stat(const QString &path, Entry *entry, bool follow = false, const Stop &stop = {});
    Reply list(const QString &path, QList<Entry> *entries, const Stop &stop = {});
    // What links lead to, all asked at once: dir and size of each.
    void follow(const QString &folder, QList<Entry> *links, const Stop &stop = {});
    Reply makeDir(const QString &path);
    Reply remove(const QString &path, bool dir);
    // over: in place of what is there.
    Reply rename(const QString &from, const QString &to, bool over);
    Reply readLink(const QString &path, QString *target);
    Reply makeLink(const QString &path, const QString &target);
    Reply setMode(const QString &path, uint mode);

    // ---------- Files ----------

    enum Open { Read = 1, Write = 2, Create = 8, Truncate = 16, Exclusive = 32 };
    Reply open(const QString &path, int how, QByteArray *handle, const Stop &stop = {});
    void close(const QByteArray &handle);
    Reply finish(const QByteArray &handle, const Stop &stop = {}); // close, and whether all was written
    Reply setAfter(const QByteArray &handle, uint mode, const QDateTime &modified);

    // Asked for, and waited for later: 0 when the connection is gone.
    quint32 askRead(const QByteArray &handle, qint64 at, quint32 length);
    quint32 askWrite(const QByteArray &handle, qint64 at, const QByteArray &data);
    // From one file there to another without a trip here, where it can.
    bool copiesThere() const { return m_copyData; }
    quint32 askCopy(const QByteArray &from, qint64 at, qint64 length, const QByteArray &to);
    // patience: ms without a word from the server before the connection is
    // taken for gone.
    Reply wait(quint32 id, const Stop &stop = {}, int patience = 20000);
    void forget(quint32 id);

    bool lost() const { return m_lost; }

    static constexpr quint32 Chunk = 32768; // what every server takes

private:
    // alone: with a login of its own, not as a channel of gvfs's.
    Sftp(const Server &server, bool alone);
    void run();
    void receive(const QByteArray &packet);
    quint32 ask(int type, const QByteArray &body);
    bool put(const QByteArray &bytes);
    void lose();
    Reply call(int type, const QByteArray &body, const Stop &stop = {});

    Server m_server;
    const bool m_alone;
    const qint64 m_began;
    int m_in = -1, m_out = -1; // ssh's
    pid_t m_pid = -1;
    std::thread m_reader;
    std::mutex m_mutex, m_writing;
    std::condition_variable m_came;
    struct Asked {
        qint64 since = 0;
        std::optional<Reply> reply;
    };
    QHash<quint32, Asked> m_asked;
    quint32 m_next = 1;
    std::atomic<qint64> m_heard{0};
    std::atomic_bool m_lost{false}, m_ready{false}, m_ending{false};
    bool m_copyData = false, m_posixRename = false;
};
