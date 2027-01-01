#include "foldermodel.h"

#include "desktopentry.h"
#include "drives.h"
#include "foldergroups.h"
#include "remote.h"

#include <QCollator>
#include <QDir>
#include <QElapsedTimer>
#include <QImageReader>
#include <QLocale>
#include <QRegularExpression>
#include <QSet>
#include <QMutex>
#include <QPointer>
#include <QCoreApplication>
#include <condition_variable>
#include <mutex>
#include <thread>
#include <pwd.h>
#include <sys/stat.h>

namespace {

const QSet<QString> Archives{
    "application/zip", "application/x-tar", "application/x-compressed-tar", "application/gzip", "application/x-gzip",
    "application/x-bzip", "application/x-bzip2", "application/x-bzip2-compressed-tar", "application/x-xz",
    "application/x-xz-compressed-tar", "application/zstd", "application/x-zstd-compressed-tar",
    "application/x-7z-compressed", "application/vnd.rar", "application/x-rar", "application/x-rar-compressed",
    "application/x-lzma", "application/x-lz4", "application/x-lzip", "application/x-cpio", "application/x-archive",
    "application/x-arj", "application/java-archive", "application/x-cd-image", "application/x-iso9660-image",
    "application/vnd.debian.binary-package", "application/x-rpm", "application/vnd.android.package-archive",
    "application/x-lzma-compressed-tar", "application/x-zstd"};
const QSet<QString> Programs{
    "application/x-executable", "application/x-pie-executable", "application/x-sharedlib",
    "application/vnd.appimage", "application/x-iso9660-appimage", "application/x-ms-dos-executable",
    "application/x-msdownload", "application/x-msi", "application/vnd.microsoft.portable-executable",
    "application/x-ms-shortcut", "application/x-desktop", "application/x-dosexec", "application/x-msdos-program"};
const QSet<QString> Documents{
    "application/pdf", "application/msword", "application/rtf", "application/epub+zip", "application/vnd.ms-excel",
    "application/vnd.ms-powerpoint", "application/x-mobipocket-ebook", "application/vnd.comicbook+zip",
    "application/vnd.comicbook-rar", "application/postscript", "application/x-abiword", "text/plain",
    "text/markdown", "text/csv", "text/rtf", "application/vnd.visio", "application/x-fictionbook+xml"};
const QSet<QString> Code{
    "application/json", "application/xml", "application/javascript", "application/x-shellscript",
    "application/toml", "application/x-yaml", "application/yaml", "application/sql", "application/x-perl",
    "application/x-python", "application/x-ruby", "application/x-php", "application/x-java", "application/x-lua",
    "application/x-sqlite3", "application/vnd.sqlite3", "application/x-ipynb+json", "application/wasm"};

// Image types Qt can draw a thumbnail of here.
const QSet<QString> &drawable() {
    static const QSet<QString> types = [] {
        QSet<QString> out;
        for (const QByteArray &type : QImageReader::supportedMimeTypes())
            out.insert(QString::fromLatin1(type));
        return out;
    }();
    return types;
}

// A user's name from their id, asked once each.
QString userName(uint uid) {
    static QHash<uint, QString> names;
    static QMutex lock;
    QMutexLocker locked(&lock);
    auto it = names.find(uid);
    if (it != names.end())
        return it.value();
    const passwd *user = ::getpwuid(uid);
    const QString name = user ? QString::fromLocal8Bit(user->pw_name) : QString::number(uid);
    names.insert(uid, name);
    return name;
}

QString tildeFolder(const QString &path) {
    const QString home = QDir::homePath();
    if (path == home)
        return "~";
    if (path.startsWith(home + "/"))
        return "~" + path.mid(home.size());
    return Remote::addressOf(path);
}

} // namespace

FolderModel::FolderModel(QObject *parent) : QAbstractListModel(parent), m_layout(new GroupLayout(this)) {
    m_reloadSoon.setSingleShot(true);
    m_reloadSoon.setInterval(150);
    connect(&m_reloadSoon, &QTimer::timeout, this, [this] {
        if (m_search.isEmpty())
            list(true);
    });
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, [this](const QString &changed) {
        // Another tab's folder is listed again when that tab is shown.
        for (Parked &tab : m_parked)
            if (tab.path == changed)
                tab.changed = true;
        if (changed == m_path)
            m_reloadSoon.start();
    });
    m_searchSoon.setSingleShot(true);
    m_searchSoon.setInterval(250);
    connect(&m_searchSoon, &QTimer::timeout, this, &FolderModel::startSearch);
}

