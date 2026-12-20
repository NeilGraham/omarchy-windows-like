#include "processes.h"
#include "filemanager.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocale>
#include <QStandardPaths>
#include <algorithm>
#include <cerrno>
#include <csignal>
#include <dirent.h>
#include <pwd.h>
#include <sys/stat.h>
#include <unistd.h>

#include "procfs.h"

// Processes whose children stand on their own: what starts a session and
// everything in it, rather than an app with its helpers.
static bool startsOthers(const Processes::Process &p) {
    static const QSet<QString> names{"systemd", "Hyprland", "hyprland", "start-hyprland", "uwsm", "sddm",
                                     "sddm-helper", "login", "greetd", "ly-dm", "gdm", "gdm-session-wor"};
    return p.pid == 1 || names.contains(p.comm);
}

Processes::Tools Processes::defaultTools() {
    Tools t;
    if (!qEnvironmentVariableIsEmpty("HYPRLAND_INSTANCE_SIGNATURE"))
        t.hyprctl = QStandardPaths::findExecutable("hyprctl");
    t.applicationDirs = QStandardPaths::standardLocations(QStandardPaths::ApplicationsLocation);
    t.pkexec = QStandardPaths::findExecutable("pkexec");
    // "Open file location": File Explorer while it is picked to open folders.
    t.opener = FileManagerService::folderOpener(FileManagerService::fileManager(), QCoreApplication::applicationFilePath(),
                                                !QStandardPaths::findExecutable("uwsm-app").isEmpty());
    return t;
}

Processes::Processes(const Tools &tools, QObject *parent) : QObject(parent), m_tools(tools), m_uid(int(::getuid())) {
    m_pageSize = ::sysconf(_SC_PAGESIZE);
    m_apps = readApplications(m_tools.applicationDirs);

    m_clientsTimeout.setSingleShot(true);
    m_clientsTimeout.setInterval(1500);
    connect(&m_clientsTimeout, &QTimer::timeout, &m_clients, &QProcess::kill);
    connect(&m_clients, &QProcess::errorOccurred, this, [this] { m_clientsTimeout.stop(); });
    connect(&m_clients, &QProcess::finished, this, [this](int code, QProcess::ExitStatus status) {
        m_clientsTimeout.stop();
        const QByteArray out = m_clients.readAllStandardOutput();
        if (code == 0 && status == QProcess::NormalExit)
            setWindows(parseClients(out));
    });

    connect(&m_timer, &QTimer::timeout, this, &Processes::sample);
    if (m_tools.interval > 0) {
        m_timer.start(m_tools.interval);
        askWindows();
        sample();
    }
}

Processes::~Processes() {
    if (m_clients.state() != QProcess::NotRunning) {
        m_clients.kill();
        m_clients.waitForFinished(1000);
    }
}

void Processes::askWindows() {
    if (m_tools.hyprctl.isEmpty() || m_clients.state() != QProcess::NotRunning)
        return;
    m_clients.start(m_tools.hyprctl, {"-j", "clients"});
    m_clientsTimeout.start();
}

void Processes::setWindows(const QList<Window> &windows) {
    m_windows = windows;
    rebuild();
}

QList<Processes::Window> Processes::parseClients(const QByteArray &json) {
    QList<Window> out;
    const QJsonArray clients = QJsonDocument::fromJson(json).array();
    for (const auto &value : clients) {
        const QJsonObject c = value.toObject();
        Window w;
        w.pid = c.value("pid").toInt();
        w.appClass = c.value("class").toString();
        if (w.appClass.isEmpty())
            w.appClass = c.value("initialClass").toString();
        w.title = c.value("title").toString();
        w.address = c.value("address").toString();
        if (w.pid > 0 && c.value("mapped").toBool(true))
            out.append(w);
    }
    return out;
}

QString Processes::displayName(const QString &comm, const QByteArray &cmdline) {
    const qsizetype end = cmdline.indexOf('\0');
    QString program = QString::fromUtf8(end < 0 ? cmdline : cmdline.left(end));
    program = program.mid(program.lastIndexOf('/') + 1);
    // The kernel keeps 15 letters of the name: take the rest from the command
    // line when that is what it was cut from.
    if (comm.size() == 15 && program.size() > 15 && program.startsWith(comm))
        return program;
    return comm;
}

