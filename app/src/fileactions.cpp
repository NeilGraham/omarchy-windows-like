#include "fileactions.h"
#include "desktopentry.h"
#include "remote.h"
#include "shortcuts.h"

#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMimeDatabase>
#include <QSaveFile>
#include <QSet>
#include <QSettings>
#include <QStandardPaths>
#include <QDirIterator>
#include <algorithm>
#include <csignal>
#include <thread>

namespace {

// Editors and the like that open a folder as a project as well as a file,
// as VS Code adds "Open with Code" to Windows' menus: their desktop entries,
// and the program to run.
struct Known {
    const char *id, *name;
    QStringList desktopIds;
    QStringList programs;
};
const QList<Known> &known() {
    static const QList<Known> list{
        {"code", "Code", {"com.microsoft.VSCode.desktop", "code.desktop", "visual-studio-code.desktop", "code-oss.desktop"}, {"code", "code-oss"}},
        {"codium", "VSCodium", {"codium.desktop", "com.vscodium.codium.desktop", "vscodium.desktop"}, {"codium"}},
        {"cursor", "Cursor", {"cursor.desktop", "cursor-bin.desktop"}, {"cursor"}},
        {"windsurf", "Windsurf", {"windsurf.desktop"}, {"windsurf"}},
        {"zed", "Zed", {"dev.zed.Zed.desktop", "zed.desktop"}, {"zeditor", "zed"}},
        {"subl", "Sublime Text", {"sublime_text.desktop"}, {"subl"}},
        {"kate", "Kate", {"org.kde.kate.desktop"}, {"kate"}},
    };
    return list;
}

// "a b" -> 'a b', for sh -c.
QString shellQuote(const QString &word) {
    return "'" + QString(word).replace("'", "'\\''") + "'";
}

}  // namespace

FileActions::Tools FileActions::defaultTools() {
    Tools t;
    const QString config = QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation);
    t.settingsFile = config + "/omarchy-windows-like/file-explorer.ini";
    t.startSettings = config + "/omarchy-windows-like/settings.json";
    t.pinDirectory = QStandardPaths::writableLocation(QStandardPaths::ApplicationsLocation);
    t.applicationDirs = QStandardPaths::standardLocations(QStandardPaths::ApplicationsLocation);
    t.editorFile = QDir::homePath() + "/.local/state/omarchy/defaults/editor";
    if (!QStandardPaths::findExecutable("uwsm-app").isEmpty())
        t.launcher = {"uwsm-app", "--"};
    t.bsdtar = QStandardPaths::findExecutable("bsdtar");
    t.xdgMime = QStandardPaths::findExecutable("xdg-mime");
    t.omarchy = QStandardPaths::findExecutable("omarchy");
    t.settingsApp = QStandardPaths::findExecutable("windows-like-settings");
    return t;
}

QObject *FileActions::shortcutsObject() const { return m_shortcuts; }

FileActions::FileActions(const Tools &tools, QObject *parent) : QObject(parent), m_tools(tools), m_shortcuts(new Shortcuts(this)) {
    m_follow.setInterval(150);
    connect(&m_follow, &QTimer::timeout, this, &FileActions::followArchive);
    connect(&m_archive, &QProcess::finished, this, [this](int code, QProcess::ExitStatus status) {
        m_follow.stop();
        m_stopped = false;
        const bool cancelled = m_job && m_job->cancel;
        m_job.reset();
        emit jobChanged();
        if (cancelled) {
            // Half an archive, or half of what was in one: made here just now.
            QFileInfo(m_made).isDir() ? QDir(m_made).removeRecursively() : QFile::remove(m_made);
            m_busyText.clear();
            emit busyChanged();
            emit finished({}, {});
            return;
        }
        const QString error = code == 0 && status == QProcess::NormalExit
            ? QString()
            : QString::fromUtf8(m_archive.readAllStandardError()).trimmed().section('\n', 0, 0);
        const QStringList made = error.isEmpty() ? QStringList{m_made} : QStringList{};
        m_busyText.clear();
        emit busyChanged();
        emit finished(error.isEmpty() ? QString() : tr("That couldn't be done: %1").arg(error), made);
    });
    connect(&m_archive, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error != QProcess::FailedToStart)
            return;
        m_follow.stop();
        m_job.reset();
        emit jobChanged();
        m_busyText.clear();
        emit busyChanged();
        emit finished(tr("bsdtar couldn't be started."), {});
    });
}

