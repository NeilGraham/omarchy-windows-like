#include "recyclebin.h"

#include "drives.h"
#include "explorer.h"
#include "foldermodel.h"

#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QFileInfo>
#include <QLocale>
#include <QMimeDatabase>
#include <QProcess>
#include <QStandardPaths>
#include <QMap>
#include <QUuid>
#include <algorithm>
#include <cerrno>
#include <cstdio>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <thread>
#include <unistd.h>

namespace {

QByteArray raw(const QString &path) { return QFile::encodeName(path); }

QString reason(int error) { return QString::fromLocal8Bit(std::strerror(error)); }

// A folder itself, not a link to one.
bool realDir(const QString &path, struct stat *out = nullptr) {
    struct stat st{};
    if (::lstat(raw(path).constData(), &st) != 0 || !S_ISDIR(st.st_mode))
        return false;
    if (out)
        *out = st;
    return true;
}

bool there(const QString &path) {
    struct stat st{};
    return ::lstat(raw(path).constData(), &st) == 0;
}

bool inside(const QString &path, const QString &dir) {
    return path == dir || path.startsWith(dir.endsWith('/') ? dir : dir + "/");
}

// Closed when it goes out of scope.
struct Fd {
    int fd = -1;
    explicit Fd(int f) : fd(f) {}
    ~Fd() { if (fd >= 0) ::close(fd); }
    Fd(const Fd &) = delete;
    Fd &operator=(const Fd &) = delete;
};

int openDir(int at, const char *name) {
    return ::openat(at, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
}

// Deletes one name in an open folder, and all in it when it is a folder:
// each step from the folder already open, so a link (or a folder swapped for
// one meanwhile) is never gone through. Not into another drive mounted there.
// 0, or errno.
int removeAt(int parent, const QByteArray &name, dev_t device) {
    struct stat st{};
    if (::fstatat(parent, name.constData(), &st, AT_SYMLINK_NOFOLLOW) != 0)
        return errno;
    if (!S_ISDIR(st.st_mode))
        return ::unlinkat(parent, name.constData(), 0) == 0 ? 0 : errno;
    if (st.st_dev != device)
        return EXDEV;
    // A folder that can't be read or written to (a Go module's) is still
    // its owner's to delete.
    if ((st.st_mode & S_IRWXU) != S_IRWXU) {
        const Fd handle(::openat(parent, name.constData(), O_PATH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC));
        if (handle.fd >= 0)
            ::chmod(("/proc/self/fd/" + QByteArray::number(handle.fd)).constData(), S_IRWXU);
    }
    {
        const int fd = openDir(parent, name.constData());
        if (fd < 0)
            return errno;
        DIR *dir = ::fdopendir(fd);
        if (!dir) {
            const int error = errno;
            ::close(fd);
            return error;
        }
        QList<QByteArray> children;
        while (const dirent *entry = ::readdir(dir)) {
            const QByteArray child(entry->d_name);
            if (child != "." && child != "..")
                children << child;
        }
        int error = 0;
        for (const QByteArray &child : std::as_const(children))
            if ((error = removeAt(::dirfd(dir), child, device)) != 0)
                break;
        ::closedir(dir);
        if (error != 0)
            return error;
    }
    return ::unlinkat(parent, name.constData(), AT_REMOVEDIR) == 0 ? 0 : errno;
}

// One thing in a trash directory, for good, and what is written about it.
int removeItem(const RecycleBin::Root &root, const QString &name) {
    const Fd files(openDir(AT_FDCWD, raw(root.dir + "/files").constData()));
    struct stat st{};
    if (files.fd < 0 || ::fstat(files.fd, &st) != 0)
        return errno;
    if (const int error = removeAt(files.fd, raw(name), st.st_dev))
        return error;
    const Fd info(openDir(AT_FDCWD, raw(root.dir + "/info").constData()));
    if (info.fd >= 0)
        ::unlinkat(info.fd, (raw(name) + ".trashinfo").constData(), 0);
    return 0;
}

// A rename that never lands on anything. 0, or errno.
int renameTo(const QString &from, const QString &to) {
    if (::renameat2(AT_FDCWD, raw(from).constData(), AT_FDCWD, raw(to).constData(), RENAME_NOREPLACE) == 0)
        return 0;
    if (errno != EINVAL && errno != ENOSYS)
        return errno;
    // A file system that can't promise it (some network ones): looked first.
    if (there(to))
        return EEXIST;
    return ::rename(raw(from).constData(), raw(to).constData()) == 0 ? 0 : errno;
}

// To another drive: a copy beside where it goes, under a name of its own
// until it is whole.
QString copyAcross(const QString &from, const QString &to, int *error) {
    const QString partial = QFileInfo(to).absolutePath() + "/.restoring-" + QUuid::createUuid().toString(QUuid::Id128);
    QProcess cp;
    cp.setStandardInputFile(QProcess::nullDevice());
    cp.start("cp", {"-a", "-T", "--", from, partial});
    const bool copied = cp.waitForStarted() && cp.waitForFinished(-1) && cp.exitStatus() == QProcess::NormalExit
                        && cp.exitCode() == 0;
    *error = copied ? renameTo(partial, to) : 0;
    if (copied && *error == 0)
        return {};
    // What was copied so far, taken away again.
    const Fd parent(openDir(AT_FDCWD, raw(QFileInfo(to).absolutePath()).constData()));
    struct stat st{};
    if (parent.fd >= 0 && ::fstat(parent.fd, &st) == 0)
        removeAt(parent.fd, raw(QFileInfo(partial).fileName()), st.st_dev);
    return copied ? reason(*error) : QString::fromLocal8Bit(cp.readAllStandardError()).trimmed().section('\n', 0, 0);
}

// The nearest folder on the way to a path that is there, links followed.
QString nearestReal(QString path) {
    while (!QFileInfo::exists(path) && path != "/" && !path.isEmpty())
        path = QFileInfo(path).path();
    return QFileInfo(path).canonicalFilePath();
}

RecycleBin::Item itemAt(const RecycleBin::Root &root, const QString &name, const QMimeDatabase &mimes) {
    RecycleBin::Item item;
    item.root = root;
    item.name = name;
    item.id = root.dir + "/files/" + name;
    const FolderModel::Entry entry = FolderModel::entryFor(QFileInfo(item.id), mimes);
    item.typeText = entry.typeText;
    item.kind = entry.kind;
    item.dir = entry.dir;
    item.link = entry.link;
    item.size = entry.dir ? -1 : qMax<qint64>(0, entry.size);
    // Not through a link, nor waiting on a pipe: a drive can hold anything.
    const Fd info(::open(raw(root.dir + "/info/" + name + ".trashinfo").constData(),
                         O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC));
    struct stat st{};
    if (info.fd >= 0 && ::fstat(info.fd, &st) == 0 && S_ISREG(st.st_mode)) {
        QByteArray data(64 * 1024, Qt::Uninitialized);
        const ssize_t n = ::read(info.fd, data.data(), size_t(data.size()));
        data.truncate(n > 0 ? n : 0);
        QByteArray path;
        if (RecycleBin::parseInfo(data, &path, &item.deleted))
            item.original = RecycleBin::originOf(root, path);
    }
    // Nothing written about it: shown by its name in the trash.
    item.title = item.original.isEmpty() ? name : item.original.section('/', -1);
    return item;
}

// files or info a link: a drive could have the trash be any folder.
bool usable(const RecycleBin::Root &root, struct stat *files = nullptr) {
    return realDir(root.dir + "/files", files) && (!there(root.dir + "/info") || realDir(root.dir + "/info"));
}

} // namespace

// ---------- The specification ----------

RecycleBin::Tools RecycleBin::defaultTools() {
    Tools tools;
    tools.homeTrash = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + "/Trash";
    return tools;
}

RecycleBin::Mounts RecycleBin::mounts(const QByteArray &mountInfo) {
    static const QSet<QByteArray> none{"autofs", "proc", "sysfs", "devtmpfs", "devpts", "cgroup", "cgroup2", "pstore", "bpf",
                                       "securityfs", "debugfs", "tracefs", "configfs", "fusectl", "mqueue", "hugetlbfs",
                                       "binfmt_misc", "efivarfs", "ramfs", "rpc_pipefs", "nsfs", "nfsd", "selinuxfs", "squashfs",
                                       "iso9660", "fuse.portal", "fuse.gvfsd-fuse"};
    static const QSet<QByteArray> network{"nfs", "nfs4", "cifs", "smb3", "smbfs", "9p", "ceph", "afs", "glusterfs", "davfs"};
    // 36 35 98:0 /root /mount\040point rw,noatime master:1 - ext4 /dev/root rw
    QMap<QString, QByteArray> kinds; // what is mounted last on a place is what is there
    for (const QByteArray &line : mountInfo.split('\n')) {
        const qsizetype dash = line.indexOf(" - ");
        const QList<QByteArray> fields = line.left(dash).split(' ');
        if (dash < 0 || fields.size() < 5)
            continue;
        QByteArray at;
        const QByteArray &written = fields[4];
        for (qsizetype i = 0; i < written.size(); ++i) {
            bool octal = false;
            const int c = written[i] == '\\' ? written.mid(i + 1, 3).toInt(&octal, 8) : 0;
            at += octal ? char(c) : written[i];
            i += octal ? 3 : 0;
        }
        kinds.insert(QFile::decodeName(at), line.mid(dash + 3).split(' ').first());
    }
    Mounts out;
    for (auto it = kinds.cbegin(); it != kinds.cend(); ++it)
        if (!none.contains(it.value()))
            (network.contains(it.value()) || it.value().startsWith("fuse.") ? out.remote : out.local) << it.key();
    return out;
}

QList<RecycleBin::Root> RecycleBin::rootsOn(const QString &mount) {
    QList<Root> out;
    const uint uid = ::getuid();
    const QString top = QDir::cleanPath(mount), base = top == "/" ? QString() : top;
    struct stat st{};
    // The drive's own .Trash, only as the specification trusts it: a
    // folder, not a link, that others can't take things out of.
    if (realDir(base + "/.Trash", &st) && (st.st_mode & S_ISVTX)
        && realDir(base + QString("/.Trash/%1").arg(uid), &st) && st.st_uid == uid)
        out << Root{base + QString("/.Trash/%1").arg(uid), top, false};
    if (realDir(base + QString("/.Trash-%1").arg(uid), &st) && st.st_uid == uid)
        out << Root{base + QString("/.Trash-%1").arg(uid), top, false};
    out.removeIf([](const Root &root) { return !usable(root); });
    return out;
}

QList<RecycleBin::Root> RecycleBin::roots(const Tools &tools) {
    QStringList tops = tools.topDirs;
    if (tools.mounted) {
        QFile info("/proc/self/mountinfo");
        if (info.open(QIODevice::ReadOnly))
            tops << mounts(info.readAll()).local;
    }
    QList<Root> all{{QDir::cleanPath(tools.homeTrash), {}, true}}, out;
    for (const QString &top : std::as_const(tops))
        all << rootsOn(top);
    QSet<QPair<quint64, quint64>> seen; // one drive mounted in two places is one trash
    for (const Root &root : std::as_const(all)) {
        struct stat st{};
        if (!usable(root, &st))
            continue;
        const auto key = qMakePair(quint64(st.st_dev), quint64(st.st_ino));
        if (!seen.contains(key))
            out << root;
        seen.insert(key);
    }
    return out;
}

bool RecycleBin::parseInfo(const QByteArray &data, QByteArray *path, QDateTime *deleted) {
    const QList<QByteArray> lines = data.split('\n');
    if (lines.isEmpty() || lines.first().trimmed() != "[Trash Info]")
        return false;
    bool hasPath = false, hasDate = false;
    for (const QByteArray &line : lines.mid(1)) {
        if (line.startsWith('['))
            break;
        // The first of each counts, as the specification says.
        if (!hasPath && line.startsWith("Path=")) {
            *path = line.mid(5);
            if (path->endsWith('\r'))
                path->chop(1);
            hasPath = true;
        } else if (!hasDate && line.startsWith("DeletionDate=")) {
            *deleted = QDateTime::fromString(QString::fromLatin1(line.mid(13).trimmed()), Qt::ISODate);
            hasDate = true;
        }
    }
    return hasPath;
}

QString RecycleBin::originOf(const Root &root, const QByteArray &encoded) {
    const QByteArray bytes = QByteArray::fromPercentEncoding(encoded);
    if (bytes.isEmpty() || bytes.contains('\0'))
        return {};
    QString path = QFile::decodeName(bytes);
    if (!path.startsWith('/')) {
        // The home trash's are whole paths.
        if (root.home)
            return {};
        path = root.top + "/" + path;
    }
    path = QDir::cleanPath(path);
    if (path == "/" || path.split('/').contains(".."))
        return {};
    if (!root.home && (path == root.top || !inside(path, root.top)))
        return {};
    return path;
}

// ---------- The list ----------

RecycleBin::RecycleBin(const Tools &tools, QObject *parent)
    : QAbstractListModel(parent), m_tools(tools), m_relay(new QObject) {
    m_pool.setMaxThreadCount(1);
    m_counters.setMaxThreadCount(1);
    m_scanSoon.setSingleShot(true);
    m_scanSoon.setInterval(200);
    connect(&m_scanSoon, &QTimer::timeout, this, &RecycleBin::scan);
    m_rebuildSoon.setSingleShot(true);
    m_rebuildSoon.setInterval(200);
    connect(&m_rebuildSoon, &QTimer::timeout, this, &RecycleBin::rebuild);
    // Not put off by each change: a long delete goes on changing it.
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, [this] {
        if (!m_scanSoon.isActive())
            m_scanSoon.start();
    });
    scan();
}