FolderModel::~FolderModel() {
    if (m_searchStop)
        *m_searchStop = true;
    for (const Parked &tab : std::as_const(m_parked))
        if (tab.searchStop)
            *tab.searchStop = true;
    for (QThread *thread : std::as_const(m_searchThreads)) {
        thread->wait();
        delete thread;
    }
}

int FolderModel::rowCount(const QModelIndex &parent) const {
    return parent.isValid() ? 0 : int(m_rows.size());
}

QVariant FolderModel::data(const QModelIndex &index, int role) const {
    if (!index.isValid() || index.row() >= m_rows.size())
        return {};
    const Entry &e = m_rows.at(index.row());
    switch (role) {
    case NameRole: return e.name;
    case DisplayNameRole: return displayName(e, m_showExtensions);
    case PathRole: return e.path;
    case IsDirRole: return e.dir;
    case IsLinkRole: return e.link;
    case HiddenRole: return e.hidden;
    case SizeRole: return e.size;
    case SizeTextRole: return e.dir || e.size < 0 ? QString() : Drives::formatSize(e.size);
    case ModifiedRole: return e.modified;
    case ModifiedTextRole: return e.modified.isValid() ? QLocale().toString(e.modified, QLocale::ShortFormat) : QString();
    case TypeTextRole: return e.typeText;
    case MimeRole: return e.mime;
    case KindRole: return e.kind;
    case LocationRole: return e.location;
    case IsImageRole: return e.image;
    case SuffixRole: return e.suffix;
    case CreatedRole: return e.created;
    case CreatedTextRole: return e.created.isValid() ? QLocale().toString(e.created, QLocale::ShortFormat) : QString();
    case OwnerRole: return userName(e.uid);
    case PermissionsRole: return permissionText(e.mode);
    case AppIconRole: return e.appIcon;
    }
    return {};
}

QHash<int, QByteArray> FolderModel::roleNames() const {
    return {{NameRole, "name"},         {DisplayNameRole, "displayName"}, {PathRole, "path"},
            {IsDirRole, "isDir"},       {IsLinkRole, "isLink"},           {HiddenRole, "hidden"},
            {SizeRole, "size"},         {SizeTextRole, "sizeText"},       {ModifiedRole, "modified"},
            {ModifiedTextRole, "modifiedText"}, {TypeTextRole, "typeText"}, {MimeRole, "mime"},
            {KindRole, "kind"},         {LocationRole, "location"},       {IsImageRole, "isImage"},
            {SuffixRole, "suffix"},       {CreatedRole, "created"},         {CreatedTextRole, "createdText"},
            {OwnerRole, "owner"},       {PermissionsRole, "permissions"}, {AppIconRole, "appIcon"}};
}

QVariantMap FolderModel::get(int row) const {
    if (row < 0 || row >= m_rows.size())
        return {};
    QVariantMap out;
    const auto roles = roleNames();
    for (auto it = roles.begin(); it != roles.end(); ++it)
        out.insert(QString::fromLatin1(it.value()), data(index(row), it.key()));
    return out;
}

int FolderModel::indexOf(const QString &path) const {
    for (int i = 0; i < m_rows.size(); ++i)
        if (m_rows.at(i).path == path)
            return i;
    return -1;
}

int FolderModel::find(const QString &text, int from) const {
    const int n = int(m_rows.size());
    if (text.isEmpty() || n == 0)
        return -1;
    for (int step = 0; step < n; ++step) {
        const int row = ((from < 0 ? 0 : from) + step) % n;
        if (displayName(m_rows.at(row), m_showExtensions).startsWith(text, Qt::CaseInsensitive))
            return row;
    }
    return -1;
}

