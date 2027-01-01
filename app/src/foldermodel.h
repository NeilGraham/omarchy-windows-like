#pragma once

#include <QAbstractListModel>
#include <QCollator>
#include <QDateTime>
#include <QFileInfo>
#include <QFileSystemWatcher>
#include <QHash>
#include <QMimeDatabase>
#include <QThread>
#include <QTimer>
#include <atomic>
#include <memory>

class GroupLayout;
namespace Remote { struct Item; }

// What File Explorer shows of a folder: its entries, sorted and filtered as
// the View, Sort and Filter menus say, or, while there is something in the
// search box, what a search through it and every folder below it finds.
// Follows changes on disk; a reload keeps the rows that are still there, so
// the view keeps its place.
class FolderModel : public QAbstractListModel {
    Q_OBJECT
    Q_PROPERTY(QString path READ path WRITE setPath NOTIFY pathChanged)
    Q_PROPERTY(bool showHidden READ showHidden WRITE setShowHidden NOTIFY optionsChanged)
    Q_PROPERTY(bool showExtensions READ showExtensions WRITE setShowExtensions NOTIFY optionsChanged)
    // name, modified, created, type or size
    Q_PROPERTY(QString sortKey READ sortKey WRITE setSortKey NOTIFY optionsChanged)
    Q_PROPERTY(bool sortDescending READ sortDescending WRITE setSortDescending NOTIFY optionsChanged)
    // Kinds to show (folder, document, image, video, audio, archive, code,
    // program, other); none ticked shows everything.
    Q_PROPERTY(QStringList kinds READ kinds WRITE setKinds NOTIFY optionsChanged)
    // A file dialog's file types: only files whose names match one of the
    // patterns ("*.png") or whose type is one of the MIME types ("image/*")
    // show; folders always do. dirsOnly: only folders (choosing a folder).
    Q_PROPERTY(QStringList nameFilters READ nameFilters WRITE setNameFilters NOTIFY filtersChanged)
    Q_PROPERTY(QStringList mimeFilters READ mimeFilters WRITE setMimeFilters NOTIFY filtersChanged)
    Q_PROPERTY(bool dirsOnly READ dirsOnly WRITE setDirsOnly NOTIFY filtersChanged)
    Q_PROPERTY(QString search READ search WRITE setSearch NOTIFY searchChanged)
    Q_PROPERTY(bool searching READ searching NOTIFY searchingChanged)
    // The search stopped at SearchLimit results.
    Q_PROPERTY(bool searchLimited READ searchLimited NOTIFY searchingChanged)
    // Group by: name, modified, type or size, or "" for none; and which group
    // comes first (sorting is within each). layout: where a grouped folder's
    // headings and files are (foldergroups.h).
    Q_PROPERTY(QString groupKey READ groupKey WRITE setGroupKey NOTIFY optionsChanged)
    Q_PROPERTY(bool groupDescending READ groupDescending WRITE setGroupDescending NOTIFY optionsChanged)
    Q_PROPERTY(QAbstractListModel *layout READ layout CONSTANT)
    Q_PROPERTY(int count READ count NOTIFY countChanged)
    // Entries before the filter: "3 of 40 items" when a filter hides some.
    Q_PROPERTY(int unfilteredCount READ unfilteredCount NOTIFY countChanged)
    Q_PROPERTY(QString error READ error NOTIFY errorChanged)
    // A network drive hasn't answered yet.
    Q_PROPERTY(bool loading READ loading NOTIFY loadingChanged)

public:
    enum Role {
        NameRole = Qt::UserRole + 1, DisplayNameRole, PathRole, IsDirRole, IsLinkRole, HiddenRole, SizeRole,
        SizeTextRole, ModifiedRole, ModifiedTextRole, TypeTextRole, MimeRole, KindRole, LocationRole,
        IsImageRole, SuffixRole, CreatedRole, CreatedTextRole, OwnerRole, PermissionsRole,
        AppIconRole
    };

    struct Entry {
        QString name, path, suffix, mime, typeText, kind, location;
        bool dir = false, link = false, hidden = false, image = false;
        qint64 size = -1;
        QDateTime modified, created;
        uint uid = 0, mode = 0;
        // A shortcut that is a .desktop file: its Name and its icon (desktopentry.h).
        QString label, appIcon;
        bool operator==(const Entry &o) const {
            return path == o.path && name == o.name && size == o.size && modified == o.modified && mime == o.mime
                   && created == o.created && uid == o.uid && mode == o.mode
                   && label == o.label && appIcon == o.appIcon
                   && dir == o.dir && link == o.link && hidden == o.hidden && location == o.location;
        }
    };

    // A group's heading, and the rows it is over.
    struct Group {
        QString id, label;
        int start = 0, count = 0;
    };

    static constexpr int SearchLimit = 5000;

    explicit FolderModel(QObject *parent = nullptr);
    ~FolderModel() override;

