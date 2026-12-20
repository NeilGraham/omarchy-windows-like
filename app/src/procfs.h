#pragma once

#include <QByteArray>
#include <QHash>
#include <QList>
#include <QString>

// What Task Manager reads from /proc, as plain functions over the text, so
// the rules can be tested on canned files.
namespace ProcFs {

struct CpuTimes {
    quint64 busy = 0;  // everything but idle and iowait
    quint64 total = 0;
    quint64 kernel = 0;  // system, irq and softirq: in the kernel
};

struct Stat {
    CpuTimes all;
    QList<CpuTimes> cpus;  // cpu0, cpu1, …
};

// One /proc/<pid>/stat.
struct PidStat {
    int pid = 0;
    QString comm;
    char state = '?';
    int ppid = 0;
    quint64 ticks = 0;  // utime + stime
    int threads = 0;
    quint64 startTime = 0;
    bool kernel = false;  // a kernel thread
    int nice = 0;
    bool valid = false;
};

struct DiskCounters {
    quint64 reads = 0, readSectors = 0, readMs = 0;
    quint64 writes = 0, writeSectors = 0, writeMs = 0;
    quint64 busyMs = 0;
};

// The whole file (as much as /proc gives in one go); empty if it can't be read.
QByteArray read(const QByteArray &path, qsizetype limit = 1 << 16);

Stat parseStat(const QByteArray &text);
// The name may hold spaces and brackets ("(Web Content)", "((sd-pam))").
PidStat parsePidStat(const QByteArray &text);
// /proc/meminfo, in bytes.
QHash<QByteArray, qint64> parseMeminfo(const QByteArray &text);
// /proc/diskstats, by device name.
QHash<QByteArray, DiskCounters> parseDiskstats(const QByteArray &text);
// "Uid:" (the real one) in /proc/<pid>/status; -1 if it isn't there.
int parseUid(const QByteArray &status);

// "40.4 MB", in the binary units Windows calls KB, MB, GB, TB.
QString formatBytes(double bytes, int decimals = 1);
// "1.2 MB/s", always in MB (a column of them reads down).
QString formatRate(double bytesPerSecond);
// "512 KB/s", "1.2 MB/s": in the unit that suits, for a figure on its own.
QString formatSpeed(double bytesPerSecond);
// "8.0 Kbps", as Windows counts network traffic: in bits, by thousands.
QString formatBits(double bytesPerSecond);
// "1:02:03:04" (days, hours, minutes, seconds), as Windows writes up time.
QString formatUptime(qint64 seconds);

}  // namespace ProcFs