// What was asked for (emptying, restoring) is finished first, the window
// closed or not; looking and counting stop. A network drive that hasn't
// answered may never: its thread is left to end with the program, and so is
// what it would have told.
RecycleBin::~RecycleBin() {
    *m_stop = true;
    m_counters.waitForDone();
    m_pool.waitForDone();
    if (m_asked.isEmpty())
        delete m_relay;
}

void RecycleBin::refresh() { scan(); }

RecycleBin::Found RecycleBin::look(const QList<Root> &roots, const std::atomic_bool &stop) {
    Found found;
    found.roots = roots;
    QMimeDatabase mimes;
    for (const Root &root : roots) {
        found.dirs << root.dir + "/files";
        const QStringList names = QDir(root.dir + "/files")
                                      .entryList(QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System);
        for (const QString &name : names) {
            if (stop)
                return found;
            found.items << itemAt(root, name, mimes);
        }
    }
    return found;
}

void RecycleBin::scan() {
    if (m_scanning) {
        m_again = true;
        return;
    }
    m_scanning = true;
    m_pool.start([this, tools = m_tools, stop = m_stop] {
        if (*stop)
            return;
        Found found = look(roots(tools), *stop);
        // No home trash until something is deleted: the folder it will be in.
        if (found.roots.isEmpty() || !found.roots.first().home) {
            QString above = QDir::cleanPath(tools.homeTrash);
            while (!QFileInfo(above).isDir() && above != "/" && !above.isEmpty())
                above = QFileInfo(above).path();
            found.dirs << above;
        }
        QStringList remotes;
        QFile info("/proc/self/mountinfo");
        if (tools.mounted && info.open(QIODevice::ReadOnly))
            remotes = mounts(info.readAll()).remote;
        QMetaObject::invokeMethod(this, [this, found, remotes] { scanned(found, remotes); }, Qt::QueuedConnection);
    });
}

