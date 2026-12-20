#include "performance.h"

#include <QCoreApplication>
#include <QDir>
#include <QFileInfo>
#include <QLocale>
#include <QRegularExpression>
#include <QSet>
#include <QStandardPaths>
#include <algorithm>
#include <arpa/inet.h>
#include <cmath>
#include <ifaddrs.h>
#include <netdb.h>

using ProcFs::formatBits;
using ProcFs::formatBytes;
using ProcFs::formatSpeed;

const QStringList Performance::NvidiaColumns{"pci.bus_id", "name", "utilization.gpu", "memory.used", "memory.total",
                                             "temperature.gpu", "power.draw", "fan.speed", "driver_version",
                                             "utilization.encoder", "utilization.decoder"};

static QString number(double value, int decimals = 0) {
    return QLocale().toString(value, 'f', decimals);
}

static QString percent(double value) {
    return number(std::round(value)) + "%";
}

static QVariantMap pair(const QString &label, const QString &value) {
    return {{"label", label}, {"value", value}};
}

static QVariantMap graph(const QString &title, const QString &top, const QVariantList &series) {
    return {{"title", title}, {"top", top}, {"series", series}};
}

// "3.4/31.8 GB": two amounts in the unit of the larger.
static QString ofTotal(double used, double total) {
    const QString whole = formatBytes(total);
    const QString unit = whole.mid(whole.lastIndexOf(' ') + 1);
    const double step = unit == "TB" ? std::pow(1024.0, 4) : unit == "GB" ? std::pow(1024.0, 3)
                      : unit == "MB" ? std::pow(1024.0, 2) : 1024.0;
    return QString("%1/%2").arg(number(used / step, 1), whole);
}

void Performance::History::push(double v) {
    values.append(v);
    while (values.size() > Samples)
        values.removeFirst();
}

double Performance::History::peak() const {
    double top = 0;
    for (double v : values)
        top = std::max(top, v);
    return top;
}

QVariantList Performance::History::list(double scale) const {
    QVariantList out;
    out.reserve(values.size());
    for (double v : values)
        out.append(scale > 0 ? std::clamp(v / scale, 0.0, 1.0) : 0.0);
    return out;
}

Performance::Tools Performance::defaultTools() {
    Tools t;
    t.nvidiaSmi = QStandardPaths::findExecutable("nvidia-smi");
    return t;
}

Performance::Performance(const Tools &tools, QObject *parent) : QObject(parent), m_tools(tools) {
    readCpuFacts();
    connect(&m_nvidia, &QProcess::readyReadStandardOutput, this, [this] {
        m_nvidiaBuffer += m_nvidia.readAllStandardOutput();
        qsizetype end;
        while ((end = m_nvidiaBuffer.indexOf('\n')) >= 0) {
            const QVariantMap card = parseNvidiaLine(m_nvidiaBuffer.left(end));
            m_nvidiaBuffer.remove(0, end + 1);
            if (!card.isEmpty()) {
                m_nvidiaCards.insert(card.value("address").toString(), card);
                m_nvidiaSeen.restart();
            }
        }
    });
    connect(&m_timer, &QTimer::timeout, this, &Performance::sample);
    m_interval = m_tools.interval;
    if (m_tools.interval > 0) {
        startNvidia();
        m_timer.start(m_tools.interval);
        sample();
    }
}

Performance::~Performance() {
    if (m_nvidia.state() != QProcess::NotRunning) {
        m_nvidia.kill();
        m_nvidia.waitForFinished(1000);
    }
}

void Performance::startNvidia() {
    if (m_tools.nvidiaSmi.isEmpty() || m_nvidia.state() != QProcess::NotRunning)
        return;
    m_nvidia.start(m_tools.nvidiaSmi, {"--query-gpu=" + NvidiaColumns.join(','), "--format=csv,noheader,nounits", "-l", "1"});
}