QString Processes::commandLine(const QByteArray &cmdline) {
    QByteArray line = cmdline;
    while (line.endsWith('\0'))
        line.chop(1);
    line.replace('\0', ' ');
    return QString::fromUtf8(line);
}

QHash<QString, Processes::App> Processes::readApplications(const QStringList &dirs) {
    // Strong names first (the id, StartupWMClass), then the weaker ones, so a
    // program that several entries run is never taken for one of them.
    QHash<QString, App> strong, weak;
    for (const QString &dir : dirs) {
        const QFileInfoList files = QDir(dir).entryInfoList({"*.desktop"}, QDir::Files);
        for (const QFileInfo &info : files) {
            QFile file(info.filePath());
            if (!file.open(QIODevice::ReadOnly))
                continue;
            QString name, icon, wmClass, exec;
            bool entry = false;
            while (!file.atEnd()) {
                const QString line = QString::fromUtf8(file.readLine()).trimmed();
                if (line.startsWith('[')) {
                    entry = line == "[Desktop Entry]";
                    continue;
                }
                const qsizetype eq = line.indexOf('=');
                if (!entry || eq < 0)
                    continue;
                const QString key = line.left(eq).trimmed(), value = line.mid(eq + 1).trimmed();
                if (key == "Name")
                    name = value;
                else if (key == "Icon")
                    icon = value;
                else if (key == "StartupWMClass")
                    wmClass = value;
                else if (key == "Exec")
                    exec = value;
            }
            if (name.isEmpty())
                continue;
            const App app{name, icon};
            const QString id = info.completeBaseName().toLower();
            const auto add = [&](QHash<QString, App> &to, const QString &key) {
                if (!key.isEmpty() && !to.contains(key))
                    to.insert(key, app);
            };
            add(strong, id);
            add(strong, wmClass.toLower());
            add(weak, id.mid(id.lastIndexOf('.') + 1));
            // The program run, past "env VAR=value".
            const QStringList words = exec.split(' ', Qt::SkipEmptyParts);
            for (const QString &word : words) {
                if (word == "env" || word.contains('='))
                    continue;
                add(weak, word.mid(word.lastIndexOf('/') + 1).toLower());
                break;
            }
        }
    }
    for (auto it = weak.constBegin(); it != weak.constEnd(); ++it)
        if (!strong.contains(it.key()))
            strong.insert(it.key(), it.value());
    return strong;
}

Processes::App Processes::appFor(const QHash<QString, App> &apps, const QString &appClass) {
    const QString key = appClass.toLower();
    if (apps.contains(key))
        return apps.value(key);
    return apps.value(key.mid(key.lastIndexOf('.') + 1));
}

QList<Processes::Group> Processes::groupProcesses(const QHash<int, Process> &all, const QList<Window> &windows, int uid) {
    QHash<int, QString> owners;  // pid with a window -> its first window's class
    for (const Window &w : windows)
        if (all.contains(w.pid) && !owners.contains(w.pid))
            owners.insert(w.pid, w.appClass);

    // A process belongs to the nearest app above it, or else to the topmost
    // process below whatever starts the session.
    QHash<int, int> roots;
    const std::function<int(int, int)> rootOf = [&](int pid, int depth) -> int {
        if (roots.contains(pid))
            return roots.value(pid);
        int root = pid;
        if (!owners.contains(pid) && depth < 64) {
            const auto parent = all.constFind(all.value(pid).ppid);
            if (parent != all.constEnd() && !parent->kernel && !startsOthers(*parent) && parent->pid != pid)
                root = rootOf(parent->pid, depth + 1);
        }
        roots.insert(pid, root);
        return root;
    };

    QHash<int, Group> groups;
    Group kernel;
    kernel.root = 2;
    kernel.section = "system";
    QList<int> pids = all.keys();
    std::sort(pids.begin(), pids.end());
    for (int pid : pids) {
        const Process &p = all[pid];
        if (p.kernel) {
            // kthreadd first, as the root.
            if (pid == 2)
                kernel.pids.prepend(pid);
            else
                kernel.pids.append(pid);
            continue;
        }
        const int root = rootOf(pid, 0);
        Group &g = groups[root];
        if (g.root == 0) {
            g.root = root;
            g.appClass = owners.value(root);
            g.section = owners.contains(root) ? "apps" : all.value(root).uid == uid ? "background" : "system";
        }
        if (pid == root)
            g.pids.prepend(pid);
        else
            g.pids.append(pid);
    }
    QList<Group> out = groups.values();
    if (!kernel.pids.isEmpty()) {
        kernel.root = kernel.pids.first();
        out.append(kernel);
    }
    std::sort(out.begin(), out.end(), [](const Group &a, const Group &b) { return a.root < b.root; });
    return out;
}

