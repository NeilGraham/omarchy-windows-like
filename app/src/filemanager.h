#pragma once

#include <QObject>
#include <QStringList>
#include <QTimer>

// org.freedesktop.FileManager1 for File Explorer: what apps ask when you
// choose "Show in folder" (a browser's downloads, an editor's file), or
// "Open containing folder". D-Bus starts it as it's needed
// (windows-like-settings --file-manager-service), from the service file that
// omarchy-windows-like apply puts in ~/.local/share/dbus-1/services while
// File Explorer is the file manager picked; it opens windows and goes again
// after a minute of nothing.
class FileManagerService : public QObject {
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.freedesktop.FileManager1")

public:
    // launcher: how a window is started, File Explorer's options going after it.
    explicit FileManagerService(const QStringList &launcher, QObject *parent = nullptr);

    // file:// addresses (and plain paths) as paths; others are left out.
    static QStringList localPaths(const QStringList &uris);
    // What runs for each call, for tests: one command per window.
    static QList<QStringList> folderCommands(const QStringList &paths);
    static QList<QStringList> itemCommands(const QStringList &paths);
    static QList<QStringList> propertiesCommands(const QStringList &paths);

public slots:
    void ShowFolders(const QStringList &uris, const QString &startupId);
    void ShowItems(const QStringList &uris, const QString &startupId);
    void ShowItemProperties(const QStringList &uris, const QString &startupId);

signals:
    void idle();

private:
    void start(const QList<QStringList> &commands);

    QStringList m_launcher;
    QTimer m_idle;
};
