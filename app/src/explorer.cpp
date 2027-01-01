#include "explorer.h"
#include "remote.h"

#include "desktopentry.h"
#include "drives.h"
#include "filedrag.h"
#include "foldermodel.h"

#include <QClipboard>
#include <QCollator>
#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDir>
#include <QDirIterator>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QImageReader>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocale>
#include <QMimeData>
#include <QMimeDatabase>
#include <QPointer>
#include <QProcess>
#include <QRegularExpression>
#include <QSettings>
#include <QStandardPaths>
#include <QStorageInfo>
#include <QUrl>
#include <QXmlStreamReader>
#include <cerrno>
#include <cstring>
#include <sys/stat.h>
#include <unistd.h>

namespace {

const char *GnomeFormat = "x-special/gnome-copied-files";
const char *KdeCutFormat = "application/x-kde-cutselection";

QString clean(const QString &path) { return QDir::cleanPath(path); }

QString longDate(const QDateTime &when) {
    if (!when.isValid())
        return {};
    const QLocale locale;
    return QObject::tr("%1, %2").arg(locale.toString(when.date(), QLocale::LongFormat),
                                      locale.toString(when.time(), QLocale::ShortFormat));
}

// What a command prints, run to its end in this (background) thread.
QByteArray run(const QString &program, const QStringList &arguments, int timeoutMs = 4000) {
    if (program.isEmpty())
        return {};
    QProcess process;
    process.setProcessChannelMode(QProcess::SeparateChannels);
    process.setStandardInputFile(QProcess::nullDevice());
    process.start(program, arguments);
    if (!process.waitForStarted(2000))
        return {};
    if (!process.waitForFinished(timeoutMs)) {
        process.kill();
        process.waitForFinished(500);
        return {};
    }
    return process.exitStatus() == QProcess::NormalExit && process.exitCode() == 0 ? process.readAllStandardOutput()
                                                                                    : QByteArray();
}

// The Name of a desktop entry, for "Opens with".
QString appName(const QString &desktopId) {
    const QString file = QStandardPaths::locate(QStandardPaths::ApplicationsLocation, desktopId);
    QFile entry(file);
    if (file.isEmpty() || !entry.open(QIODevice::ReadOnly | QIODevice::Text))
        return {};
    bool inEntry = false;
    while (!entry.atEnd()) {
        const QString line = QString::fromUtf8(entry.readLine()).trimmed();
        if (line.startsWith('['))
            inEntry = line == "[Desktop Entry]";
        else if (inEntry && line.startsWith("Name="))
            return line.mid(5);
    }
    return {};
}

QString duration(double seconds) {
    const qint64 s = qint64(seconds + 0.5);
    return s >= 3600 ? QString::asprintf("%lld:%02lld:%02lld", s / 3600, (s / 60) % 60, s % 60)
                     : QString::asprintf("%lld:%02lld", s / 60, s % 60);
}

// One step of a copy or move: errors stop the job with what went wrong.
struct Walker {
    Explorer::Job &job;

    // Asked before every file and every megabyte: paused, it waits here.
    bool cancelled() const {
        while (job.paused && !job.cancel)
            QThread::msleep(40);
        return job.cancel.load();
    }

    void fail(const QString &message) {
        QMutexLocker lock(&job.mutex);
        if (job.error.isEmpty())
            job.error = message;
    }

    void at(const QString &name) {
        QMutexLocker lock(&job.mutex);
        job.current = name;
    }

    // items: files and links in it (itself, when it is one).
    static qint64 sizeOf(const QString &path, qint64 *items = nullptr) {
        if (Remote::is(path))
            return Remote::measure(path, items);
        struct stat st{};
        if (::lstat(QFile::encodeName(path).constData(), &st) != 0)
            return 0;
        if (!S_ISDIR(st.st_mode)) {
            if (items)
                ++*items;
            return S_ISREG(st.st_mode) ? qint64(st.st_size) : 0;
        }
        qint64 total = 0;
        QDirIterator it(path, QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System,
                        QDirIterator::Subdirectories);
        while (it.hasNext()) {
            it.next();
            const QFileInfo info = it.fileInfo();
            if (info.isFile() && !info.isSymLink())
                total += info.size();
            if (items && (info.isSymLink() || !info.isDir()))
                ++*items;
        }
        return total;
    }

    // All of it at once: skipped, or moved by its name.
    void passed(const QString &path) {
        qint64 items = 0;
        const qint64 size = sizeOf(path, &items);
        job.done += size;
        job.itemsDone += items;
    }

    bool copyFile(const QString &from, const QString &to) {
        QFile in(from), out(to);
        if (!in.open(QIODevice::ReadOnly)) {
            fail(QObject::tr("Couldn't read %1: %2").arg(QFileInfo(from).fileName(), in.errorString()));
            return false;
        }
        if (QFileInfo(to).isDir() || !out.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
            fail(QObject::tr("Couldn't write %1: %2").arg(QFileInfo(to).fileName(), out.errorString()));
            return false;
        }
        QByteArray buffer(1 << 20, Qt::Uninitialized);
        while (true) {
            if (cancelled()) {
                out.close();
                out.remove();
                return false;
            }
            const qint64 n = in.read(buffer.data(), buffer.size());
            if (n < 0) {
                fail(QObject::tr("Couldn't read %1: %2").arg(QFileInfo(from).fileName(), in.errorString()));
                return false;
            }
            if (n == 0)
                break;
            if (out.write(buffer.constData(), n) != n) {
                fail(QObject::tr("Couldn't write %1: %2").arg(QFileInfo(to).fileName(), out.errorString()));
                out.close();
                out.remove();
                return false;
            }
            job.done += n;
            // Tests only: a copy that lasts long enough to be looked at.
            static const int slow = qEnvironmentVariableIntValue("OWL_TRANSFER_SLOW");
            if (slow > 0)
                QThread::msleep(slow);
        }
        ++job.itemsDone;
        // Written out first: a write after would change the time again.
        out.flush();
        out.setPermissions(in.permissions());
        out.setFileTime(QFileInfo(from).lastModified(), QFileDevice::FileModificationTime);
        return true;
    }

    // What is at a path, on a disk or a server.
    struct Thing {
        bool there = false, dir = false, link = false, silent = false;
        explicit operator bool() const { return there; }
        bool folder() const { return dir && !link; }
    };
    static Thing thing(const QString &path) {
        if (Remote::is(path)) {
            Remote::Item item;
            const Remote::Found found = Remote::find(path, &item);
            return {found == Remote::Found::There, item.dir, item.link, found == Remote::Found::Silent};
        }
        const QFileInfo info(path);
        return {info.exists() || info.isSymLink(), info.isDir(), info.isSymLink(), false};
    }