FolderModel::Entry FolderModel::entryFor(const QFileInfo &info, const QMimeDatabase &mimes) {
    Entry e;
    e.name = info.fileName();
    e.path = info.absoluteFilePath();
    e.link = info.isSymLink();
    e.dir = info.isDir();
    e.hidden = e.name.startsWith('.');
    e.modified = info.lastModified();
    e.created = info.birthTime();
    e.uid = info.ownerId();
    struct stat st{};
    if (::lstat(QFile::encodeName(e.path).constData(), &st) == 0)
        e.mode = st.st_mode;
    if (e.dir) {
        e.mime = "inode/directory";
        e.typeText = tr("File folder");
    } else if (e.link && !info.exists()) {
        e.mime = "inode/symlink";
        e.typeText = tr("Shortcut (to nothing)");
        e.suffix = info.suffix();
    } else {
        e.suffix = info.suffix();
        // Names say what most files are; a file without an extension (a
        // program, a script) is looked into.
        const QMimeType type = mimes.mimeTypeForFile(info, e.suffix.isEmpty() ? QMimeDatabase::MatchDefault
                                                                                : QMimeDatabase::MatchExtension);
        e.mime = type.name();
        e.typeText = type.comment();
        if (e.typeText.isEmpty() || type.isDefault())
            e.typeText = e.suffix.isEmpty() ? tr("File") : tr("%1 File").arg(e.suffix.toUpper());
        e.size = info.size();
        e.image = drawable().contains(e.mime);
        if (const DesktopEntry::Shown shown = DesktopEntry::shown(info); !shown.label.isEmpty()) {
            e.label = shown.label;
            e.appIcon = shown.icon;
            e.typeText = tr("Shortcut");
        }
    }
    e.kind = kindOf(e.mime, e.dir);
    return e;
}

FolderModel::Entry FolderModel::entryForRemote(const Remote::Item &item, const QString &folder, const QMimeDatabase &mimes) {
    FolderModel::Entry e;
    e.name = item.name;
    e.path = folder + "/" + item.name;
    e.link = item.link;
    e.dir = item.dir;
    e.hidden = item.name.startsWith('.');
    e.modified = item.modified;
    e.created = item.created;
    e.uid = item.uid;
    e.mode = item.mode;
    if (e.dir) {
        e.mime = "inode/directory";
        e.typeText = FolderModel::tr("File folder");
    } else {
        e.suffix = QFileInfo(item.name).suffix();
        const QMimeType type = mimes.mimeTypeForFile(item.name, QMimeDatabase::MatchExtension);
        e.mime = type.name();
        e.typeText = type.comment();
        if (e.typeText.isEmpty() || type.isDefault())
            e.typeText = e.suffix.isEmpty() ? FolderModel::tr("File") : FolderModel::tr("%1 File").arg(e.suffix.toUpper());
        e.size = item.size;
    }
    e.kind = FolderModel::kindOf(e.mime, e.dir);
    return e;
}

QString FolderModel::kindOf(const QString &mime, bool dir) {
    if (dir)
        return "folder";
    if (mime.startsWith("image/"))
        return "image";
    if (mime.startsWith("video/"))
        return "video";
    if (mime.startsWith("audio/"))
        return "audio";
    if (Archives.contains(mime))
        return "archive";
    if (Programs.contains(mime))
        return "program";
    if (Documents.contains(mime) || mime.startsWith("application/vnd.openxmlformats-officedocument.")
        || mime.startsWith("application/vnd.oasis.opendocument."))
        return "document";
    if (Code.contains(mime) || mime.startsWith("text/"))
        return "code";
    return "other";
}

QString FolderModel::displayName(const Entry &entry, bool showExtensions) {
    if (!entry.label.isEmpty())
        return entry.label;
    if (showExtensions || entry.dir || entry.suffix.isEmpty())
        return entry.name;
    const QString base = entry.name.left(entry.name.size() - entry.suffix.size() - 1);
    return base.isEmpty() ? entry.name : base;
}

// "drwxr-xr-x", with the kind of thing first as ls writes it.
QString FolderModel::permissionText(uint mode) {
    const QChar kind = S_ISDIR(mode) ? 'd' : S_ISLNK(mode) ? 'l' : '-';
    QString text(kind);
    const char *letters = "rwxrwxrwx";
    for (int i = 0; i < 9; ++i)
        text += (mode & (0400u >> i)) ? QChar(letters[i]) : QChar('-');
    if (mode & S_ISUID)
        text[3] = text[3] == 'x' ? 's' : 'S';
    if (mode & S_ISGID)
        text[6] = text[6] == 'x' ? 's' : 'S';
    if (mode & S_ISVTX)
        text[9] = text[9] == 'x' ? 't' : 'T';
    return text;
}