void Performance::setInterval(int ms) {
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

void Performance::setCounts(int processes, int threads) {
    m_processes = processes;
    m_threads = threads;
}

QByteArray Performance::readSys(const QString &path) const {
    return ProcFs::read((m_tools.sys + "/" + path).toLocal8Bit()).trimmed();
}

QString Performance::pciName(const QByteArray &ids, const QString &vendor, const QString &device) {
    const auto hex = [](QString id) {
        if (id.startsWith("0x"))
            id.remove(0, 2);
        return id.toLower().rightJustified(4, '0').toLatin1();
    };
    const QByteArray v = hex(vendor), d = hex(device);
    qsizetype at = ids.startsWith(v + "  ") ? 0 : ids.indexOf("\n" + v + "  ");
    if (at < 0)
        return {};
    at = ids.indexOf(v, at);
    qsizetype end = ids.indexOf('\n', at);
    QString vendorName = QString::fromUtf8(ids.mid(at + 6, end - at - 6)).trimmed();
    QString deviceName;
    // Its devices follow, each a tab in, until the next vendor.
    while (end >= 0 && end + 1 < ids.size()) {
        const qsizetype start = end + 1;
        end = ids.indexOf('\n', start);
        const QByteArray line = ids.mid(start, end < 0 ? -1 : end - start);
        if (line.startsWith('#') || line.isEmpty() || line.startsWith("\t\t"))
            continue;
        if (!line.startsWith('\t'))
            break;
        if (line.mid(1).startsWith(d + "  ")) {
            deviceName = QString::fromUtf8(line.mid(7)).trimmed();
            break;
        }
    }
    // The vendor in a word, as people say it.
    static const QHash<QByteArray, QString> shortNames{{"1002", "AMD"}, {"1022", "AMD"}, {"8086", "Intel"}, {"10de", "NVIDIA"}};
    if (shortNames.contains(v))
        vendorName = shortNames.value(v);
    else
        vendorName = vendorName.section(QRegularExpression("[ ,]"), 0, 0);
    if (deviceName.isEmpty())
        return {};
    // "Granite Ridge [Radeon 610M]": the name it is sold under is in the brackets.
    static const QRegularExpression sold("\\[([^\\]]+)\\]\\s*$");
    const auto match = sold.match(deviceName);
    if (match.hasMatch())
        deviceName = match.captured(1);
    return deviceName.startsWith(vendorName, Qt::CaseInsensitive) ? deviceName : vendorName + " " + deviceName;
}

double Performance::niceCeiling(double peak, double least) {
    double top = least;
    static const double steps[] = {1, 2, 5};
    for (int i = 0; top < peak && i < 60; ++i)
        top = least * steps[i % 3] * std::pow(10.0, i / 3);
    return top;
}

qint64 Performance::cacheBytes(const QByteArray &size) {
    const QByteArray text = size.trimmed();
    if (text.isEmpty())
        return 0;
    const char unit = text.back();
    const qint64 n = text.left(text.size() - (unit >= '0' && unit <= '9' ? 0 : 1)).toLongLong();
    return unit == 'K' ? n * 1024 : unit == 'M' ? n * 1024 * 1024 : unit == 'G' ? n * 1024 * 1024 * 1024 : n;
}

QVariantMap Performance::parseNvidiaLine(const QByteArray &line) {
    const QList<QByteArray> fields = line.split(',');
    if (fields.size() < NvidiaColumns.size())
        return {};
    // A figure the card doesn't report is "[N/A]": left out.
    const auto value = [&](int i) -> QVariant {
        bool ok = false;
        const double v = fields.at(i).trimmed().toDouble(&ok);
        return ok ? QVariant(v) : QVariant();
    };
    // "00000000:01:00.0", as /sys writes it: "0000:01:00.0".
    QString address = QString::fromLatin1(fields.at(0).trimmed()).toLower();
    if (address.size() > 12)
        address = address.right(12);
    if (!address.contains(':'))
        return {};
    return {{"address", address},
            {"name", QString::fromUtf8(fields.at(1).trimmed())},
            {"busy", value(2)},
            {"memoryUsed", value(3)},   // MiB
            {"memoryTotal", value(4)},
            {"temperature", value(5)},
            {"power", value(6)},
            {"fan", value(7)},
            {"driver", QString::fromUtf8(fields.at(8).trimmed())},
            {"encode", value(9)},
            {"decode", value(10)}};
}

// ---------- The processor ----------

void Performance::readCpuFacts() {
    const QByteArray info = ProcFs::read((m_tools.proc + "/cpuinfo").toLocal8Bit(), 1 << 20);
    for (const QByteArray &line : info.split('\n')) {
        const qsizetype colon = line.indexOf(':');
        if (colon < 0)
            continue;
        const QByteArray key = line.left(colon).trimmed(), value = line.mid(colon + 1).trimmed();
        if (key == "model name" && m_cpuModel.isEmpty())
            m_cpuModel = QString::fromUtf8(value);
        else if (key == "flags" && m_virtualization.isEmpty()) {
            const QList<QByteArray> flags = value.split(' ');
            m_virtualization = flags.contains("hypervisor") ? "vm" : flags.contains("vmx") || flags.contains("svm") ? "yes" : "no";
        }
    }

    QSet<QString> packages, cores, caches;
    const QString base = m_tools.sys + "/devices/system/cpu";
    static const QRegularExpression cpuDir("^cpu[0-9]+$");
    const QStringList cpus = QDir(base).entryList(QDir::Dirs | QDir::NoDotAndDotDot).filter(cpuDir);
    for (const QString &cpu : cpus) {
        const QString package = readSys("devices/system/cpu/" + cpu + "/topology/physical_package_id");
        const QString core = readSys("devices/system/cpu/" + cpu + "/topology/core_id");
        if (package.isEmpty() && core.isEmpty())
            continue;  // offline
        ++m_logical;
        packages.insert(package);
        cores.insert(package + ":" + core);
        const QStringList indexes = QDir(base + "/" + cpu + "/cache").entryList({"index*"}, QDir::Dirs);
        for (const QString &index : indexes) {
            const QString at = "devices/system/cpu/" + cpu + "/cache/" + index + "/";
            const int level = readSys(at + "level").toInt();
            const QString id = package + ":" + readSys(at + "level") + readSys(at + "type") + ":" + readSys(at + "shared_cpu_list");
            if (level < 1 || level > 3 || caches.contains(id))
                continue;
            caches.insert(id);
            m_cache[level] += cacheBytes(readSys(at + "size"));
        }
    }
    m_sockets = packages.size();
    m_cores = cores.size();

    // The speed it is sold as, where the kernel or the name says; else the
    // fastest it goes.
    const auto ghz = [](double khz) { return number(khz / 1e6, 2) + " GHz"; };
    static const QRegularExpression named("@\\s*([0-9.]+)\\s*GHz");
    const double baseKhz = readSys("devices/system/cpu/cpu0/cpufreq/base_frequency").toDouble();
    const double maxKhz = readSys("devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq").toDouble();
    const auto match = named.match(m_cpuModel);
    m_baseSpeedLabel = "base";
    if (baseKhz > 0)
        m_baseSpeed = ghz(baseKhz);
    else if (match.hasMatch())
        m_baseSpeed = number(match.captured(1).toDouble(), 2) + " GHz";
    else if (maxKhz > 0) {
        m_baseSpeed = ghz(maxKhz);
        m_baseSpeedLabel = "max";
    }
}

QVariantMap Performance::cpu(double) {
    const ProcFs::Stat stat = ProcFs::parseStat(ProcFs::read((m_tools.proc + "/stat").toLocal8Bit()));
    const auto busy = [](const ProcFs::CpuTimes &now, const ProcFs::CpuTimes &then) {
        return now.total > then.total && then.total > 0 ? double(now.busy - then.busy) / double(now.total - then.total) : 0.0;
    };
    const double all = std::clamp(busy(stat.all, m_lastStat.all), 0.0, 1.0);
    // Show kernel times: the part of it spent in the kernel.
    const auto kernel = [](const ProcFs::CpuTimes &now, const ProcFs::CpuTimes &then) {
        return now.total > then.total && then.total > 0 && now.kernel >= then.kernel
                   ? double(now.kernel - then.kernel) / double(now.total - then.total) : 0.0;
    };
    m_cpuHistory.push(all);
    m_cpuKernel.push(std::clamp(kernel(stat.all, m_lastStat.all), 0.0, 1.0));
    m_cpuPercent = all * 100;
    m_coreHistory.resize(stat.cpus.size());
    m_coreKernel.resize(stat.cpus.size());
    QVariantList cores, coresKernel;
    for (int i = 0; i < stat.cpus.size(); ++i) {
        m_coreHistory[i].push(std::clamp(busy(stat.cpus.at(i), m_lastStat.cpus.value(i)), 0.0, 1.0));
        m_coreKernel[i].push(std::clamp(kernel(stat.cpus.at(i), m_lastStat.cpus.value(i)), 0.0, 1.0));
        cores.append(QVariant(m_coreHistory[i].list()));
        coresKernel.append(QVariant(m_coreKernel[i].list()));
    }
    m_lastStat = stat;

    // How fast it runs now: the processors' mean.
    double khz = 0;
    int counted = 0;
    for (int i = 0; i < stat.cpus.size(); ++i) {
        const double f = readSys(QString("devices/system/cpu/cpu%1/cpufreq/scaling_cur_freq").arg(i)).toDouble();
        if (f > 0) {
            khz += f;
            ++counted;
        }
    }
    const QString speed = counted > 0 ? number(khz / counted / 1e6, 2) + " GHz" : QString();
    const qint64 handles = ProcFs::read((m_tools.proc + "/sys/fs/file-nr").toLocal8Bit()).simplified().split(' ').value(0).toLongLong();
    const qint64 uptime = qint64(ProcFs::read((m_tools.proc + "/uptime").toLocal8Bit()).split(' ').value(0).toDouble());

    QVariantList stats{pair(tr("Utilization"), percent(m_cpuPercent))};
    if (!speed.isEmpty())
        stats.append(pair(tr("Speed"), speed));
    stats.append(pair(tr("Processes"), number(m_processes)));
    stats.append(pair(tr("Threads"), number(m_threads)));
    stats.append(pair(tr("Handles"), number(handles)));
    stats.append(pair(tr("Up time"), ProcFs::formatUptime(uptime)));

    QVariantList facts;
    if (!m_baseSpeed.isEmpty())
        facts.append(pair(m_baseSpeedLabel == "base" ? tr("Base speed:") : tr("Maximum speed:"), m_baseSpeed));
    facts.append(pair(tr("Sockets:"), number(qMax(1, m_sockets))));
    facts.append(pair(tr("Cores:"), number(qMax(1, m_cores))));
    facts.append(pair(tr("Logical processors:"), number(m_logical > 0 ? m_logical : stat.cpus.size())));
    facts.append(m_virtualization == "vm" ? pair(tr("Virtual machine:"), tr("Yes"))
                                          : pair(tr("Virtualization:"), m_virtualization == "yes" ? tr("Enabled") : tr("Not capable")));
    for (int level = 1; level <= 3; ++level)
        if (m_cache[level] > 0)
            facts.append(pair(tr("L%1 cache:").arg(level), formatBytes(double(m_cache[level]))));

    return {{"id", "cpu"},
            {"kind", "cpu"},
            {"title", tr("CPU")},
            {"name", m_cpuModel},
            {"summary", QStringList{speed.isEmpty() ? percent(m_cpuPercent) : percent(m_cpuPercent) + "  " + speed}},
            {"history", m_cpuHistory.list()},
            {"graphs", QVariantList{graph(tr("% Utilization"), "100%", {QVariant(m_cpuHistory.list())})}},
            {"cores", cores},
            {"kernel", m_cpuKernel.list()},
            {"coresKernel", coresKernel},
            {"stats", stats},
            {"facts", facts}};
}

// ---------- Memory ----------

QVariantMap Performance::memory() {
    const auto info = ProcFs::parseMeminfo(ProcFs::read((m_tools.proc + "/meminfo").toLocal8Bit()));
    const double total = double(info.value("MemTotal")), available = double(info.value("MemAvailable"));
    const double free = double(info.value("MemFree"));
    const double used = std::max(0.0, total - available);
    const double cached = double(info.value("Cached") + info.value("Buffers") + info.value("SReclaimable"));
    const double modified = double(info.value("Dirty") + info.value("Writeback"));
    const double standby = std::max(0.0, available - free);
    const double inUse = std::max(0.0, total - free - standby - modified);
    const double swapTotal = double(info.value("SwapTotal")), swapUsed = swapTotal - double(info.value("SwapFree"));
    const double kernel = double(info.value("Slab") + info.value("KernelStack") + info.value("PageTables"));
    m_memoryPercent = total > 0 ? 100 * used / total : 0;
    m_memoryHistory.push(total > 0 ? used / total : 0);

    const auto part = [&](const QString &label, double bytes, const QString &tone) {
        return QVariantMap{{"label", label}, {"fraction", total > 0 ? bytes / total : 0}, {"value", formatBytes(bytes)}, {"tone", tone}};
    };
    QVariantList stats{pair(tr("In use"), formatBytes(used)), pair(tr("Available"), formatBytes(available)),
                       pair(tr("Committed"), ofTotal(double(info.value("Committed_AS")), double(info.value("CommitLimit")))),
                       pair(tr("Cached"), formatBytes(cached))};
    if (swapTotal > 0)
        stats.append(pair(tr("Swap in use"), ofTotal(swapUsed, swapTotal)));
    QVariantList facts{pair(tr("Installed:"), formatBytes(total)), pair(tr("Kernel:"), formatBytes(kernel)),
                       pair(tr("Shared:"), formatBytes(double(info.value("Shmem"))))};
    if (swapTotal > 0)
        facts.append(pair(tr("Swap:"), formatBytes(swapTotal)));

    return {{"id", "memory"},
            {"kind", "memory"},
            {"title", tr("Memory")},
            {"name", formatBytes(total)},
            {"summary", QStringList{QString("%1 (%2)").arg(ofTotal(used, total), percent(m_memoryPercent))}},
            {"history", m_memoryHistory.list()},
            {"graphs", QVariantList{graph(tr("Memory usage"), formatBytes(total), {QVariant(m_memoryHistory.list())})}},
            {"composition", QVariantList{part(tr("In use"), inUse, "full"), part(tr("Modified"), modified, "strong"),
                                         part(tr("Standby"), standby, "light"), part(tr("Free"), free, "none")}},
            {"stats", stats},
            {"facts", facts}};
}

// ---------- Disks ----------

// The disks the system is on: where / is mounted from, down through
// encryption and volumes to the disks themselves.
QStringList Performance::systemDisks() const {
    QString device;
    const QList<QByteArray> mounts = ProcFs::read((m_tools.proc + "/self/mounts").toLocal8Bit(), 1 << 18).split('\n');
    for (const QByteArray &line : mounts) {
        const QList<QByteArray> f = line.split(' ');
        if (f.size() > 1 && f.at(1) == "/" && f.at(0).startsWith("/dev/"))
            device = QFileInfo(QString::fromLocal8Bit(f.at(0))).canonicalFilePath().section('/', -1);
    }
    QStringList out, queue{device};
    for (int guard = 0; !queue.isEmpty() && guard < 64; ++guard) {
        const QString name = queue.takeFirst();
        if (name.isEmpty())
            continue;
        const QString at = m_tools.sys + "/class/block/" + name;
        const QStringList slaves = QDir(at + "/slaves").entryList(QDir::Dirs | QDir::NoDotAndDotDot);
        if (!slaves.isEmpty()) {
            queue.append(slaves);
            continue;
        }
        // A partition is a folder inside its disk's.
        if (QFileInfo::exists(at + "/partition"))
            out.append(QFileInfo(QFileInfo(at).canonicalFilePath()).dir().dirName());
        else
            out.append(name);
    }
    return out;
}

QVariantList Performance::disks(double seconds) {
    const auto counters = ProcFs::parseDiskstats(ProcFs::read((m_tools.proc + "/diskstats").toLocal8Bit(), 1 << 18));
    static const QRegularExpression skipped("^(loop|ram|zram|dm-|md|sr|fd|nbd)");
    QStringList names = QDir(m_tools.sys + "/block").entryList(QDir::Dirs | QDir::NoDotAndDotDot);
    names.erase(std::remove_if(names.begin(), names.end(), [&](const QString &n) {
        return skipped.match(n).hasMatch() || !counters.contains(n.toLatin1());
    }), names.end());
    for (auto it = m_disks.begin(); it != m_disks.end();)
        it = names.contains(it.key()) ? std::next(it) : m_disks.erase(it);

    QStringList system;
    bool systemAsked = false;
    QVariantList out;
    m_diskPercent = 0;
    int index = 0;
    for (const QString &name : std::as_const(names)) {
        const qint64 bytes = readSys("block/" + name + "/size").toLongLong() * 512;
        if (bytes <= 0)
            continue;  // an empty card reader
        Disk &d = m_disks[name];
        if (!d.known || d.bytes != bytes) {
            if (!systemAsked) {
                system = systemDisks();
                systemAsked = true;
            }
            d.known = true;
            d.bytes = bytes;
            d.model = QString::fromUtf8(readSys("block/" + name + "/device/model")).simplified();
            d.system = system.contains(name);
            const bool usb = QFileInfo(m_tools.sys + "/block/" + name).canonicalFilePath().contains("/usb");
            d.type = name.startsWith("nvme") ? tr("SSD (NVMe)")
                   : usb ? tr("USB")
                   : name.startsWith("mmcblk") ? tr("SD card")
                   : readSys("block/" + name + "/queue/rotational") == "1" ? tr("HDD")
                   : readSys("block/" + name + "/removable") == "1" ? tr("Removable") : tr("SSD");
        }
        const ProcFs::DiskCounters now = counters.value(name.toLatin1());
        double active = 0, read = 0, write = 0, response = 0;
        if (d.seen && seconds > 0) {
            active = std::clamp(double(now.busyMs - d.last.busyMs) / (seconds * 1000), 0.0, 1.0);
            read = double(now.readSectors - d.last.readSectors) * 512 / seconds;
            write = double(now.writeSectors - d.last.writeSectors) * 512 / seconds;
            const double done = double((now.reads - d.last.reads) + (now.writes - d.last.writes));
            response = done > 0 ? double((now.readMs - d.last.readMs) + (now.writeMs - d.last.writeMs)) / done : 0;
        }
        d.last = now;
        d.seen = true;
        d.active.push(active);
        d.read.push(read);
        d.write.push(write);
        m_diskPercent = std::max(m_diskPercent, active * 100);
        const double top = niceCeiling(std::max(d.read.peak(), d.write.peak()), 100 * 1024);

        QVariantList facts{pair(tr("Capacity:"), formatBytes(double(bytes)))};
        if (!d.model.isEmpty())
            facts.append(pair(tr("Model:"), d.model));
        facts.append(pair(tr("System disk:"), d.system ? tr("Yes") : tr("No")));
        facts.append(pair(tr("Type:"), d.type));
        out.append(QVariantMap{
            {"id", "disk:" + name},
            {"kind", "disk"},
            {"title", tr("Disk %1 (%2)").arg(index++).arg(name)},
            {"name", d.model},
            {"summary", QStringList{d.type, percent(active * 100)}},
            {"history", d.active.list()},
            {"graphs", QVariantList{graph(tr("Active time"), "100%", {QVariant(d.active.list())}),
                                    graph(tr("Disk transfer rate"), formatSpeed(top),
                                          {QVariant(d.read.list(top)), QVariant(d.write.list(top))})}},
            {"legend", QStringList{tr("Read"), tr("Write")}},
            {"stats", QVariantList{pair(tr("Active time"), percent(active * 100)),
                                   pair(tr("Average response time"), number(response, 1) + " ms"),
                                   pair(tr("Read speed"), formatSpeed(read)), pair(tr("Write speed"), formatSpeed(write))}},
            {"facts", facts}});
    }
    return out;
}

// ---------- Network ----------

QVariantList Performance::networks(double seconds) {
    // Addresses, by interface.
    QHash<QString, QStringList> v4, v6;
    ifaddrs *addresses = nullptr;
    if (::getifaddrs(&addresses) == 0) {
        for (const ifaddrs *a = addresses; a; a = a->ifa_next) {
            if (!a->ifa_addr || (a->ifa_addr->sa_family != AF_INET && a->ifa_addr->sa_family != AF_INET6))
                continue;
            char host[NI_MAXHOST];
            const bool six = a->ifa_addr->sa_family == AF_INET6;
            if (::getnameinfo(a->ifa_addr, six ? sizeof(sockaddr_in6) : sizeof(sockaddr_in), host, sizeof host, nullptr, 0,
                              NI_NUMERICHOST) != 0)
                continue;
            // Without the "%enp7s0" of a link-local address.
            (six ? v6 : v4)[QString::fromLatin1(a->ifa_name)].append(QString::fromLatin1(host).section('%', 0, 0));
        }
        ::freeifaddrs(addresses);
    }

    QStringList names = QDir(m_tools.sys + "/class/net").entryList(QDir::Dirs | QDir::NoDotAndDotDot);
    // Real adapters that are connected: not the loopback, bridges or tunnels.
    names.erase(std::remove_if(names.begin(), names.end(), [&](const QString &n) {
        return !QFileInfo::exists(m_tools.sys + "/class/net/" + n + "/device") || readSys("class/net/" + n + "/operstate") != "up";
    }), names.end());
    for (auto it = m_nets.begin(); it != m_nets.end();)
        it = names.contains(it.key()) ? std::next(it) : m_nets.erase(it);

    QVariantList out;
    int wired = 0, wireless = 0;
    m_linkBits = 0;
    m_networkPercent = -1;
    for (const QString &name : std::as_const(names)) {
        const QString at = "class/net/" + name + "/";
        const bool wifi = QFileInfo::exists(m_tools.sys + "/" + at + "wireless") || QFileInfo::exists(m_tools.sys + "/" + at + "phy80211");
        Net &n = m_nets[name];
        if (!n.known) {
            n.known = true;
            if (!m_pciIdsRead) {
                m_pciIds = ProcFs::read(m_tools.pciIds.toLocal8Bit(), 1 << 22);
                m_pciIdsRead = true;
            }
            n.product = pciName(m_pciIds, readSys(at + "device/vendor"), readSys(at + "device/device"));
        }
        const quint64 rx = readSys(at + "statistics/rx_bytes").toULongLong(), tx = readSys(at + "statistics/tx_bytes").toULongLong();
        const double down = n.seen && seconds > 0 && rx >= n.rx ? double(rx - n.rx) / seconds : 0;
        const double up = n.seen && seconds > 0 && tx >= n.tx ? double(tx - n.tx) / seconds : 0;
        n.rx = rx;
        n.tx = tx;
        n.seen = true;
        n.down.push(down);
        n.up.push(up);
        // In bits: 100 Kbps at least, as Windows' graph starts.
        const double top = niceCeiling(std::max(n.down.peak(), n.up.peak()), 12500);
        int &count = wifi ? wireless : wired;
        const QString title = (wifi ? tr("Wi-Fi") : tr("Ethernet")) + (count > 0 ? QString(" %1").arg(count + 1) : QString());
        ++count;

        QVariantList facts{pair(tr("Adapter name:"), name), pair(tr("Connection type:"), wifi ? tr("802.11") : tr("Ethernet"))};
        const double mbps = readSys(at + "speed").toDouble();
        if (mbps > 0) {
            m_linkBits = std::max(m_linkBits, mbps * 1e6);
            m_networkPercent = std::max(m_networkPercent, std::min(100.0, 100 * std::max(up, down) * 8 / (mbps * 1e6)));
        }
        if (!wifi && mbps > 0)
            facts.append(pair(tr("Link speed:"), mbps >= 1000 ? number(mbps / 1000, mbps >= 10000 || std::fmod(mbps, 1000) == 0 ? 0 : 1) + " Gbps"
                                                              : number(mbps) + " Mbps"));
        if (v4.contains(name))
            facts.append(pair(tr("IPv4 address:"), v4.value(name).first()));
        if (v6.contains(name))
            facts.append(pair(tr("IPv6 address:"), v6.value(name).first()));
        out.append(QVariantMap{
            {"id", "net:" + name},
            {"kind", "network"},
            {"title", title},
            {"name", n.product.isEmpty() ? name : n.product},
            {"summary", QStringList{name, tr("S: %1  R: %2").arg(formatBits(up), formatBits(down))}},
            {"history", n.down.list(top)},
            {"graphs", QVariantList{graph(tr("Throughput"), formatBits(top), {QVariant(n.down.list(top)), QVariant(n.up.list(top))})}},
            {"legend", QStringList{tr("Receive"), tr("Send")}},
            {"stats", QVariantList{pair(tr("Send"), formatBits(up)), pair(tr("Receive"), formatBits(down))}},
            {"facts", facts}});
    }
    return out;
}

// ---------- Graphics ----------

QVariantList Performance::gpus() {
    // nvidia-smi gone quiet (the driver reloading, say): start it again, and
    // meanwhile show nothing stale.
    if (!m_tools.nvidiaSmi.isEmpty() && m_tools.interval > 0) {
        if (m_nvidia.state() == QProcess::NotRunning)
            startNvidia();
        if (m_nvidiaSeen.isValid() && m_nvidiaSeen.elapsed() > 5000)
            m_nvidiaCards.clear();
    }

    struct Card {
        QString address, name, driver;
        QVariant busy, memoryUsed, memoryTotal, sharedUsed, sharedTotal, temperature, power, fan, encode, decode;
    };
    QList<Card> cards;
    QSet<QString> seen;
    for (const QVariantMap &n : std::as_const(m_nvidiaCards)) {
        Card c;
        c.address = n.value("address").toString();
        c.name = n.value("name").toString();
        if (!c.name.startsWith("NVIDIA"))
            c.name.prepend("NVIDIA ");
        c.driver = n.value("driver").toString();
        c.busy = n.value("busy");
        const double mib = 1024.0 * 1024.0;
        if (n.value("memoryTotal").isValid()) {
            c.memoryUsed = n.value("memoryUsed").toDouble() * mib;
            c.memoryTotal = n.value("memoryTotal").toDouble() * mib;
        }
        c.temperature = n.value("temperature");
        c.power = n.value("power");
        c.fan = n.value("fan");
        c.encode = n.value("encode");
        c.decode = n.value("decode");
        cards.append(c);
        seen.insert(c.address);
    }
    // Cards that say how busy they are in /sys (AMD's).
    static const QRegularExpression cardDir("^card[0-9]+$");
    const QStringList drm = QDir(m_tools.sys + "/class/drm").entryList(QDir::Dirs | QDir::NoDotAndDotDot).filter(cardDir);
    for (const QString &card : drm) {
        const QString at = "class/drm/" + card + "/device/";
        const QString address = QFileInfo(m_tools.sys + "/class/drm/" + card + "/device").canonicalFilePath().section('/', -1);
        if (seen.contains(address) || !QFileInfo::exists(m_tools.sys + "/" + at + "gpu_busy_percent"))
            continue;
        seen.insert(address);
        Card c;
        c.address = address;
        Gpu &known = m_gpus[address];
        if (known.name.isEmpty()) {
            if (!m_pciIdsRead) {
                m_pciIds = ProcFs::read(m_tools.pciIds.toLocal8Bit(), 1 << 22);
                m_pciIdsRead = true;
            }
            known.name = pciName(m_pciIds, readSys(at + "vendor"), readSys(at + "device"));
            if (known.name.isEmpty())
                known.name = tr("Graphics card");
        }
        c.name = known.name;
        c.driver = QFileInfo(m_tools.sys + "/" + at + "driver").canonicalFilePath().section('/', -1);
        c.busy = readSys(at + "gpu_busy_percent").toDouble();
        if (readSys(at + "mem_info_vram_total").toDouble() > 0) {
            c.memoryUsed = readSys(at + "mem_info_vram_used").toDouble();
            c.memoryTotal = readSys(at + "mem_info_vram_total").toDouble();
        }
        if (readSys(at + "mem_info_gtt_total").toDouble() > 0) {
            c.sharedUsed = readSys(at + "mem_info_gtt_used").toDouble();
            c.sharedTotal = readSys(at + "mem_info_gtt_total").toDouble();
        }
        const QStringList monitors = QDir(m_tools.sys + "/" + at + "hwmon").entryList({"hwmon*"}, QDir::Dirs);
        if (!monitors.isEmpty()) {
            const QString hw = at + "hwmon/" + monitors.first() + "/";
            const QByteArray temperature = readSys(hw + "temp1_input");
            if (!temperature.isEmpty())
                c.temperature = temperature.toDouble() / 1000;
            QByteArray power = readSys(hw + "power1_average");
            if (power.isEmpty())
                power = readSys(hw + "power1_input");
            if (!power.isEmpty())
                c.power = power.toDouble() / 1e6;
        }
        cards.append(c);
    }
    for (auto it = m_gpus.begin(); it != m_gpus.end();)
        it = seen.contains(it.key()) ? std::next(it) : m_gpus.erase(it);
    std::sort(cards.begin(), cards.end(), [](const Card &a, const Card &b) { return a.address < b.address; });

    QVariantList out;
    int index = 0;
    m_gpuPercent = cards.isEmpty() ? -1 : 0;
    m_gpuTitles.clear();
    for (const Card &c : std::as_const(cards)) {
        m_gpuTitles.insert(c.address, tr("GPU %1").arg(index));
        Gpu &g = m_gpus[c.address];
        const double busy = c.busy.isValid() ? std::clamp(c.busy.toDouble() / 100, 0.0, 1.0) : 0;
        const double total = c.memoryTotal.toDouble(), used = c.memoryUsed.toDouble();
        const double sharedTotal = c.sharedTotal.toDouble(), sharedUsed = c.sharedUsed.toDouble();
        g.busy.push(busy);
        m_gpuPercent = std::max(m_gpuPercent, busy * 100);
        g.memory.push(total > 0 ? used / total : 0);
        g.shared.push(sharedTotal > 0 ? sharedUsed / sharedTotal : 0);

        QVariantList graphs{graph(tr("Utilization"), "100%", {QVariant(g.busy.list())})};
        QVariantList stats{pair(tr("Utilization"), percent(busy * 100))};
        if (total > 0) {
            graphs.append(graph(tr("Dedicated GPU memory usage"), formatBytes(total), {QVariant(g.memory.list())}));
            stats.append(pair(tr("Dedicated GPU memory"), ofTotal(used, total)));
        }
        if (sharedTotal > 0) {
            graphs.append(graph(tr("Shared GPU memory usage"), formatBytes(sharedTotal), {QVariant(g.shared.list())}));
            stats.append(pair(tr("Shared GPU memory"), ofTotal(sharedUsed, sharedTotal)));
        }
        if (c.temperature.isValid())
            stats.append(pair(tr("GPU temperature"), number(std::round(c.temperature.toDouble())) + " °C"));
        if (c.power.isValid())
            stats.append(pair(tr("Power draw"), number(std::round(c.power.toDouble())) + " W"));
        if (c.fan.isValid())
            stats.append(pair(tr("Fan speed"), percent(c.fan.toDouble())));
        if (c.encode.isValid())
            stats.append(pair(tr("Video encode"), percent(c.encode.toDouble())));
        if (c.decode.isValid())
            stats.append(pair(tr("Video decode"), percent(c.decode.toDouble())));

        QVariantList facts;
        if (!c.driver.isEmpty())
            facts.append(pair(c.driver.contains('.') ? tr("Driver version:") : tr("Driver:"), c.driver));
        // "0000:01:00.0", as Windows says where a card is.
        static const QRegularExpression where("^[0-9a-f]{4}:([0-9a-f]{2}):([0-9a-f]{2})\\.([0-9a-f])$");
        const auto match = where.match(c.address);
        if (match.hasMatch())
            facts.append(pair(tr("Physical location:"), tr("PCI bus %1, device %2, function %3")
                                                           .arg(match.captured(1).toInt(nullptr, 16))
                                                           .arg(match.captured(2).toInt(nullptr, 16))
                                                           .arg(match.captured(3).toInt(nullptr, 16))));
        if (total > 0)
            facts.append(pair(tr("Dedicated memory:"), formatBytes(total)));

        out.append(QVariantMap{
            {"id", "gpu:" + c.address},
            {"kind", "gpu"},
            {"title", tr("GPU %1").arg(index++)},
            {"name", c.name},
            {"summary", QStringList{c.name, c.temperature.isValid()
                                                ? QString("%1 (%2 °C)").arg(percent(busy * 100), number(std::round(c.temperature.toDouble())))
                                                : percent(busy * 100)}},
            {"history", g.busy.list()},
            {"graphs", graphs},
            {"stats", stats},
            {"facts", facts}});
    }
    return out;
}

void Performance::sample() {
    const double seconds = m_clock.isValid() ? m_clock.restart() / 1000.0 : 0;
    if (!m_clock.isValid())
        m_clock.start();
    QVariantList devices{cpu(seconds), memory()};
    devices.append(disks(seconds));
    devices.append(networks(seconds));
    devices.append(gpus());
    m_devices = devices;
    emit changed();
}
