#include "appsmodels.h"
#include "appsparse.h"

#include <QDateTime>
#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QFileInfo>
#include <QIcon>
#include <QLocale>
#include <QProcess>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUrl>

namespace {

QString readText(const QString &path, qint64 tail = 0) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return QString();
    if (tail > 0 && file.size() > tail) {
        file.seek(file.size() - tail);
        file.readLine(); // the rest of a line cut in two
    }
    return QString::fromUtf8(file.readAll());
}

bool writeText(const QString &path, const QString &text) {
    QDir().mkpath(QFileInfo(path).absolutePath());
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly))
        return false;
    file.write(text.toUtf8());
    return file.commit();
}

// A copy beside the file, as Omarchy keeps them: <file>.bak.<seconds>.
void backup(const QString &path) {
    if (QFileInfo::exists(path))
        QFile::copy(path, path + ".bak." + QString::number(QDateTime::currentSecsSinceEpoch()));
}

QString home() { return QDir::homePath(); }

QString configHome() {
    const QString xdg = qEnvironmentVariable("XDG_CONFIG_HOME");
    return xdg.isEmpty() ? home() + "/.config" : xdg;
}

QStringList desktops() {
    return qEnvironmentVariable("XDG_CURRENT_DESKTOP", "Hyprland").split(':', Qt::SkipEmptyParts);
}

// Whether an entry is for this desktop (OnlyShowIn / NotShowIn).
bool forThisDesktop(const QVariantMap &entry) {
    const QStringList here = desktops();
    const QStringList only = entry.value("OnlyShowIn").toString().split(';', Qt::SkipEmptyParts);
    const QStringList not_ = entry.value("NotShowIn").toString().split(';', Qt::SkipEmptyParts);
    for (const QString &d : not_)
        if (here.contains(d, Qt::CaseInsensitive))
            return false;
    if (only.isEmpty())
        return true;
    for (const QString &d : only)
        if (here.contains(d, Qt::CaseInsensitive))
            return true;
    return false;
}

bool isTrue(const QVariant &value) { return value.toString().trimmed().toLower() == "true"; }

// "/opt/app/bin/thing --tray" -> "thing".
QString programName(const QString &command) {
    QString first = command.trimmed();
    if (first.startsWith('"'))
        first = first.mid(1, first.indexOf('"', 1) - 1);
    else
        first = first.section(' ', 0, 0);
    return QFileInfo(first).fileName();
}

}

// ---------- Launchers ----------

Launchers::Launchers(bool dryRun, QObject *parent) : QObject(parent), m_dryRun(dryRun) {}

QStringList Launchers::directories() const {
    if (!m_directories.isEmpty())
        return m_directories;
    const QString dataHome = qEnvironmentVariable("XDG_DATA_HOME", home() + "/.local/share");
    QStringList dirs{dataHome + "/applications"};
    for (const QString &dir : qEnvironmentVariable("XDG_DATA_DIRS", "/usr/local/share:/usr/share").split(':', Qt::SkipEmptyParts))
        dirs.append(dir + "/applications");
    dirs.removeDuplicates();
    return dirs;
}

QVariantList Launchers::scan() const {
    QVariantList out;
    QStringList seen;
    const QString locale = QLocale().name();
    const QStringList dirs = directories();
    for (int d = 0; d < dirs.size(); ++d) {
        const QString dir = QDir(dirs[d]).absolutePath();
        QStringList files;
        QDirIterator it(dir, {"*.desktop"}, QDir::Files, QDirIterator::Subdirectories | QDirIterator::FollowSymlinks);
        while (it.hasNext())
            files.append(it.next());
        files.sort();
        for (const QString &file : files) {
            QString id = file.mid(dir.size() + 1);
            id.replace('/', '-');
            if (seen.contains(id))
                continue;
            seen.append(id); // a hidden one hides the ones under it too
            const QVariantMap entry = AppsParse::desktopEntry(readText(file), locale);
            if (entry.value("Type").toString() != "Application" || isTrue(entry.value("NoDisplay"))
                || isTrue(entry.value("Hidden")) || !forThisDesktop(entry) || entry.value("Name").toString().isEmpty())
                continue;
            const QString tryExec = entry.value("TryExec").toString();
            if (!tryExec.isEmpty() && !QFileInfo(tryExec).isExecutable() && QStandardPaths::findExecutable(tryExec).isEmpty())
                continue;
            const QString exec = entry.value("Exec").toString();
            const QString program = entry.value("X-Windows-Like-Program").toString();
            const QFileInfo info(file);
            out.append(QVariantMap{
                {"id", id.chopped(8)}, {"name", entry.value("Name").toString()}, {"comment", entry.value("Comment").toString()},
                {"genericName", entry.value("GenericName").toString()}, {"icon", entry.value("Icon").toString()}, {"exec", exec},
                {"file", file}, {"folder", info.absolutePath()}, {"user", d == 0},
                {"kind", program.isEmpty() ? AppsParse::launcherKind(exec) : QStringLiteral("windows")},
                {"program", program}, {"url", AppsParse::webappUrl(exec)},
                {"categories", entry.value("Categories").toString()},
                {"mimeTypes", entry.value("MimeType").toString().split(';', Qt::SkipEmptyParts)},
                {"package", QString()}, {"version", QString()}, {"description", QString()}, {"size", -1},
                {"installed", (info.birthTime().isValid() ? info.birthTime() : info.lastModified()).toSecsSinceEpoch()}});
        }
    }
    return out;
}