    // A file, a link (as a link) or a folder and all in it. Onto a folder
    // that is there already, a folder's contents merge into it (replace).
    bool copyTree(const QString &from, const QString &to, bool replace) {
        if (cancelled())
            return false;
        if (Remote::is(from) || Remote::is(to))
            return Remote::copy(job, from, to, replace);
        const QFileInfo info(from);
        at(info.fileName());
        if (info.isSymLink()) {
            const QString target = QFile::symLinkTarget(from);
            char raw[4096];
            const ssize_t length = ::readlink(QFile::encodeName(from).constData(), raw, sizeof raw - 1);
            const QString link = length > 0 ? QFile::decodeName(QByteArray(raw, length)) : target;
            if (QFileInfo(to).exists() || QFileInfo(to).isSymLink()) {
                if (!replace) {
                    ++job.itemsDone;
                    return true;
                }
                QFileInfo(to).isDir() && !QFileInfo(to).isSymLink() ? QDir(to).removeRecursively() : QFile::remove(to);
            }
            if (::symlink(QFile::encodeName(link).constData(), QFile::encodeName(to).constData()) != 0) {
                fail(QObject::tr("Couldn't copy %1: %2").arg(info.fileName(), QString::fromLocal8Bit(std::strerror(errno))));
                return false;
            }
            ++job.itemsDone;
            return true;
        }
        if (info.isDir()) {
            if (QFileInfo(to).exists() && !QFileInfo(to).isDir()) {
                if (!replace)
                    return true;
                QFile::remove(to);
            }
            if (!QDir().mkpath(to)) {
                fail(QObject::tr("Couldn't make the folder %1.").arg(QFileInfo(to).fileName()));
                return false;
            }
            const QFileInfoList children = QDir(from).entryInfoList(
                QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System, QDir::Name);
            for (const QFileInfo &child : children)
                if (!copyTree(child.filePath(), to + "/" + child.fileName(), replace))
                    return false;
            QFile::setPermissions(to, info.permissions());
            return true;
        }
        if (QFileInfo(to).exists() || QFileInfo(to).isSymLink()) {
            if (!replace) {
                job.done += info.size();
                ++job.itemsDone;
                return true;
            }
            if (QFileInfo(to).isDir() && !QFileInfo(to).isSymLink())
                QDir(to).removeRecursively();
            else
                QFile::remove(to);
        }
        return copyFile(from, to);
    }

    bool removeTree(const QString &path) {
        if (cancelled())
            return false;
        if (Remote::is(path))
            return Remote::remove(job, path);
        const QFileInfo info(path);
        at(info.fileName());
        if (info.isDir() && !info.isSymLink()) {
            const QFileInfoList children = QDir(path).entryInfoList(
                QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System);
            for (const QFileInfo &child : children)
                if (!removeTree(child.filePath()))
                    return false;
            if (!QDir().rmdir(path)) {
                fail(QObject::tr("Couldn't delete %1.").arg(info.fileName()));
                return false;
            }
        } else if (!QFile::remove(path)) {
            fail(QObject::tr("Couldn't delete %1.").arg(info.fileName()));
            return false;
        }
        job.done += 1;
        job.itemsDone += 1;
        return true;
    }

    static qint64 countTree(const QString &path) {
        if (Remote::is(path)) {
            qint64 all = 0;
            Remote::measure(path, nullptr, &all);
            return all;
        }
        qint64 n = 1;
        if (QFileInfo(path).isDir() && !QFileInfo(path).isSymLink()) {
            QDirIterator it(path, QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System,
                            QDirIterator::Subdirectories);
            while (it.hasNext()) {
                it.next();
                ++n;
            }
        }
        return n;
    }

    // Moves within a filesystem are a rename; across, a copy and a delete.
    bool moveTree(const QString &from, const QString &to, bool replace) {
        if (cancelled())
            return false;
        at(QFileInfo(from).fileName());
        if (const Thing target = thing(to)) {
            if (!replace)
                return true;
            // A folder onto a folder: what's in it moves in beside what's there.
            if (thing(from).folder() && target.folder()) {
                QStringList names;
                if (Remote::is(from)) {
                    QList<Remote::Item> inside;
                    QString why;
                    if (!Remote::list(from, &inside, &why)) {
                        fail(QObject::tr("Couldn't read %1: %2").arg(QFileInfo(from).fileName(), why));
                        return false;
                    }
                    for (const Remote::Item &item : std::as_const(inside))
                        names << item.name;
                } else
                    names = QDir(from).entryList(QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System);
                for (const QString &name : std::as_const(names))
                    if (!moveTree(from + "/" + name, to + "/" + name, true))
                        return false;
                Explorer::Job scratch;
                Remote::is(from) ? void(Remote::remove(scratch, from)) : void(QDir().rmdir(from));
                return true;
            }
            if (Remote::is(to)) {
                Explorer::Job scratch;
                if (!Remote::remove(scratch, to)) {
                    fail(scratch.error);
                    return false;
                }
            } else if (target.folder())
                QDir(to).removeRecursively();
            else
                QFile::remove(to);
        }
        // To or from a network drive (or between two) nothing can be renamed.
        const bool apart = Remote::mountOf(from) != Remote::mountOf(to);
        qint64 items = 0;
        const qint64 size = apart ? 0 : sizeOf(from, &items);
        if (!apart && Remote::is(from)) {
            if (const QString why = Remote::rename(from, to); !why.isEmpty()) {
                fail(QObject::tr("Couldn't move %1: %2").arg(QFileInfo(from).fileName(), why));
                return false;
            }
            job.done += size;
            job.itemsDone += items;
            return true;
        }
        if (!apart && ::rename(QFile::encodeName(from).constData(), QFile::encodeName(to).constData()) == 0) {
            job.done += size;
            job.itemsDone += items;
            return true;
        }
        if (!apart && errno != EXDEV) {
            fail(QObject::tr("Couldn't move %1: %2").arg(QFileInfo(from).fileName(), QString::fromLocal8Bit(std::strerror(errno))));
            return false;
        }
        if (!copyTree(from, to, true))
            return false;
        Explorer::Job scratch;
        Walker remover{scratch};
        if (!remover.removeTree(from)) {
            fail(scratch.error);
            return false;
        }
        return true;
    }

    // Back to where it was (undo): only if it is still here, the folder is
    // still there and nothing else has its place. The next is tried anyway.
    void moveExactly(const QString &from, const QString &to) {
        const QString name = QFileInfo(from).fileName(), folder = QFileInfo(to).absolutePath();
        if (!thing(from))
            fail(QObject::tr("'%1' isn't where it was any more, so it was left alone.").arg(name));
        else if (!thing(folder).dir && !(Remote::is(folder) && Remote::find(folder) == Remote::Found::There))
            fail(QObject::tr("'%1' was left where it is: the folder %2 is gone.").arg(name, folder));
        else if (thing(to))
            fail(QObject::tr("'%1' was left where it is: there is something called that in %2 already.").arg(QFileInfo(to).fileName(), folder));
        else if (moveTree(from, to, false)) {
            QMutexLocker lock(&job.mutex);
            job.made << to;
        }
    }
};

} // namespace

Explorer::Tools Explorer::defaultTools() {
    Tools tools;
    tools.settingsFile = QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation)
                         + "/omarchy-windows-like/file-explorer.ini";
    tools.recentFile = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + "/recently-used.xbel";
    const bool uwsm = !QStandardPaths::findExecutable("uwsm-app").isEmpty();
    // gio, as Files opens them: outside GNOME and KDE xdg-open goes by file(1)'s
    // types, and a .bat, .lnk or .msi isn't what it is there, so it didn't run.
    tools.opener = uwsm ? QStringList{"uwsm-app", "--", "gio", "open"} : QStringList{"gio", "open"};
    if (!QStandardPaths::findExecutable("omarchy-launch-terminal").isEmpty())
        tools.terminal = {"omarchy-launch-terminal", "--dir={dir}"};
    else if (!QStandardPaths::findExecutable("xdg-terminal-exec").isEmpty())
        tools.terminal = {"xdg-terminal-exec", "--dir={dir}"};
    tools.newWindow = {QCoreApplication::applicationFilePath(), "--file-explorer"};
    tools.xdgMime = QStandardPaths::findExecutable("xdg-mime");
    tools.ffprobe = QStandardPaths::findExecutable("ffprobe");
    tools.ffmpeg = QStandardPaths::findExecutable("ffmpeg");
    tools.pdftoppm = QStandardPaths::findExecutable("pdftoppm");
    tools.previewCache = QStandardPaths::writableLocation(QStandardPaths::GenericCacheLocation)
                         + "/windows-like-settings/previews";
    return tools;
}