void RecycleBin::scanned(const Found &found, const QStringList &remotes) {
    m_scanning = false;
    m_here = found;
    m_loaded = true;
    m_remote.removeIf([&](const std::pair<const QString &, Found &> &drive) { return !remotes.contains(drive.first); });
    for (const QString &remote : remotes)
        lookAt(remote);
    gather();
    if (m_again) {
        m_again = false;
        scan();
    }
}

// A network drive, on a thread of its own: not asked again until it answers.
void RecycleBin::lookAt(const QString &remote) {
    if (m_asked.contains(remote))
        return;
    m_asked.insert(remote);
    std::thread([this, remote, relay = m_relay, stop = m_stop] {
        const Found found = look(rootsOn(remote), *stop);
        // (The relay outlives this object while anything is asked; what it is
        // told after that isn't run.)
        QMetaObject::invokeMethod(relay, [this, stop, remote, found] {
            if (*stop)
                return;
            m_asked.remove(remote);
            m_remote.insert(remote, found);
            gather();
        }, Qt::QueuedConnection);
    }).detach();
}

QList<RecycleBin::Root> RecycleBin::known() const {
    QList<Root> out = m_here.roots;
    for (const Found &found : m_remote)
        out << found.roots;
    return out;
}

// Everything found, as one list; and its folders watched.
void RecycleBin::gather() {
    m_items = m_here.items;
    QStringList watch = m_here.dirs;
    for (const Found &found : std::as_const(m_remote)) {
        m_items << found.items;
        watch << found.dirs;
    }
    const QStringList watched = m_watcher.directories();
    for (const QString &dir : watched)
        if (!watch.contains(dir))
            m_watcher.removePath(dir);
    for (const QString &dir : std::as_const(watch))
        if (!watched.contains(dir))
            m_watcher.addPath(dir);
    // Emptied or put back some other way: nothing to undo.
    QSet<QString> here;
    for (const Item &item : std::as_const(m_items))
        here.insert(item.id);
    const qsizetype before = m_undo.size();
    m_undo.removeIf([&](const QStringList &ids) {
        return std::none_of(ids.begin(), ids.end(), [&](const QString &id) { return here.contains(id) || there(id); });
    });
    if (m_undo.size() != before)
        emit undoChanged();
    rebuild();
}