void FileActions::startArchive(const QStringList &arguments, Explorer::Job::Kind kind, const QStringList &sources) {
    m_job = std::make_shared<Explorer::Job>();
    m_job->kind = kind;
    m_job->sources = sources;
    m_job->folder = kind == Explorer::Job::Extract ? m_made : QFileInfo(m_made).absolutePath();
    m_job->current = QFileInfo(kind == Explorer::Job::Extract ? sources.value(0) : m_made).fileName();
    m_stopped = false;
    m_archive.start(m_tools.bsdtar, arguments);
    // What there is to read, counted beside it.
    std::thread([job = m_job] {
        qint64 bytes = 0, items = 0;
        if (job->kind == Explorer::Job::Extract)
            bytes = QFileInfo(job->sources.value(0)).size();
        else
            for (const QString &source : std::as_const(job->sources)) {
                const QFileInfo info(source);
                if (!info.isDir() || info.isSymLink()) {
                    bytes += info.isSymLink() ? 0 : info.size();
                    ++items;
                    continue;
                }
                QDirIterator it(source, QDir::Files | QDir::Hidden | QDir::System, QDirIterator::Subdirectories);
                while (it.hasNext() && !job->cancel) {
                    const QFileInfo one = it.nextFileInfo();
                    bytes += one.isSymLink() ? 0 : one.size();
                    ++items;
                }
            }
        job->items = items;
        job->total = bytes;
    }).detach();
    m_follow.start();
    emit busyChanged();
    emit jobChanged();
}

// How far bsdtar is: it doesn't say, but the kernel counts what it has read.
// Paused, it is held; cancelled, ended (and what it made goes: finished).
void FileActions::followArchive() {
    const qint64 pid = m_archive.processId();
    if (!m_job || pid <= 0)
        return;
    if (m_job->cancel) {
        m_archive.kill();
        return;
    }
    if (m_job->paused != m_stopped) {
        m_stopped = m_job->paused;
        ::kill(pid_t(pid), m_stopped ? SIGSTOP : SIGCONT);
    }
    QFile io(QString("/proc/%1/io").arg(pid));
    if (m_job->total >= 0 && io.open(QIODevice::ReadOnly))
        for (const QByteArray &line : io.readAll().split('\n'))
            if (line.startsWith("rchar:"))
                m_job->done = std::clamp<qint64>(line.mid(6).trimmed().toLongLong(), 0, m_job->total);
    emit jobChanged();
}

FileActions::~FileActions() {
    if (m_archive.state() != QProcess::NotRunning) {
        m_archive.kill();
        m_archive.waitForFinished(1000);
    }
}

QVariant FileActions::setting(const QString &key, const QVariant &fallback) const {
    if (m_tools.settingsFile.isEmpty())
        return fallback;
    QSettings settings(m_tools.settingsFile, QSettings::IniFormat);
    const QVariant value = settings.value(key.contains('/') ? key : "contextMenu/" + key, fallback);
    // QML's Settings writes booleans as words.
    if (fallback.typeId() == QMetaType::Bool && value.typeId() == QMetaType::QString)
        return value.toString() == "true";
    return value;
}

void FileActions::setSetting(const QString &key, const QVariant &value) {
    if (m_tools.settingsFile.isEmpty())
        return;
    QDir().mkpath(QFileInfo(m_tools.settingsFile).absolutePath());
    QSettings settings(m_tools.settingsFile, QSettings::IniFormat);
    settings.setValue(key.contains('/') ? key : "contextMenu/" + key, value);
}

bool FileActions::launch(const QString &program, const QStringList &arguments, const QString &dir) {
    if (program.isEmpty())
        return false;
    QStringList command = m_tools.launcher;
    command << program << arguments;
    if (m_tools.dryRun) {
        m_ran.append(command);
        return true;
    }
    const QString first = command.takeFirst();
    emit launched();
    return QProcess::startDetached(first, command, dir.isEmpty() || !Remote::answers(dir) ? QDir::homePath() : dir);
}