Explorer::Explorer(const Tools &tools, QObject *parent) : QObject(parent), m_tools(tools), m_drag(new FileDrag(this)) {
    if (m_tools.systemClipboard && qobject_cast<QGuiApplication *>(QCoreApplication::instance()))
        connect(QGuiApplication::clipboard(), &QClipboard::dataChanged, this, &Explorer::clipboardChanged);
    m_progress.setInterval(150);
    connect(&m_progress, &QTimer::timeout, this, &Explorer::jobChanged);
}

Explorer::~Explorer() {
    *m_stop = true;
    if (m_running)
        m_running->cancel = true;
    for (QThread *thread : std::as_const(m_threads)) {
        thread->wait();
        delete thread;
    }
}

QObject *Explorer::drag() const { return m_drag; }

QString Explorer::home() const { return QDir::homePath(); }

void Explorer::background(std::function<void()> work) {
    QThread *thread = QThread::create(std::move(work));
    m_threads << thread;
    connect(thread, &QThread::finished, this, [this, thread] {
        m_threads.removeAll(thread);
        thread->deleteLater();
    });
    thread->start(QThread::LowPriority);
}

// ---------- Settings and Quick access ----------

QVariant Explorer::setting(const QString &key, const QVariant &fallback) const {
    if (m_tools.settingsFile.isEmpty())
        return fallback;
    QSettings settings(m_tools.settingsFile, QSettings::IniFormat);
    const QVariant value = settings.value(key, fallback);
    // The file keeps everything as text.
    if (fallback.typeId() == QMetaType::Bool)
        return value.toBool();
    if (fallback.typeId() == QMetaType::Int)
        return value.toInt();
    return value;
}

void Explorer::setSetting(const QString &key, const QVariant &value) {
    if (m_tools.settingsFile.isEmpty())
        return;
    QDir().mkpath(QFileInfo(m_tools.settingsFile).absolutePath());
    QSettings settings(m_tools.settingsFile, QSettings::IniFormat);
    settings.setValue(key, value);
}

// Desktop, Downloads, Documents, Pictures, Music and Videos until changed.
QStringList Explorer::pinned() const {
    if (!m_tools.settingsFile.isEmpty()) {
        QSettings settings(m_tools.settingsFile, QSettings::IniFormat);
        if (settings.contains("quickAccess/pinned"))
            return settings.value("quickAccess/pinned").toStringList();
    }
    QStringList out;
    for (const QVariant &folder : Drives::userFolders())
        out << folder.toMap().value("path").toString();
    // Windows' order: Desktop, Downloads, Documents, Pictures, Music, Videos.
    static const QStringList order{"desktop", "downloads", "documents", "pictures", "music", "videos", "programs"};
    QHash<QString, int> rank;
    for (const QVariant &folder : Drives::userFolders())
        rank.insert(folder.toMap().value("path").toString(), int(order.indexOf(folder.toMap().value("folder").toString())));
    std::stable_sort(out.begin(), out.end(), [&](const QString &a, const QString &b) { return rank.value(a) < rank.value(b); });
    return out;
}

void Explorer::pin(const QString &path) {
    QStringList list = pinned();
    if (list.contains(clean(path)))
        return;
    list << clean(path);
    setSetting("quickAccess/pinned", list);
    emit pinnedChanged();
}

void Explorer::unpin(const QString &path) {
    QStringList list = pinned();
    if (!list.removeAll(clean(path)))
        return;
    // An empty list is kept as an empty list, not as "never changed".
    setSetting("quickAccess/pinned", list.isEmpty() ? QVariant(QStringList{}) : QVariant(list));
    emit pinnedChanged();
}

// ---------- Recent files ----------

QVariantList Explorer::parseRecent(const QByteArray &xbel, int limit) {
    struct Item { QString path; QDateTime when; };
    QList<Item> items;
    QXmlStreamReader xml(xbel);
    while (!xml.atEnd()) {
        if (xml.readNext() != QXmlStreamReader::StartElement || xml.name() != QLatin1String("bookmark"))
            continue;
        const auto attributes = xml.attributes();
        const QUrl url(attributes.value("href").toString());
        if (!url.isLocalFile())
            continue;
        QDateTime when;
        for (const char *key : {"added", "modified", "visited"}) {
            const QDateTime at = QDateTime::fromString(attributes.value(key).toString(), Qt::ISODateWithMs);
            if (at.isValid() && (!when.isValid() || at > when))
                when = at;
        }
        items << Item{clean(url.toLocalFile()), when};
    }
    std::stable_sort(items.begin(), items.end(), [](const Item &a, const Item &b) { return a.when > b.when; });
    QVariantList out;
    QStringList seen;
    const QString home = QDir::homePath();
    for (const Item &item : items) {
        if (out.size() >= limit)
            break;
        const QFileInfo info(item.path);
        if (seen.contains(item.path) || !Remote::answers(item.path) || !info.exists() || info.isDir())
            continue;
        seen << item.path;
        QString folder = info.absolutePath();
        if (folder == home)
            folder = QObject::tr("Home");
        else if (folder.startsWith(home + "/"))
            folder = folder.mid(home.size() + 1);
        static const QMimeDatabase mimes;
        const FolderModel::Entry entry = FolderModel::entryFor(info, mimes);
        out << QVariantMap{{"path", item.path}, {"name", info.fileName()}, {"folder", folder},
                           {"parent", info.absolutePath()}, {"kind", entry.kind}, {"isImage", entry.image},
                           {"isDir", false}, {"typeText", entry.typeText},
                           {"when", item.when.toLocalTime()},
                           {"whenText", QLocale().toString(item.when.toLocalTime(), QLocale::ShortFormat)}};
    }
    return out;
}

QVariantList Explorer::recent(int limit) const {
    QFile file(m_tools.recentFile);
    if (m_tools.recentFile.isEmpty() || !file.open(QIODevice::ReadOnly))
        return {};
    return parseRecent(file.readAll(), limit);
}

// ---------- Paths ----------

QString Explorer::resolve(const QString &typed, const QString &from) const {
    QString path = typed.trimmed();
    if (path.isEmpty())
        return {};
    if (path.startsWith("file:"))
        path = QUrl(path).toLocalFile();
    if (path == "~")
        path = QDir::homePath();
    else if (path.startsWith("~/"))
        path = QDir::homePath() + path.mid(1);
    else if (!path.startsWith('/'))
        path = (from.isEmpty() ? QDir::homePath() : from) + "/" + path;
    path = clean(path);
    return isDir(path) ? path : QString();
}

