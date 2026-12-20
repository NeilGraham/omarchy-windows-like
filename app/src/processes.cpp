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

#include "procextras.h"
#include "procfs.h"
#include <QRegularExpression>
#include <QThread>
#include <sys/resource.h>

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
    t.ss = QStandardPaths::findExecutable("ss");
    t.nvidiaSmi = QStandardPaths::findExecutable("nvidia-smi");
    t.pacman = QStandardPaths::findExecutable("pacman");
    t.systemctl = QStandardPaths::findExecutable("systemctl");
    t.busctl = QStandardPaths::findExecutable("busctl");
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

    // The whole of memory, for Memory as a percent.
    const auto meminfo = ProcFs::parseMeminfo(ProcFs::read((m_tools.proc + "/meminfo").toLocal8Bit()));
    m_memoryTotal = double(meminfo.value("MemTotal"));

    connect(&m_ss, &QProcess::finished, this, [this](int code, QProcess::ExitStatus status) {
        const QByteArray out = m_ss.readAllStandardOutput();
        if (code == 0 && status == QProcess::NormalExit)
            takeNetwork(out);
    });

    m_pmonFlush.setSingleShot(true);
    m_pmonFlush.setInterval(250);
    connect(&m_pmonFlush, &QTimer::timeout, this, &Processes::takePmon);
    connect(&m_pmon, &QProcess::readyReadStandardOutput, this, [this] {
        m_pmonBuffer.append(m_pmon.readAllStandardOutput());
        m_pmonFlush.start();
    });
    connect(&m_nvidiaIndex, &QProcess::finished, this, [this] {
        // "0, 00000000:01:00.0": nvidia-smi's index, and where the card is.
        for (const QByteArray &line : m_nvidiaIndex.readAllStandardOutput().split('\n')) {
            const QList<QByteArray> parts = line.split(',');
            if (parts.size() == 2)
                m_nvidiaAddress.insert(parts.at(0).trimmed().toInt(), QString::fromLatin1(parts.at(1).trimmed().right(12)).toLower());
        }
    });

    connect(&m_owners, &QProcess::finished, this, [this] {
        const auto owners = ProcExtras::parseOwners(m_owners.readAllStandardOutput());
        QStringList packages;
        for (const QString &path : std::as_const(m_waiting)) {
            const QString package = owners.value(path);
            m_owner.insert(path, package);
            if (!package.isEmpty() && !m_description.contains(package) && !packages.contains(package))
                packages.append(package);
        }
        m_waiting.clear();
        if (!packages.isEmpty() && m_infos.state() == QProcess::NotRunning) {
            for (const QString &package : std::as_const(packages))
                m_description.insert(package, QString());
            m_infos.start(m_tools.pacman, QStringList{"-Qi"} + packages);
        }
        rebuild();
        emit publishersChanged();
        askPackages();
    });
    connect(&m_infos, &QProcess::finished, this, [this] {
        const auto descriptions = ProcExtras::parseDescriptions(m_infos.readAllStandardOutput());
        for (auto it = descriptions.constBegin(); it != descriptions.constEnd(); ++it)
            m_description.insert(it.key(), it.value());
        rebuild();
        emit publishersChanged();
    });
    connect(&m_repos, &QProcess::finished, this, [this] {
        m_repository = ProcExtras::parseRepositories(m_repos.readAllStandardOutput());
        rebuild();
        emit publishersChanged();
    });
    for (QProcess *p : {&m_ss, &m_owners, &m_infos, &m_repos, &m_nvidiaIndex}) {
        QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
        env.insert("LC_ALL", "C");
        p->setProcessEnvironment(env);
    }

    m_interval = m_tools.interval;
    if (m_tools.interval > 0) {
        m_timer.start(m_tools.interval);
        startPmon();
        askWindows();
        sample();
    }
}

void Processes::setInterval(int ms) {
    ms = std::max(0, ms);
    if (ms == m_interval)
        return;
    m_interval = ms;
    if (ms > 0)
        m_timer.start(ms);
    else
        m_timer.stop();
    emit intervalChanged();
}

void Processes::setDevices(double diskPercent, double linkBits, const QHash<QString, QString> &gpuTitles) {
    m_diskPercent = diskPercent;
    m_linkBits = linkBits;
    m_gpuTitles = gpuTitles;
}