qint64 RecycleBin::sizeOf(const Item &item) const {
    return item.dir ? m_sizes.value(item.id + "|" + item.deleted.toString(Qt::ISODate), -1) : item.size;
}

// The rows anew from what is there, the search and the sort. The same things
// in the same order: only what they say has changed, and the view stays put.
void RecycleBin::rebuild() {
    QList<Item> rows;
    for (const Item &item : std::as_const(m_items))
        if (m_search.isEmpty() || FolderModel::matches(item.title, m_search))
            rows << item;
    for (Item &item : rows)
        item.size = sizeOf(item);
    const QCollator collator = FolderModel::collator();
    const QString key = m_sortKey;
    std::sort(rows.begin(), rows.end(), [&](const Item &a, const Item &b) {
        int order = 0;
        if (key == "name" && a.dir != b.dir)
            order = a.dir ? -1 : 1;
        else if (key == "origin")
            order = collator.compare(a.original.section('/', 0, -2), b.original.section('/', 0, -2));
        else if (key == "deleted")
            order = a.deleted == b.deleted ? 0 : !a.deleted.isValid() ? -1 : !b.deleted.isValid() ? 1 : a.deleted < b.deleted ? -1 : 1;
        else if (key == "type")
            order = collator.compare(a.typeText, b.typeText);
        else if (key == "size")
            order = a.size < b.size ? -1 : a.size > b.size ? 1 : 0;
        if (order == 0)
            order = collator.compare(a.title, b.title);
        if (order == 0)
            order = a.id.compare(b.id);
        return m_sortDescending ? order > 0 : order < 0;
    });
    const bool same = rows.size() == m_rows.size()
                      && std::equal(rows.begin(), rows.end(), m_rows.begin(), [](const Item &a, const Item &b) { return a.id == b.id; });
    if (same) {
        m_rows = rows;
        if (!m_rows.isEmpty())
            emit dataChanged(index(0), index(int(m_rows.size()) - 1));
    } else {
        beginResetModel();
        m_rows = rows;
        m_index.clear();
        for (int i = 0; i < m_rows.size(); ++i)
            m_index.insert(m_rows[i].id, i);
        endResetModel();
    }
    emit countChanged();
    measure();
}

