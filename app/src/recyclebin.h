#pragma once

#include <QAbstractListModel>
#include <QDateTime>
#include <QFileSystemWatcher>
#include <QHash>
#include <QSet>
#include <QStringList>
#include <QThreadPool>
#include <QTimer>
#include <atomic>
#include <functional>
#include <memory>

// The Recycle Bin: what was deleted, from every place freedesktop.org's trash
// specification keeps it (the home trash, and each mounted drive's
// .Trash/<uid> and .Trash-<uid>), as one list with where each thing was and
// when it went; and putting it back, deleting it for good, and emptying.
//
// What the .trashinfo files say is data, not to be trusted: a drive's trash
// can only name places on that drive, and nothing is ever written over.
// Deleting only goes by names inside a trash directory's own files folder,
// and never through a link. The disk is read and changed on threads of its own;
// a network drive has one to itself, as one whose server is gone never answers,
// and an automount nobody has opened is left alone (looking would mount it).
class RecycleBin : public QAbstractListModel {
    Q_OBJECT
    // Rows shown (what the search left), and how many things there are in all.
    Q_PROPERTY(int count READ count NOTIFY countChanged)
    Q_PROPERTY(int total READ total NOTIFY countChanged)
    Q_PROPERTY(bool full READ full NOTIFY countChanged)
    // The first look is done (until then, no "Recycle Bin is empty").
    Q_PROPERTY(bool loaded READ loaded NOTIFY countChanged)
    // name, origin, deleted, type or size
    Q_PROPERTY(QString sortKey READ sortKey WRITE setSortKey NOTIFY optionsChanged)
    Q_PROPERTY(bool sortDescending READ sortDescending WRITE setSortDescending NOTIFY optionsChanged)
    Q_PROPERTY(QString search READ search WRITE setSearch NOTIFY optionsChanged)
    // Whether folders' sizes are counted: only while they can be seen.
    Q_PROPERTY(bool measuring READ measuring WRITE setMeasuring NOTIFY optionsChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
    Q_PROPERTY(QString busyText READ busyText NOTIFY busyChanged)
    // Something deleted from this window is still in the bin: Ctrl + Z.
    Q_PROPERTY(bool canUndo READ canUndo NOTIFY undoChanged)

public:
    enum Role {
        ItemIdRole = Qt::UserRole + 1, TitleRole, OriginRole, DeletedTextRole, TypeTextRole, SizeTextRole,
        KindRole, IsDirRole, IsLinkRole
    };

    struct Tools {
        QString homeTrash;    // $XDG_DATA_HOME/Trash
        bool mounted = true;  // look on the drives that are mounted...
        QStringList topDirs;  // ... and in these (tests)
    };
    static Tools defaultTools();

    // A trash directory: dir has files and info; top is what a drive's
    // relative paths start from.
    struct Root {
        QString dir, top;
        bool home = false;
    };
    struct Item {
        Root root;
        QString id;       // its path in the trash
        QString name;     // its name there
        QString title;    // what it was called
        QString original; // where it was, itself included; "" when unknown
        QString typeText, kind;
        QDateTime deleted;
        bool dir = false, link = false;
        qint64 size = -1; // -1: a folder not counted yet
    };

    explicit RecycleBin(const Tools &tools = defaultTools(), QObject *parent = nullptr);
    ~RecycleBin() override;

    int rowCount(const QModelIndex &parent = {}) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    int count() const { return int(m_rows.size()); }
    int total() const { return int(m_items.size()); }
    bool full() const { return !m_items.isEmpty(); }
    bool loaded() const { return m_loaded; }
    QString sortKey() const { return m_sortKey; }
    void setSortKey(const QString &key);
    bool sortDescending() const { return m_sortDescending; }
    void setSortDescending(bool descending);
    QString search() const { return m_search; }
    void setSearch(const QString &search);
    bool measuring() const { return m_measuring; }
    void setMeasuring(bool on);
    bool busy() const { return m_jobs > 0; }
    QString busyText() const { return m_busyText; }
    bool canUndo() const { return !m_undo.isEmpty(); }

    // {path (in the trash), name, isDir, size, title, original, origin, ...}
    Q_INVOKABLE QVariantMap get(int row) const;
    Q_INVOKABLE QString idAt(int row) const { return row >= 0 && row < m_rows.size() ? m_rows[row].id : QString(); }
    Q_INVOKABLE int indexOf(const QString &id) const;
    Q_INVOKABLE int find(const QString &text, int from) const;
    // Everything in the bin, whatever is searched for.
    Q_INVOKABLE QStringList allIds() const;
    // The names of those whose place is taken: to ask before restoring.
    Q_INVOKABLE QStringList conflicts(const QStringList &ids) const;

    // Back where they were (their folder made again if it is gone). What is
    // there now stays (policy keep: "name (2)"), wins (skip), or goes to the
    // bin itself (replace).
    Q_INVOKABLE void restore(const QStringList &ids, const QString &policy = "keep");
    // For good.
    Q_INVOKABLE void remove(const QStringList &ids);
    Q_INVOKABLE void empty();
    Q_INVOKABLE void refresh();
    // The last things deleted, back.
    Q_INVOKABLE void undo();

    // What a .trashinfo says: Path still percent-encoded.
    static bool parseInfo(const QByteArray &data, QByteArray *path, QDateTime *deleted);
    // The place a Path means, or "" where it can't be one: a drive's trash
    // speaks only for that drive.
    static QString originOf(const Root &root, const QByteArray &path);
    // Where there may be trash directories among what is mounted
    // (/proc/self/mountinfo): on drives here, and on the network.
    struct Mounts {
        QStringList local, remote;
    };
    static Mounts mounts(const QByteArray &mountInfo);
    // A drive's trash directories, and the home one with those of every
    // drive that isn't on the network.
    static QList<Root> rootsOn(const QString &top);
    static QList<Root> roots(const Tools &tools);

public slots:
    // Where what was just deleted went (Explorer::trashed).
    void remember(const QStringList &ids);

signals:
    void countChanged();
    void optionsChanged();
    void busyChanged();
    void undoChanged();
    // Done: what (restore, undo, delete, empty), what went wrong if anything
    // did, and what is back.
    void finished(const QString &what, const QString &error, const QStringList &made);

private:
    struct Outcome {
        QString error;
        QStringList made;
    };
    // What one look at some trash directories found.
    struct Found {
        QList<Item> items;
        QStringList dirs;
        QList<Root> roots;
    };
    static Found look(const QList<Root> &roots, const std::atomic_bool &stop);
    void scan();
    void scanned(const Found &found, const QStringList &remotes);
    void lookAt(const QString &remote);
    void gather();
    QList<Root> known() const;
    void rebuild();
    void measure();
    void run(const QString &what, const QString &text, std::function<Outcome()> work);
    static QList<Item> locate(QList<Root> known, const Tools &tools, const QStringList &ids);
    static Outcome restoreAll(const QList<Item> &items, const QStringList &ids, const QString &policy);
    qint64 sizeOf(const Item &item) const;

    Tools m_tools;
    Found m_here;
    QHash<QString, Found> m_remote; // by drive, once it has answered
    QSet<QString> m_asked;          // ... and those that haven't yet
    // Answers from the network's threads, which nothing waits for.
    QObject *m_relay;
    QList<Item> m_items, m_rows;
    QHash<QString, int> m_index;
    QHash<QString, qint64> m_sizes; // folders', as counted
    QSet<QString> m_counting;
    QList<QStringList> m_undo;
    QString m_sortKey = "name", m_search, m_busyText;
    bool m_sortDescending = false, m_measuring = false, m_loaded = false, m_scanning = false, m_again = false;
    int m_jobs = 0;
    QFileSystemWatcher m_watcher;
    QTimer m_scanSoon, m_rebuildSoon;
    // One for looking and changing, in turn; one for counting, which may be long.
    QThreadPool m_pool, m_counters;
    std::shared_ptr<std::atomic_bool> m_stop = std::make_shared<std::atomic_bool>(false);
};