Processes::~Processes() {
    for (QProcess *p : {&m_clients, &m_ss, &m_pmon, &m_nvidiaIndex, &m_owners, &m_infos, &m_repos}) {
        if (p->state() != QProcess::NotRunning) {
            p->kill();
            p->waitForFinished(1000);
        }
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

QString Processes::networkText(double rate) {
    // In megabits, as Windows' Network column.
    const double mbps = rate * 8 / 1e6;
    return mbps < 0.05 ? QStringLiteral("0 Mbps") : QLocale().toString(mbps, 'f', 1) + " Mbps";
}

QString Processes::priorityText(int nice) {
    if (nice >= 15)
        return tr("Low");
    if (nice >= 1)
        return tr("Below normal");
    if (nice == 0)
        return tr("Normal");
    if (nice >= -7)
        return tr("Above normal");
    return tr("High");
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

QString Processes::readCgroup(int pid) const {
    // "0::/user.slice/user-1000.slice/user@1000.service/app.slice/app-foot.scope"
    const QByteArray text = ProcFs::read(QString("%1/%2/cgroup").arg(m_tools.proc).arg(pid).toLocal8Bit(), 4096);
    for (const QByteArray &line : text.split('\n'))
        if (line.startsWith("0::"))
            return QString::fromUtf8(line.mid(3)).trimmed();
    return {};
}

QString Processes::programOf(const Process &p) const {
    if (p.kernel)
        return {};
    if (!p.exe.isEmpty())
        return p.exe;
    // Somebody else's: the program its command names.
    const QString first = p.command.section(' ', 0, 0);
    if (first.startsWith('/'))
        return first;
    return {};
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
    QHash<QString, bool> idle;  // cgroup -> efficiency mode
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
                if (!m_userNames.contains(p.uid)) {
                    const passwd *pw = ::getpwuid(uid_t(p.uid));
                    m_userNames.insert(p.uid, pw ? QString::fromLocal8Bit(pw->pw_name) : QString::number(p.uid));
                    // "Jane Doe,,," in the password file: the name before the commas.
                    const QString gecos = pw && pw->pw_gecos ? QString::fromLocal8Bit(pw->pw_gecos).section(',', 0, 0).trimmed() : QString();
                    m_fullNames.insert(p.uid, gecos);
                }
                p.user = m_userNames.value(p.uid);
                if (!p.kernel && (p.uid == m_uid || m_uid == 0))
                    p.cgroup = readCgroup(p.pid);
            }
            // A program may become another (exec) and keep its number: the
            // name is asked again whenever the kernel's name for it changes.
            if (!known || p.comm != s.comm) {
                p.comm = s.comm;
                const QByteArray cmdline = p.kernel ? QByteArray() : ProcFs::read(base + "/cmdline", 4096);
                p.name = displayName(s.comm, cmdline);
                p.command = commandLine(cmdline);
                p.exe = p.kernel ? QString() : QFile::symLinkTarget(QString::fromLocal8Bit(base + "/exe"));
                if (p.exe.endsWith(" (deleted)"))
                    p.exe.chop(10);
            }
            p.ppid = s.ppid;
            p.state = s.state;
            p.threads = s.threads;
            p.nice = s.nice;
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
            // Efficiency mode: what it runs in only gets the processor when
            // nothing else wants it (cpu.idle).
            p.efficient = false;
            if (!p.cgroup.isEmpty()) {
                auto it = idle.constFind(p.cgroup);
                if (it == idle.constEnd())
                    it = idle.insert(p.cgroup, ProcFs::read((m_tools.cgroup + p.cgroup + "/cpu.idle").toLocal8Bit(), 16).trimmed() == "1");
                p.efficient = it.value();
            }
            p.network = m_network.value(p.pid);
            const auto nvidia = m_nvidiaUse.constFind(p.pid);
            const auto drm = m_drmUse.constFind(p.pid);
            p.gpu = 0;
            p.gpuEngine.clear();
            p.gpuMemory = m_nvidiaMemory.value(p.pid) + m_drmMemory.value(p.pid);
            for (const auto &use : {nvidia != m_nvidiaUse.constEnd() ? *nvidia : QPair<double, QString>(-1, {}),
                                    drm != m_drmUse.constEnd() ? *drm : QPair<double, QString>(-1, {})}) {
                if (use.first >= 0 && (p.gpuEngine.isEmpty() || use.first > p.gpu)) {
                    p.gpu = use.first;
                    p.gpuEngine = use.second;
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
    sampleDrm(seconds);

    // The windows every other time: they change less often than the numbers.
    if (m_tick++ % 2 == 0)
        askWindows();
    askNetwork();
    askPackages();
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

static QString typeText(const QString &section) {
    return section == "apps" ? QCoreApplication::translate("Processes", "App")
         : section == "background" ? QCoreApplication::translate("Processes", "Background process")
         : section == "system" ? QCoreApplication::translate("Processes", "System process") : QString();
}

// Publisher, package and description, by the program.
void Processes::decorate(QVariantMap &row, const QString &program) const {
    const QString package = m_owner.value(program);
    row["package"] = package;
    row["publisher"] = package.isEmpty() ? QString() : m_repos.state() != QProcess::NotRunning || !m_reposAsked
                                                         ? QString() : ProcExtras::publisher(m_repository.value(package));
    row["description"] = m_description.value(package);
}

// What the figures read as: amounts, or percents where asked (Resource values).
void Processes::addTexts(QVariantMap &row) const {
    const double cpu = row.value("cpu").toDouble(), memory = row.value("memory").toDouble();
    const double disk = row.value("disk").toDouble(), network = row.value("network").toDouble();
    row["cpuText"] = percentText(cpu);
    row["memoryText"] = m_percents.contains("memory") && m_memoryTotal > 0 ? percentText(100 * memory / m_memoryTotal) : memoryText(memory);
    row["diskText"] = m_percents.contains("disk") ? percentText(row.value("diskShare").toDouble()) : diskText(disk);
    row["networkText"] = m_percents.contains("network") && m_linkBits > 0 ? percentText(100 * network * 8 / m_linkBits) : networkText(network);
    row["gpuText"] = percentText(row.value("gpu").toDouble());
    const double gpuMemory = row.value("gpuMemory").toDouble();
    row["gpuMemoryText"] = gpuMemory > 0 ? memoryText(gpuMemory) : QString();
}

QVariantMap Processes::processRow(const Process &p, const QString &key, const QString &section) const {
    QVariantMap row{
        {"key", key},
        {"type", "process"},
        {"pid", p.pid},
        {"ppid", p.ppid},
        {"pids", QVariantList{p.pid}},
        {"name", p.name},
        {"processName", p.kernel ? p.name : !p.exe.isEmpty() ? QFileInfo(p.exe).fileName() : p.comm},
        {"status", p.efficient ? tr("Efficiency mode") : statusText(p.state)},
        {"suspended", p.state == 'T' || p.state == 't'},
        {"efficient", p.efficient},
        {"user", p.user},
        {"uid", p.uid},
        {"cpu", p.cpu},
        {"memory", p.memory},
        {"disk", p.disk},
        {"network", p.network},
        {"gpu", p.gpu},
        {"gpuEngine", p.gpuEngine},
        {"gpuMemory", p.gpuMemory},
        {"threads", p.threads},
        {"nice", p.nice},
        {"priority", p.kernel ? QString() : priorityText(p.nice)},
        {"command", p.command},
        {"path", p.exe},
        {"section", section},
        {"typeText", typeText(section)},
        // What ends the session, or the system, with it.
        {"critical", p.pid == 1 || p.kernel || startsOthers(p) || p.uid != m_uid},
        {"own", p.uid == m_uid && !p.kernel},
    };
    decorate(row, programOf(p));
    return row;
}

// Rows by a column, either way; words without regard to case, and the same
// order every time for rows that tie.
static void sortRows(QList<QVariantMap> &rows, const QString &key, bool descending) {
    static const QSet<QString> words{"name", "status", "user", "command", "publisher", "processName", "typeText",
                                     "description", "package", "gpuEngine", "priority"};
    const bool text = words.contains(key);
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
            || QString::number(p.pid) == needle
            || (!m_owner.value(programOf(p)).isEmpty()
                && ProcExtras::publisher(m_repository.value(m_owner.value(programOf(p)))).toLower().contains(needle));
    };
    // A disk's busy time, shared out by what each process read and wrote.
    double allDisk = 0;
    for (const Process &p : std::as_const(m_processes))
        allDisk += p.disk;
    const auto share = [&](double disk) { return allDisk > 0 ? m_diskPercent * disk / allDisk : 0.0; };

    QHash<int, Window> windowOf;
    for (const Window &w : m_windows)
        if (!windowOf.contains(w.pid))
            windowOf.insert(w.pid, w);

    // Sums a group's processes into its row.
    const auto total = [&](QVariantMap &row, const QList<int> &pids) {
        double cpu = 0, memory = 0, disk = 0, network = 0, gpu = 0, gpuMemory = 0;
        QString engine;
        bool suspended = !pids.isEmpty(), efficient = !pids.isEmpty();
        QVariantList list;
        for (int pid : pids) {
            const Process &p = m_processes[pid];
            cpu += p.cpu;
            memory += p.memory;
            disk += p.disk;
            network += p.network;
            gpuMemory += p.gpuMemory;
            if (!p.gpuEngine.isEmpty() && (engine.isEmpty() || p.gpu > gpu))
                engine = p.gpuEngine;
            gpu += p.gpu;
            suspended = suspended && (p.state == 'T' || p.state == 't');
            efficient = efficient && p.efficient;
            list.append(pid);
        }
        row["count"] = int(pids.size());
        row["pids"] = list;
        row["cpu"] = cpu;
        row["memory"] = memory;
        row["disk"] = disk;
        row["diskShare"] = share(disk);
        row["network"] = network;
        row["gpu"] = std::min(100.0, gpu);
        row["gpuEngine"] = engine;
        row["gpuMemory"] = gpuMemory;
        row["suspended"] = suspended;
        row["efficient"] = efficient;
        row["status"] = suspended ? statusText('T') : efficient ? tr("Efficiency mode") : QString();
        addTexts(row);
    };

    // Processes: sections, the groups in each, and an open group's processes.
    QHash<QString, QList<QVariantMap>> sections;
    QHash<QString, QList<QVariantMap>> children;
    const QList<Group> groups = groupProcesses(m_processes, m_windows, m_uid);
    for (const Group &g : groups) {
        const Process &root = m_processes[g.root];
        const QString key = QString("g:%1").arg(g.root);
        QVariantMap row = processRow(root, key, g.section);
        QString name = root.name, icon;
        if (g.section == "apps") {
            const App app = appFor(m_apps, g.appClass);
            name = !app.name.isEmpty() ? app.name : !g.appClass.isEmpty() ? g.appClass : root.name;
            icon = !app.icon.isEmpty() ? app.icon : g.appClass.toLower();
        } else if (root.kernel) {
            name = tr("Linux kernel");
            row["processName"] = name;
        }
        bool found = needle.isEmpty() || name.toLower().contains(needle);
        QList<QVariantMap> members;
        for (int pid : g.pids) {
            const Process &p = m_processes[pid];
            found = found || matches(p);
            if (root.kernel || g.pids.size() < 2)
                continue;
            QVariantMap child = processRow(p, QString("p:%1").arg(pid), g.section);
            child["depth"] = 1;
            // As Windows: nothing said of what is simply running.
            if (!child.value("suspended").toBool() && !p.efficient)
                child["status"] = QString();
            child["diskShare"] = share(p.disk);
            addTexts(child);
            // An app's window is listed by its title, as Windows lists them.
            if (windowOf.contains(pid) && !windowOf[pid].title.isEmpty()) {
                child["name"] = windowOf[pid].title;
                child["address"] = windowOf[pid].address;
            }
            members.append(child);
        }
        if (!found)
            continue;
        total(row, g.pids);
        row["type"] = "group";
        row["name"] = name;
        row["icon"] = icon;
        row["expandable"] = !members.isEmpty();
        row["expanded"] = !members.isEmpty() && m_expanded.contains(key);
        row["address"] = windowOf.value(g.root).address;
        row["critical"] = row.value("critical").toBool() || g.section == "system";
        sections[m_groupByType ? g.section : QString("all")].append(row);
        if (row.value("expanded").toBool())
            children.insert(key, members);
    }

    QList<QVariantMap> rows;
    const QList<QPair<QString, QString>> order = m_groupByType
        ? QList<QPair<QString, QString>>{{"apps", tr("Apps")}, {"background", tr("Background processes")}, {"system", tr("System processes")}}
        : QList<QPair<QString, QString>>{{"all", QString()}};
    for (const auto &section : order) {
        QList<QVariantMap> list = sections.value(section.first);
        if (list.isEmpty())
            continue;
        sortRows(list, m_sortKey, m_sortDescending);
        if (m_groupByType)
            rows.append({{"key", "s:" + section.first}, {"type", "section"}, {"name", section.second}, {"count", int(list.size())}});
        for (const QVariantMap &row : list) {
            rows.append(row);
            QList<QVariantMap> members = children.value(row.value("key").toString());
            sortRows(members, m_sortKey, m_sortDescending);
            rows.append(members);
        }
    }
    m_grouped.setRows(rows);

    // Users: the people signed in (anyone with an account of their own, uid
    // 1000 and up), each with their processes inside.
    QMap<int, QList<int>> byUser;
    for (const Process &p : std::as_const(m_processes))
        if (p.uid >= 1000 && p.uid < 60000)
            byUser[p.uid].append(p.pid);
    QList<QVariantMap> people;
    for (auto it = byUser.constBegin(); it != byUser.constEnd(); ++it) {
        const QString key = QString("u:%1").arg(it.key());
        const QString login = m_userNames.value(it.key()), full = m_fullNames.value(it.key());
        QVariantMap row{{"key", key}, {"type", "group"}, {"uid", it.key()}, {"user", login}, {"own", it.key() == m_uid},
                        {"name", full.isEmpty() ? login : QString("%1 (%2)").arg(full, login)}};
        QList<int> pids = it.value();
        std::sort(pids.begin(), pids.end());
        total(row, pids);
        row["status"] = QString();
        row["pid"] = pids.value(0);
        row["expandable"] = true;
        row["expanded"] = m_expanded.contains(key);
        people.append(row);
    }
    sortRows(people, m_usersSortKey == "name" ? QString("name") : m_usersSortKey, m_usersSortDescending);
    QList<QVariantMap> userRows;
    for (const QVariantMap &person : std::as_const(people)) {
        userRows.append(person);
        if (!person.value("expanded").toBool())
            continue;
        QList<QVariantMap> members;
        for (const QVariant &pid : person.value("pids").toList()) {
            const Process &p = m_processes[pid.toInt()];
            if (!matches(p))
                continue;
            QVariantMap child = processRow(p, QString("p:%1").arg(p.pid));
            child["depth"] = 1;
            if (!child.value("suspended").toBool() && !p.efficient)
                child["status"] = QString();
            child["diskShare"] = share(p.disk);
            addTexts(child);
            members.append(child);
        }
        sortRows(members, m_usersSortKey, m_usersSortDescending);
        userRows.append(members);
    }
    m_users.setRows(userRows);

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
        if (matches(p)) {
            QVariantMap row = processRow(p, QString("d:%1").arg(p.pid));
            row["diskShare"] = share(p.disk);
            addTexts(row);
            all.append(row);
        }
    }
    if (kernel.kernel) {
        kernel.name = tr("Linux kernel");
        if (matches(kernel)) {
            QVariantMap row = processRow(kernel, QString("d:%1").arg(kernel.pid));
            addTexts(row);
            all.append(row);
        }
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

void Processes::setUsersSortKey(const QString &key) {
    if (key == m_usersSortKey)
        return;
    m_usersSortKey = key;
    rebuild();
    emit viewChanged();
}

void Processes::setUsersSortDescending(bool descending) {
    if (descending == m_usersSortDescending)
        return;
    m_usersSortDescending = descending;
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

void Processes::setGroupByType(bool on) {
    if (on == m_groupByType)
        return;
    m_groupByType = on;
    rebuild();
    emit viewChanged();
}

void Processes::setPercents(const QStringList &percents) {
    if (percents == m_percents)
        return;
    m_percents = percents;
    rebuild();
    emit viewChanged();
}

void Processes::toggle(const QString &key) {
    setExpanded(key, !m_expanded.contains(key));
}

void Processes::setExpanded(const QString &key, bool expanded) {
    if (!(key.startsWith("g:") || key.startsWith("u:")) || expanded == m_expanded.contains(key))
        return;
    if (expanded)
        m_expanded.insert(key);
    else
        m_expanded.remove(key);
    rebuild();
}

void Processes::setAllExpanded(bool expanded) {
    if (expanded) {
        for (const QVariantMap &row : m_grouped.rows())
            if (row.value("expandable").toBool())
                m_expanded.insert(row.value("key").toString());
    } else {
        m_expanded.clear();
    }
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

QVariantList Processes::tree(int pid) const {
    QHash<int, QList<int>> childrenOf;
    for (const Process &p : m_processes)
        childrenOf[p.ppid].append(p.pid);
    QVariantList out;
    QList<int> todo{pid};
    QSet<int> seen;
    while (!todo.isEmpty()) {
        const int next = todo.takeFirst();
        if (seen.contains(next) || !m_processes.contains(next))
            continue;
        seen.insert(next);
        out.append(next);
        todo.append(childrenOf.value(next));
    }
    return out;
}

void Processes::properties(int pid) {
    const QString exe = m_processes.value(pid).exe;
    if (exe.isEmpty()) {
        setError(tr("Where that program is can't be told: it belongs to another user."));
        return;
    }
    QProcess::startDetached(QCoreApplication::applicationFilePath(), {"--info", exe});
}

bool Processes::canSetEfficiency(const QVariantList &pids) const {
    if (m_tools.systemctl.isEmpty() || pids.isEmpty())
        return false;
    const QString mine = QString("/user@%1.service/").arg(m_uid);
    for (const QVariant &v : pids) {
        const Process p = m_processes.value(v.toInt());
        if (p.pid == 0 || p.kernel || p.uid != m_uid || !p.cgroup.contains(mine) || startsOthers(p))
            return false;
    }
    return true;
}

void Processes::setEfficiency(const QVariantList &pids, bool on) {
    if (!canSetEfficiency(pids)) {
        setError(tr("Efficiency mode can only be set for your own apps and background processes."));
        return;
    }
    // What each runs in now (it may have moved).
    QMap<QString, QList<int>> byGroup;
    QSet<int> wanted;
    for (const QVariant &v : pids) {
        const QString group = readCgroup(v.toInt());
        if (!group.isEmpty()) {
            byGroup[group].append(v.toInt());
            wanted.insert(v.toInt());
        }
    }
    const auto run = [this](const QString &program, const QStringList &arguments, QString *output = nullptr) {
        QProcess p;
        p.start(program, arguments);
        if (!p.waitForFinished(5000)) {
            p.kill();
            p.waitForFinished(500);
            return false;
        }
        if (output)
            *output = QString::fromUtf8(p.readAllStandardOutput()).trimmed();
        if (p.exitCode() != 0)
            setError(QString::fromUtf8(p.readAllStandardError()).trimmed());
        return p.exitCode() == 0;
    };
    for (auto it = byGroup.constBegin(); it != byGroup.constEnd(); ++it) {
        const QString unit = it.key().section('/', -1), slice = it.key().section('/', -2, -2);
        bool alone = true;
        for (const QByteArray &line : ProcFs::read((m_tools.cgroup + it.key() + "/cgroup.procs").toLocal8Bit()).split('\n'))
            if (!line.trimmed().isEmpty() && !wanted.contains(line.trimmed().toInt()))
                alone = false;
        if (!on || alone || unit.startsWith("windows-like-efficiency-")) {
            // The whole of what they run in: on, or back as it was.
            run(m_tools.systemctl, {"--user", "set-property", "--runtime", unit, on ? "CPUWeight=idle" : "CPUWeight="});
            continue;
        }
        // Sharing it with others: a scope of their own first, as Windows sets
        // it for a process and not what is around it. Never a service's own
        // process, which systemd would lose track of.
        if (unit.endsWith(".service") && !m_tools.systemctl.isEmpty()) {
            QString main;
            run(m_tools.systemctl, {"--user", "show", "-p", "MainPID", "--value", unit}, &main);
            if (it.value().contains(main.toInt())) {
                setError(tr("Efficiency mode can't be set for %1 apart from the rest of %2.")
                             .arg(m_processes.value(main.toInt()).name, unit));
                continue;
            }
        }
        if (m_tools.busctl.isEmpty())
            continue;
        const QString scope = QString("windows-like-efficiency-%1.scope").arg(it.value().first());
        QStringList arguments{"--user", "call", "org.freedesktop.systemd1", "/org/freedesktop/systemd1",
                              "org.freedesktop.systemd1.Manager", "StartTransientUnit", "ssa(sv)a(sa(sv))", scope, "fail", "3",
                              "Description", "s", tr("%1 in efficiency mode").arg(m_processes.value(it.value().first()).name),
                              "Slice", "s", slice.endsWith(".slice") ? slice : QString("app.slice"),
                              "PIDs", "au", QString::number(it.value().size())};
        for (int pid : it.value())
            arguments.append(QString::number(pid));
        arguments.append("0");
        if (run(m_tools.busctl, arguments)) {
            // systemd moves them as it starts the scope.
            QThread::msleep(100);
            run(m_tools.systemctl, {"--user", "set-property", "--runtime", scope, "CPUWeight=idle"});
        }
    }
    // Read where they are again.
    for (const QVariant &v : pids) {
        auto p = m_processes.find(v.toInt());
        if (p != m_processes.end())
            p->cgroup = readCgroup(p->pid);
    }
    QTimer::singleShot(100, this, &Processes::sample);
}

void Processes::setPriority(const QVariantList &pids, int nice) {
    nice = std::clamp(nice, -20, 19);
    QStringList denied;
    for (const QVariant &v : pids) {
        const int pid = v.toInt();
        if (pid <= 0 || m_processes.value(pid).kernel)
            continue;
        // Linux keeps a priority for each thread: all of them.
        const QStringList tasks = QDir(QString("%1/%2/task").arg(m_tools.proc).arg(pid)).entryList(QDir::Dirs | QDir::NoDotAndDotDot);
        for (const QString &task : tasks)
            if (::setpriority(PRIO_PROCESS, id_t(task.toInt()), nice) != 0 && (errno == EPERM || errno == EACCES))
                denied.append(task);
    }
    if (!denied.isEmpty()) {
        if (m_tools.pkexec.isEmpty())
            setError(tr("A higher priority needs an administrator."));
        else
            QProcess::startDetached(m_tools.pkexec, QStringList{"renice", "-n", QString::number(nice), "-p"} + denied);
    }
    QTimer::singleShot(300, this, &Processes::sample);
}

QString Processes::publisherOf(const QString &program) {
    QString path = program;
    if (!path.startsWith('/'))
        path = QStandardPaths::findExecutable(program.section(' ', 0, 0));
    if (path.isEmpty())
        return {};
    path = QFileInfo(path).canonicalFilePath();
    if (!m_owner.contains(path)) {
        m_asked.remove(path);
        askPackages();
        if (!m_asked.contains(path) && !m_tools.pacman.isEmpty()) {
            m_asked.insert(path);
            m_waitingExtra.insert(path);
        }
        return {};
    }
    const QString package = m_owner.value(path);
    return package.isEmpty() || !m_reposAsked || m_repos.state() != QProcess::NotRunning
               ? QString() : ProcExtras::publisher(m_repository.value(package));
}

void Processes::askPackages() {
    if (m_tools.pacman.isEmpty())
        return;
    if (!m_reposAsked) {
        m_reposAsked = true;
        m_repos.start(m_tools.pacman, {"-Sl"});
    }
    if (m_owners.state() != QProcess::NotRunning)
        return;
    QStringList paths;
    for (const Process &p : std::as_const(m_processes)) {
        const QString program = programOf(p);
        if (!program.isEmpty() && !m_asked.contains(program)) {
            m_asked.insert(program);
            paths.append(program);
        }
    }
    for (const QString &path : std::as_const(m_waitingExtra))
        if (!paths.contains(path))
            paths.append(path);
    m_waitingExtra.clear();
    if (paths.isEmpty())
        return;
    for (const QString &path : std::as_const(paths))
        m_waiting.insert(path);
    m_owners.start(m_tools.pacman, QStringList{"-Qo", "--"} + paths);
}

void Processes::askNetwork() {
    if (m_tools.ss.isEmpty() || m_ss.state() != QProcess::NotRunning)
        return;
    m_ss.start(m_tools.ss, {"-tinpOH", "state", "established"});
}

void Processes::takeNetwork(const QByteArray &output) {
    const double seconds = m_ssClock.isValid() ? m_ssClock.restart() / 1000.0 : 0;
    if (!m_ssClock.isValid())
        m_ssClock.start();
    QHash<QByteArray, QPair<quint64, quint64>> next;
    QHash<int, double> bytes;
    for (const ProcExtras::Socket &s : ProcExtras::parseSs(output)) {
        next.insert(s.key, {s.sent, s.received});
        const auto old = m_sockets.constFind(s.key);
        // A connection that opened since the last look: all of it is new.
        const quint64 sent0 = old != m_sockets.constEnd() ? old->first : m_ssSeen ? 0 : s.sent;
        const quint64 received0 = old != m_sockets.constEnd() ? old->second : m_ssSeen ? 0 : s.received;
        bytes[s.pid] += double(s.sent >= sent0 ? s.sent - sent0 : 0) + double(s.received >= received0 ? s.received - received0 : 0);
    }
    m_sockets = next;
    m_ssSeen = true;
    m_network.clear();
    if (seconds > 0)
        for (auto it = bytes.constBegin(); it != bytes.constEnd(); ++it)
            m_network.insert(it.key(), it.value() / seconds);
}

void Processes::startPmon() {
    if (m_tools.nvidiaSmi.isEmpty() || m_pmon.state() != QProcess::NotRunning)
        return;
    m_nvidiaIndex.start(m_tools.nvidiaSmi, {"--query-gpu=index,pci.bus_id", "--format=csv,noheader"});
    m_pmon.start(m_tools.nvidiaSmi, {"pmon", "-s", "um", "-d", "1"});
}

void Processes::takePmon() {
    // Each second's lines, all at once.
    const qsizetype end = m_pmonBuffer.lastIndexOf('\n');
    if (end < 0)
        return;
    const QByteArray text = m_pmonBuffer.left(end + 1);
    m_pmonBuffer.remove(0, end + 1);
    static QByteArray header;
    if (text.contains("# gpu") || text.contains("#gpu"))
        header = text.left(text.indexOf('\n', text.indexOf("pid")) + 1);
    m_nvidiaUse.clear();
    m_nvidiaMemory.clear();
    for (const ProcExtras::GpuUse &u : ProcExtras::parsePmon(text.contains("pid") ? text : header + text)) {
        const QString address = m_nvidiaAddress.value(u.gpu);
        const QString title = m_gpuTitles.value(address, tr("GPU %1").arg(u.gpu));
        auto &use = m_nvidiaUse[u.pid];
        if (use.second.isEmpty() || u.percent > use.first)
            use = {u.percent, QString("%1 - %2").arg(title, u.engine)};
        m_nvidiaMemory[u.pid] += u.memoryMb * 1024 * 1024;
    }
}

void Processes::sampleDrm(double seconds) {
    // Which of your processes have a card open: looked for now and then,
    // read every time.
    if (m_tick % 5 == 0) {
        m_drmFds.clear();
        for (const Process &p : std::as_const(m_processes)) {
            if (p.kernel || p.uid != m_uid)
                continue;
            const QString fdDir = QString("%1/%2/fd").arg(m_tools.proc).arg(p.pid);
            const QStringList fds = QDir(fdDir).entryList(QDir::Files | QDir::System | QDir::NoDotAndDotDot);
            for (const QString &fd : fds)
                if (QFile::symLinkTarget(fdDir + "/" + fd).startsWith("/dev/dri/"))
                    m_drmFds[p.pid].append(QString("%1/%2/fdinfo/%3").arg(m_tools.proc).arg(p.pid).arg(fd));
        }
    }
    QHash<QString, QHash<QString, quint64>> next;
    m_drmUse.clear();
    m_drmMemory.clear();
    for (auto it = m_drmFds.constBegin(); it != m_drmFds.constEnd(); ++it) {
        QSet<QString> counted;
        for (const QString &path : it.value()) {
            const ProcExtras::DrmClient c = ProcExtras::parseFdinfo(ProcFs::read(path.toLocal8Bit(), 8192));
            if (c.id.isEmpty() || counted.contains(c.id) || c.engines.isEmpty())
                continue;
            counted.insert(c.id);
            m_drmSeen = true;
            next.insert(c.id, c.engines);
            const auto old = m_drmLast.constFind(c.id);
            QString busiest;
            double top = 0;
            for (auto e = c.engines.constBegin(); e != c.engines.constEnd(); ++e) {
                const quint64 before = old != m_drmLast.constEnd() ? old->value(e.key(), e.value()) : e.value();
                const double percent = seconds > 0 && e.value() >= before ? std::min(100.0, double(e.value() - before) / (seconds * 1e7)) : 0;
                if (busiest.isEmpty() || percent > top) {
                    busiest = e.key();
                    top = percent;
                }
            }
            static const QHash<QString, QString> names{{"gfx", "3D"}, {"render", "3D"}, {"rcs", "3D"}, {"compute", "Compute"},
                                                      {"ccs", "Compute"}, {"video", "Video Decode"}, {"dec", "Video Decode"},
                                                      {"vcs", "Video Decode"}, {"enc", "Video Encode"}, {"vecs", "Video Encode"},
                                                      {"copy", "Copy"}, {"bcs", "Copy"}, {"dma", "Copy"}};
            const QString title = m_gpuTitles.value(c.pdev, tr("GPU"));
            auto &use = m_drmUse[it.key()];
            if (use.second.isEmpty() || top > use.first)
                use = {top, QString("%1 - %2").arg(title, names.value(busiest, busiest))};
            m_drmMemory[it.key()] += double(c.memory);
        }
    }
    m_drmLast = next;
}
