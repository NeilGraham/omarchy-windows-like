#include "filemanager.h"

#include <QDir>
#include <QFileInfo>
#include <QProcess>
#include <QUrl>

FileManagerService::FileManagerService(const QStringList &launcher, QObject *parent)
    : QObject(parent), m_launcher(launcher) {
    m_idle.setSingleShot(true);
    m_idle.setInterval(60000);
    connect(&m_idle, &QTimer::timeout, this, &FileManagerService::idle);
    m_idle.start();
}

QStringList FileManagerService::localPaths(const QStringList &uris) {
    QStringList out;
    for (const QString &uri : uris) {
        const QString path = uri.startsWith('/') ? uri : QUrl(uri).isLocalFile() ? QUrl(uri).toLocalFile() : QString();
        if (!path.isEmpty() && !out.contains(QDir::cleanPath(path)))
            out << QDir::cleanPath(path);
    }
    return out;
}

QList<QStringList> FileManagerService::folderCommands(const QStringList &paths) {
    QList<QStringList> out;
    for (const QString &path : paths)
        out << QStringList{"--file-explorer", path};
    return out;
}

// One window for each folder the items are in, with the first selected.
QList<QStringList> FileManagerService::itemCommands(const QStringList &paths) {
    QList<QStringList> out;
    QStringList folders;
    for (const QString &path : paths) {
        const QString folder = QFileInfo(path).absolutePath();
        if (folders.contains(folder))
            continue;
        folders << folder;
        out << QStringList{"--file-explorer", path};
    }
    return out;
}

QList<QStringList> FileManagerService::propertiesCommands(const QStringList &paths) {
    if (paths.isEmpty())
        return {};
    return {QStringList{"--info"} + paths};
}

void FileManagerService::start(const QList<QStringList> &commands) {
    m_idle.start();
    for (const QStringList &arguments : commands) {
        if (m_launcher.isEmpty())
            return;
        QProcess::startDetached(m_launcher.first(), m_launcher.mid(1) + arguments);
    }
}

void FileManagerService::ShowFolders(const QStringList &uris, const QString &) {
    start(folderCommands(localPaths(uris)));
}

void FileManagerService::ShowItems(const QStringList &uris, const QString &) {
    start(itemCommands(localPaths(uris)));
}

void FileManagerService::ShowItemProperties(const QStringList &uris, const QString &) {
    start(propertiesCommands(localPaths(uris)));
}