// Folders' sizes, one after another, shown as they are known.
void RecycleBin::measure() {
    if (!m_measuring)
        return;
    for (const Item &item : std::as_const(m_items)) {
        const QString key = item.id + "|" + item.deleted.toString(Qt::ISODate);
        if (!item.dir || m_sizes.contains(key) || m_counting.contains(key))
            continue;
        m_counting.insert(key);
        m_counters.start([this, key, path = item.id, stop = m_stop] {
            qint64 bytes = 0;
            if (!QFileInfo(path).isSymLink()) {
                QDirIterator it(path, QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System,
                                QDirIterator::Subdirectories);
                while (it.hasNext()) {
                    if (*stop)
                        return;
                    struct stat st{};
                    if (::lstat(raw(it.next()).constData(), &st) == 0 && S_ISREG(st.st_mode))
                        bytes += st.st_size;
                }
            }
            QMetaObject::invokeMethod(this, [this, key, bytes] {
                m_counting.remove(key);
                m_sizes.insert(key, bytes);
                if (!m_rebuildSoon.isActive())
                    m_rebuildSoon.start();
            }, Qt::QueuedConnection);
        });
    }
}

int RecycleBin::rowCount(const QModelIndex &parent) const { return parent.isValid() ? 0 : count(); }

QVariant RecycleBin::data(const QModelIndex &index, int role) const {
    if (!index.isValid() || index.row() < 0 || index.row() >= m_rows.size())
        return {};
    const Item &item = m_rows[index.row()];
    switch (role) {
    case ItemIdRole: return item.id;
    case Qt::DisplayRole:
    case TitleRole: return item.title;
    case OriginRole: return item.original.isEmpty() ? QString() : QFileInfo(item.original).path();
    case DeletedTextRole: return item.deleted.isValid() ? QLocale().toString(item.deleted, QLocale::ShortFormat) : QString();
    case TypeTextRole: return item.typeText;
    case SizeTextRole: return item.size < 0 ? QString() : Drives::formatSize(item.size);
    case KindRole: return item.kind;
    case IsDirRole: return item.dir;
    case IsLinkRole: return item.link;
    }
    return {};
}