bool FolderModel::matches(const QString &name, const QString &search) {
    const QString wanted = search.trimmed();
    if (wanted.isEmpty())
        return true;
    if (wanted.contains('*') || wanted.contains('?')) {
        const QRegularExpression pattern(
            QRegularExpression::wildcardToRegularExpression(wanted, QRegularExpression::NonPathWildcardConversion),
            QRegularExpression::CaseInsensitiveOption);
        return pattern.match(name).hasMatch();
    }
    return name.contains(wanted, Qt::CaseInsensitive);
}

QCollator FolderModel::collator() {
    const QLocale locale;
    QCollator collator(locale.language() == QLocale::C ? QLocale(QLocale::English, QLocale::UnitedStates) : locale);
    collator.setNumericMode(true);
    collator.setCaseSensitivity(Qt::CaseInsensitive);
    return collator;
}

void FolderModel::setPath(const QString &path) {
    const QString clean = path.isEmpty() ? QString() : QDir::cleanPath(path);
    if (clean == m_path)
        return;
    stopSearch();
    m_path = clean;
    if (!m_search.isEmpty()) {
        m_search.clear();
        emit searchChanged();
    }
    list(false);
    emit pathChanged();
    emit listed();
}

void FolderModel::setShowHidden(bool show) {
    if (show == m_showHidden)
        return;
    m_showHidden = show;
    emit optionsChanged();
    // A search goes through hidden folders only when they show.
    if (!m_search.isEmpty())
        startSearch();
    else
        applyRows(filtered(m_all), true);
}

void FolderModel::setShowExtensions(bool show) {
    if (show == m_showExtensions)
        return;
    m_showExtensions = show;
    emit optionsChanged();
    if (!m_rows.isEmpty())
        emit dataChanged(index(0), index(int(m_rows.size()) - 1), {DisplayNameRole});
}

void FolderModel::setSortKey(const QString &key) {
    static const QStringList keys{"name", "modified", "created", "type", "size"};
    if (key == m_sortKey || !keys.contains(key))
        return;
    m_sortKey = key;
    emit optionsChanged();
    applyRows(filtered(m_all), true);
}

void FolderModel::setSortDescending(bool descending) {
    if (descending == m_sortDescending)
        return;
    m_sortDescending = descending;
    emit optionsChanged();
    applyRows(filtered(m_all), true);
}

QAbstractListModel *FolderModel::layout() const { return m_layout; }

void FolderModel::setGroupKey(const QString &key) {
    static const QStringList keys{"", "name", "modified", "type", "size"};
    if (key == m_groupKey || !keys.contains(key))
        return;
    m_groupKey = key;
    applyRows(filtered(m_all), false);
    emit optionsChanged();
}

void FolderModel::setGroupDescending(bool descending) {
    if (descending == m_groupDescending)
        return;
    m_groupDescending = descending;
    emit optionsChanged();
    if (!m_groupKey.isEmpty())
        applyRows(filtered(m_all), false);
}

void FolderModel::findGroups() {
    m_groups.clear();
    if (m_groupKey.isEmpty())
        return;
    const FolderGrouper grouper(m_groupKey);
    for (int i = 0; i < m_rows.size(); ++i) {
        if (i == 0 || grouper.compare(m_rows.at(i - 1), m_rows.at(i)) != 0)
            m_groups << Group{grouper.id(m_rows.at(i)), grouper.label(m_rows.at(i)), i, 0};
        ++m_groups.last().count;
    }
}

void FolderModel::setKinds(const QStringList &kinds) {
    if (kinds == m_kinds)
        return;
    m_kinds = kinds;
    emit optionsChanged();
    applyRows(filtered(m_all), true);
}

void FolderModel::setNameFilters(const QStringList &patterns) {
    if (patterns == m_nameFilters)
        return;
    m_nameFilters = patterns;
    emit filtersChanged();
    applyRows(filtered(m_all), false);
}

