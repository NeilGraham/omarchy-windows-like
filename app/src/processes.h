#pragma once

#include <QElapsedTimer>
#include <QHash>
#include <QObject>
#include <QProcess>
#include <QSet>
#include <QTimer>
#include <QVariant>

#include "rowmodel.h"

// Task Manager's processes, sampled from /proc once a second (or as often as
// its settings say).
//
// Processes, as Windows groups them: Apps (whatever has a window, which
// Hyprland is asked for, with everything it started), Background processes
// (the rest of what is yours) and System processes (everybody else's, and the
// kernel's threads as one). Users is the same by whose they are; Details is
// every process on its own.
//
// CPU is the share of all processors together, as in Windows. Memory is what
// is the process's alone (resident, less what it shares), like Windows'
// private working set. Disk is what it read and wrote in the last second,
// which Linux only tells about your own processes. Network is what your own
// processes' TCP connections sent and received (ss): Linux counts no other
// traffic by process. GPU is how busy it keeps a graphics card (nvidia-smi
// for NVIDIA's, the driver's fdinfo for the others). Publisher is where its
// program's package came from (pacman).
class Processes : public QObject {
    Q_OBJECT
    Q_PROPERTY(RowModel *grouped READ grouped CONSTANT)
    Q_PROPERTY(RowModel *users READ users CONSTANT)
    Q_PROPERTY(RowModel *details READ details CONSTANT)
    Q_PROPERTY(QString sortKey READ sortKey WRITE setSortKey NOTIFY viewChanged)
    Q_PROPERTY(bool sortDescending READ sortDescending WRITE setSortDescending NOTIFY viewChanged)
    Q_PROPERTY(QString usersSortKey READ usersSortKey WRITE setUsersSortKey NOTIFY viewChanged)
    Q_PROPERTY(bool usersSortDescending READ usersSortDescending WRITE setUsersSortDescending NOTIFY viewChanged)
    Q_PROPERTY(QString detailsSortKey READ detailsSortKey WRITE setDetailsSortKey NOTIFY viewChanged)
    Q_PROPERTY(bool detailsSortDescending READ detailsSortDescending WRITE setDetailsSortDescending NOTIFY viewChanged)
    Q_PROPERTY(QString filter READ filter WRITE setFilter NOTIFY viewChanged)
    // Apps, Background processes and System processes apart (View ▸ Group by type).
    Q_PROPERTY(bool groupByType READ groupByType WRITE setGroupByType NOTIFY viewChanged)
    // Resource values: memory, disk and network as percents rather than amounts.
    Q_PROPERTY(QStringList percents READ percents WRITE setPercents NOTIFY viewChanged)
    // How often it looks, in milliseconds; 0 is paused.
    Q_PROPERTY(int interval READ interval WRITE setInterval NOTIFY intervalChanged)
    Q_PROPERTY(int processCount READ processCount NOTIFY sampled)
    Q_PROPERTY(int threadCount READ threadCount NOTIFY sampled)
    Q_PROPERTY(double memoryTotal READ memoryTotal NOTIFY sampled)
    // Whether anything says how much of a graphics card each process uses.
    Q_PROPERTY(bool gpuKnown READ gpuKnown NOTIFY sampled)
    Q_PROPERTY(QString error READ error NOTIFY errorChanged)

public:
    struct Tools {
        QString proc = "/proc";
        QString cgroup = "/sys/fs/cgroup";
        QString hyprctl;               // asked for the windows; none without it
        QString ss;                    // the network column; none without it
        QString nvidiaSmi;             // NVIDIA cards' use by process
        QString pacman;                // publishers and descriptions
        QString systemctl;             // efficiency mode
        QString busctl;
        QStringList applicationDirs;   // .desktop files, the user's first
        QString pkexec;                // ends other users' processes, after asking
        QStringList opener;            // run with the folder to open after it
        int interval = 1000;           // 0: only when sample() is called
    };
    struct Process {
        int pid = 0, ppid = 0, uid = -1, threads = 0, nice = 0;
        QString name, comm, command, user, exe, cgroup;
        char state = '?';
        bool kernel = false;
        quint64 startTime = 0, ticks = 0, io = 0;
        double cpu = 0;      // percent of all processors
        double memory = 0;   // bytes
        double disk = 0;     // bytes a second
        double network = 0;  // bytes a second
        double gpu = 0;      // percent of its busiest card's engine
        double gpuMemory = 0;  // bytes of a card's own memory
        QString gpuEngine;     // "GPU 0 - 3D"
        bool ioKnown = false, efficient = false;
    };
    struct Window {
        int pid = 0;
        QString appClass, title, address;
    };
    struct App {
        QString name, icon;
    };
    struct Group {
        int root = 0;
        QString section;   // apps, background, system
        QList<int> pids;   // the root first
        QString appClass;  // of an app's first window
    };