QList<FileActions::Entry> FileActions::entries() const {
    if (m_entriesRead)
        return m_entries;
    m_entriesRead = true;
    m_entries.clear();
    QSet<QString> seen;
    for (const QString &dir : m_tools.applicationDirs) {
        const QFileInfoList files = QDir(dir).entryInfoList({"*.desktop"}, QDir::Files);
        for (const QFileInfo &info : files) {
            if (seen.contains(info.fileName()))
                continue;  // the user's replaces the system's
            seen.insert(info.fileName());
            QFile file(info.filePath());
            if (!file.open(QIODevice::ReadOnly | QIODevice::Text))
                continue;
            Entry e;
            e.id = info.fileName();
            bool inEntry = false;
            while (!file.atEnd()) {
                const QString line = QString::fromUtf8(file.readLine()).trimmed();
                if (line.startsWith('[')) {
                    inEntry = line == "[Desktop Entry]";
                    continue;
                }
                if (!inEntry)
                    continue;
                const qsizetype eq = line.indexOf('=');
                if (eq < 0)
                    continue;
                const QString key = line.left(eq).trimmed(), value = line.mid(eq + 1).trimmed();
                if (key == "Name")
                    e.name = value;
                else if (key == "Icon")
                    e.icon = value;
                else if (key == "Exec")
                    e.exec = value;
                else if (key == "MimeType")
                    e.mimeTypes = value.split(';', Qt::SkipEmptyParts);
                else if ((key == "NoDisplay" || key == "Hidden") && value == "true")
                    e.hidden = true;
            }
            if (!e.name.isEmpty())
                m_entries.append(e);
        }
    }
    return m_entries;
}

// On a network drive: by its name, as looking into it would fetch it; "" for
// what isn't there, or can't be told.
static QMimeType mimeThere(const QString &path) {
    const Remote::Hurry hurry;
    Remote::Item item;
    if (Remote::find(path, &item, true) != Remote::Found::There)
        return {};
    const QMimeDatabase db;
    return item.dir ? db.mimeTypeForName("inode/directory") : db.mimeTypeForFile(path, QMimeDatabase::MatchExtension);
}
static bool fileThere(const QString &path) {
    if (!Remote::is(path))
        return QFileInfo(path).isFile();
    const QMimeType mime = mimeThere(path);
    return mime.isValid() && mime.name() != "inode/directory";
}

QVariantList FileActions::openWithApps(const QString &path) const {
    const QMimeDatabase db;
    const QMimeType mime = Remote::is(path) ? mimeThere(path)
                           : QFileInfo(path).isDir() ? db.mimeTypeForName("inode/directory") : db.mimeTypeForFile(path);
    QStringList types{mime.name()};
    types += mime.aliases();
    types += mime.allAncestors();
    QString preferred;
    if (!m_tools.xdgMime.isEmpty() && !m_tools.dryRun) {
        QProcess query;
        query.start(m_tools.xdgMime, {"query", "default", mime.name()});
        if (query.waitForFinished(1500))
            preferred = QString::fromUtf8(query.readAllStandardOutput()).trimmed();
    }
    QVariantList out, rest;
    for (const Entry &e : entries()) {
        bool opens = false;
        for (const QString &t : e.mimeTypes)
            opens = opens || types.contains(t);
        const bool isDefault = e.id == preferred;
        if (!opens || (e.hidden && !isDefault) || e.id.startsWith("windows-like-pin-"))
            continue;
        const QVariantMap app{{"id", e.id}, {"name", e.name}, {"icon", e.icon}, {"isDefault", isDefault}};
        // The default first, then the ones that open the type itself
        // rather than what it is a kind of.
        if (isDefault)
            out.prepend(app);
        else if (e.mimeTypes.contains(mime.name()))
            out.append(app);
        else
            rest.append(app);
    }
    out += rest;
    return out.mid(0, 12);
}

bool FileActions::openWith(const QString &desktopId, const QStringList &paths) {
    if (desktopId.isEmpty() || paths.isEmpty())
        return false;
    const QString gtkLaunch = m_tools.dryRun ? QString("gtk-launch") : QStandardPaths::findExecutable("gtk-launch");
    QString id = desktopId;
    if (id.endsWith(".desktop"))
        id.chop(8);
    return launch(gtkLaunch, QStringList{id} + paths, QFileInfo(paths.first()).absolutePath());
}