void FolderModel::setMimeFilters(const QStringList &mimes) {
    if (mimes == m_mimeFilters)
        return;
    m_mimeFilters = mimes;
    emit filtersChanged();
    applyRows(filtered(m_all), false);
}

void FolderModel::setDirsOnly(bool only) {
    if (only == m_dirsOnly)
        return;
    m_dirsOnly = only;
    emit filtersChanged();
    applyRows(filtered(m_all), false);
}

bool FolderModel::passesTypeFilter(const QString &name, const QString &mime, const QStringList &patterns,
                                   const QStringList &mimes, const QMimeDatabase &db) {
    if (patterns.isEmpty() && mimes.isEmpty())
        return true;
    for (const QString &pattern : patterns) {
        const QRegularExpression glob(QRegularExpression::wildcardToRegularExpression(pattern),
                                      QRegularExpression::CaseInsensitiveOption);
        if (glob.match(name).hasMatch())
            return true;
    }
    const QMimeType type = db.mimeTypeForName(mime);
    for (const QString &wanted : mimes) {
        if (wanted == mime || wanted == "*/*" || wanted == "*")
            return true;
        if (wanted.endsWith("/*") && mime.startsWith(wanted.chopped(1)))
            return true;
        if (type.isValid() && type.inherits(wanted))
            return true;
    }
    return false;
}

void FolderModel::setSearch(const QString &search) {
    if (search == m_search)
        return;
    m_search = search;
    emit searchChanged();
    if (search.trimmed().isEmpty()) {
        m_searchSoon.stop();
        stopSearch();
        list(false);
    } else {
        // Searching from the first key, though it waits for the typing to stop.
        if (!m_searching) {
            m_searching = true;
            emit searchingChanged();
        }
        m_searchSoon.start();
    }
}

void FolderModel::reload() {
    if (m_search.trimmed().isEmpty())
        list(true);
    else
        startSearch();
}

bool FolderModel::accepts(const Entry &entry) const {
    if (entry.hidden && !m_showHidden)
        return false;
    if (!entry.dir && (m_dirsOnly || !passesTypeFilter(entry.name, entry.mime, m_nameFilters, m_mimeFilters, m_mimes)))
        return false;
    return m_kinds.isEmpty() || m_kinds.contains(entry.kind);
}

QList<FolderModel::Entry> FolderModel::filtered(const QList<Entry> &entries) const {
    QList<Entry> out;
    out.reserve(entries.size());
    for (const Entry &entry : entries)
        if (accepts(entry))
            out << entry;
    sortEntries(out);
    return out;
}

// Folders first, as Windows keeps them, then by the key picked, then by name.
void FolderModel::sortEntries(QList<Entry> &entries) const {
    const QCollator collator = FolderModel::collator();
    const QString key = m_sortKey;
    const bool descending = m_sortDescending;
    const FolderGrouper grouper(m_groupKey);
    const bool grouped = !m_groupKey.isEmpty(), groupsDescending = m_groupDescending;
    std::stable_sort(entries.begin(), entries.end(), [&](const Entry &a, const Entry &b) {
        if (grouped)
            if (const int order = grouper.compare(a, b))
                return groupsDescending ? order > 0 : order < 0;
        if (a.dir != b.dir)
            return a.dir;
        int order = 0;
        if (key == "modified")
            order = a.modified < b.modified ? -1 : b.modified < a.modified ? 1 : 0;
        else if (key == "created")
            order = a.created < b.created ? -1 : b.created < a.created ? 1 : 0;
        else if (key == "type")
            order = collator.compare(a.typeText, b.typeText);
        else if (key == "size")
            order = a.size < b.size ? -1 : a.size > b.size ? 1 : 0;
        if (order == 0)
            order = collator.compare(a.label.isEmpty() ? a.name : a.label, b.label.isEmpty() ? b.name : b.label);
        if (order == 0)
            order = QString::compare(a.path, b.path);
        return descending ? order > 0 : order < 0;
    });
}

void FolderModel::setError(const QString &error) {
    if (error == m_error)
        return;
    m_error = error;
    emit errorChanged();
}