QVariantList Explorer::subfolders(const QString &path, bool hidden) const {
    QDir::Filters filters = QDir::Dirs | QDir::NoDotAndDotDot;
    if (hidden)
        filters |= QDir::Hidden;
    QVariantList out;
    QCollator collator = FolderModel::collator();
    if (Remote::is(path)) {
        const Remote::Hurry hurry;
        QList<Remote::Item> items;
        QString error;
        Remote::list(path, &items, &error);
        items.removeIf([&](const Remote::Item &item) { return !item.dir || (!hidden && item.name.startsWith('.')); });
        std::sort(items.begin(), items.end(), [&](const Remote::Item &a, const Remote::Item &b) { return collator.compare(a.name, b.name) < 0; });
        for (const Remote::Item &item : std::as_const(items))
            out << QVariantMap{{"name", item.name}, {"path", clean(path) + "/" + item.name}};
        return out;
    }
    QFileInfoList infos = QDir(path).entryInfoList(filters, QDir::NoSort);
    std::sort(infos.begin(), infos.end(), [&](const QFileInfo &a, const QFileInfo &b) {
        return collator.compare(a.fileName(), b.fileName()) < 0;
    });
    for (const QFileInfo &info : infos)
        out << QVariantMap{{"name", info.fileName()}, {"path", info.absoluteFilePath()}};
    return out;
}

QString Explorer::parentOf(const QString &path) const {
    const QString c = clean(path);
    if (c == "/" || c.isEmpty())
        return {};
    return QFileInfo(c).absolutePath();
}

QString Explorer::nameOf(const QString &path) const {
    // A network drive's own folder is called after its server.
    if (const QString mount = Remote::mountOf(path); !mount.isEmpty() && clean(path) == mount) {
        for (const QString &pair : QFileInfo(mount).fileName().section(':', 1).split(','))
            if (pair.startsWith("host=") || pair.startsWith("server="))
                return QUrl::fromPercentEncoding(pair.section('=', 1).toUtf8());
    }
    const QString c = clean(path);
    return c == "/" ? QStringLiteral("/") : QFileInfo(c).fileName();
}

bool Explorer::isDir(const QString &path) const {
    if (!Remote::is(path))
        return QFileInfo(path).isDir();
    const Remote::Hurry hurry;
    Remote::Item item;
    return Remote::find(path, &item, true) == Remote::Found::There && item.dir;
}
bool Explorer::isRemote(const QString &path) const { return Remote::is(path); }
QString Explorer::addressOf(const QString &path) const { return Remote::addressOf(path); }
QString Explorer::pathOf(const QString &address, const QString &root) const { return Remote::pathOf(address, root); }
bool Explorer::sameServer(const QString &address, const QString &other) const { return Remote::sameServer(address, other); }
QVariantList Explorer::pathVersions(const QStringList &paths) const { return Remote::versionsOf(paths); }

bool Explorer::exists(const QString &path) const {
    if (!Remote::is(path))
        return QFileInfo(path).exists() || QFileInfo(path).isSymLink();
    const Remote::Hurry hurry;
    return Remote::find(path) == Remote::Found::There;
}
QString Explorer::formatSize(qint64 bytes) const { return Drives::formatSize(bytes); }

// ---------- Opening ----------

bool Explorer::open(const QString &path) {
    if (m_tools.opener.isEmpty())
        return false;
    if (!Remote::answers(path)) {
        m_lastError = Remote::silence();
        return false;
    }
    QStringList arguments = m_tools.opener.mid(1);
    arguments << path;
    const bool ok = QProcess::startDetached(m_tools.opener.first(), arguments, QFileInfo(path).absolutePath());
    if (ok)
        emit launched();
    m_lastError = ok ? QString() : tr("Couldn't open %1.").arg(QFileInfo(path).fileName());
    return ok;
}

bool Explorer::openTerminal(const QString &folder) {
    if (m_tools.terminal.isEmpty()) {
        m_lastError = tr("There is no terminal to open.");
        return false;
    }
    if (!Remote::answers(folder)) {
        m_lastError = Remote::silence();
        return false;
    }
    QStringList arguments;
    for (const QString &argument : m_tools.terminal.mid(1))
        arguments << QString(argument).replace("{dir}", folder);
    emit launched();
    return QProcess::startDetached(m_tools.terminal.first(), arguments, folder);
}

bool Explorer::openWindow(const QString &path) {
    if (m_tools.newWindow.isEmpty())
        return false;
    emit launched();
    return QProcess::startDetached(m_tools.newWindow.first(), m_tools.newWindow.mid(1) << path);
}

// ---------- The clipboard ----------

void Explorer::setClipboard(const QStringList &paths, bool cut) {
    m_clipPaths.clear();
    for (const QString &path : paths)
        m_clipPaths << clean(path);
    m_clipCut = cut && !paths.isEmpty();
    if (m_tools.systemClipboard && qobject_cast<QGuiApplication *>(QCoreApplication::instance())) {
        auto *data = new QMimeData;
        QList<QUrl> urls;
        QByteArray gnome = cut ? "cut" : "copy";
        for (const QString &path : std::as_const(m_clipPaths)) {
            urls << QUrl::fromLocalFile(path);
            gnome += "\n" + QUrl::fromLocalFile(path).toEncoded();
        }
        data->setUrls(urls);
        data->setData(GnomeFormat, gnome);
        data->setData(KdeCutFormat, cut ? "1" : "0");
        data->setText(m_clipPaths.join('\n'));
        QGuiApplication::clipboard()->setMimeData(data);
    }
    emit clipboardChanged();
}

void Explorer::copyText(const QString &text) {
    if (qobject_cast<QGuiApplication *>(QCoreApplication::instance()))
        QGuiApplication::clipboard()->setText(text);
}

QStringList Explorer::clipboardPaths() const {
    if (!m_tools.systemClipboard || !qobject_cast<QGuiApplication *>(QCoreApplication::instance()))
        return m_clipPaths;
    const QMimeData *data = QGuiApplication::clipboard()->mimeData();
    if (!data)
        return m_clipPaths;
    QList<QUrl> urls;
    if (data->hasFormat(GnomeFormat)) {
        const QList<QByteArray> lines = data->data(GnomeFormat).split('\n');
        for (int i = 1; i < lines.size(); ++i)
            if (!lines.at(i).trimmed().isEmpty())
                urls << QUrl::fromEncoded(lines.at(i).trimmed());
    } else if (data->hasUrls()) {
        urls = data->urls();
    }
    QStringList out;
    for (const QUrl &url : std::as_const(urls))
        if (url.isLocalFile())
            out << clean(url.toLocalFile());
    return out;
}

bool Explorer::clipboardCut() const {
    if (!m_tools.systemClipboard || !qobject_cast<QGuiApplication *>(QCoreApplication::instance()))
        return m_clipCut;
    const QMimeData *data = QGuiApplication::clipboard()->mimeData();
    if (!data)
        return m_clipCut;
    if (data->hasFormat(GnomeFormat))
        return data->data(GnomeFormat).startsWith("cut");
    return data->data(KdeCutFormat).startsWith('1');
}

QStringList Explorer::pasteConflicts(const QString &folder) const {
    QStringList out;
    const QString dir = clean(folder);
    const Remote::Hurry hurry;
    // A server is asked once, not for each.
    QSet<QString> there;
    if (Remote::is(dir)) {
        QList<Remote::Item> items;
        QString error;
        Remote::list(dir, &items, &error);
        for (const Remote::Item &item : std::as_const(items))
            there.insert(item.name);
    }
    for (const QString &path : clipboardPaths()) {
        const QFileInfo info(path);
        if (info.absolutePath() == dir)
            continue;
        if (Remote::is(dir) ? there.contains(info.fileName()) : QFileInfo::exists(dir + "/" + info.fileName()))
            out << info.fileName();
    }
    return out;
}