    explicit Processes(const Tools &tools = defaultTools(), QObject *parent = nullptr);
    ~Processes() override;

    RowModel *grouped() { return &m_grouped; }
    RowModel *users() { return &m_users; }
    RowModel *details() { return &m_details; }
    QString sortKey() const { return m_sortKey; }
    bool sortDescending() const { return m_sortDescending; }
    QString usersSortKey() const { return m_usersSortKey; }
    bool usersSortDescending() const { return m_usersSortDescending; }
    QString detailsSortKey() const { return m_detailsSortKey; }
    bool detailsSortDescending() const { return m_detailsSortDescending; }
    QString filter() const { return m_filter; }
    bool groupByType() const { return m_groupByType; }
    QStringList percents() const { return m_percents; }
    int interval() const { return m_interval; }
    int processCount() const { return m_processCount; }
    int threadCount() const { return m_threadCount; }
    double memoryTotal() const { return m_memoryTotal; }
    bool gpuKnown() const { return !m_tools.nvidiaSmi.isEmpty() || m_drmSeen; }
    QString error() const { return m_error; }

    void setSortKey(const QString &key);
    void setSortDescending(bool descending);
    void setUsersSortKey(const QString &key);
    void setUsersSortDescending(bool descending);
    void setDetailsSortKey(const QString &key);
    void setDetailsSortDescending(bool descending);
    void setFilter(const QString &filter);
    void setGroupByType(bool on);
    void setPercents(const QStringList &percents);
    void setInterval(int ms);

    // Reads /proc now, and lays the rows out again.
    Q_INVOKABLE void sample();
    // Opens or closes a group ("g:1234" on Processes, "u:1000" on Users).
    Q_INVOKABLE void toggle(const QString &key);
    Q_INVOKABLE void setExpanded(const QString &key, bool expanded);
    Q_INVOKABLE void setAllExpanded(bool expanded);
    // Asks the processes to close (SIGTERM), or ends them outright (SIGKILL).
    // Somebody else's are ended through pkexec, which asks for the password.
    Q_INVOKABLE void endTask(const QVariantList &pids, bool force = false);
    // A process and everything it started, and theirs: End process tree.
    Q_INVOKABLE QVariantList tree(int pid) const;
    // Run new task: a command line, as typed.
    Q_INVOKABLE void run(const QString &command);
    // The folder the process's program is in, in Files.
    Q_INVOKABLE void openLocation(int pid);
    // Get Info on the process's program.
    Q_INVOKABLE void properties(int pid);
    // Brings a window (Hyprland's address for it) to the front.
    Q_INVOKABLE void focusWindow(const QString &address);
    // Efficiency mode: the processes run only when nothing else wants the
    // processor (systemd's CPUWeight=idle on what they run in; a group that
    // shares that with others gets a scope of its own first). Your own only.
    Q_INVOKABLE void setEfficiency(const QVariantList &pids, bool on);
    // Whether efficiency mode can be set for these at all.
    Q_INVOKABLE bool canSetEfficiency(const QVariantList &pids) const;
    // Base priority, as Windows names them: 19, 5, 0, -5, -10 (Low to High).
    // Higher than it is asks for the password (pkexec renice).
    Q_INVOKABLE void setPriority(const QVariantList &pids, int nice);
    // Who published a program (a path, or a command whose program is
    // looked for): asked of pacman once, "" until it has answered.
    Q_INVOKABLE QString publisherOf(const QString &program);
    Q_INVOKABLE void clearError() { setError({}); }

    const QHash<int, Process> &processes() const { return m_processes; }
    void setWindows(const QList<Window> &windows);
    // From Performance: how busy the disks are (percent), the network's
    // speed in bits a second (0 when not known), and each card's name by its
    // PCI address ("GPU 0").
    void setDevices(double diskPercent, double linkBits, const QHash<QString, QString> &gpuTitles);

