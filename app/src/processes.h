#pragma once

#include <QElapsedTimer>
#include <QHash>
#include <QObject>
#include <QProcess>
#include <QSet>
#include <QTimer>
#include <QVariant>

#include "rowmodel.h"

// Task Manager's processes, sampled from /proc once a second.
//
// Processes, as Windows groups them: Apps (whatever has a window, which
// Hyprland is asked for, with everything it started), Background processes
// (the rest of what is yours) and System processes (everybody else's, and the
// kernel's threads as one). Details is every process on its own.
//
// CPU is the share of all processors together, as in Windows. Memory is what
// is the process's alone (resident, less what it shares), like Windows'
// private working set. Disk is what it read and wrote in the last second, which
// Linux only tells about your own processes. Linux does not say how much of
// the network each process uses, so there is no Network column.
class Processes : public QObject {
    Q_OBJECT
    Q_PROPERTY(RowModel *grouped READ grouped CONSTANT)
    Q_PROPERTY(RowModel *details READ details CONSTANT)
    Q_PROPERTY(QString sortKey READ sortKey WRITE setSortKey NOTIFY viewChanged)
    Q_PROPERTY(bool sortDescending READ sortDescending WRITE setSortDescending NOTIFY viewChanged)
    Q_PROPERTY(QString detailsSortKey READ detailsSortKey WRITE setDetailsSortKey NOTIFY viewChanged)
    Q_PROPERTY(bool detailsSortDescending READ detailsSortDescending WRITE setDetailsSortDescending NOTIFY viewChanged)
    Q_PROPERTY(QString filter READ filter WRITE setFilter NOTIFY viewChanged)
    Q_PROPERTY(int processCount READ processCount NOTIFY sampled)
    Q_PROPERTY(int threadCount READ threadCount NOTIFY sampled)
    Q_PROPERTY(QString error READ error NOTIFY errorChanged)

public:
    struct Tools {
        QString proc = "/proc";
        QString hyprctl;               // asked for the windows; none without it
        QStringList applicationDirs;   // .desktop files, the user's first
        QString pkexec;                // ends other users' processes, after asking
        QStringList opener;            // run with the folder to open after it
        int interval = 1000;           // 0: only when sample() is called
    };
    struct Process {
        int pid = 0, ppid = 0, uid = -1, threads = 0;
        QString name, comm, command, user;
        char state = '?';
        bool kernel = false;
        quint64 startTime = 0, ticks = 0, io = 0;
        double cpu = 0;     // percent of all processors
        double memory = 0;  // bytes
        double disk = 0;    // bytes a second
        bool ioKnown = false;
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
    RowModel *details() { return &m_details; }
    QString sortKey() const { return m_sortKey; }
    bool sortDescending() const { return m_sortDescending; }
    QString detailsSortKey() const { return m_detailsSortKey; }
    bool detailsSortDescending() const { return m_detailsSortDescending; }
    QString filter() const { return m_filter; }
    int processCount() const { return m_processCount; }
    int threadCount() const { return m_threadCount; }
    QString error() const { return m_error; }

    void setSortKey(const QString &key);
    void setSortDescending(bool descending);
    void setDetailsSortKey(const QString &key);
    void setDetailsSortDescending(bool descending);
    void setFilter(const QString &filter);

    // Reads /proc now, and lays the rows out again.
    Q_INVOKABLE void sample();
    // Opens or closes a group ("g:1234") on Processes.
    Q_INVOKABLE void toggle(const QString &key);
    Q_INVOKABLE void setExpanded(const QString &key, bool expanded);
    // Asks the processes to close (SIGTERM), or ends them outright (SIGKILL).
    // Somebody else's are ended through pkexec, which asks for the password.
    Q_INVOKABLE void endTask(const QVariantList &pids, bool force = false);
    // Run new task: a command line, as typed.
    Q_INVOKABLE void run(const QString &command);
    // The folder the process's program is in, in Files.
    Q_INVOKABLE void openLocation(int pid);
    // Brings a window (Hyprland's address for it) to the front.
    Q_INVOKABLE void focusWindow(const QString &address);
    Q_INVOKABLE void clearError() { setError({}); }

    const QHash<int, Process> &processes() const { return m_processes; }
    void setWindows(const QList<Window> &windows);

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
    static Tools defaultTools();

signals:
    void sampled();
    void viewChanged();
    void errorChanged();

private:
    void rebuild();
    void askWindows();
    void setError(const QString &error);
    QVariantMap processRow(const Process &p, const QString &key) const;

    Tools m_tools;
    RowModel m_grouped, m_details;
    QHash<int, Process> m_processes;
    QList<Window> m_windows;
    QHash<QString, App> m_apps;
    QHash<int, QString> m_users;
    QSet<int> m_expanded;
    QString m_sortKey = "name", m_detailsSortKey = "name", m_filter, m_error;
    bool m_sortDescending = false, m_detailsSortDescending = false;
    int m_processCount = 0, m_threadCount = 0, m_uid = 0;
    quint64 m_lastTotal = 0;
    long m_pageSize = 4096;
    QElapsedTimer m_clock;
    QTimer m_timer;
    QProcess m_clients;
    QTimer m_clientsTimeout;
    int m_tick = 0;
};