void Explorer::paste(const QString &folder, const QString &policy) {
    const QStringList paths = clipboardPaths();
    if (paths.isEmpty())
        return;
    if (clipboardCut()) {
        moveTo(paths, folder, policy);
        // What was cut is pasted once, as on Windows.
        setClipboard({}, false);
    } else {
        copyTo(paths, folder, policy);
    }
}

void Explorer::copyTo(const QStringList &paths, const QString &folder, const QString &policy) {
    enqueue(Job::Copy, paths, folder, policy);
}

void Explorer::moveTo(const QStringList &paths, const QString &folder, const QString &policy) {
    QStringList moving;
    for (const QString &path : paths)
        if (QFileInfo(path).absolutePath() != clean(folder))
            moving << path;
    if (!moving.isEmpty())
        enqueue(Job::Move, moving, folder, policy);
}

// ---------- Jobs ----------

double Explorer::jobProgress() const {
    if (!m_running || m_running->total.load() < 0)
        return -1;
    const qint64 total = m_running->total.load(), items = m_running->items.load();
    // Nothing but empty files: as many as are done.
    if (total == 0 && items > 0)
        return std::clamp(double(m_running->itemsDone.load()) / double(items), 0.0, 1.0);
    return total == 0 ? 1.0 : std::clamp(double(m_running->done.load()) / double(total), 0.0, 1.0);
}

void Explorer::cancel() {
    m_queue.clear();
    if (m_running)
        m_running->cancel = true;
}

void Explorer::cancelCurrent() {
    if (m_running)
        m_running->cancel = true;
}

void Explorer::setPaused(bool paused) {
    if (!m_running || m_running->paused == paused)
        return;
    m_running->paused = paused;
    emit jobChanged();
}

void Explorer::enqueue(Job::Kind kind, const QStringList &sources, const QString &folder, const QString &policy) {
    auto job = std::make_shared<Job>();
    job->kind = kind;
    for (const QString &source : sources)
        job->sources << clean(source);
    job->folder = clean(folder);
    job->policy = policy.isEmpty() ? QStringLiteral("keep") : policy;
    m_queue << job;
    startNext();
}

void Explorer::moveExactly(const QStringList &paths, const QStringList &targets, QObject *context,
                           std::function<void(const QString &)> then) {
    auto job = std::make_shared<Job>();
    job->kind = Job::Move;
    job->sources = paths;
    job->targets = targets;
    job->folder = QFileInfo(targets.value(0)).absolutePath();
    job->then = [guard = QPointer<QObject>(context), then = std::move(then)](const QString &error) {
        if (guard)
            then(error);
    };
    m_queue << job;
    startNext();
}

void Explorer::startNext() {
    if (m_running || m_queue.isEmpty())
        return;
    m_running = m_queue.takeFirst();
    std::shared_ptr<Job> job = m_running;
    m_progress.start();
    emit jobChanged();

    QThread *thread = QThread::create([job] {
        Walker walk{*job};
        if (job->kind == Job::Delete) {
            qint64 total = 0;
            for (const QString &source : std::as_const(job->sources))
                total += Walker::countTree(source);
            job->items = total;
            job->total = total;
            for (const QString &source : std::as_const(job->sources))
                if (!walk.removeTree(source))
                    break;
            return;
        }
        qint64 total = 0, items = 0;
        for (const QString &source : std::as_const(job->sources))
            total += Walker::sizeOf(source, &items);
        job->items = items;
        job->total = total;
        for (const QString &source : std::as_const(job->sources)) {
            if (walk.cancelled())
                break;
            if (!job->targets.isEmpty()) {
                walk.moveExactly(source, job->targets.value(job->sources.indexOf(source)));
                continue;
            }
            const QFileInfo info(source); // (its name and folder alone)
            const Walker::Thing what = Walker::thing(source);
            if (what.silent || Walker::thing(job->folder).silent) {
                walk.fail(Remote::silence());
                break;
            }
            if (!what) {
                walk.fail(QObject::tr("%1 isn't there any more.").arg(info.fileName()));
                break;
            }
            // Never into itself: Windows' "The destination folder is a subfolder of the source folder."
            if (what.folder() && (job->folder == source || job->folder.startsWith(source + "/"))) {
                walk.fail(QObject::tr("%1 can't go into itself: the destination folder is inside it.").arg(info.fileName()));
                break;
            }
            QString name = info.fileName();
            bool replace = false;
            const bool sameFolder = info.absolutePath() == job->folder;
            if (sameFolder) {
                if (job->kind == Job::Move)
                    continue;
                name = Explorer::uniqueName(job->folder, name, "copy");
            } else if (Walker::thing(job->folder + "/" + name)) {
                if (job->policy == "skip") {
                    walk.passed(source);
                    continue;
                }
                if (job->policy == "replace")
                    replace = true;
                else
                    name = Explorer::uniqueName(job->folder, name, "number");
            }
            const QString target = job->folder + "/" + name;
            const bool ok = job->kind == Job::Move ? walk.moveTree(source, target, replace)
                                                   : walk.copyTree(source, target, replace);
            if (ok) {
                QMutexLocker lock(&job->mutex);
                job->made << target;
                if (!replace) {
                    job->undoFrom << source;
                    job->undoTo << target;
                }
            } else {
                break;
            }
        }
    });
    m_threads << thread;
    connect(thread, &QThread::finished, this, [this, thread, job] {
        m_threads.removeAll(thread);
        thread->deleteLater();
        if (m_running == job)
            m_running.reset();
        m_progress.stop();
        QString error;
        QStringList made;
        {
            QMutexLocker lock(&job->mutex);
            error = job->cancel ? QString() : job->error;
            made = job->made;
        }
        emit jobChanged();
        if (job->then)
            job->then(error);
        else if (job->kind != Job::Delete && !job->undoTo.isEmpty())
            emit changeMade(job->kind == Job::Move ? Moved : Copied, job->undoFrom, job->undoTo);
        emit jobFinished(error, made);
        startNext();
    });
    thread->start();
}

// ---------- Changes ----------

QString Explorer::uniqueName(const QString &folder, const QString &name, const QString &style) {
    const QString dir = clean(folder);
    auto taken = [&](const QString &n) { return bool(Walker::thing(dir + "/" + n)); };
    if (style != "copy" && !taken(name))
        return name;
    // Split before the extension, but not a dotfile's only dot, nor a folder's.
    QString base = name, extension;
    const bool folderName = Walker::thing(dir + "/" + name).dir;
    const qsizetype dot = name.lastIndexOf('.');
    if (!folderName && dot > 0) {
        base = name.left(dot);
        extension = name.mid(dot);
        // a.tar.gz is "a - Copy.tar.gz"
        if (base.endsWith(".tar")) {
            base.chop(4);
            extension = ".tar" + extension;
        }
    }
    if (style == "copy") {
        const QString first = tr("%1 - Copy").arg(base) + extension;
        if (!taken(first))
            return first;
        for (int i = 2;; ++i) {
            const QString next = tr("%1 - Copy (%2)").arg(base).arg(i) + extension;
            if (!taken(next))
                return next;
        }
    }
    for (int i = 2;; ++i) {
        const QString next = QString("%1 (%2)").arg(base).arg(i) + extension;
        if (!taken(next))
            return next;
    }
}