    // The name to show: the program's own, in full where the kernel cut it at
    // 15 letters, unless the process renamed itself ("Web Content").
    static QString displayName(const QString &comm, const QByteArray &cmdline);
    // The command line, its arguments apart by spaces.
    static QString commandLine(const QByteArray &cmdline);
    static QList<Window> parseClients(const QByteArray &hyprctlJson);
    // Which processes go together, and under what.
    static QList<Group> groupProcesses(const QHash<int, Process> &all, const QList<Window> &windows, int uid);
    // Desktop entries by what a window may call itself: the entry's id, its
    // StartupWMClass, the last part of a dotted id, the program it runs.
    static QHash<QString, App> readApplications(const QStringList &dirs);
    static App appFor(const QHash<QString, App> &apps, const QString &appClass);
    // Lua for `hyprctl eval` that focuses a window (Hyprland's selector for
    // it) without carrying the pointer to it, as Hyprland otherwise does:
    // pointer warps are off while it runs, and as they were after.
    static QString focusLua(const QString &selector);
    static QString percentText(double percent);
    static QString memoryText(double bytes);
    static QString networkText(double bytesPerSecond);
    // Windows' names for nice values: Low, Below normal, Normal, Above normal, High, Realtime.
    static QString priorityText(int nice);
    static Tools defaultTools();

signals:
    void sampled();
    void viewChanged();
    void intervalChanged();
    void errorChanged();
    void publishersChanged();

private:
    void rebuild();
    void askWindows();
    void askNetwork();
    void takeNetwork(const QByteArray &output);
    void startPmon();
    void takePmon();
    void sampleDrm(double seconds);
    void askPackages();
    void setError(const QString &error);
    QString readCgroup(int pid) const;
    QString programOf(const Process &p) const;
    QVariantMap processRow(const Process &p, const QString &key, const QString &section = {}) const;
    void decorate(QVariantMap &row, const QString &program) const;
    void addTexts(QVariantMap &row) const;

    Tools m_tools;
    RowModel m_grouped, m_users, m_details;
    QHash<int, Process> m_processes;
    QList<Window> m_windows;
    QHash<QString, App> m_apps;
    QHash<int, QString> m_userNames, m_fullNames;
    QSet<QString> m_expanded;
    QString m_sortKey = "name", m_usersSortKey = "name", m_detailsSortKey = "name", m_filter, m_error;
    bool m_sortDescending = false, m_usersSortDescending = false, m_detailsSortDescending = false, m_groupByType = true;
    QStringList m_percents;
    int m_interval = 1000;
    int m_processCount = 0, m_threadCount = 0, m_uid = 0;
    double m_memoryTotal = 0, m_diskPercent = 0, m_linkBits = 0;
    quint64 m_lastTotal = 0;
    long m_pageSize = 4096;
    QElapsedTimer m_clock;
    QTimer m_timer;
    QProcess m_clients;
    QTimer m_clientsTimeout;
    int m_tick = 0;

    // Network, by connection, and what it adds up to by process.
    QProcess m_ss;
    QElapsedTimer m_ssClock;
    QHash<QByteArray, QPair<quint64, quint64>> m_sockets;
    QHash<int, double> m_network;
    bool m_ssSeen = false;

    // Graphics cards.
    QHash<QString, QString> m_gpuTitles;  // PCI address -> "GPU 0"
    QProcess m_pmon, m_nvidiaIndex;
    QByteArray m_pmonBuffer;
    QTimer m_pmonFlush;
    QHash<int, QString> m_nvidiaAddress;  // nvidia-smi's index -> PCI address
    QHash<int, QPair<double, QString>> m_nvidiaUse;  // pid -> percent, engine
    QHash<int, double> m_nvidiaMemory;
    QHash<int, QStringList> m_drmFds;  // pid -> its fdinfo files for a card
    QHash<QString, QHash<QString, quint64>> m_drmLast;  // client -> engine -> ns
    QHash<int, QPair<double, QString>> m_drmUse;
    QHash<int, double> m_drmMemory;
    bool m_drmSeen = false;

    // Packages: program -> package, package -> repository and description.
    QProcess m_owners, m_repos, m_infos;
    QHash<QString, QString> m_owner, m_repository, m_description;
    QSet<QString> m_asked, m_waiting, m_waitingExtra;
    bool m_reposAsked = false;
};
