#pragma once

#include "explorer.h"

#include <QHash>
#include <QObject>
#include <QProcess>
#include <QStringList>
#include <QTimer>
#include <QVariantList>

class Shortcuts;

// What File Explorer's right-click menus do beyond copying and moving, as
// Windows 11's menus have them, each done the Omarchy way:
//
//   Open with        the apps whose desktop entries say they open the type
//   Open with Code   editors that open files and folders (VS Code, Cursor,
//                    Zed, …), and commands of your own, from Settings
//   Edit in …        Omarchy's default editor (omarchy-launch-editor)
//   Compress to      ZIP, 7z or TAR, and Extract all, with bsdtar
//   Share            LocalSend, through omarchy share
//   Pin to Start     a launcher for the file and Start's pins (settings.json)
//   Add to Favorites Home's Favorites
//   Create shortcut  a link beside it, or on the Desktop (Send to)
//
// Its settings are File Explorer's (file-explorer.ini, [contextMenu]):
// Settings › System › File Explorer changes them.
class FileActions : public QObject {
    Q_OBJECT
    Q_PROPERTY(QStringList favorites READ favorites NOTIFY favoritesChanged)
    Q_PROPERTY(QStringList startPins READ startPins NOTIFY startPinsChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
    Q_PROPERTY(QString busyText READ busyText NOTIFY busyChanged)
    // New > Shortcut, and opening shortcuts (shortcuts.h).
    Q_PROPERTY(QObject *shortcuts READ shortcutsObject CONSTANT)

public:
    struct Tools {
        QString settingsFile;       // File Explorer's
        QString startSettings;      // the plugin's settings.json
        QString pinDirectory;       // where launchers for pinned files go
        QStringList applicationDirs;
        QString editorFile;         // Omarchy's default editor
        QStringList launcher;       // runs a program: it and its arguments go after
        QString bsdtar, xdgMime, omarchy, settingsApp;
        bool dryRun = false;        // tests: say what would run, run nothing
    };
    static Tools defaultTools();
    explicit FileActions(const Tools &tools = defaultTools(), QObject *parent = nullptr);
    ~FileActions() override;

    QStringList favorites() const;
    QStringList startPins() const;
    bool busy() const { return m_archive.state() != QProcess::NotRunning; }
    QString busyText() const { return m_busyText; }
    // The archive being made or opened, for FileTransfer's window; or null.
    std::shared_ptr<Explorer::Job> job() const { return m_job; }
    Shortcuts *shortcuts() const { return m_shortcuts; }
    QObject *shortcutsObject() const;

    // [contextMenu] settings (classic: the full menu first; hidden: the
    // integrations turned off; custom: your commands), or another group's
    // with "group/key" (view/showHidden).
    Q_INVOKABLE QVariant setting(const QString &key, const QVariant &fallback = {}) const;
    Q_INVOKABLE void setSetting(const QString &key, const QVariant &value);

    // The apps that open these, the default first: {id, name, icon, isDefault}.
    Q_INVOKABLE QVariantList openWithApps(const QString &path) const;
    Q_INVOKABLE bool openWith(const QString &desktopId, const QStringList &paths);

    // Editors and the like that open files and folders ("Open with Code"),
    // then your own commands: {id, name, label, icon, files, folders,
    // custom, shown}. Those turned off in Settings have shown false.
    Q_INVOKABLE QVariantList integrations() const;
    Q_INVOKABLE bool runIntegration(const QString &id, const QStringList &paths);
    // Your own commands: [{name, command, files, folders}]; {path} in the
    // command is each path, quoted ({paths}: all of them).
    Q_INVOKABLE QVariantList customCommands() const;
    Q_INVOKABLE void setCustomCommands(const QVariantList &commands);

    // Edit in the default editor: its name ("Plain", "Code"), and opening it.
    Q_INVOKABLE QString editorName() const;
    Q_INVOKABLE bool edit(const QString &path);

    Q_INVOKABLE bool isText(const QString &path) const;
    Q_INVOKABLE bool isArchive(const QString &path) const;
    Q_INVOKABLE bool isWindowsProgram(const QString &path) const;

    // Compress to: format is zip, 7z, tar, tar.gz, tar.xz or tar.zst; the
    // archive goes beside the first, named after it. Extract all: into a
    // folder named after the archive, beside it. finished() says when.
    Q_INVOKABLE void compress(const QStringList &paths, const QString &format);
    Q_INVOKABLE void extract(const QString &path);

    // A link to it: "name - Shortcut.ext", beside it or in folder. Its path, or "".
    Q_INVOKABLE QString createShortcut(const QString &path, const QString &folder = {});
    // New > Compressed (zipped) Folder: an empty ZIP, "New Compressed
    // (zipped) Folder.zip", numbered if there is one. Its path, or "".
    Q_INVOKABLE QString createEmptyZip(const QString &folder);
    Q_INVOKABLE QString desktopFolder() const;
    Q_INVOKABLE QString documentsFolder() const;
    // Share with LocalSend (omarchy share).
    Q_INVOKABLE bool share(const QStringList &paths);

    // Start's pins: an app's own entry, or a launcher made for the file.
    Q_INVOKABLE bool isPinnedToStart(const QString &path) const;
    Q_INVOKABLE bool setPinnedToStart(const QString &path, bool pinned);
    // The launcher's id for a file (windows-like-pin-….desktop), or an
    // installed app's own id for its .desktop file.
    Q_INVOKABLE QString startId(const QString &path) const;

    // Home's Favorites.
    Q_INVOKABLE bool isFavorite(const QString &path) const { return favorites().contains(path); }
    Q_INVOKABLE void setFavorite(const QString &path, bool favorite);

    // Settings' pages: "compatibility", "apps/default", "system/file-explorer".
    Q_INVOKABLE bool openSettings(const QString &page);

    // Exec= of a desktop entry for these words, quoted as the spec says.
    static QString execQuote(const QString &word);
    // The archive's name without its extensions: "a.tar.gz" -> "a".
    static QString archiveStem(const QString &name);
    // Those run so far (dry run): each a program and its arguments.
    QList<QStringList> ran() const { return m_ran; }

signals:
    // Another program was started.
    void launched();
    void favoritesChanged();
    void startPinsChanged();
    void busyChanged();
    // How far it is, a few times a second.
    void jobChanged();
    // Compressing or extracting is done: what it made, or what went wrong.
    void finished(const QString &error, const QStringList &made);

private:
    friend class Shortcuts;
    friend class RunBox;
    bool launch(const QString &program, const QStringList &arguments, const QString &dir = {});
    QVariantMap readStartSettings() const;
    bool writeStartPins(const QStringList &pins);
    QString uniquePath(const QString &folder, const QString &stem, const QString &suffix) const;
    struct Entry {
        QString id, name, icon, exec;
        QStringList mimeTypes;
        bool hidden = false;
    };
    QList<Entry> entries() const;

    Tools m_tools;
    Shortcuts *m_shortcuts;
    void startArchive(const QStringList &arguments, Explorer::Job::Kind kind, const QStringList &sources);
    void followArchive();
    QProcess m_archive;
    QTimer m_follow;
    std::shared_ptr<Explorer::Job> m_job;
    bool m_stopped = false; // held with SIGSTOP
    QString m_busyText, m_made;
    QList<QStringList> m_ran;
    mutable QList<Entry> m_entries;
    mutable bool m_entriesRead = false;
};