void Launchers::refresh() {
    if (m_dryRun || m_loading)
        return;
    m_apps = scan();
    m_loading = true;
    emit changed();
    askPacman();
}

// Which package each entry came from, then that package's size, version and
// install date: two pacman calls for them all.
void Launchers::askPacman() {
    QStringList files;
    for (const QVariant &app : m_apps)
        if (!app.toMap().value("user").toBool())
            files.append(app.toMap().value("file").toString());
    auto finish = [this] {
        m_loading = false;
        emit changed();
    };
    if (files.isEmpty() || QStandardPaths::findExecutable("pacman").isEmpty()) {
        finish();
        return;
    }
    auto *owners = new QProcess(this);
    QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
    env.insert("LC_ALL", "C");
    owners->setProcessEnvironment(env);
    connect(owners, &QProcess::finished, this, [this, owners, env, finish] {
        const QVariantMap owned = AppsParse::pacmanOwners(QString::fromUtf8(owners->readAllStandardOutput()));
        owners->deleteLater();
        QStringList packages;
        for (const QVariant &p : owned)
            if (!packages.contains(p.toString()))
                packages.append(p.toString());
        if (packages.isEmpty()) {
            finish();
            return;
        }
        auto *info = new QProcess(this);
        info->setProcessEnvironment(env);
        connect(info, &QProcess::finished, this, [this, info, owned, finish] {
            const QVariantMap packages = AppsParse::pacmanInfo(QString::fromUtf8(info->readAllStandardOutput()));
            info->deleteLater();
            for (QVariant &item : m_apps) {
                QVariantMap app = item.toMap();
                const QString package = owned.value(app.value("file").toString()).toString();
                if (package.isEmpty())
                    continue;
                const QVariantMap p = packages.value(package).toMap();
                app["package"] = package;
                app["version"] = p.value("version").toString();
                app["description"] = p.value("description").toString();
                app["size"] = p.value("size");
                if (p.value("installed").toLongLong() > 0)
                    app["installed"] = p.value("installed");
                item = app;
            }
            finish();
        });
        info->start("pacman", QStringList{"-Qi"} + packages);
    });
    owners->start("pacman", QStringList{"-Qo"} + files);
}

// ---------- StartupApps ----------

StartupApps::StartupApps(bool dryRun, QObject *parent) : QObject(parent), m_dryRun(dryRun) {
    m_lua = configHome() + "/hypr/autostart.lua";
    m_userDir = configHome() + "/autostart";
    for (const QString &dir : qEnvironmentVariable("XDG_CONFIG_DIRS", "/etc/xdg").split(':', Qt::SkipEmptyParts))
        m_systemDirs.append(dir + "/autostart");
}

void StartupApps::setPaths(const QString &autostartLua, const QString &userAutostart, const QStringList &systemAutostart) {
    m_lua = autostartLua;
    m_userDir = userAutostart;
    m_systemDirs = systemAutostart;
}