QHash<int, QByteArray> RecycleBin::roleNames() const {
    return {{ItemIdRole, "itemId"}, {TitleRole, "title"}, {OriginRole, "origin"}, {DeletedTextRole, "deletedText"},
            {TypeTextRole, "typeText"}, {SizeTextRole, "sizeText"}, {KindRole, "kind"}, {IsDirRole, "isDir"},
            {IsLinkRole, "isLink"}};
}

QVariantMap RecycleBin::get(int row) const {
    if (row < 0 || row >= m_rows.size())
        return {};
    const Item &item = m_rows[row];
    const QModelIndex at = index(row);
    return {{"path", item.id}, {"name", item.title}, {"original", item.original}, {"isDir", item.dir},
            {"isLink", item.link}, {"size", item.size}, {"kind", item.kind}, {"typeText", item.typeText},
            {"origin", data(at, OriginRole)}, {"deletedText", data(at, DeletedTextRole)}, {"sizeText", data(at, SizeTextRole)}};
}

int RecycleBin::indexOf(const QString &id) const { return m_index.value(id, -1); }

int RecycleBin::find(const QString &text, int from) const {
    const int n = count();
    for (int i = 0; i < n; ++i) {
        const int row = (qMax(0, from) + i) % n;
        if (m_rows[row].title.startsWith(text, Qt::CaseInsensitive))
            return row;
    }
    return -1;
}