QVariantList FileActions::customCommands() const {
    const QJsonArray list = QJsonDocument::fromJson(setting("custom", "[]").toString().toUtf8()).array();
    QVariantList out;
    for (const QJsonValue &v : list) {
        const QJsonObject o = v.toObject();
        if (o.value("name").toString().trimmed().isEmpty() || o.value("command").toString().trimmed().isEmpty())
            continue;
        out.append(QVariantMap{{"name", o.value("name").toString()},
                               {"command", o.value("command").toString()},
                               {"files", o.value("files").toBool(true)},
                               {"folders", o.value("folders").toBool(true)}});
    }
    return out;
}

void FileActions::setCustomCommands(const QVariantList &commands) {
    setSetting("custom", QString::fromUtf8(QJsonDocument(QJsonArray::fromVariantList(commands)).toJson(QJsonDocument::Compact)));
}

QVariantList FileActions::integrations() const {
    const QStringList hidden = setting("hidden", QStringList{}).toStringList();
    QVariantList out;
    const QList<Entry> all = entries();
    for (const Known &k : known()) {
        QString icon;
        bool found = false;
        for (const QString &id : k.desktopIds)
            for (const Entry &e : all)
                if (e.id == id && !found) {
                    found = true;
                    icon = e.icon;
                }
        QString program;
        for (const QString &p : k.programs)
            if (program.isEmpty() && !QStandardPaths::findExecutable(p).isEmpty())
                program = p;
        if (program.isEmpty())
            continue;
        out.append(QVariantMap{{"id", QString(k.id)}, {"name", QString(k.name)},
                               {"label", tr("Open with %1").arg(QString(k.name))}, {"icon", icon},
                               {"files", true}, {"folders", true}, {"custom", false},
                               {"shown", !hidden.contains(QString(k.id))}});
    }
    const QVariantList custom = customCommands();
    for (int i = 0; i < custom.size(); ++i) {
        const QVariantMap c = custom.at(i).toMap();
        out.append(QVariantMap{{"id", QString("custom:%1").arg(i)}, {"name", c.value("name")}, {"label", c.value("name")},
                               {"icon", QString()}, {"files", c.value("files")}, {"folders", c.value("folders")},
                               {"custom", true}, {"shown", true}, {"command", c.value("command")}});
    }
    return out;
}

bool FileActions::runIntegration(const QString &id, const QStringList &paths) {
    if (paths.isEmpty())
        return false;
    if (id.startsWith("custom:")) {
        const QVariantMap c = customCommands().value(id.mid(7).toInt()).toMap();
        const QString command = c.value("command").toString();
        if (command.isEmpty())
            return false;
        QStringList quoted;
        for (const QString &p : paths)
            quoted.append(shellQuote(p));
        if (command.contains("{paths}"))
            return launch("/bin/sh", {"-c", QString(command).replace("{paths}", quoted.join(' '))}, QFileInfo(paths.first()).absolutePath());
        bool ok = true;
        for (const QString &p : paths) {
            const QString one = command.contains("{path}") ? QString(command).replace("{path}", shellQuote(p)) : command + " " + shellQuote(p);
            ok = launch("/bin/sh", {"-c", one}, QFileInfo(p).absolutePath()) && ok;
        }
        return ok;
    }
    for (const Known &k : known()) {
        if (id != k.id)
            continue;
        for (const QString &p : k.programs)
            if (m_tools.dryRun || !QStandardPaths::findExecutable(p).isEmpty())
                return launch(p, paths, QFileInfo(paths.first()).absolutePath());
    }
    return false;
}

QString FileActions::editorName() const {
    QFile file(m_tools.editorFile);
    const QString editor = file.open(QIODevice::ReadOnly) ? QString::fromUtf8(file.readLine()).trimmed() : QString("plain");
    static const QHash<QString, QString> names{{"plain", "Plain"}, {"code", "Code"}, {"cursor", "Cursor"}, {"zed", "Zed"},
                                               {"sublime_text", "Sublime Text"}, {"helix", "Helix"}, {"hx", "Helix"},
                                               {"vim", "Vim"}, {"emacs", "Emacs"}, {"nvim", "Neovim"}, {"nano", "nano"}};
    return names.value(editor, editor.isEmpty() ? QString("Plain") : editor);
}