QString Explorer::rename(const QString &path, const QString &name) {
    const QString wanted = name.trimmed();
    const QFileInfo info(path);
    if (wanted.isEmpty())
        return tr("A name can't be empty.");
    if (wanted.contains('/') || wanted == "." || wanted == "..")
        return tr("A name can't contain / or be . or ..");
    if (wanted == info.fileName())
        return {};
    const QString target = info.absolutePath() + "/" + wanted;
    const Remote::Hurry hurry;
    const Walker::Thing other = Walker::thing(target);
    if (other.silent)
        return Remote::silence();
    // A different case of the same name is the same file on some disks.
    if (other
        && wanted.compare(info.fileName(), Qt::CaseInsensitive) != 0)
        return tr("There is already something called %1 here.").arg(wanted);
    if (Remote::is(path)) {
        if (const QString why = Remote::rename(path, target); !why.isEmpty())
            return tr("Couldn't rename %1: %2").arg(info.fileName(), why);
    } else if (::rename(QFile::encodeName(path).constData(), QFile::encodeName(target).constData()) != 0)
        return tr("Couldn't rename %1: %2").arg(info.fileName(), QString::fromLocal8Bit(std::strerror(errno)));
    if (pinned().contains(clean(path))) {
        QStringList list = pinned();
        list[list.indexOf(clean(path))] = clean(target);
        setSetting("quickAccess/pinned", list);
        emit pinnedChanged();
    }
    emit changeMade(Renamed, {path}, {target});
    return {};
}

QString Explorer::create(const QString &folder, const QString &name, bool file) {
    const Remote::Hurry hurry;
    if (Walker::thing(folder).silent) {
        m_lastError = Remote::silence();
        return {};
    }
    const QString wanted = name.isEmpty() ? (file ? tr("New Text Document.txt") : tr("New folder")) : name;
    const QString target = clean(folder) + "/" + uniqueName(folder, wanted, "number");
    if (Remote::is(folder)) {
        const QString why = file ? Remote::makeFile(target) : Remote::makeDir(target);
        m_lastError = why.isEmpty() ? QString() : (file ? tr("Couldn't make a file here: %1") : tr("Couldn't make a folder here: %1")).arg(why);
        if (why.isEmpty())
            emit changeMade(Made, {}, {target});
        return why.isEmpty() ? target : QString();
    }
    bool ok;
    if (file) {
        QFile f(target);
        ok = f.open(QIODevice::NewOnly | QIODevice::WriteOnly);
    } else {
        ok = QDir().mkdir(target);
    }
    m_lastError = ok ? QString()
                     : (file ? tr("Couldn't make a file here.") : tr("Couldn't make a folder here."))
                           + (QFileInfo(folder).isWritable() ? QString() : " " + tr("You don't have permission to change this folder."));
    if (ok)
        emit changeMade(Made, {}, {target});
    return ok ? target : QString();
}

QString Explorer::createFolder(const QString &folder, const QString &name) { return create(folder, name, false); }
QString Explorer::createFile(const QString &folder, const QString &name) { return create(folder, name, true); }

QStringList Explorer::trash(const QStringList &paths) {
    QStringList failed, gone, inBin;
    for (const QString &path : paths) {
        QString inTrash;
        // (A server has no bin: it is asked whether to delete it there.)
        if (Remote::is(path) || !QFile::moveToTrash(path, &inTrash)) {
            failed << path;
            continue;
        }
        if (!inTrash.isEmpty()) {
            gone << path;
            inBin << inTrash;
        }
        if (pinned().contains(clean(path)))
            unpin(path);
    }
    emit changeMade(Deleted, gone, inBin);
    return failed;
}

void Explorer::remove(const QStringList &paths) {
    for (const QString &path : paths)
        if (pinned().contains(clean(path)))
            unpin(path);
    enqueue(Job::Delete, paths, QFileInfo(paths.value(0)).absolutePath(), {});
}

// ---------- Properties ----------

QString Explorer::permissionText(uint mode) {
    QString text;
    const char *letters = "rwxrwxrwx";
    for (int i = 0; i < 9; ++i)
        text += (mode & (0400u >> i)) ? QChar(letters[i]) : QChar('-');
    if (mode & S_ISUID)
        text[2] = text[2] == 'x' ? 's' : 'S';
    if (mode & S_ISGID)
        text[5] = text[5] == 'x' ? 's' : 'S';
    if (mode & S_ISVTX)
        text[8] = text[8] == 'x' ? 't' : 'T';
    return text;
}