    int rowCount(const QModelIndex &parent = {}) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    QString path() const { return m_path; }
    void setPath(const QString &path);
    bool showHidden() const { return m_showHidden; }
    void setShowHidden(bool show);
    bool showExtensions() const { return m_showExtensions; }
    void setShowExtensions(bool show);
    QString sortKey() const { return m_sortKey; }
    void setSortKey(const QString &key);
    bool sortDescending() const { return m_sortDescending; }
    void setSortDescending(bool descending);
    QString groupKey() const { return m_groupKey; }
    void setGroupKey(const QString &key);
    bool groupDescending() const { return m_groupDescending; }
    void setGroupDescending(bool descending);
    const QList<Group> &groups() const { return m_groups; }
    QAbstractListModel *layout() const;
    QStringList kinds() const { return m_kinds; }
    void setKinds(const QStringList &kinds);
    QStringList nameFilters() const { return m_nameFilters; }
    void setNameFilters(const QStringList &patterns);
    QStringList mimeFilters() const { return m_mimeFilters; }
    void setMimeFilters(const QStringList &mimes);
    bool dirsOnly() const { return m_dirsOnly; }
    void setDirsOnly(bool only);
    // Whether a file passes a dialog's type filter: a pattern on its name
    // (any case) or its MIME type, exactly, by "type/*", or one it is a kind of.
    static bool passesTypeFilter(const QString &name, const QString &mime, const QStringList &patterns,
                                 const QStringList &mimes, const QMimeDatabase &db);
    QString search() const { return m_search; }
    void setSearch(const QString &search);
    bool searching() const { return m_searching; }
    bool searchLimited() const { return m_searchLimited; }
    int count() const { return int(m_rows.size()); }
    int unfilteredCount() const { return int(m_all.size()); }
    QString error() const { return m_error; }
    bool loading() const { return m_loading; }

    // The row's fields as a map (for menus and Properties), or {} past the end.
    Q_INVOKABLE QVariantMap get(int row) const;
    Q_INVOKABLE int indexOf(const QString &path) const;
    // Its path alone, quicker than get() for going through them all.
    Q_INVOKABLE QString pathAt(int row) const { return m_rows.value(row).path; }
    // The next row (after "from", round to the start) whose shown name starts
    // with the text typed, as typing in Windows' Explorer selects.
    Q_INVOKABLE int find(const QString &text, int from) const;
    Q_INVOKABLE void reload();

    // File Explorer's tabs share this one model: "folder" is always the tab
    // in front. exchange() puts what it shows aside (its rows, its search,
    // found or still looking, its sort and filter) and shows what was put
    // aside under "other" instead, or nothing at all for 0; it returns the
    // number to ask for the first one back with. Nothing is listed again
    // unless the folder changed meanwhile, so a change of tabs is instant.
    Q_INVOKABLE int exchange(int other);
    // What was put aside is not wanted any more (its tab is closed).
    Q_INVOKABLE void discard(int parked);

    // An entry as the views show it; a search fills in its location.
    // The same from what a server says: by its name alone, as looking into it
    // would fetch it, and with no picture of it either.
    static Entry entryForRemote(const Remote::Item &item, const QString &folder, const QMimeDatabase &mimes);
    static Entry entryFor(const QFileInfo &info, const QMimeDatabase &mimes);
    // folder, document, image, video, audio, archive, code, program or other.
    static QString kindOf(const QString &mime, bool dir);
    // "Report.pdf" as "Report" when extensions are hidden (never a dotfile's
    // whole name, nor a folder's).
    static QString displayName(const Entry &entry, bool showExtensions);
    // Whether a name matches what was typed in the search box: anywhere in
    // it, ignoring case, or as a pattern with * and ?.
    static bool matches(const QString &name, const QString &search);
    // Names compared as people read them: "file 2" before "file 10", any case.
    // (Under the C locale ICU can't, so English's rules stand in.)
    static QCollator collator();
    // "drwxr-xr-x", as ls writes a mode.
    static QString permissionText(uint mode);

signals:
    void pathChanged();
    void optionsChanged();
    void searchChanged();
    void filtersChanged();
    void searchingChanged();
    void countChanged();
    void errorChanged();
    // After a different folder is listed (not after a reload of the same).
    void listed();
    void loadingChanged();
    // What a network drive took its time to say (loading) is here.
    void arrived();

private:
    void list(bool samePath);
    void listRemote(bool samePath);
    void setLoading(bool loading);
    int m_asked = 0;
    bool m_loading = false;
    void applyRows(QList<Entry> rows, bool keepPlace);
    QList<Entry> filtered(const QList<Entry> &entries) const;
    void sortEntries(QList<Entry> &entries) const;
    void findGroups();
    bool accepts(const Entry &entry) const;
    void setError(const QString &error);
    void startSearch();
    void stopSearch();
    void addFound(const QList<Entry> &found);

    // A tab's folder while another is in front. It is still watched, and a
    // search goes on, to be shown when the tab is (late).
    struct Parked {
        QString path, search, error, sortKey, groupKey;
        bool sortDescending = false, groupDescending = false, showHidden = false, searching = false, searchLimited = false, changed = false;
        QStringList kinds;
        QList<Entry> all, rows, late;
        std::shared_ptr<std::atomic_bool> searchStop;
    };
    bool isParked(const QString &path) const;
    QHash<int, Parked> m_parked;
    int m_lastParked = 0;

    QString m_path, m_search, m_error;
    QString m_sortKey = "name", m_groupKey;
    bool m_groupDescending = false;
    QList<Group> m_groups;
    GroupLayout *m_layout;
    bool m_showHidden = false, m_showExtensions = true, m_sortDescending = false;
    bool m_searching = false, m_searchLimited = false;
    QStringList m_kinds, m_nameFilters, m_mimeFilters;
    bool m_dirsOnly = false;
    QList<Entry> m_all, m_rows;
    QMimeDatabase m_mimes;
    QFileSystemWatcher m_watcher;
    QTimer m_reloadSoon, m_searchSoon;
    // Searches still finishing (a new one doesn't wait for the old).
    QList<QThread *> m_searchThreads;
    std::shared_ptr<std::atomic_bool> m_searchStop;
};
