#include "tmstartup.h"

#include <QCoreApplication>
#include <QDir>
#include <QFileInfo>
#include <QRegularExpression>
#include <QSet>
#include <QStandardPaths>
#include <algorithm>

#include "areas/apps/appsmodels.h"
#include "processes.h"

TmStartup::TmStartup(StartupApps *apps, Processes *processes, QObject *parent)
    : QObject(parent), m_apps(apps), m_processes(processes) {
    connect(m_apps, &StartupApps::changed, this, &TmStartup::rebuild);
    connect(m_processes, &Processes::publishersChanged, this, &TmStartup::rebuild);
    // Running now changes as processes come and go.
    connect(m_processes, &Processes::sampled, this, [this] {
        static int tick = 0;
        if (++tick % 3 == 0)
            rebuild();
    });
    connect(&m_bios, &QProcess::finished, this, [this] {
        m_biosSeconds = parseBios(m_bios.readAllStandardOutput());
        emit biosChanged();
    });
    const QString systemctl = QStandardPaths::findExecutable("systemctl");
    if (!systemctl.isEmpty())
        m_bios.start(systemctl, {"show", "-p", "FirmwareTimestampMonotonic", "-p", "LoaderTimestampMonotonic"});
    rebuild();
}

TmStartup::~TmStartup() {
    if (m_bios.state() != QProcess::NotRunning) {
        m_bios.kill();
        m_bios.waitForFinished(1000);
    }
}

double TmStartup::parseBios(const QByteArray &output) {
    double firmware = -1, loader = -1;
    for (const QByteArray &line : output.split('\n')) {
        if (line.startsWith("FirmwareTimestampMonotonic="))
            firmware = line.mid(27).trimmed().toDouble();
        else if (line.startsWith("LoaderTimestampMonotonic="))
            loader = line.mid(25).trimmed().toDouble();
    }
    // Both count back from the kernel's start: the firmware began further back.
    if (firmware <= 0 || loader < 0 || firmware <= loader)
        return -1;
    return (firmware - loader) / 1e6;
}

void TmStartup::refresh() {
    m_apps->refresh();
}

bool TmStartup::setEnabled(const QString &key, bool enabled) {
    const bool ok = m_apps->setEnabled(key, enabled);
    m_apps->refresh();
    return ok;
}

QString TmStartup::fileOf(const QString &key) const {
    for (const QVariant &v : m_apps->items()) {
        const QVariantMap item = v.toMap();
        if (item.value("key").toString() != key)
            continue;
        if (key.startsWith("lua:"))
            return QDir::homePath() + "/.config/hypr/autostart.lua";
        if (key.startsWith("xdg:")) {
            // Yours first, as it overrides the system's.
            const QString name = key.mid(4);
            QStringList dirs{QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + "/autostart"};
            for (const QString &dir : qEnvironmentVariable("XDG_CONFIG_DIRS", "/etc/xdg").split(':', Qt::SkipEmptyParts))
                dirs.append(dir + "/autostart");
            for (const QString &dir : std::as_const(dirs))
                if (QFileInfo::exists(dir + "/" + name))
                    return dir + "/" + name;
        }
        if (key.startsWith("systemd:")) {
            const QString unit = key.mid(8);
            for (const QString &dir : {QDir::homePath() + "/.config/systemd/user", QString("/etc/systemd/user"), QString("/usr/lib/systemd/user")})
                if (QFileInfo::exists(dir + "/" + unit))
                    return QFileInfo(dir + "/" + unit).canonicalFilePath();
        }
    }
    return {};
}

void TmStartup::properties(const QString &key) {
    const QString path = fileOf(key);
    if (!path.isEmpty())
        QProcess::startDetached(QCoreApplication::applicationFilePath(), {"--info", path});
}

void TmStartup::openLocation(const QString &key) {
    const QString path = fileOf(key);
    if (!path.isEmpty())
        QProcess::startDetached(QCoreApplication::applicationFilePath(), {"--file-explorer", QFileInfo(path).absolutePath()});
}

void TmStartup::rebuild() {
    // What is running now, by program name.
    QSet<QString> running;
    for (const Processes::Process &p : m_processes->processes()) {
        running.insert(p.comm.toLower());
        if (!p.exe.isEmpty())
            running.insert(QFileInfo(p.exe).fileName().toLower());
    }
    const QString needle = m_filter.trimmed().toLower();
    QList<QVariantMap> rows;
    for (const QVariant &v : m_apps->items()) {
        const QVariantMap item = v.toMap();
        const QString key = item.value("key").toString(), command = item.value("command").toString();
        const QString source = item.value("source").toString();
        // The program it runs, past "uwsm-app --", "env A=b" and the like.
        QString program;
        const QStringList words = command.split(' ', Qt::SkipEmptyParts);
        for (const QString &word : words) {
            if (word == "env" || word.contains('=') || word == "uwsm-app" || word == "uwsm" || word == "app" || word == "--"
                || word == "exec" || word == "omarchy-launch-or-focus" || word.startsWith('-'))
                continue;
            program = word;
            break;
        }
        QVariantMap row{{"key", key},
                        {"type", "process"},
                        {"name", item.value("name")},
                        {"icon", item.value("icon")},
                        {"command", command},
                        {"description", item.value("comment")},
                        {"enabled", item.value("enabled")},
                        {"canToggle", item.value("canToggle")},
                        {"status", item.value("enabled").toBool() ? tr("Enabled") : tr("Disabled")},
                        {"startupType", source == "hyprland" ? tr("Hyprland autostart")
                                        : source == "systemd" ? tr("systemd service")
                                        : source == "user" ? tr("Autostart (yours)") : tr("Autostart")}};
        const QString name = QFileInfo(program).fileName().toLower();
        const bool isRunning = source == "systemd" ? item.value("running").toBool() : !name.isEmpty() && running.contains(name.left(15));
        row["runningNow"] = isRunning ? tr("Running") : QString();
        row["publisher"] = source == "systemd" ? QString() : m_processes->publisherOf(program);
        if (!needle.isEmpty() && !row.value("name").toString().toLower().contains(needle) && !command.toLower().contains(needle)
            && !row.value("publisher").toString().toLower().contains(needle))
            continue;
        rows.append(row);
    }
    const QString key = m_sortKey;
    std::stable_sort(rows.begin(), rows.end(), [&](const QVariantMap &a, const QVariantMap &b) {
        const int c = QString::localeAwareCompare(a.value(key).toString().toLower(), b.value(key).toString().toLower());
        if (c != 0)
            return m_sortDescending ? c > 0 : c < 0;
        return QString::localeAwareCompare(a.value("name").toString().toLower(), b.value("name").toString().toLower()) < 0;
    });
    m_model.setRows(rows);
}

void TmStartup::setSortKey(const QString &key) {
    if (key == m_sortKey)
        return;
    m_sortKey = key;
    rebuild();
    emit viewChanged();
}

void TmStartup::setSortDescending(bool descending) {
    if (descending == m_sortDescending)
        return;
    m_sortDescending = descending;
    rebuild();
    emit viewChanged();
}

void TmStartup::setFilter(const QString &filter) {
    if (filter == m_filter)
        return;
    m_filter = filter;
    rebuild();
    emit viewChanged();
}