bool FileActions::edit(const QString &path) {
    const QString editor = m_tools.dryRun ? QString("omarchy-launch-editor") : QStandardPaths::findExecutable("omarchy-launch-editor");
    if (editor.isEmpty())
        return false;
    return launch(editor, {path}, QFileInfo(path).absolutePath());
}

bool FileActions::isText(const QString &path) const {
    const QFileInfo info(path);
    if (!fileThere(path))
        return false;
    const QMimeType mime = Remote::is(path) ? QMimeDatabase().mimeTypeForFile(path, QMimeDatabase::MatchExtension) : QMimeDatabase().mimeTypeForFile(info);
    return mime.inherits("text/plain") || mime.name() == "application/json" || mime.name() == "application/x-shellscript";
}

QString FileActions::archiveStem(const QString &name) {
    static const QStringList suffixes{".tar.gz", ".tar.xz", ".tar.zst", ".tar.bz2", ".tar.lz", ".tgz", ".txz", ".tbz2",
                                      ".zip", ".7z", ".tar", ".rar", ".iso", ".cab", ".xar", ".cpio"};
    for (const QString &s : suffixes)
        if (name.endsWith(s, Qt::CaseInsensitive) && name.size() > s.size())
            return name.chopped(s.size());
    return {};
}

bool FileActions::isArchive(const QString &path) const {
    return fileThere(path) && !archiveStem(QFileInfo(path).fileName()).isEmpty();
}

bool FileActions::isWindowsProgram(const QString &path) const {
    const QString suffix = QFileInfo(path).suffix().toLower();
    return fileThere(path) && (suffix == "exe" || suffix == "msi" || suffix == "bat" || suffix == "lnk");
}

QString FileActions::uniquePath(const QString &folder, const QString &stem, const QString &suffix) const {
    QString candidate = folder + "/" + stem + suffix;
    for (int n = 2; QFileInfo::exists(candidate) || QFileInfo(candidate).isSymLink(); ++n)
        candidate = QString("%1/%2 (%3)%4").arg(folder, stem).arg(n).arg(suffix);
    return candidate;
}

void FileActions::compress(const QStringList &paths, const QString &format) {
    static const QStringList formats{"zip", "7z", "tar", "tar.gz", "tar.xz", "tar.zst"};
    if (paths.isEmpty() || !formats.contains(format) || busy())
        return;
    if (m_tools.bsdtar.isEmpty() && !m_tools.dryRun) {
        emit finished(tr("Compressing needs bsdtar (the libarchive package)."), {});
        return;
    }
    if (!Remote::answers(paths.first())) {
        emit finished(Remote::silence(), {});
        return;
    }
    const QFileInfo first(paths.first());
    const QString folder = first.absolutePath();
    // Windows names it after the first: "Report.pdf" -> "Report.zip".
    const QString stem = first.isDir() || first.completeBaseName().isEmpty() ? first.fileName() : first.completeBaseName();
    m_made = uniquePath(folder, stem, "." + format);
    QStringList arguments{"-a", "-cf", m_made, "-C", folder, "--"};
    for (const QString &p : paths) {
        if (QFileInfo(p).absolutePath() != folder) {
            emit finished(tr("Only what is in one folder can be compressed together."), {});
            return;
        }
        arguments.append(QFileInfo(p).fileName());
    }
    if (m_tools.dryRun) {
        m_ran.append(QStringList{"bsdtar"} + arguments);
        emit finished({}, {m_made});
        return;
    }
    m_busyText = tr("Compressing to %1").arg(QFileInfo(m_made).fileName());
    startArchive(arguments, Explorer::Job::Compress, paths);
}

void FileActions::extract(const QString &path) {
    const QFileInfo archive(path);
    const QString stem = archiveStem(archive.fileName());
    if (stem.isEmpty() || busy())
        return;
    if (m_tools.bsdtar.isEmpty() && !m_tools.dryRun) {
        emit finished(tr("Extracting needs bsdtar (the libarchive package)."), {});
        return;
    }
    if (!Remote::answers(path)) {
        emit finished(Remote::silence(), {});
        return;
    }
    m_made = uniquePath(archive.absolutePath(), stem, {});
    const QStringList arguments{"-xf", archive.absoluteFilePath(), "-C", m_made};
    if (m_tools.dryRun) {
        m_ran.append(QStringList{"bsdtar"} + arguments);
        emit finished({}, {m_made});
        return;
    }
    if (!QDir().mkpath(m_made)) {
        emit finished(tr("A folder couldn't be made for it here."), {});
        return;
    }
    m_busyText = tr("Extracting %1").arg(archive.fileName());
    startArchive(arguments, Explorer::Job::Extract, {archive.absoluteFilePath()});
}