// A network drive's folder, on a thread of its own. Most answer in a moment,
// which is waited for (what asked for the list goes on with it: a new folder
// is there to be named); one that doesn't comes when it comes, and the window
// says so meanwhile.
void FolderModel::listRemote(bool samePath) {
    struct Answer {
        std::mutex mutex;
        std::condition_variable ready;
        bool done = false, late = false;
        QList<Remote::Item> items;
        QString error;
    };
    auto answer = std::make_shared<Answer>();
    const int asked = ++m_asked;
    const QString path = m_path;
    auto take = [this, path, samePath](Answer &from, bool late) {
        setError(from.error.isEmpty() ? QString() : tr("This folder can't be shown: %1").arg(from.error));
        QList<Entry> entries;
        entries.reserve(from.items.size());
        for (const Remote::Item &item : std::as_const(from.items))
            entries << entryForRemote(item, path, m_mimes);
        m_all = entries;
        applyRows(filtered(m_all), samePath);
        if (late)
            emit arrived();
    };
    // (Left to itself: a server that is gone can keep it for minutes.)
    std::thread([answer, path, guard = QPointer<FolderModel>(this), asked, take] {
        QList<Remote::Item> items;
        QString error;
        Remote::list(path, &items, &error);
        bool late;
        {
            std::lock_guard lock(answer->mutex);
            answer->items = std::move(items);
            answer->error = error;
            answer->done = true;
            late = answer->late;
        }
        answer->ready.notify_one();
        if (late && qApp)
            QMetaObject::invokeMethod(qApp, [answer, guard, asked, take] {
                if (!guard || guard->m_asked != asked)
                    return;
                guard->setLoading(false);
                take(*answer, true);
            }, Qt::QueuedConnection);
    }).detach();
    std::unique_lock lock(answer->mutex);
    if (answer->ready.wait_for(lock, std::chrono::milliseconds(samePath ? 600 : 120), [&] { return answer->done; })) {
        setLoading(false);
        take(*answer, false);
        return;
    }
    answer->late = true;
    lock.unlock();
    setError({});
    setLoading(true);
    if (!samePath) {
        m_all.clear();
        applyRows({}, false);
    }
}

void FolderModel::setLoading(bool loading) {
    if (loading == m_loading)
        return;
    m_loading = loading;
    emit loadingChanged();
}

void FolderModel::list(bool samePath) {
    QStringList stale;
    for (const QString &watched : m_watcher.directories())
        if (watched != m_path && !isParked(watched))
            stale << watched;
    if (!stale.isEmpty())
        m_watcher.removePaths(stale);
    if (Remote::is(m_path)) {
        listRemote(samePath);
        return;
    }
    ++m_asked; // what a server still owes is not wanted any more
    setLoading(false);
    QList<Entry> entries;
    const QFileInfo folder(m_path);
    if (m_path.isEmpty()) {
        setError({});
    } else if (!folder.exists()) {
        setError(tr("%1 isn't there any more.").arg(m_path));
    } else if (!folder.isDir()) {
        setError(tr("%1 isn't a folder.").arg(m_path));
    } else if (!folder.isReadable() || !folder.isExecutable()) {
        setError(tr("You don't have permission to open this folder."));
    } else {
        setError({});
        const QFileInfoList infos = QDir(m_path).entryInfoList(
            QDir::AllEntries | QDir::NoDotAndDotDot | QDir::System | QDir::Hidden, QDir::NoSort);
        entries.reserve(infos.size());
        for (const QFileInfo &info : infos)
            entries << entryFor(info, m_mimes);
        if (!m_watcher.directories().contains(m_path))
            m_watcher.addPath(m_path);
    }
    m_all = entries;
    applyRows(filtered(m_all), samePath);
}

