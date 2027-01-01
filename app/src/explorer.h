#pragma once

#include <QDateTime>
#include <QMutex>
#include <QObject>
#include <QStringList>
#include <QThread>
#include <QTimer>
#include <QVariantMap>
#include <atomic>
#include <functional>
#include <memory>

class FileDrag;
class QMimeData;

// File Explorer's side of things that aren't a folder's list: the clipboard
// (Cut, Copy and Paste, which Files and GNOME's Files understand too), copying,
// moving and deleting with progress, the Recycle Bin, renaming, new folders,
// Properties (what a file is, its size, dates, owner and permissions, and for
// pictures, music and video what is inside), Quick access pins, recent files,
// and the window's settings.
class Explorer : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString home READ home CONSTANT)
    Q_PROPERTY(QStringList pinned READ pinned NOTIFY pinnedChanged)
    Q_PROPERTY(bool canPaste READ canPaste NOTIFY clipboardChanged)
    Q_PROPERTY(bool clipboardCut READ clipboardCut NOTIFY clipboardChanged)
    Q_PROPERTY(QStringList clipboardPaths READ clipboardPaths NOTIFY clipboardChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY jobChanged)
    // 0 to 1, or -1 while what there is to do is still being counted.
    Q_PROPERTY(double jobProgress READ jobProgress NOTIFY jobChanged)
    // Files dragged between windows (filedrag.h).
    Q_PROPERTY(QObject *drag READ drag CONSTANT)

public:
    struct Tools {
        QString settingsFile;   // the window's settings and Quick access
        QString recentFile;     // recently-used.xbel
        QStringList opener;     // opens a file: the path goes last
        QStringList terminal;   // a terminal in a folder: {dir} is replaced
        QStringList newWindow;  // another File Explorer: the path goes last
        QString xdgMime, ffprobe, ffmpeg, pdftoppm;
        QString previewCache;   // pictures made of videos, songs' covers and PDFs
        bool systemClipboard = true;
    };
    static Tools defaultTools();
    enum Change { Moved, Copied, Renamed, Made, Deleted };
    Q_ENUM(Change)

    explicit Explorer(const Tools &tools = defaultTools(), QObject *parent = nullptr);
    ~Explorer() override;

    QString home() const;
    QStringList pinned() const;
    bool canPaste() const { return !clipboardPaths().isEmpty(); }
    bool clipboardCut() const;
    QStringList clipboardPaths() const;
    bool busy() const { return m_running != nullptr; }
    double jobProgress() const;
    bool paused() const { return m_running && m_running->paused; }
    QObject *drag() const;

    // Settings: view, sort, hidden items, extensions, panes.
    Q_INVOKABLE QVariant setting(const QString &key, const QVariant &fallback = {}) const;
    Q_INVOKABLE void setSetting(const QString &key, const QVariant &value);

    // Quick access
    Q_INVOKABLE bool isPinned(const QString &path) const { return pinned().contains(path); }
    Q_INVOKABLE void pin(const QString &path);
    Q_INVOKABLE void unpin(const QString &path);

    // Files opened lately (recently-used.xbel), newest first, that are still there.
    Q_INVOKABLE QVariantList recent(int limit = 20) const;
    static QVariantList parseRecent(const QByteArray &xbel, int limit);

    // What the address bar was given, as a folder that is there: ~ and
    // relative paths and file:// addresses too; "" if there's no such folder.
    Q_INVOKABLE QString resolve(const QString &typed, const QString &from) const;
    // The folders in a folder, for the address bar's arrows: {name, path}.
    Q_INVOKABLE QVariantList subfolders(const QString &path, bool hidden = false) const;
    Q_INVOKABLE QString parentOf(const QString &path) const;
    Q_INVOKABLE QString nameOf(const QString &path) const;
    Q_INVOKABLE bool isDir(const QString &path) const;
    Q_INVOKABLE bool exists(const QString &path) const;
    // On a network drive: asking after it takes a trip to the server.
    Q_INVOKABLE bool isRemote(const QString &path) const;
    // Paths on network drives as people write them (Remote): an address for a
    // path, a path for an address on the drive at root, and all a path can be
    // copied as, the usual first.
    Q_INVOKABLE QString addressOf(const QString &path) const;
    Q_INVOKABLE QString pathOf(const QString &address, const QString &root) const;
    Q_INVOKABLE bool sameServer(const QString &address, const QString &other) const;
    Q_INVOKABLE QVariantList pathVersions(const QStringList &paths) const;
    Q_INVOKABLE QString formatSize(qint64 bytes) const;

    // Opening
    Q_INVOKABLE bool open(const QString &path);
    Q_INVOKABLE bool openTerminal(const QString &folder);
    Q_INVOKABLE bool openWindow(const QString &path);

    // The clipboard
    Q_INVOKABLE void copy(const QStringList &paths) { setClipboard(paths, false); }
    Q_INVOKABLE void cut(const QStringList &paths) { setClipboard(paths, true); }
    Q_INVOKABLE void copyText(const QString &text);
    // The names on the clipboard that are in the folder already (pasting
    // there asks what to do with them); none for a copy into its own folder,
    // which makes "name - Copy".
    Q_INVOKABLE QStringList pasteConflicts(const QString &folder) const;
    // policy: replace, skip or keep (both: "name (2)").
    Q_INVOKABLE void paste(const QString &folder, const QString &policy = "keep");
    Q_INVOKABLE void copyTo(const QStringList &paths, const QString &folder, const QString &policy = "keep");
    Q_INVOKABLE void moveTo(const QStringList &paths, const QString &folder, const QString &policy = "keep");

    // To exactly these places (undoing a move), and only where nothing is;
    // then says what went wrong, "" if nothing did.
    void moveExactly(const QStringList &paths, const QStringList &targets, QObject *context,
                     std::function<void(const QString &)> then);

    // Changes
    // An error to show, or "" when renamed.
    Q_INVOKABLE QString rename(const QString &path, const QString &name);
    // The new folder's (or file's) path, or "" (lastError says why).
    Q_INVOKABLE QString createFolder(const QString &folder, const QString &name = {});
    Q_INVOKABLE QString createFile(const QString &folder, const QString &name = {});
    // To the Recycle Bin; what couldn't go there (to delete outright instead).
    Q_INVOKABLE QStringList trash(const QStringList &paths);
    // Outright, with progress.
    Q_INVOKABLE void remove(const QStringList &paths);
    // The one under way, and all that wait for it.
    Q_INVOKABLE void cancel();
    // Only the one under way; the next then starts.
    void cancelCurrent();
    void setPaused(bool paused);
    Q_INVOKABLE QString lastError() const { return m_lastError; }

    // Properties: what is known at once (stat), as a map.
    Q_INVOKABLE QVariantMap info(const QString &path) const;
    // How much is in these, counted in the background: measured(key, {bytes,
    // allocated, files, folders, done}) as it goes; key is the paths joined.
    Q_INVOKABLE void measure(const QStringList &paths);
    // What opens it, and what's inside a picture, a song or a video:
    // inspected(path, {opensWith, media: [{label, value}]}).
    Q_INVOKABLE void inspect(const QString &path);
    Q_INVOKABLE void checksum(const QString &path);
    // What Get Info shows at its top: previewed(path, {image: url} or
    // {text: the first lines}). A picture shows itself; a video a frame,
    // music its cover, a PDF its first page, text its start.
    Q_INVOKABLE void preview(const QString &path);
    // chmod: an error to show, or "".
    Q_INVOKABLE QString setPermissions(const QString &path, int mode);
    // Who is using it, to say whether permissions can be changed.
    Q_INVOKABLE QString userName() const;

    // "name - Copy.txt", "name (2).txt", "New folder (2)": free in folder.
    static QString uniqueName(const QString &folder, const QString &name, const QString &style);
    // ffprobe's JSON as rows for Properties.
    static QVariantList mediaRows(const QByteArray &ffprobeJson);
    static QString permissionText(uint mode);