QString FileActions::createShortcut(const QString &path, const QString &folder) {
    if (!Remote::answers(path) || !Remote::answers(folder))
        return {};
    const QFileInfo info(path);
    const QString where = folder.isEmpty() ? info.absolutePath() : folder;
    const QString suffix = info.isDir() || info.suffix().isEmpty() ? QString() : "." + info.suffix();
    const QString stem = (suffix.isEmpty() ? info.fileName() : info.completeBaseName()) + tr(" - Shortcut");
    const QString link = uniquePath(where, stem, suffix);
    QDir().mkpath(where);
    return QFile::link(info.absoluteFilePath(), link) ? link : QString();
}

QString FileActions::createEmptyZip(const QString &folder) {
    if (!Remote::answers(folder))
        return {};
    const QString path = uniquePath(folder, tr("New Compressed (zipped) Folder"), ".zip");
    QFile zip(path);
    if (!zip.open(QIODevice::NewOnly | QIODevice::WriteOnly))
        return {};
    // An empty archive is its end-of-central-directory record alone.
    QByteArray end("PK\x05\x06", 4);
    end.append(QByteArray(18, '\0'));
    zip.write(end);
    return path;
}

QString FileActions::desktopFolder() const {
    const QString d = QStandardPaths::writableLocation(QStandardPaths::DesktopLocation);
    return QFileInfo(d).isDir() && d != QDir::homePath() ? d : QString();
}

QString FileActions::documentsFolder() const {
    const QString d = QStandardPaths::writableLocation(QStandardPaths::DocumentsLocation);
    return QFileInfo(d).isDir() && d != QDir::homePath() ? d : QString();
}

bool FileActions::share(const QStringList &paths) {
    if (paths.isEmpty() || (m_tools.omarchy.isEmpty() && !m_tools.dryRun))
        return false;
    if (!std::all_of(paths.begin(), paths.end(), Remote::answers))
        return false;
    const QString omarchy = m_tools.dryRun ? QString("omarchy") : m_tools.omarchy;
    QStringList files, folders;
    for (const QString &p : paths)
        (QFileInfo(p).isDir() ? folders : files).append(p);
    bool ok = true;
    if (!files.isEmpty())
        ok = launch(omarchy, QStringList{"share", "file"} + files) && ok;
    if (!folders.isEmpty())
        ok = launch(omarchy, QStringList{"share", "folder"} + folders) && ok;
    return ok;
}

// ---------- Start ----------

QVariantMap FileActions::readStartSettings() const {
    QFile file(m_tools.startSettings);
    if (!file.open(QIODevice::ReadOnly))
        return {};
    return QJsonDocument::fromJson(file.readAll()).object().toVariantMap();
}

QStringList FileActions::startPins() const {
    return readStartSettings().value("start").toMap().value("pinned").toStringList();
}

QString FileActions::execQuote(const QString &word) {
    QString out = word;
    out.replace("\\", "\\\\").replace("\"", "\\\"").replace(QChar(0x60), QStringLiteral("\\\x60")).replace("$", "\\$");
    out.replace("%", "%%");
    return "\"" + out + "\"";
}

QString FileActions::startId(const QString &path) const {
    const QFileInfo info(path);
    // An installed app's own entry is pinned as itself.
    if (info.suffix() == "desktop")
        for (const QString &dir : m_tools.applicationDirs)
            if (QDir(dir).absolutePath() == info.absolutePath())
                return info.fileName();
    const QByteArray hash = QCryptographicHash::hash(info.absoluteFilePath().toUtf8(), QCryptographicHash::Sha1).toHex().left(12);
    return "windows-like-pin-" + QString::fromLatin1(hash) + ".desktop";
}

bool FileActions::isPinnedToStart(const QString &path) const {
    QString id = startId(path);
    id.chop(8);
    return startPins().contains(id);
}

