#include "foldertree.h"

#include "foldermodel.h"
#include "remote.h"

#include <QCollator>
#include <QCoreApplication>
#include <QDir>
#include <QPointer>
#include <algorithm>
#include <dirent.h>
#include <sys/stat.h>
#include <thread>
#include <utility>

namespace {

// Whether there is a folder in it: a look at the names, no more.
bool hasFolders(const QString &path, bool hidden) {
    DIR *dir = ::opendir(QFile::encodeName(path).constData());
    if (!dir)
        return false;
    bool found = false;
    while (const dirent *entry = found ? nullptr : ::readdir(dir)) {
        const QByteArray name(entry->d_name);
        if (name == "." || name == ".." || (!hidden && name.startsWith('.')))
            continue;
        if (entry->d_type == DT_DIR) {
            found = true;
        } else if (entry->d_type == DT_LNK || entry->d_type == DT_UNKNOWN) {
            struct stat st{};
            found = ::fstatat(::dirfd(dir), entry->d_name, &st, 0) == 0 && S_ISDIR(st.st_mode);
        }
    }
    ::closedir(dir);
    return found;
}

} // namespace

FolderTree::FolderTree(QObject *parent) : QObject(parent) {
    m_soon.setSingleShot(true);
    m_soon.setInterval(200);
    connect(&m_soon, &QTimer::timeout, this, [this] {
        for (const QString &path : std::exchange(m_changed, {}))
            if (m_open.contains(path))
                read(path);
    });
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, [this](const QString &path) {
        if (!m_changed.contains(path))
            m_changed << path;
        m_soon.start();
    });
}

void FolderTree::open(const QString &path, bool hidden) {
    m_open[path] = hidden;
    if (!Remote::is(path) && !m_watcher.directories().contains(path))
        m_watcher.addPath(path);
    read(path);
}

void FolderTree::close(const QString &path) {
    m_open.remove(path);
    if (m_watcher.directories().contains(path))
        m_watcher.removePath(path);
}

void FolderTree::again(const QString &path) {
    if (m_open.contains(path))
        read(path);
}

QVariantList FolderTree::foldersIn(const QString &path, bool hidden, bool *there) {
    struct One { QString name; bool folders; };
    QList<One> all;
    if (Remote::is(path)) {
        QList<Remote::Item> items;
        QString error;
        *there = Remote::list(path, &items, &error);
        for (const Remote::Item &item : std::as_const(items))
            // (Whether each has any would be a request for each.)
            if (item.dir && (hidden || !item.name.startsWith('.')))
                all << One{item.name, true};
    } else {
        const QDir dir(path);
        *there = dir.exists() && dir.isReadable();
        QDir::Filters filters = QDir::Dirs | QDir::NoDotAndDotDot;
        if (hidden)
            filters |= QDir::Hidden;
        for (const QString &name : dir.entryList(filters, QDir::NoSort))
            all << One{name, hasFolders(path == "/" ? path + name : path + "/" + name, hidden)};
    }
    const QCollator collator = FolderModel::collator();
    std::sort(all.begin(), all.end(), [&](const One &a, const One &b) { return collator.compare(a.name, b.name) < 0; });
    QVariantList out;
    for (const One &one : std::as_const(all))
        out << QVariantMap{{"name", one.name}, {"path", path == "/" ? path + one.name : path + "/" + one.name}, {"folders", one.folders}};
    return out;
}

void FolderTree::read(const QString &path) {
    const bool hidden = m_open.value(path);
    const int asked = ++m_asked[path];
    std::thread([path, hidden, asked, guard = QPointer<FolderTree>(this)] {
        bool there = false;
        const QVariantList folders = foldersIn(path, hidden, &there);
        if (qApp)
            QMetaObject::invokeMethod(qApp, [=] {
                if (guard && guard->m_open.contains(path) && guard->m_asked.value(path) == asked)
                    emit guard->listed(path, folders, there);
            }, Qt::QueuedConnection);
    }).detach();
}