signals:
    // Another program was started: a file opened, a terminal, a window.
    void launched();
    // Done, for UndoHistory: from[i] is to[i] now (in the trash, when
    // deleted; made from nothing, no from). Not what replaced something or
    // went in among what was there: undoing that would take more with it.
    void changeMade(Change change, const QStringList &from, const QStringList &to);
    void pinnedChanged();
    void clipboardChanged();
    void jobChanged();
    // A copy, move or delete is done: what it made (to select), and what went
    // wrong if anything did.
    void jobFinished(const QString &error, const QStringList &made);
    void measured(const QString &key, const QVariantMap &result);
    void inspected(const QString &path, const QVariantMap &result);
    void checksummed(const QString &path, const QString &sha256);
    void previewed(const QString &path, const QVariantMap &result);

public:
    struct Job {
        enum Kind { Copy, Move, Delete, Extract, Compress } kind = Copy;
        QStringList sources;
        QString folder, policy;
        // Bytes (things, for a delete), and files and links.
        std::atomic<qint64> total{-1}, done{0};
        std::atomic<qint64> items{0}, itemsDone{0};
        std::atomic_bool cancel{false}, paused{false};
        QMutex mutex;
        QString current, error;
        QStringList made;
        QStringList undoFrom, undoTo; // for changeMade
        QStringList targets;          // moveExactly's
        std::function<void(const QString &)> then;
    };
    // The one under way, or null (FileTransfer).
    std::shared_ptr<Job> job() const { return m_running; }

private:
    void setClipboard(const QStringList &paths, bool cut);
    void enqueue(Job::Kind kind, const QStringList &sources, const QString &folder, const QString &policy);
    void startNext();
    void background(std::function<void()> work);
    QString create(const QString &folder, const QString &name, bool file);

    Tools m_tools;
    FileDrag *m_drag;
    QStringList m_clipPaths;
    bool m_clipCut = false;
    QString m_lastError;
    QList<std::shared_ptr<Job>> m_queue;
    std::shared_ptr<Job> m_running;
    QTimer m_progress;
    QList<QThread *> m_threads;
    std::shared_ptr<std::atomic_bool> m_stop = std::make_shared<std::atomic_bool>(false);
};
