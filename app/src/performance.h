#pragma once

#include <QElapsedTimer>
#include <QHash>
#include <QObject>
#include <QProcess>
#include <QTimer>
#include <QVariant>

#include "procfs.h"

// Task Manager's Performance page: the processor, memory, each disk, each
// network connection and each graphics card, sampled once a second with the
// last minute kept for the graphs.
//
// Everything is read from /proc and /sys, except NVIDIA cards, which only
// nvidia-smi tells about (one is kept running, printing a line a second).
// AMD cards say how busy they are and how much memory is used in /sys; Intel
// ones say neither, and are left out.
//
// Each device is a map the page draws without knowing what it is: a title, a
// name, the lines under its small graph, its graphs (each with one or two
// series of 0 to 1), the big figures under them and the facts beside those.
class Performance : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList devices READ devices NOTIFY changed)
    Q_PROPERTY(double cpuPercent READ cpuPercent NOTIFY changed)
    Q_PROPERTY(double memoryPercent READ memoryPercent NOTIFY changed)
    Q_PROPERTY(double diskPercent READ diskPercent NOTIFY changed)
    // The busiest connection's share of its link (-1 where no link says its speed).
    Q_PROPERTY(double networkPercent READ networkPercent NOTIFY changed)
    // The busiest graphics card (-1 with none).
    Q_PROPERTY(double gpuPercent READ gpuPercent NOTIFY changed)
    // How often it looks, in milliseconds; 0 is paused.
    Q_PROPERTY(int interval READ interval WRITE setInterval NOTIFY intervalChanged)

public:
    struct Tools {
        QString proc = "/proc";
        QString sys = "/sys";
        QString nvidiaSmi;
        QString pciIds = "/usr/share/hwdata/pci.ids";
        int interval = 1000;  // 0: only when sample() is called
    };
    static constexpr int Samples = 60;

    explicit Performance(const Tools &tools = defaultTools(), QObject *parent = nullptr);
    ~Performance() override;

    QVariantList devices() const { return m_devices; }
    double cpuPercent() const { return m_cpuPercent; }
    double memoryPercent() const { return m_memoryPercent; }
    double diskPercent() const { return m_diskPercent; }
    double networkPercent() const { return m_networkPercent; }
    double gpuPercent() const { return m_gpuPercent; }
    // The fastest connected link, in bits a second (0 when none says).
    double linkBits() const { return m_linkBits; }
    // Each card's title ("GPU 0") by its PCI address.
    QHash<QString, QString> gpuTitles() const { return m_gpuTitles; }
    int interval() const { return m_interval; }
    void setInterval(int ms);

    Q_INVOKABLE void sample();
    // How many processes and threads there are, which Processes counts.
    void setCounts(int processes, int threads);

    // "AMD Radeon 610M", "Realtek RTL8125 2.5GbE Controller": a PCI device by
    // its numbers ("0x1002", "0x13c0") in pci.ids; empty if it isn't there.
    static QString pciName(const QByteArray &pciIds, const QString &vendor, const QString &device);
    // The top of a graph of rates: the next of 1, 2, 5, 10, … at or above the peak.
    static double niceCeiling(double peak, double least);
    // "48K", "1024K", "32M" in a cache's size file, in bytes.
    static qint64 cacheBytes(const QByteArray &size);
    // One line of nvidia-smi's CSV, by the columns asked for.
    static QVariantMap parseNvidiaLine(const QByteArray &line);
    static const QStringList NvidiaColumns;
    static Tools defaultTools();

signals:
    void changed();
    void intervalChanged();

private:
    struct History {
        QList<double> values;
        void push(double v);
        double peak() const;
        QVariantList list(double scale = 1) const;
    };
    struct Disk {
        ProcFs::DiskCounters last;
        bool seen = false;
        History active, read, write;
        QString model, type;
        qint64 bytes = 0;
        bool system = false, known = false;
    };
    struct Net {
        quint64 rx = 0, tx = 0;
        bool seen = false;
        History down, up;
        QString product;
        bool known = false;
    };
    struct Gpu {
        History busy, memory, shared;
        QString name;
    };

    QByteArray readSys(const QString &path) const;
    void readCpuFacts();
    QVariantMap cpu(double seconds);
    QVariantMap memory();
    QVariantList disks(double seconds);
    QVariantList networks(double seconds);
    QVariantList gpus();
    QStringList systemDisks() const;
    void startNvidia();

    Tools m_tools;
    QVariantList m_devices;
    double m_cpuPercent = 0, m_memoryPercent = 0, m_diskPercent = 0, m_networkPercent = -1, m_gpuPercent = -1, m_linkBits = 0;
    int m_interval = 1000;
    QHash<QString, QString> m_gpuTitles;
    History m_cpuKernel;
    QList<History> m_coreKernel;
    int m_processes = 0, m_threads = 0;
    QElapsedTimer m_clock;
    QTimer m_timer;

    ProcFs::Stat m_lastStat;
    History m_cpuHistory;
    QList<History> m_coreHistory;
    QString m_cpuModel, m_baseSpeed, m_baseSpeedLabel, m_virtualization;
    int m_sockets = 0, m_cores = 0, m_logical = 0;
    qint64 m_cache[4] = {0, 0, 0, 0};

    History m_memoryHistory;
    QHash<QString, Disk> m_disks;
    QHash<QString, Net> m_nets;
    QHash<QString, Gpu> m_gpus;
    QByteArray m_pciIds;
    bool m_pciIdsRead = false;

    QProcess m_nvidia;
    QByteArray m_nvidiaBuffer;
    QHash<QString, QVariantMap> m_nvidiaCards;  // by PCI address
    QElapsedTimer m_nvidiaSeen;
};
