#include "procfs.h"

#include <QLocale>
#include <fcntl.h>
#include <unistd.h>

namespace ProcFs {

QByteArray read(const QByteArray &path, qsizetype limit) {
    const int fd = ::open(path.constData(), O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return {};
    QByteArray out;
    char buffer[8192];
    while (out.size() < limit) {
        const ssize_t n = ::read(fd, buffer, sizeof buffer);
        if (n <= 0)
            break;
        out.append(buffer, n);
    }
    ::close(fd);
    return out;
}

static CpuTimes cpuTimes(const QList<QByteArray> &fields) {
    // user nice system idle iowait irq softirq steal (guest time is in user already)
    CpuTimes t;
    for (int i = 1; i < fields.size() && i <= 8; ++i) {
        const quint64 v = fields.at(i).toULongLong();
        t.total += v;
        if (i != 4 && i != 5)
            t.busy += v;
        if (i == 3 || i == 6 || i == 7)
            t.kernel += v;
    }
    return t;
}

Stat parseStat(const QByteArray &text) {
    Stat stat;
    for (const QByteArray &line : text.split('\n')) {
        if (!line.startsWith("cpu"))
            continue;
        const QList<QByteArray> fields = line.simplified().split(' ');
        if (fields.first() == "cpu")
            stat.all = cpuTimes(fields);
        else
            stat.cpus.append(cpuTimes(fields));
    }
    return stat;
}

PidStat parsePidStat(const QByteArray &text) {
    PidStat p;
    const qsizetype open = text.indexOf('(');
    const qsizetype close = text.lastIndexOf(')');
    if (open < 0 || close < open)
        return p;
    p.pid = text.left(open).trimmed().toInt();
    p.comm = QString::fromUtf8(text.mid(open + 1, close - open - 1));
    // After the name: state ppid pgrp session tty tpgid flags minflt cminflt
    // majflt cmajflt utime stime cutime cstime priority nice threads
    // itrealvalue starttime …
    const QList<QByteArray> f = text.mid(close + 1).simplified().split(' ');
    if (f.size() < 20)
        return p;
    p.state = f.at(0).isEmpty() ? '?' : f.at(0).at(0);
    p.ppid = f.at(1).toInt();
    p.kernel = f.at(6).toULongLong() & 0x00200000;  // PF_KTHREAD
    p.ticks = f.at(11).toULongLong() + f.at(12).toULongLong();
    p.nice = f.at(16).toInt();
    p.threads = f.at(17).toInt();
    p.startTime = f.at(19).toULongLong();
    p.valid = p.pid > 0;
    return p;
}

QHash<QByteArray, qint64> parseMeminfo(const QByteArray &text) {
    QHash<QByteArray, qint64> out;
    for (const QByteArray &line : text.split('\n')) {
        const qsizetype colon = line.indexOf(':');
        if (colon < 0)
            continue;
        const QList<QByteArray> value = line.mid(colon + 1).simplified().split(' ');
        qint64 n = value.value(0).toLongLong();
        if (value.value(1) == "kB")
            n *= 1024;
        out.insert(line.left(colon), n);
    }
    return out;
}

QHash<QByteArray, DiskCounters> parseDiskstats(const QByteArray &text) {
    QHash<QByteArray, DiskCounters> out;
    for (const QByteArray &line : text.split('\n')) {
        // major minor name reads merged sectors ms writes merged sectors ms inflight busy-ms …
        const QList<QByteArray> f = line.simplified().split(' ');
        if (f.size() < 13)
            continue;
        DiskCounters d;
        d.reads = f.at(3).toULongLong();
        d.readSectors = f.at(5).toULongLong();
        d.readMs = f.at(6).toULongLong();
        d.writes = f.at(7).toULongLong();
        d.writeSectors = f.at(9).toULongLong();
        d.writeMs = f.at(10).toULongLong();
        d.busyMs = f.at(12).toULongLong();
        out.insert(f.at(2), d);
    }
    return out;
}

int parseUid(const QByteArray &status) {
    qsizetype at = status.startsWith("Uid:") ? 0 : status.indexOf("\nUid:");
    if (at < 0)
        return -1;
    at = status.indexOf(':', at) + 1;
    const qsizetype end = status.indexOf('\n', at);
    const QList<QByteArray> ids = status.mid(at, end < 0 ? -1 : end - at).simplified().split(' ');
    bool ok = false;
    const int uid = ids.value(0).toInt(&ok);
    return ok ? uid : -1;
}

static QString scaled(double value, const QStringList &units, double step, int decimals) {
    int unit = 0;
    while (value >= step && unit < units.size() - 1) {
        value /= step;
        ++unit;
    }
    return QLocale().toString(value, 'f', unit == 0 ? 0 : decimals) + " " + units.at(unit);
}

QString formatBytes(double bytes, int decimals) {
    // Windows never shows plain bytes in Task Manager: it starts at KB.
    return scaled(qMax(0.0, bytes) / 1024, {"KB", "MB", "GB", "TB"}, 1024, decimals);
}

QString formatRate(double bytesPerSecond) {
    // As Windows' Disk column: MB/s from the start, so the column reads down.
    const double mb = qMax(0.0, bytesPerSecond) / (1024 * 1024);
    if (mb < 1000)
        return QLocale().toString(mb, 'f', 1) + " MB/s";
    return QLocale().toString(mb / 1024, 'f', 1) + " GB/s";
}

QString formatSpeed(double bytesPerSecond) {
    const double rate = qMax(0.0, bytesPerSecond);
    if (rate < 1024 * 1024)
        return QLocale().toString(rate / 1024, 'f', 0) + " KB/s";
    return formatRate(rate);
}

QString formatBits(double bytesPerSecond) {
    const double bits = qMax(0.0, bytesPerSecond) * 8;
    if (bits < 1000)
        return QLocale().toString(bits / 1000, 'f', bits > 0 ? 1 : 0) + " Kbps";
    return scaled(bits / 1000, {"Kbps", "Mbps", "Gbps"}, 1000, 1);
}

QString formatUptime(qint64 seconds) {
    const auto two = [](qint64 n) { return QString::number(n).rightJustified(2, '0'); };
    return QString("%1:%2:%3:%4").arg(seconds / 86400).arg(two(seconds / 3600 % 24), two(seconds / 60 % 60), two(seconds % 60));
}

}  // namespace ProcFs
