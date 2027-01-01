#pragma once

#include "explorer.h"

#include <QDateTime>
#include <QList>
#include <QString>
#include <functional>

// Files on a network drive (SFTP, FTP, a share), which gvfs shows as folders
// under $XDG_RUNTIME_DIR/gvfs. Read there a file at a time, each costs a trip
// to the server or more: a thousand files over the internet are half a minute
// and a copy crawls. Here gvfs is asked itself: a folder's list is one
// request, small files go several at once, and a big one with many requests
// under way.
//
// Everything here waits for the server: never on the window's thread.
namespace Remote {

struct Item {
    QString name;
    bool dir = false, link = false;
    qint64 size = 0;
    QDateTime modified, created;
    uint mode = 0, uid = 0;
};

// $XDG_RUNTIME_DIR/gvfs, and whether a path is in it.
QString root();
bool is(const QString &path);
// The drive a path is on ("…/gvfs/sftp:host=home"), "" for none.
QString mountOf(const QString &path);

// A path there as people write it, whether or not the drive is connected:
// "sftp://home/srv/a%20b.txt". Worked out from the drive's own name, so that
// nothing is asked of a server. The path itself where it is on no such drive.
QString addressOf(const QString &path);
// The other way, for an address on a drive (its root, or its address): the
// path, or "" when it is another's. One that gives no user is any user's.
QString pathOf(const QString &address, const QString &root);
bool sameServer(const QString &address, const QString &other);
// What paths can be copied as, the usual one first: { id, label, text }.
//   address  sftp://home/srv/a
//   scp      home:/srv/a, for scp and rsync (SFTP, on the usual port)
//   server   /srv/a, as it is there (SFTP and FTP)
//   local    "/run/user/1000/gvfs/…", for programs here
// Only the last, called "path", for what is on no network drive.
QVariantList versionsOf(const QStringList &paths);

// Whether what is at a path can be looked at now, as any file is: a program
// that looks at a network drive whose server is silent stops there, and can't
// even be ended. So another one looks first, and is given a moment. True for
// what isn't on a network drive. For any thread; the window's waits here
// at most once for a drive that has gone silent.
bool answers(const QString &path);
// Whether a drive that was looked at is silent now.
bool anySilent();
// "The network drive isn't answering."
QString silence();

// What is in a folder; false and why not, when it can't be read.
bool list(const QString &path, QList<Item> *items, QString *error);
// The bytes in a file or a folder, and the files and links (all, with folders).
qint64 measure(const QString &path, qint64 *files, qint64 *all = nullptr);

// What is at a path now. Silent: nobody can tell, the server doesn't answer.
enum class Found { There, Gone, Silent };
Found find(const QString &path, Item *item = nullptr, bool follow = false);
// For as long as one is there, this thread waits a second or two for an answer
// and no more (Silent, or an error that says so): the window's.
class Hurry {
public:
    Hurry();
    ~Hurry();
private:
    void *m_held;
};
QString linkTarget(const QString &path);
// For as long as one is there, this thread gives up once what it asks for isn't
// wanted any more: a search's.
class Until {
public:
    explicit Until(std::function<bool()> stop);
    ~Until();
private:
    void *m_held;
};
// Each says what went wrong, or "".
QString makeDir(const QString &path);
QString makeFile(const QString &path);
QString rename(const QString &from, const QString &to); // on one drive
QString setMode(const QString &path, uint mode);

// For Explorer's jobs: either end can be the network drive. What went wrong
// is in the job; false then, and when it was cancelled.
bool copy(Explorer::Job &job, const QString &from, const QString &to, bool replace);
bool remove(Explorer::Job &job, const QString &path);

} // namespace Remote