QStringList RecycleBin::allIds() const {
    QStringList ids;
    for (const Item &item : m_items)
        ids << item.id;
    return ids;
}

QStringList RecycleBin::conflicts(const QStringList &ids) const {
    const QSet<QString> asked(ids.begin(), ids.end());
    QStringList names;
    for (const Item &item : m_items)
        if (asked.contains(item.id) && !item.original.isEmpty() && there(item.original))
            names << item.title;
    return names;
}

void RecycleBin::setSortKey(const QString &key) {
    if (m_sortKey == key)
        return;
    m_sortKey = key;
    emit optionsChanged();
    rebuild();
}

void RecycleBin::setSortDescending(bool descending) {
    if (m_sortDescending == descending)
        return;
    m_sortDescending = descending;
    emit optionsChanged();
    rebuild();
}

void RecycleBin::setSearch(const QString &search) {
    if (m_search == search)
        return;
    m_search = search;
    emit optionsChanged();
    rebuild();
}

void RecycleBin::setMeasuring(bool on) {
    if (m_measuring == on)
        return;
    m_measuring = on;
    emit optionsChanged();
    measure();
}

// ---------- Changing it ----------

void RecycleBin::run(const QString &what, const QString &text, std::function<Outcome()> work) {
    ++m_jobs;
    m_busyText = text;
    emit busyChanged();
    m_pool.start([this, what, work = std::move(work)] {
        const Outcome outcome = work();
        QMetaObject::invokeMethod(this, [this, what, outcome] {
            --m_jobs;
            emit busyChanged();
            scan();
            emit finished(what, outcome.error, outcome.made);
        }, Qt::QueuedConnection);
    });
}

// The things these paths are, among the trash directories known, or in one
// that has just come (the first thing deleted on a drive); a path that isn't
// straight in a trash directory's files is left out.
QList<RecycleBin::Item> RecycleBin::locate(QList<Root> known, const Tools &tools, const QStringList &ids) {
    const Root home{QDir::cleanPath(tools.homeTrash), {}, true};
    if (usable(home) && (known.isEmpty() || !known.first().home))
        known.prepend(home);
    QHash<QString, QString> folders; // canonical, as the id's folder may be written another way
    auto canonical = [&](const QString &folder) {
        if (!folders.contains(folder))
            folders.insert(folder, QFileInfo(folder).canonicalFilePath());
        return folders.value(folder);
    };
    auto rootOf = [&](const QString &folder) -> const Root * {
        for (const Root &root : std::as_const(known))
            if (!canonical(folder).isEmpty() && canonical(folder) == canonical(root.dir + "/files"))
                return &root;
        return nullptr;
    };
    QList<Item> out;
    QMimeDatabase mimes;
    const QString uid = QString::number(::getuid());
    for (const QString &id : ids) {
        const QString name = id.section('/', -1), folder = id.section('/', 0, -2);
        if (name.isEmpty() || name == "." || name == ".." || !there(id))
            continue;
        const Root *root = rootOf(folder);
        for (const QString &own : {"/.Trash-" + uid + "/files", "/.Trash/" + uid + "/files"})
            if (!root && folder.endsWith(own)) {
                const QString top = folder.chopped(own.size());
                known << rootsOn(top.isEmpty() ? "/" : top);
                root = rootOf(folder);
            }
        if (root)
            out << itemAt(*root, name, mimes);
    }
    return out;
}