QString Processes::percentText(double percent) {
    if (percent < 0.05)
        return "0%";
    return QLocale().toString(percent, 'f', 1) + "%";
}

QString Processes::memoryText(double bytes) {
    // Always MB, as Windows' Memory column, so the column reads down.
    return QLocale().toString(bytes / (1024.0 * 1024.0), 'f', 1) + " MB";
}

static QString diskText(double rate) {
    return rate < 0.05 * 1024 * 1024 ? QString("0 MB/s") : ProcFs::formatRate(rate);
}

void Processes::sample() {
    const QByteArray root = m_tools.proc.toLocal8Bit();
    const ProcFs::Stat stat = ProcFs::parseStat(ProcFs::read(root + "/stat"));
    const quint64 totalDelta = m_lastTotal > 0 && stat.all.total > m_lastTotal ? stat.all.total - m_lastTotal : 0;
    m_lastTotal = stat.all.total;
    const double seconds = m_clock.isValid() ? m_clock.restart() / 1000.0 : 0;
    if (!m_clock.isValid())
        m_clock.start();

    QHash<int, Process> next;
    next.reserve(m_processes.size() + 16);
    int threads = 0;
    if (DIR *dir = ::opendir(root.constData())) {
        while (const dirent *entry = ::readdir(dir)) {
            if (entry->d_name[0] < '0' || entry->d_name[0] > '9')
                continue;
            const QByteArray base = root + "/" + entry->d_name;
            const ProcFs::PidStat s = ProcFs::parsePidStat(ProcFs::read(base + "/stat", 4096));
            if (!s.valid)
                continue;
            Process p;
            const auto old = m_processes.constFind(s.pid);
            const bool known = old != m_processes.constEnd() && old->startTime == s.startTime;
            if (known) {
                p = *old;
            } else {
                p.pid = s.pid;
                p.startTime = s.startTime;
                p.kernel = s.kernel;
                struct stat info;
                if (::stat(base.constData(), &info) == 0)
                    p.uid = int(info.st_uid);
                if (!m_users.contains(p.uid)) {
                    const passwd *pw = ::getpwuid(uid_t(p.uid));
                    m_users.insert(p.uid, pw ? QString::fromLocal8Bit(pw->pw_name) : QString::number(p.uid));
                }
                p.user = m_users.value(p.uid);
            }
            // A program may become another (exec) and keep its number: the
            // name is asked again whenever the kernel's name for it changes.
            if (!known || p.comm != s.comm) {
                p.comm = s.comm;
                const QByteArray cmdline = p.kernel ? QByteArray() : ProcFs::read(base + "/cmdline", 4096);
                p.name = displayName(s.comm, cmdline);
                p.command = commandLine(cmdline);
            }
            p.ppid = s.ppid;
            p.state = s.state;
            p.threads = s.threads;
            p.cpu = known && totalDelta > 0 && s.ticks >= p.ticks ? 100.0 * double(s.ticks - p.ticks) / double(totalDelta) : 0;
            p.ticks = s.ticks;
            if (!p.kernel) {
                const QList<QByteArray> statm = ProcFs::read(base + "/statm", 256).split(' ');
                if (statm.size() > 2)
                    p.memory = double(qMax<qint64>(0, statm.at(1).toLongLong() - statm.at(2).toLongLong())) * double(m_pageSize);
                // Only readable for one's own processes.
                if (p.uid == m_uid || m_uid == 0) {
                    const QByteArray io = ProcFs::read(base + "/io", 512);
                    const qsizetype r = io.indexOf("read_bytes:"), w = io.indexOf("\nwrite_bytes:");
                    if (r >= 0 && w >= 0) {
                        const quint64 bytes = io.mid(r + 11, io.indexOf('\n', r) - r - 11).trimmed().toULongLong()
                                            + io.mid(w + 13, io.indexOf('\n', w + 1) - w - 13).trimmed().toULongLong();
                        p.disk = known && p.ioKnown && seconds > 0 && bytes >= p.io ? double(bytes - p.io) / seconds : 0;
                        p.io = bytes;
                        p.ioKnown = true;
                    }
                }
            }
            threads += p.threads;
            next.insert(p.pid, p);
        }
        ::closedir(dir);
    }
    m_processes = next;
    m_processCount = next.size();
    m_threadCount = threads;

    // The windows every other time: they change less often than the numbers.
    if (m_tick++ % 2 == 0)
        askWindows();
    rebuild();
    emit sampled();
}