QVariantList StartupApps::fileItems() const {
    QVariantList out;
    const QString locale = QLocale().name();
    for (const QVariant &v : AppsParse::launchOnStart(readText(m_lua))) {
        const QVariantMap line = v.toMap();
        const QString command = line.value("command").toString();
        out.append(QVariantMap{{"key", "lua:" + QString::number(line.value("line").toInt())},
                               {"source", "hyprland"}, {"name", programName(command)}, {"command", command},
                               {"icon", programName(command)}, {"enabled", line.value("enabled")}, {"canToggle", true}});
    }

    // XDG autostart: a file in the user's folder replaces one of the same
    // name in the system's.
    QStringList names;
    for (const QString &dir : QStringList{m_userDir} + m_systemDirs)
        for (const QString &name : QDir(dir).entryList({"*.desktop"}, QDir::Files))
            if (!names.contains(name))
                names.append(name);
    names.sort(Qt::CaseInsensitive);
    for (const QString &name : names) {
        QVariantMap system;
        for (const QString &dir : m_systemDirs) {
            if (QFileInfo::exists(dir + "/" + name)) {
                system = AppsParse::desktopEntry(readText(dir + "/" + name), locale);
                break;
            }
        }
        const bool hasUser = QFileInfo::exists(m_userDir + "/" + name);
        const QVariantMap user = hasUser ? AppsParse::desktopEntry(readText(m_userDir + "/" + name), locale) : QVariantMap();
        // A copy with no Exec only hides the system's (Hidden=true).
        const bool stub = hasUser && user.value("Exec").toString().isEmpty();
        const QVariantMap shown = hasUser && !stub ? user : system;
        if (shown.isEmpty())
            continue;
        const QVariantMap effective = hasUser ? user : system;
        if (!forThisDesktop(shown))
            continue;
        // A copy with no Exec starts nothing, whatever else it says.
        const bool enabled = !stub && !isTrue(effective.value("Hidden"))
                             && effective.value("X-GNOME-Autostart-enabled", "true").toString().toLower() != "false";
        out.append(QVariantMap{{"key", "xdg:" + name}, {"source", hasUser && !stub ? "user" : "system"},
                               {"name", shown.value("Name").toString().isEmpty() ? name.chopped(8) : shown.value("Name").toString()},
                               {"command", shown.value("Exec").toString()}, {"comment", shown.value("Comment").toString()},
                               {"icon", shown.value("Icon").toString()}, {"enabled", enabled}, {"canToggle", true}});
    }
    return out;
}

void StartupApps::refresh() {
    if (m_dryRun)
        return;
    m_items = fileItems() + m_services;
    emit changed();

    // The user's systemd services that start with the session: read only.
    auto *list = new QProcess(this);
    connect(list, &QProcess::finished, this, [this, list] {
        QStringList units;
        for (const QString &line : QString::fromUtf8(list->readAllStandardOutput()).split('\n'))
            if (line.trimmed().endsWith("enabled") || line.contains(" enabled "))
                units.append(line.simplified().section(' ', 0, 0));
        list->deleteLater();
        if (units.isEmpty())
            return;
        auto *show = new QProcess(this);
        connect(show, &QProcess::finished, this, [this, show] {
            QVariantList services;
            QVariantMap current;
            auto flush = [&] {
                if (!current.isEmpty())
                    services.append(QVariantMap{{"key", "systemd:" + current.value("Id").toString()}, {"source", "systemd"},
                                                {"name", current.value("Description").toString().isEmpty() ? current.value("Id") : current.value("Description")},
                                                {"command", current.value("Id")}, {"icon", QString()},
                                                {"running", current.value("ActiveState").toString() == "active"},
                                                {"enabled", true}, {"canToggle", false}});
                current.clear();
            };
            for (const QString &line : QString::fromUtf8(show->readAllStandardOutput()).split('\n')) {
                if (line.trimmed().isEmpty()) {
                    flush();
                    continue;
                }
                current[line.section('=', 0, 0)] = line.section('=', 1);
            }
            flush();
            show->deleteLater();
            m_services = services;
            m_items = fileItems() + m_services;
            emit changed();
        });
        show->start("systemctl", QStringList{"--user", "show", "-p", "Id,Description,ActiveState"} + units);
    });
    list->start("systemctl", {"--user", "list-unit-files", "--state=enabled", "--type=service", "--no-legend", "--no-pager"});
}

bool StartupApps::setEnabled(const QString &key, bool enabled) {
    if (m_dryRun)
        return true;
    bool ok = false;
    if (key.startsWith("lua:")) {
        const QString text = readText(m_lua);
        const QString changed = AppsParse::setLaunchOnStart(text, key.mid(4).toInt(), enabled);
        if (!changed.isEmpty()) {
            ok = changed == text;
            if (!ok) {
                backup(m_lua);
                ok = writeText(m_lua, changed);
            }
        }
    } else if (key.startsWith("xdg:")) {
        const QString name = key.mid(4);
        if (name.contains('/'))
            return false;
        const QString path = m_userDir + "/" + name;
        const bool hasUser = QFileInfo::exists(path);
        const QString text = hasUser ? readText(path) : QString();
        const bool stub = hasUser && AppsParse::desktopEntry(text).value("Exec").toString().isEmpty();
        if (enabled) {
            if (stub) {
                // Only hid the system's entry: without it, that one starts again.
                backup(path);
                ok = QFile::remove(path);
            } else if (hasUser) {
                QString changed = AppsParse::setDesktopHidden(text, false);
                changed.replace("X-GNOME-Autostart-enabled=false", "X-GNOME-Autostart-enabled=true");
                ok = writeText(path, changed);
            } else {
                ok = true;
            }
        } else {
            ok = writeText(path, hasUser ? AppsParse::setDesktopHidden(text, true) : QString("[Desktop Entry]\nHidden=true\n"));
        }
    }
    // The files only: the services didn't change.
    m_items = fileItems() + m_services;
    emit changed();
    return ok;
}