void FolderModel::applyRows(QList<Entry> rows, bool keepPlace) {
    // Grouped, the layout keeps the place itself.
    if (!keepPlace || m_rows.isEmpty() || rows.isEmpty() || !m_groupKey.isEmpty()) {
        beginResetModel();
        m_rows = rows;
        findGroups();
        endResetModel();
        emit countChanged();
        return;
    }
    // Rows that went, then each wanted row in place: kept, moved or new.
    QSet<QString> wanted;
    for (const Entry &e : rows)
        wanted.insert(e.path);
    for (int i = int(m_rows.size()) - 1; i >= 0; --i)
        if (!wanted.contains(m_rows.at(i).path)) {
            beginRemoveRows({}, i, i);
            m_rows.removeAt(i);
            endRemoveRows();
        }
    for (int i = 0; i < rows.size(); ++i) {
        if (i < m_rows.size() && m_rows.at(i).path == rows.at(i).path) {
            if (!(m_rows.at(i) == rows.at(i))) {
                m_rows[i] = rows.at(i);
                emit dataChanged(index(i), index(i));
            }
            continue;
        }
        for (int j = i + 1; j < m_rows.size(); ++j)
            if (m_rows.at(j).path == rows.at(i).path) {
                beginRemoveRows({}, j, j);
                m_rows.removeAt(j);
                endRemoveRows();
                break;
            }
        beginInsertRows({}, i, i);
        m_rows.insert(i, rows.at(i));
        endInsertRows();
    }
    emit countChanged();
}

void FolderModel::stopSearch() {
    if (m_searchStop)
        *m_searchStop = true;
    m_searchStop.reset();
    if (m_searching) {
        m_searching = false;
        emit searchingChanged();
    }
}

// Breadth first, so what is near the top comes first, in batches a few times
// a second; it doesn't follow links to folders, and goes into hidden folders
// only when hidden items show.
void FolderModel::startSearch() {
    m_searchSoon.stop();
    stopSearch();
    if (m_search.trimmed().isEmpty() || m_path.isEmpty())
        return;
    m_all.clear();
    beginResetModel();
    m_rows.clear();
    m_groups.clear();
    endResetModel();
    emit countChanged();
    m_searching = true;
    m_searchLimited = false;
    emit searchingChanged();

    auto stop = std::make_shared<std::atomic_bool>(false);
    m_searchStop = stop;
    const QString root = m_path, pattern = m_search;
    const bool hidden = m_showHidden;
    QThread *thread = QThread::create([this, stop, root, pattern, hidden] {
        QMimeDatabase mimes;
        QList<Entry> batch;
        QElapsedTimer sent;
        sent.start();
        int found = 0;
        bool limited = false;
        auto post = [&](bool done) {
            QMetaObject::invokeMethod(this, [this, stop, batch, done, limited] {
                if (*stop)
                    return;
                if (stop != m_searchStop) {
                    // Its tab is behind another: kept for when it is shown.
                    for (Parked &tab : m_parked)
                        if (tab.searchStop == stop) {
                            tab.late << batch;
                            if (done) {
                                tab.searching = false;
                                tab.searchLimited = limited;
                            }
                        }
                    return;
                }
                addFound(batch);
                if (done) {
                    m_searching = false;
                    m_searchLimited = limited;
                    emit searchingChanged();
                }
            }, Qt::QueuedConnection);
            batch.clear();
            sent.restart();
        };
        const Remote::Until wanted([stop] { return bool(*stop); });
        QStringList queue{root};
        QDir::Filters filters = QDir::AllEntries | QDir::NoDotAndDotDot | QDir::System;
        if (hidden)
            filters |= QDir::Hidden;
        while (!queue.isEmpty() && !*stop && !limited) {
            const QString folder = queue.takeFirst();
            if (Remote::is(folder)) {
                QList<Remote::Item> items;
                QString error;
                Remote::list(folder, &items, &error);
                for (const Remote::Item &item : std::as_const(items)) {
                    if (*stop)
                        return;
                    if (!hidden && item.name.startsWith('.'))
                        continue;
                    if (item.dir && !item.link)
                        queue << folder + "/" + item.name;
                    if (!matches(item.name, pattern))
                        continue;
                    Entry entry = entryForRemote(item, folder, mimes);
                    entry.location = tildeFolder(folder);
                    batch << entry;
                    if (++found >= SearchLimit) {
                        limited = true;
                        break;
                    }
                }
                if (!batch.isEmpty() && sent.elapsed() > 150)
                    post(false);
                continue;
            }
            const QFileInfoList infos = QDir(folder).entryInfoList(filters, QDir::Name | QDir::IgnoreCase);
            for (const QFileInfo &info : infos) {
                if (*stop)
                    return;
                if (info.isDir() && !info.isSymLink())
                    queue << info.absoluteFilePath();
                if (!matches(info.fileName(), pattern))
                    continue;
                Entry entry = entryFor(info, mimes);
                entry.location = tildeFolder(folder);
                batch << entry;
                if (++found >= SearchLimit) {
                    limited = true;
                    break;
                }
            }
            if (!batch.isEmpty() && sent.elapsed() > 150)
                post(false);
        }
        if (!*stop)
            post(true);
    });
    m_searchThreads << thread;
    connect(thread, &QThread::finished, this, [this, thread] {
        m_searchThreads.removeAll(thread);
        thread->deleteLater();
    });
    thread->start(QThread::LowPriority);
}