static QString statusText(char state) {
    switch (state) {
    case 'T':
    case 't':
        return QCoreApplication::translate("Processes", "Suspended");
    case 'Z':
    case 'X':
        return QCoreApplication::translate("Processes", "Ended");
    default:
        return QCoreApplication::translate("Processes", "Running");
    }
}

QVariantMap Processes::processRow(const Process &p, const QString &key) const {
    return {
        {"key", key},
        {"pid", p.pid},
        {"ppid", p.ppid},
        {"pids", QVariantList{p.pid}},
        {"name", p.name},
        {"status", statusText(p.state)},
        {"suspended", p.state == 'T' || p.state == 't'},
        {"user", p.user},
        {"cpu", p.cpu},
        {"cpuText", percentText(p.cpu)},
        {"memory", p.memory},
        {"memoryText", memoryText(p.memory)},
        {"disk", p.disk},
        {"diskText", diskText(p.disk)},
        {"threads", p.threads},
        {"command", p.command},
        // What ends the session, or the system, with it.
        {"critical", p.pid == 1 || p.kernel || startsOthers(p) || p.uid != m_uid},
    };
}

// Rows by a column, either way; names without regard to case, and the same
// order every time for rows that tie.
static void sortRows(QList<QVariantMap> &rows, const QString &key, bool descending) {
    const bool text = key == "name" || key == "status" || key == "user" || key == "command";
    std::stable_sort(rows.begin(), rows.end(), [&](const QVariantMap &a, const QVariantMap &b) {
        if (text) {
            const int c = QString::localeAwareCompare(a.value(key).toString().toLower(), b.value(key).toString().toLower());
            if (c != 0)
                return descending ? c > 0 : c < 0;
        } else {
            const double x = a.value(key).toDouble(), y = b.value(key).toDouble();
            if (x != y)
                return descending ? x > y : x < y;
        }
        return a.value("pid").toInt() < b.value("pid").toInt();
    });
}