bool FileActions::writeStartPins(const QStringList &pins) {
    QFile in(m_tools.startSettings);
    QJsonObject root;
    if (in.open(QIODevice::ReadOnly))
        root = QJsonDocument::fromJson(in.readAll()).object();
    in.close();
    QJsonObject start = root.value("start").toObject();
    start.insert("pinned", QJsonArray::fromStringList(pins));
    root.insert("start", start);
    QDir().mkpath(QFileInfo(m_tools.startSettings).absolutePath());
    QSaveFile out(m_tools.startSettings);
    if (!out.open(QIODevice::WriteOnly))
        return false;
    out.write(QJsonDocument(root).toJson(QJsonDocument::Indented));
    const bool ok = out.commit();
    if (ok)
        emit startPinsChanged();
    return ok;
}

bool FileActions::setPinnedToStart(const QString &path, bool pinned) {
    if (pinned && !Remote::answers(path))
        return false;
    const QFileInfo info(path);
    const QString file = startId(path);
    QString id = file;
    id.chop(8);
    QStringList pins = startPins();
    const bool own = file.startsWith("windows-like-pin-");
    if (pinned) {
        if (own) {
            // A launcher for it, kept out of the app list (NoDisplay): it is
            // in Start as a pin only.
            const QMimeDatabase db;
            const QString icon = info.isDir() ? QString("folder") : db.mimeTypeForFile(path).iconName();
            const QString exec = info.isDir()
                ? QString("windows-like-settings --file-explorer %1").arg(execQuote(info.absoluteFilePath()))
                : QString("gio open %1").arg(execQuote(info.absoluteFilePath()));
            QDir().mkpath(m_tools.pinDirectory);
            QSaveFile entry(m_tools.pinDirectory + "/" + file);
            if (!entry.open(QIODevice::WriteOnly))
                return false;
            // A shortcut starts what it is for, with its name and icon.
            if (const DesktopEntry::Shown shown = DesktopEntry::shown(info); !shown.label.isEmpty()) {
                const QString url = DesktopEntry::webAddress(DesktopEntry::read(path).url);
                entry.write(("[Desktop Entry]\nType=Application\n" + DesktopEntry::line("Name", shown.label) + DesktopEntry::line("Icon", shown.icon)
                             + DesktopEntry::line("Exec", url.isEmpty() ? "gio launch " + execQuote(info.absoluteFilePath()) : "xdg-open " + execQuote(url))
                             + "NoDisplay=true\n" + DesktopEntry::line("X-WindowsLike-Pinned", info.absoluteFilePath())).toUtf8());
            } else
            entry.write(QString("[Desktop Entry]\nType=Application\nName=%1\nIcon=%2\nExec=%3\nNoDisplay=true\n"
                                "X-WindowsLike-Pinned=%4\n")
                            .arg(info.isDir() || info.completeBaseName().isEmpty() ? info.fileName() : info.completeBaseName(),
                                 icon, exec, info.absoluteFilePath())
                            .toUtf8());
            if (!entry.commit())
                return false;
            m_entriesRead = false;
        }
        if (!pins.contains(id))
            pins.append(id);
    } else {
        pins.removeAll(id);
        if (own)
            QFile::remove(m_tools.pinDirectory + "/" + file);
    }
    return writeStartPins(pins);
}

// ---------- Favorites ----------

QStringList FileActions::favorites() const {
    if (m_tools.settingsFile.isEmpty())
        return {};
    QSettings settings(m_tools.settingsFile, QSettings::IniFormat);
    QStringList list = settings.value("home/favorites").toStringList();
    list.erase(std::remove_if(list.begin(), list.end(), [](const QString &p) { return Remote::answers(p) && !QFileInfo::exists(p); }), list.end());
    return list;
}

void FileActions::setFavorite(const QString &path, bool favorite) {
    if (m_tools.settingsFile.isEmpty())
        return;
    QSettings settings(m_tools.settingsFile, QSettings::IniFormat);
    QStringList list = settings.value("home/favorites").toStringList();
    list.removeAll(path);
    if (favorite)
        list.prepend(path);
    settings.setValue("home/favorites", list);
    emit favoritesChanged();
}

bool FileActions::openSettings(const QString &page) {
    const QString app = m_tools.settingsApp.isEmpty() ? QString("windows-like-settings") : m_tools.settingsApp;
    return launch(app, {"--page", page});
}