QVariantMap Explorer::info(const QString &path) const {
    const QFileInfo info(path);
    QVariantMap out;
    out["path"] = clean(path);
    out["name"] = nameOf(path);
    out["folder"] = info.absolutePath();
    static const QMimeDatabase mimes;
    if (Remote::is(path)) {
        const Remote::Hurry hurry;
        Remote::Item item, real;
        out["exists"] = Remote::find(path, &item) == Remote::Found::There;
        if (!out["exists"].toBool())
            return out;
        // A link is shown as what it leads to.
        if (item.link && Remote::find(path, &real, true) == Remote::Found::There) {
            item.dir = real.dir;
            item.size = real.size;
            item.mode = real.mode;
        }
        item.name = info.fileName();
        const FolderModel::Entry entry = FolderModel::entryForRemote(item, info.absolutePath(), mimes);
        out["isDir"] = entry.dir;
        out["isLink"] = entry.link;
        out["linkTarget"] = entry.link ? Remote::linkTarget(path) : QString();
        out["mime"] = entry.mime;
        out["typeText"] = entry.typeText;
        out["kind"] = entry.kind;
        out["isImage"] = false;
        out["hidden"] = entry.hidden;
        out["suffix"] = entry.suffix;
        out["label"] = out["appIcon"] = out["shortcutTarget"] = QString();
        out["size"] = entry.dir ? 0 : item.size;
        out["sizeText"] = Drives::formatSize(entry.dir ? 0 : item.size);
        out["sizeBytes"] = tr("%1 bytes").arg(QLocale().toString(entry.dir ? 0 : item.size));
        out["mode"] = QString::number(item.mode & 07777, 8).rightJustified(3, '0');
        out["permissions"] = permissionText((item.mode & 07777) | (entry.dir ? S_IFDIR : S_IFREG));
        out["modeBits"] = int(item.mode & 07777);
        out["uid"] = int(item.uid);
        // Whose it is, by the server's numbers; whether it may be changed, it says.
        out["isMine"] = true;
        out["owner"] = QString::number(item.uid);
        out["readable"] = out["writable"] = true;
        out["executable"] = !entry.dir && (item.mode & 0111);
        out["modified"] = longDate(item.modified);
        return out;
    }
    out["exists"] = exists(path);
    if (!out["exists"].toBool())
        return out;
    const FolderModel::Entry entry = FolderModel::entryFor(info, mimes);
    out["isDir"] = entry.dir;
    out["isLink"] = entry.link;
    out["linkTarget"] = entry.link ? QFile::symLinkTarget(path) : QString();
    out["mime"] = entry.mime;
    out["typeText"] = entry.typeText;
    out["kind"] = entry.kind;
    out["isImage"] = entry.image;
    out["hidden"] = entry.hidden;
    out["suffix"] = entry.suffix;
    out["label"] = entry.label;
    out["appIcon"] = entry.appIcon;
    // What a shortcut that is a .desktop file starts or opens.
    out["shortcutTarget"] = DesktopEntry::isEntry(info) ? DesktopEntry::read(path).target() : QString();

    struct stat st{};
    if (::stat(QFile::encodeName(path).constData(), &st) == 0) {
        out["size"] = qint64(st.st_size);
        out["allocated"] = qint64(st.st_blocks) * 512;
        out["mode"] = QString::number(st.st_mode & 07777, 8).rightJustified(3, '0');
        out["permissions"] = permissionText(st.st_mode);
        out["inode"] = QString::number(st.st_ino);
        out["links"] = int(st.st_nlink);
        out["uid"] = int(st.st_uid);
        out["modeBits"] = int(st.st_mode & 07777);
        out["isMine"] = st.st_uid == ::getuid();
        out["gid"] = int(st.st_gid);
    }
    if (!entry.dir) {
        const qint64 size = out.value("size").toLongLong();
        out["sizeText"] = Drives::formatSize(size);
        out["sizeBytes"] = tr("%1 bytes").arg(QLocale().toString(size));
        const qint64 allocated = out.value("allocated").toLongLong();
        out["allocatedText"] = Drives::formatSize(allocated);
        out["allocatedBytes"] = tr("%1 bytes").arg(QLocale().toString(allocated));
    }
    out["owner"] = info.owner();
    out["group"] = info.group();
    out["readable"] = info.isReadable();
    out["writable"] = info.isWritable();
    out["executable"] = info.isExecutable() && !entry.dir;
    out["created"] = longDate(info.birthTime());
    out["modified"] = longDate(info.lastModified());
    out["accessed"] = longDate(info.lastRead());
    out["changed"] = longDate(info.metadataChangeTime());

    const QStorageInfo volume(path);
    if (volume.isValid()) {
        out["volumeRoot"] = volume.rootPath();
        out["volumeName"] = volume.name();
        out["volumeDevice"] = QString::fromLocal8Bit(volume.device());
        out["volumeType"] = QString::fromLocal8Bit(volume.fileSystemType());
        out["volumeReadOnly"] = volume.isReadOnly();
        out["volumeTotal"] = volume.bytesTotal();
        out["volumeFree"] = volume.bytesAvailable();
        out["volumeTotalText"] = Drives::formatSize(volume.bytesTotal());
        out["volumeFreeText"] = Drives::formatSize(volume.bytesAvailable());
        out["volumeUsedText"] = Drives::formatSize(volume.bytesTotal() - volume.bytesFree());
        out["volumeUsedFraction"] = volume.bytesTotal() > 0
            ? 1.0 - double(volume.bytesAvailable()) / double(volume.bytesTotal()) : 0.0;
    }
    return out;
}

void Explorer::measure(const QStringList &paths) {
    const QString key = paths.join('\n');
    auto stop = m_stop;
    background([this, stop, paths, key] {
        qint64 bytes = 0, allocated = 0, files = 0, folders = 0;
        QElapsedTimer sent;
        sent.start();
        auto post = [&](bool done) {
            const QVariantMap result{{"bytes", bytes}, {"allocated", allocated}, {"files", files},
                                     {"folders", folders}, {"done", done},
                                     {"bytesText", Drives::formatSize(bytes)},
                                     {"bytesExact", tr("%1 bytes").arg(QLocale().toString(bytes))},
                                     {"allocatedText", Drives::formatSize(allocated)},
                                     {"allocatedExact", tr("%1 bytes").arg(QLocale().toString(allocated))}};
            QMetaObject::invokeMethod(this, [this, key, result] { emit measured(key, result); }, Qt::QueuedConnection);
        };
        auto add = [&](const QString &file, bool top) {
            struct stat st{};
            if (::lstat(QFile::encodeName(file).constData(), &st) != 0)
                return;
            if (S_ISDIR(st.st_mode)) {
                if (!top)
                    ++folders;
            } else {
                ++files;
                bytes += st.st_size;
            }
            allocated += qint64(st.st_blocks) * 512;
        };
        // One folder: what is in it; several things: those too.
        for (const QString &path : paths) {
            add(path, paths.size() == 1);
            if (!QFileInfo(path).isDir() || QFileInfo(path).isSymLink())
                continue;
            QDirIterator it(path, QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System,
                            QDirIterator::Subdirectories);
            while (it.hasNext()) {
                if (*stop)
                    return;
                add(it.next(), false);
                if (sent.elapsed() > 300) {
                    post(false);
                    sent.restart();
                }
            }
        }
        if (!*stop)
            post(true);
    });
}

QVariantList Explorer::mediaRows(const QByteArray &ffprobeJson) {
    const QJsonObject root = QJsonDocument::fromJson(ffprobeJson).object();
    const QJsonObject format = root.value("format").toObject();
    const QJsonArray streams = root.value("streams").toArray();
    QVariantList rows;
    auto add = [&](const QString &label, const QString &value) {
        if (!value.trimmed().isEmpty())
            rows << QVariantMap{{"label", label}, {"value", value.trimmed()}};
    };
    // Tags are on the container, or on the first stream (Ogg, Opus).
    QJsonObject tags = format.value("tags").toObject();
    for (const auto &s : streams) {
        const QJsonObject streamTags = s.toObject().value("tags").toObject();
        for (auto it = streamTags.begin(); it != streamTags.end(); ++it)
            if (!tags.contains(it.key()))
                tags.insert(it.key(), it.value());
    }
    auto tag = [&](const char *key) {
        for (auto it = tags.begin(); it != tags.end(); ++it)
            if (it.key().compare(QLatin1String(key), Qt::CaseInsensitive) == 0)
                return it.value().toString();
        return QString();
    };
    add(tr("Title"), tag("title"));
    add(tr("Contributing artists"), tag("artist"));
    add(tr("Album"), tag("album"));
    add(tr("Album artist"), tag("album_artist"));
    add(tr("Year"), tag("date").left(4));
    add(tr("Genre"), tag("genre"));
    add(tr("#"), tag("track"));

    bool hasVideo = false;
    for (const auto &value : streams) {
        const QJsonObject s = value.toObject();
        const QString type = s.value("codec_type").toString();
        const QJsonObject disposition = s.value("disposition").toObject();
        // Cover art is a picture stream; it isn't the video.
        if (type == "video" && !hasVideo && disposition.value("attached_pic").toInt() == 0) {
            hasVideo = true;
            const int w = s.value("width").toInt(), h = s.value("height").toInt();
            if (w > 0 && h > 0)
                add(tr("Frame size"), QString("%1 × %2").arg(w).arg(h));
            const QStringList rate = s.value("avg_frame_rate").toString().split('/');
            if (rate.size() == 2 && rate[1].toDouble() > 0 && rate[0].toDouble() > 0)
                add(tr("Frame rate"), tr("%1 frames/second").arg(QLocale().toString(rate[0].toDouble() / rate[1].toDouble(), 'f', 2)
                                                                .remove(QRegularExpression("[.,]?0+$"))));
            add(tr("Video"), s.value("codec_long_name").toString().section(" / ", 0, 0));
        } else if (type == "audio") {
            QStringList parts{s.value("codec_long_name").toString().section(" (", 0, 0)};
            const int rateHz = s.value("sample_rate").toString().toInt();
            if (rateHz > 0)
                parts << tr("%1 kHz").arg(QLocale().toString(rateHz / 1000.0, 'f', rateHz % 1000 ? 1 : 0));
            const int channels = s.value("channels").toInt();
            parts << (channels == 1 ? tr("mono") : channels == 2 ? tr("stereo") : channels > 2 ? tr("%1 channels").arg(channels) : QString());
            parts.removeAll(QString());
            add(tr("Audio"), parts.join(", "));
            break;
        }
    }
    const double seconds = format.value("duration").toString().toDouble();
    if (seconds > 0)
        rows.insert(0, QVariantMap{{"label", tr("Length")}, {"value", duration(seconds)}});
    const qint64 bitRate = format.value("bit_rate").toString().toLongLong();
    if (bitRate > 0 && seconds > 0)
        add(tr("Bit rate"), tr("%1 kbps").arg(bitRate / 1000));
    return rows;
}