void Processes::rebuild() {
    const QString needle = m_filter.trimmed().toLower();
    const auto matches = [&](const Process &p) {
        return needle.isEmpty() || p.name.toLower().contains(needle) || p.command.toLower().contains(needle)
            || QString::number(p.pid) == needle;
    };

    // Processes: sections, the groups in each, and an open group's processes.
    QHash<int, Window> windowOf;
    for (const Window &w : m_windows)
        if (!windowOf.contains(w.pid))
            windowOf.insert(w.pid, w);

    QHash<QString, QList<QVariantMap>> sections;
    QHash<int, QList<QVariantMap>> children;
    const QList<Group> groups = groupProcesses(m_processes, m_windows, m_uid);
    for (const Group &g : groups) {
        const Process &root = m_processes[g.root];
        QVariantMap row = processRow(root, QString("g:%1").arg(g.root));
        QString name = root.name, icon;
        if (g.section == "apps") {
            const App app = appFor(m_apps, g.appClass);
            name = !app.name.isEmpty() ? app.name : !g.appClass.isEmpty() ? g.appClass : root.name;
            icon = !app.icon.isEmpty() ? app.icon : g.appClass.toLower();
        } else if (root.kernel) {
            name = tr("Linux kernel");
        }
        bool found = needle.isEmpty() || name.toLower().contains(needle);
        double cpu = 0, memory = 0, disk = 0;
        bool suspended = !g.pids.isEmpty();
        QVariantList pids;
        QList<QVariantMap> members;
        for (int pid : g.pids) {
            const Process &p = m_processes[pid];
            cpu += p.cpu;
            memory += p.memory;
            disk += p.disk;
            suspended = suspended && (p.state == 'T' || p.state == 't');
            pids.append(pid);
            found = found || matches(p);
            if (root.kernel || g.pids.size() < 2)
                continue;
            QVariantMap child = processRow(p, QString("p:%1").arg(pid));
            child["type"] = "process";
            child["section"] = g.section;
            // An app's window is listed by its title, as Windows lists them.
            if (windowOf.contains(pid) && !windowOf[pid].title.isEmpty()) {
                child["name"] = windowOf[pid].title;
                child["address"] = windowOf[pid].address;
            }
            members.append(child);
        }
        if (!found)
            continue;
        row["type"] = "group";
        row["section"] = g.section;
        row["name"] = name;
        row["icon"] = icon;
        row["count"] = int(g.pids.size());
        row["pids"] = pids;
        row["cpu"] = cpu;
        row["cpuText"] = percentText(cpu);
        row["memory"] = memory;
        row["memoryText"] = memoryText(memory);
        row["disk"] = disk;
        row["diskText"] = diskText(disk);
        row["suspended"] = suspended;
        row["status"] = suspended ? statusText('T') : QString();
        row["expandable"] = !members.isEmpty();
        row["expanded"] = !members.isEmpty() && m_expanded.contains(g.root);
        row["address"] = windowOf.value(g.root).address;
        row["critical"] = row.value("critical").toBool() || g.section == "system";
        sections[g.section].append(row);
        if (row.value("expanded").toBool())
            children.insert(g.root, members);
    }

    QList<QVariantMap> rows;
    const QList<QPair<QString, QString>> order{{"apps", tr("Apps")},
                                               {"background", tr("Background processes")},
                                               {"system", tr("System processes")}};
    for (const auto &section : order) {
        QList<QVariantMap> list = sections.value(section.first);
        if (list.isEmpty())
            continue;
        sortRows(list, m_sortKey, m_sortDescending);
        rows.append({{"key", "s:" + section.first}, {"type", "section"}, {"name", section.second}, {"count", int(list.size())}});
        for (const QVariantMap &row : list) {
            rows.append(row);
            QList<QVariantMap> members = children.value(row.value("pid").toInt());
            sortRows(members, m_sortKey, m_sortDescending);
            rows.append(members);
        }
    }
    m_grouped.setRows(rows);

    // Details: every process, and the kernel's threads as one.
    QList<QVariantMap> all;
    Process kernel;
    for (const Process &p : std::as_const(m_processes)) {
        if (p.kernel) {
            if (kernel.pid == 0 || p.pid == 2) {
                kernel.pid = p.pid;
                kernel.uid = p.uid;
                kernel.user = p.user;
                kernel.state = p.state;
            }
            kernel.kernel = true;
            kernel.cpu += p.cpu;
            kernel.threads += p.threads;
            continue;
        }
        if (matches(p))
            all.append(processRow(p, QString("d:%1").arg(p.pid)));
    }
    if (kernel.kernel) {
        kernel.name = tr("Linux kernel");
        if (matches(kernel))
            all.append(processRow(kernel, QString("d:%1").arg(kernel.pid)));
    }
    sortRows(all, m_detailsSortKey, m_detailsSortDescending);
    m_details.setRows(all);
}