// Found entries join the end, in the order found, as Windows lists them while
// it searches; the sort picked applies when it changes.
void FolderModel::addFound(const QList<Entry> &found) {
    QList<Entry> shown;
    for (const Entry &entry : found) {
        m_all << entry;
        if (accepts(entry))
            shown << entry;
    }
    // Grouped, each goes under its heading.
    if (!shown.isEmpty() && !m_groupKey.isEmpty()) {
        applyRows(filtered(m_all), true);
        return;
    }
    if (!shown.isEmpty()) {
        beginInsertRows({}, int(m_rows.size()), int(m_rows.size() + shown.size()) - 1);
        m_rows << shown;
        endInsertRows();
    }
    emit countChanged();
}

// ---------- Tabs ----------

bool FolderModel::isParked(const QString &path) const {
    for (const Parked &tab : m_parked)
        if (tab.path == path)
            return true;
    return false;
}

int FolderModel::exchange(int other) {
    // A search about to start (the typing hasn't stopped yet) starts now.
    if (m_searchSoon.isActive())
        startSearch();
    Parked was;
    was.path = m_path;
    was.search = m_search;
    was.error = m_error;
    was.sortKey = m_sortKey;
    was.sortDescending = m_sortDescending;
    was.groupKey = m_groupKey;
    was.groupDescending = m_groupDescending;
    was.showHidden = m_showHidden;
    was.searching = m_searching;
    was.searchLimited = m_searchLimited;
    was.changed = m_reloadSoon.isActive();
    was.kinds = m_kinds;
    was.all = m_all;
    was.rows = m_rows;
    was.searchStop = m_searchStop;
    m_reloadSoon.stop();

    Parked next;
    next.sortKey = m_sortKey;
    next.sortDescending = m_sortDescending;
    next.groupKey = m_groupKey;
    next.groupDescending = m_groupDescending;
    next.showHidden = m_showHidden;
    if (m_parked.contains(other))
        next = m_parked.take(other);
    const int parked = ++m_lastParked;
    m_parked.insert(parked, was);

    const bool searchAgain = !next.search.trimmed().isEmpty() && next.showHidden != m_showHidden;
    beginResetModel();
    m_path = next.path;
    m_search = next.search;
    m_error = next.error;
    m_sortKey = next.sortKey;
    m_sortDescending = next.sortDescending;
    m_groupKey = next.groupKey;
    m_groupDescending = next.groupDescending;
    m_kinds = next.kinds;
    m_searching = next.searching;
    m_searchLimited = next.searchLimited;
    m_searchStop = next.searchStop;
    m_all = next.all + next.late;
    m_rows = next.rows;
    for (const Entry &entry : std::as_const(next.late))
        if (accepts(entry))
            m_rows << entry;
    // Hidden items are shown or not in every tab alike.
    if (next.showHidden != m_showHidden && !searchAgain)
        m_rows = filtered(m_all);
    // Those found meanwhile each go under their heading.
    else if (!next.late.isEmpty() && !m_groupKey.isEmpty())
        m_rows = filtered(m_all);
    findGroups();
    endResetModel();
    emit pathChanged();
    emit searchChanged();
    emit optionsChanged();
    emit searchingChanged();
    emit errorChanged();
    emit countChanged();
    if (searchAgain)
        startSearch();
    else if (next.changed && m_search.trimmed().isEmpty())
        list(true);
    return parked;
}

void FolderModel::discard(int parked) {
    const Parked gone = m_parked.take(parked);
    if (gone.searchStop)
        *gone.searchStop = true;
    if (!gone.path.isEmpty() && gone.path != m_path && !isParked(gone.path))
        m_watcher.removePath(gone.path);
}