void Explorer::inspect(const QString &path) {
    const Tools tools = m_tools;
    background([this, tools, path] {
        QVariantMap result;
        if (!Remote::answers(path)) {
            QMetaObject::invokeMethod(this, [this, path] { emit inspected(path, {}); }, Qt::QueuedConnection);
            return;
        }
        const QMimeDatabase mimes;
        const QFileInfo fileInfo(path);
        const QString mime = fileInfo.isDir() ? QStringLiteral("inode/directory") : mimes.mimeTypeForFile(path).name();
        // What opens it with a double-click.
        const QString desktop = QString::fromUtf8(run(tools.xdgMime, {"query", "default", mime})).trimmed();
        if (!desktop.isEmpty()) {
            const QString name = appName(desktop);
            result["opensWith"] = name.isEmpty() ? desktop.chopped(desktop.endsWith(".desktop") ? 8 : 0) : name;
        }
        QVariantList media;
        if (mime.startsWith("image/")) {
            QImageReader reader(path);
            const QSize size = reader.size();
            if (size.isValid()) {
                media << QVariantMap{{"label", tr("Dimensions")}, {"value", QString("%1 × %2").arg(size.width()).arg(size.height())}};
                const double megapixels = size.width() * double(size.height()) / 1e6;
                if (megapixels >= 0.1)
                    media << QVariantMap{{"label", tr("Megapixels")}, {"value", QLocale().toString(megapixels, 'f', 1)}};
            }
            for (const QString &key : reader.textKeys()) {
                const QString value = reader.text(key).simplified();
                if (!value.isEmpty() && value.size() < 120 && media.size() < 10)
                    media << QVariantMap{{"label", key}, {"value", value}};
            }
        }
        if ((mime.startsWith("audio/") || mime.startsWith("video/")) && !tools.ffprobe.isEmpty())
            media << mediaRows(run(tools.ffprobe, {"-v", "quiet", "-print_format", "json", "-show_format", "-show_streams", path}, 8000));
        result["media"] = media;
        QMetaObject::invokeMethod(this, [this, path, result] { emit inspected(path, result); }, Qt::QueuedConnection);
    });
}

void Explorer::checksum(const QString &path) {
    auto stop = m_stop;
    background([this, stop, path] {
        QFile file(path);
        QString hex;
        if (Remote::answers(path) && file.open(QIODevice::ReadOnly)) {
            QCryptographicHash hash(QCryptographicHash::Sha256);
            QByteArray buffer(1 << 20, Qt::Uninitialized);
            qint64 n;
            while ((n = file.read(buffer.data(), buffer.size())) > 0) {
                if (*stop)
                    return;
                hash.addData(QByteArrayView(buffer.constData(), n));
            }
            hex = QString::fromLatin1(hash.result().toHex());
        }
        QMetaObject::invokeMethod(this, [this, path, hex] { emit checksummed(path, hex); }, Qt::QueuedConnection);
    });
}

QString Explorer::userName() const {
    return qEnvironmentVariable("USER");
}

QString Explorer::setPermissions(const QString &path, int mode) {
    if (Remote::is(path)) {
        const Remote::Hurry hurry;
        const QString why = Remote::setMode(path, uint(mode));
        return why.isEmpty() ? QString() : tr("Couldn't change the permissions: %1").arg(why);
    }
    if (::chmod(QFile::encodeName(path).constData(), mode_t(mode & 07777)) != 0)
        return tr("Couldn't change the permissions: %1").arg(QString::fromLocal8Bit(std::strerror(errno)));
    return {};
}

void Explorer::preview(const QString &path) {
    const Tools tools = m_tools;
    auto stop = m_stop;
    background([this, tools, stop, path] {
        QVariantMap result;
        if (!Remote::answers(path)) {
            QMetaObject::invokeMethod(this, [this, path] { emit previewed(path, {}); }, Qt::QueuedConnection);
            return;
        }
        const QFileInfo info(path);
        const QMimeDatabase mimes;
        const QMimeType type = info.isDir() ? QMimeType() : mimes.mimeTypeForFile(path);
        const QString mime = type.name();
        // Made once for each version of a file.
        const QString key = QString::fromLatin1(QCryptographicHash::hash(
            (path + "\n" + QString::number(info.lastModified().toMSecsSinceEpoch()) + "\n" + QString::number(info.size())).toUtf8(),
            QCryptographicHash::Sha1).toHex());
        const QString picture = tools.previewCache + "/" + key + ".jpg";
        auto made = [&] { return QFileInfo(picture).size() > 0; };
        if (info.isDir() || !info.isReadable()) {
            // Nothing to show but its icon.
        } else if ((mime.startsWith("video/") || mime.startsWith("audio/")) && !tools.ffmpeg.isEmpty() && !tools.previewCache.isEmpty()) {
            QDir().mkpath(tools.previewCache);
            // A frame a few seconds in (a first frame is often black), then
            // the first frame; for music, its cover.
            if (!made() && mime.startsWith("video/"))
                run(tools.ffmpeg, {"-v", "quiet", "-y", "-ss", "3", "-i", path, "-frames:v", "1", "-vf", "scale=640:-2", picture}, 15000);
            if (!made())
                run(tools.ffmpeg, {"-v", "quiet", "-y", "-i", path, "-an", "-frames:v", "1", "-vf", "scale=640:-2", picture}, 15000);
            if (made())
                result["image"] = QUrl::fromLocalFile(picture).toString();
        } else if (mime == "application/pdf" && !tools.pdftoppm.isEmpty() && !tools.previewCache.isEmpty()) {
            QDir().mkpath(tools.previewCache);
            if (!made())
                run(tools.pdftoppm, {"-jpeg", "-singlefile", "-f", "1", "-l", "1", "-scale-to", "640", path,
                                     tools.previewCache + "/" + key}, 15000);
            if (made())
                result["image"] = QUrl::fromLocalFile(picture).toString();
        } else if (type.inherits("text/plain") || FolderModel::kindOf(mime, false) == "code") {
            QFile file(path);
            if (file.open(QIODevice::ReadOnly)) {
                const QByteArray start = file.read(8192);
                if (!start.contains('\0')) {
                    const QStringList lines = QString::fromUtf8(start).split('\n');
                    result["text"] = lines.mid(0, 40).join('\n');
                }
            }
        }
        if (*stop)
            return;
        QMetaObject::invokeMethod(this, [this, path, result] { emit previewed(path, result); }, Qt::QueuedConnection);
    });
}
