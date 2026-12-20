#include "filemanager.h"

#include <QCoreApplication>
#include <QDir>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStandardPaths>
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

QString FileManagerService::fileManager(const QString &settingsPath) {
    QFile file(settingsPath.isEmpty() ? QDir::homePath() + "/.config/omarchy-windows-like/settings.json" : settingsPath);
    if (!file.open(QIODevice::ReadOnly))
        return "explorer";
    const QString manager = QJsonDocument::fromJson(file.readAll()).object().value("files").toObject().value("fileManager").toString();
    return manager == "files" ? "files" : "explorer";
}

QStringList FileManagerService::folderOpener(const QString &manager, const QString &self, bool uwsm) {
    const QStringList start = uwsm ? QStringList{"uwsm-app", "--"} : QStringList{};
    if (manager == "explorer" && !self.isEmpty())
        return start + QStringList{self, "--file-explorer"};
    return start + QStringList{"xdg-open"};
}

bool FileManagerService::openFolder(const QString &pathOrFile) {
    if (pathOrFile.isEmpty())
        return false;
    const QString self = QCoreApplication::applicationFilePath();
    const QString manager = fileManager();
    QStringList command = folderOpener(manager, self, !QStandardPaths::findExecutable("uwsm-app").isEmpty());
    // Files opens folders, not files: the folder a file is in.
    QString target = pathOrFile;
    if (command.last() == "xdg-open" && !QFileInfo(target).isDir())
        target = QFileInfo(target).absolutePath();
    command << target;
    return QProcess::startDetached(command.takeFirst(), command);
}