void Processes::setSortKey(const QString &key) {
    if (key == m_sortKey)
        return;
    m_sortKey = key;
    rebuild();
    emit viewChanged();
}

void Processes::setSortDescending(bool descending) {
    if (descending == m_sortDescending)
        return;
    m_sortDescending = descending;
    rebuild();
    emit viewChanged();
}

void Processes::setDetailsSortKey(const QString &key) {
    if (key == m_detailsSortKey)
        return;
    m_detailsSortKey = key;
    rebuild();
    emit viewChanged();
}

void Processes::setDetailsSortDescending(bool descending) {
    if (descending == m_detailsSortDescending)
        return;
    m_detailsSortDescending = descending;
    rebuild();
    emit viewChanged();
}

void Processes::setFilter(const QString &filter) {
    if (filter == m_filter)
        return;
    m_filter = filter;
    rebuild();
    emit viewChanged();
}

void Processes::toggle(const QString &key) {
    const int pid = key.mid(2).toInt();
    setExpanded(key, !m_expanded.contains(pid));
}

void Processes::setExpanded(const QString &key, bool expanded) {
    const int pid = key.mid(2).toInt();
    if (!key.startsWith("g:") || expanded == m_expanded.contains(pid))
        return;
    if (expanded)
        m_expanded.insert(pid);
    else
        m_expanded.remove(pid);
    rebuild();
}

void Processes::endTask(const QVariantList &pids, bool force) {
    const int signal = force ? SIGKILL : SIGTERM;
    QStringList denied;
    for (const QVariant &value : pids) {
        const int pid = value.toInt();
        // Never the kernel's own, and never a process group (0 or below).
        if (pid <= 0 || m_processes.value(pid).kernel)
            continue;
        if (::kill(pid, signal) != 0 && errno == EPERM)
            denied.append(QString::number(pid));
    }
    if (!denied.isEmpty()) {
        if (m_tools.pkexec.isEmpty())
            setError(tr("Access is denied: that process belongs to another user."));
        else
            QProcess::startDetached(m_tools.pkexec, QStringList{"kill", force ? "-KILL" : "-TERM"} + denied);
    }
    QTimer::singleShot(300, this, &Processes::sample);
}

void Processes::run(const QString &command) {
    if (command.trimmed().isEmpty())
        return;
    if (!QProcess::startDetached("/bin/sh", {"-c", command}, QDir::homePath()))
        setError(tr("That could not be started: %1").arg(command));
}

void Processes::openLocation(int pid) {
    const QString exe = QFile::symLinkTarget(QString("%1/%2/exe").arg(m_tools.proc).arg(pid));
    if (exe.isEmpty() || m_tools.opener.isEmpty()) {
        setError(tr("Where that program is can't be told: it belongs to another user."));
        return;
    }
    QStringList command = m_tools.opener;
    command.append(QFileInfo(exe).absolutePath());
    QProcess::startDetached(command.takeFirst(), command);
}

void Processes::focusWindow(const QString &address) {
    static const QRegularExpression valid("^0x[0-9a-fA-F]+$");
    if (m_tools.hyprctl.isEmpty() || !valid.match(address).hasMatch())
        return;
    QProcess::startDetached(m_tools.hyprctl, {"eval", focusLua("address:" + address)});
}

QString Processes::focusLua(const QString &selector) {
    // The same wrapping as keepPointer in the taskbar's TaskbarModel.js.
    return QString("local c = hl.get_config('cursor.no_warps'); local s = hl.get_config('cursor.warp_on_change_workspace'); "
                   "hl.config({ cursor = { no_warps = true, warp_on_change_workspace = 0 } }); "
                   "local ok, err = pcall(function() hl.dispatch(hl.dsp.focus({ window = \"%1\" })) end); "
                   "hl.config({ cursor = { no_warps = c, warp_on_change_workspace = s } }); "
                   "if not ok then error(err) end").arg(selector);
}

void Processes::setError(const QString &error) {
    if (error == m_error)
        return;
    m_error = error;
    emit errorChanged();
}