// ---------- AppsData ----------

AppsData::AppsData(bool dryRun, QObject *parent) : QObject(parent), m_dryRun(dryRun) {}

QVariantList AppsData::updateHistory(int limit) const {
    if (m_dryRun)
        return {};
    // The end of the log is enough for the last few dozen.
    return AppsParse::pacmanLog(readText("/var/log/pacman.log", 6 * 1024 * 1024), limit);
}

QVariantList AppsData::sockets(const QString &ssOutput) const { return AppsParse::sockets(ssOutput); }
QVariantList AppsData::checkupdates(const QString &output) const { return AppsParse::checkupdates(output); }
QVariantMap AppsData::pacmanInfo(const QString &output) const { return AppsParse::pacmanInfo(output); }

QVariantMap AppsData::firewall() const {
    QVariantMap out;
    if (m_dryRun)
        return out;
    out["installed"] = QFileInfo::exists("/usr/bin/ufw");
    bool enabled = false;
    for (const QString &line : readText("/etc/ufw/ufw.conf").split('\n'))
        if (line.trimmed().startsWith("ENABLED="))
            enabled = line.section('=', 1).trimmed().toLower() == "yes";
    out["enabled"] = enabled;
    for (const QString &line : readText("/etc/default/ufw").split('\n')) {
        const QString value = line.section('=', 1).remove('"').trimmed().toLower();
        if (line.startsWith("DEFAULT_INPUT_POLICY="))
            out["incoming"] = value;
        else if (line.startsWith("DEFAULT_OUTPUT_POLICY="))
            out["outgoing"] = value;
    }
    out["rules"] = AppsParse::ufwRules(readText("/etc/ufw/user.rules"), false) + AppsParse::ufwRules(readText("/etc/ufw/user6.rules"), true);
    out["readable"] = QFileInfo("/etc/ufw/user.rules").isReadable();
    return out;
}

QVariantList AppsData::installers() const {
    const QString root = qEnvironmentVariable("OMARCHY_PATH", "/usr/share/omarchy");
    return AppsParse::menuInstallers(readText(root + "/default/omarchy/omarchy-menu.jsonc"));
}

bool AppsData::setPicture(const QString &source) {
    if (m_dryRun)
        return true;
    const QString from = source.startsWith("file:") ? QUrl(source).toLocalFile() : source;
    QFile in(from);
    if (from.isEmpty() || !in.open(QIODevice::ReadOnly))
        return false;
    const QByteArray data = in.readAll();
    const QString face = home() + "/.face";
    backup(face);
    QSaveFile out(face);
    if (!out.open(QIODevice::WriteOnly))
        return false;
    out.write(data);
    return out.commit();
}

QStringList AppsData::cameraUsers() const {
    QStringList names;
    if (m_dryRun)
        return names;
    for (const QString &pid : QDir("/proc").entryList(QDir::Dirs | QDir::NoDotAndDotDot)) {
        bool number = false;
        pid.toInt(&number);
        if (!number)
            continue;
        const QDir fds("/proc/" + pid + "/fd");
        for (const QFileInfo &fd : fds.entryInfoList(QDir::System | QDir::NoDotAndDotDot)) {
            if (fd.symLinkTarget().startsWith("/dev/video")) {
                const QString name = readText("/proc/" + pid + "/comm").trimmed();
                if (!name.isEmpty() && !names.contains(name))
                    names.append(name);
                break;
            }
        }
    }
    return names;
}

bool AppsData::iconExists(const QString &name) const {
    if (name.isEmpty())
        return false;
    if (name.startsWith('/'))
        return QFileInfo::exists(name);
    return QIcon::hasThemeIcon(name) || QFileInfo::exists("/usr/share/pixmaps/" + name + ".png")
           || QFileInfo::exists("/usr/share/pixmaps/" + name + ".svg");
}

QVariantMap AppsData::pam() const {
    const QString sudo = readText("/etc/pam.d/sudo") + readText("/etc/pam.d/system-auth");
    const QString polkit = readText("/etc/pam.d/polkit-1");
    return {{"fingerprint", sudo.contains("pam_fprintd") || polkit.contains("pam_fprintd")},
            {"fido2", sudo.contains("pam_u2f") || polkit.contains("pam_u2f")}};
}
