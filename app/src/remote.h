#pragma once

#include "explorer.h"

#include <QDateTime>
#include <QList>
#include <QString>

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

// What is in a folder; false and why not, when it can't be read.
bool list(const QString &path, QList<Item> *items, QString *error);
// The bytes in a file or a folder, and the files and links (all, with folders).
qint64 measure(const QString &path, qint64 *files, qint64 *all = nullptr);

// For Explorer's jobs: either end can be the network drive. What went wrong
// is in the job; false then, and when it was cancelled.
bool copy(Explorer::Job &job, const QString &from, const QString &to, bool replace);
bool remove(Explorer::Job &job, const QString &path);

} // namespace Remote