RecycleBin::Outcome RecycleBin::restoreAll(const QList<Item> &items, const QStringList &ids, const QString &policy) {
    Outcome out;
    // One that can't go back doesn't keep the others; the first is told.
    auto fail = [&](const QString &message) {
        if (out.error.isEmpty())
            out.error = message;
    };
    if (items.isEmpty() && !ids.isEmpty())
        fail(tr("What was deleted isn't in the Recycle Bin any more."));
    for (const Item &item : items) {
        if (item.original.isEmpty()) {
            fail(tr("Where '%1' was isn't known. Cut it, and paste it where it should go.").arg(item.title));
            continue;
        }
        const QString folder = QFileInfo(item.original).path();
        // A link on the drive that leads off it, or a place in the trash
        // itself: not what it seems to say.
        const bool strays = (!item.root.home && !inside(nearestReal(folder), QFileInfo(item.root.top).canonicalFilePath()))
                            || inside(nearestReal(folder), QFileInfo(item.root.dir).canonicalFilePath());
        if (strays) {
            fail(tr("'%1' can't go back to %2: that leads somewhere else now.").arg(item.title, folder));
            continue;
        }
        if (!QDir().mkpath(folder)) {
            fail(tr("Couldn't make the folder %1 again to put '%2' back.").arg(folder, item.title));
            continue;
        }
        QString target = item.original;
        if (there(target) && policy == "skip")
            continue;
        if (there(target) && policy == "replace" && !QFile::moveToTrash(target)) {
            fail(tr("Couldn't replace %1.").arg(target));
            continue;
        }
        int error = 0;
        QString why;
        // Again if a file of that name comes just then.
        for (int attempt = 0; attempt < 20; ++attempt) {
            target = folder + "/" + Explorer::uniqueName(folder, item.title, "number");
            error = renameTo(item.id, target);
            why = error ? reason(error) : QString();
            if (error == EXDEV) {
                why = copyAcross(item.id, target, &error);
                if (why.isEmpty())
                    removeItem(item.root, item.name);
            }
            if (error != EEXIST)
                break;
        }
        if (!why.isEmpty()) {
            fail(tr("Couldn't restore '%1': %2").arg(item.title, why));
            continue;
        }
        QFile::remove(item.root.dir + "/info/" + item.name + ".trashinfo");
        out.made << target;
    }
    return out;
}

void RecycleBin::restore(const QStringList &ids, const QString &policy) {
    if (ids.isEmpty())
        return;
    run("restore", tr("Restoring…"), [known = known(), tools = m_tools, ids, policy] { return restoreAll(locate(known, tools, ids), ids, policy); });
}

void RecycleBin::remove(const QStringList &ids) {
    if (ids.isEmpty())
        return;
    run("delete", tr("Deleting…"), [known = known(), tools = m_tools, ids] {
        Outcome out;
        for (const Item &item : locate(known, tools, ids))
            if (const int error = removeItem(item.root, item.name); error != 0 && out.error.isEmpty())
                out.error = tr("Couldn't delete '%1': %2").arg(item.title, reason(error));
        return out;
    });
}

void RecycleBin::empty() {
    run("empty", tr("Emptying the Recycle Bin…"), [known = known()] {
        Outcome out;
        // Those whose things were shown: what was agreed to.
        for (const Root &root : known) {
            if (!usable(root))
                continue;
            const auto all = QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System;
            for (const QString &name : QDir(root.dir + "/files").entryList(all))
                if (const int error = removeItem(root, name); error != 0 && out.error.isEmpty())
                    out.error = tr("Couldn't delete '%1': %2").arg(name, reason(error));
            // What is written about things no longer there; not of one being
            // deleted right now, written just before it comes.
            const QDateTime lately = QDateTime::currentDateTime().addSecs(-60);
            for (const QFileInfo &info : QDir(root.dir + "/info").entryInfoList({"*.trashinfo"}, all))
                if (!there(root.dir + "/files/" + info.fileName().chopped(10)) && info.lastModified() < lately)
                    QFile::remove(info.filePath());
        }
        return out;
    });
}

void RecycleBin::remember(const QStringList &ids) {
    if (!ids.isEmpty()) {
        m_undo << ids;
        emit undoChanged();
    }
    scan();
}

void RecycleBin::undo() {
    if (m_undo.isEmpty())
        return;
    const QStringList ids = m_undo.takeLast();
    emit undoChanged();
    run("undo", tr("Restoring…"), [known = known(), tools = m_tools, ids] { return restoreAll(locate(known, tools, ids), ids, "keep"); });
}
