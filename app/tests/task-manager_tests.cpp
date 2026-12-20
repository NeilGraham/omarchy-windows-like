#include <QDir>
#include <QFile>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQmlExpression>
#include <QQuickStyle>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QtQml>
#include <QtTest>
#include <unistd.h>

#include "iconprovider.h"
#include "performance.h"
#include "processes.h"
#include "procextras.h"
#include "procfs.h"
#include "tmstartup.h"
#include "areas/apps/appsmodels.h"
#include "rowmodel.h"
#include "services.h"
#include "theme.h"

// Task Manager: what it reads from /proc and /sys (on made-up ones), how it
// groups processes, and that its window loads and can be used.
class TaskManagerTests : public QObject {
    Q_OBJECT

private slots:
    void initTestCase()
    {
        QQuickStyle::setStyle("Material");
        QLocale::setDefault(QLocale::c());
    }

    // ---------- /proc ----------

    void statCountsBusyTime()
    {
        const auto stat = ProcFs::parseStat("cpu  100 10 50 800 40 5 5 0 0 0\ncpu0 60 5 25 400 10 0 0 0 0 0\n"
                                            "cpu1 40 5 25 400 30 5 5 0 0 0\nintr 12345\n");
        QCOMPARE(stat.all.total, quint64(1010));
        // Everything but idle and waiting on the disk.
        QCOMPARE(stat.all.busy, quint64(170));
        QCOMPARE(stat.cpus.size(), 2);
        QCOMPARE(stat.cpus[1].busy, quint64(80));
    }

    void pidStatSurvivesOddNames()
    {
        const auto p = ProcFs::parsePidStat("4242 (Web Content) (x)) S 77 4242 4242 0 -1 4194560 1 2 3 4 150 50 0 0 20 0 9 0 9876 1000 200\n");
        QVERIFY(p.valid);
        QCOMPARE(p.pid, 4242);
        QCOMPARE(p.comm, QString("Web Content) (x)"));
        QCOMPARE(p.state, 'S');
        QCOMPARE(p.ppid, 77);
        QCOMPARE(p.ticks, quint64(200));
        QCOMPARE(p.threads, 9);
        QCOMPARE(p.startTime, quint64(9876));
        QVERIFY(!p.kernel);
        // A kernel thread, by its flags.
        QVERIFY(ProcFs::parsePidStat("2 (kthreadd) S 0 0 0 0 -1 2129984 0 0 0 0 0 5 0 0 20 0 1 0 1 0 0\n").kernel);
        QVERIFY(!ProcFs::parsePidStat("garbage").valid);
        QVERIFY(!ProcFs::parsePidStat("12 (short) S 1").valid);
    }

    void meminfoAndDiskstats()
    {
        const auto info = ProcFs::parseMeminfo("MemTotal:       16000000 kB\nMemAvailable:    4000000 kB\nHugePages_Total:       3\n");
        QCOMPARE(info.value("MemTotal"), qint64(16000000) * 1024);
        QCOMPARE(info.value("HugePages_Total"), qint64(3));
        const auto disks = ProcFs::parseDiskstats(" 259       2 nvme0n1 100 5 2048 40 200 7 4096 160 0 90 200 0 0 0 0 0 0\n");
        const auto d = disks.value("nvme0n1");
        QCOMPARE(d.reads, quint64(100));
        QCOMPARE(d.readSectors, quint64(2048));
        QCOMPARE(d.writes, quint64(200));
        QCOMPARE(d.writeSectors, quint64(4096));
        QCOMPARE(d.busyMs, quint64(90));
        QCOMPARE(ProcFs::parseUid("Name:\tx\nUid:\t1000\t1001\t1000\t1000\nGid:\t5\n"), 1000);
        QCOMPARE(ProcFs::parseUid("Name:\tx\n"), -1);
    }

    void figuresAsWindowsWritesThem()
    {
        QCOMPARE(ProcFs::formatBytes(512), QString("1 KB"));
        QCOMPARE(ProcFs::formatBytes(1536.0 * 1024), QString("1.5 MB"));
        QCOMPARE(ProcFs::formatBytes(64.0 * 1024 * 1024 * 1024), QString("64.0 GB"));
        QCOMPARE(ProcFs::formatRate(0), QString("0.0 MB/s"));
        QCOMPARE(ProcFs::formatRate(2.5 * 1024 * 1024), QString("2.5 MB/s"));
        QCOMPARE(ProcFs::formatSpeed(300 * 1024), QString("300 KB/s"));
        QCOMPARE(ProcFs::formatSpeed(3 * 1024 * 1024), QString("3.0 MB/s"));
        // The network in bits, by thousands.
        QCOMPARE(ProcFs::formatBits(0), QString("0 Kbps"));
        QCOMPARE(ProcFs::formatBits(1000), QString("8 Kbps"));
        QCOMPARE(ProcFs::formatBits(2500000), QString("20.0 Mbps"));
        QCOMPARE(ProcFs::formatUptime(93784), QString("1:02:03:04"));
        QCOMPARE(Processes::percentText(0.01), QString("0%"));
        QCOMPARE(Processes::percentText(12.34), QString("12.3%"));
        QCOMPARE(Processes::memoryText(1536.0 * 1024 * 1024), QString("1536.0 MB"));
    }

    // ---------- The list model ----------

    void rowsChangeOnlyWhereTheyDiffer()
    {
        RowModel model;
        const auto row = [](const QString &key, int value) { return QVariantMap{{"key", key}, {"value", value}}; };
        model.setRows({row("a", 1), row("b", 2), row("c", 3)});
        QCOMPARE(model.count(), 3);

        QSignalSpy reset(&model, &RowModel::modelReset);
        QSignalSpy removed(&model, &RowModel::rowsRemoved);
        QSignalSpy inserted(&model, &RowModel::rowsInserted);
        QSignalSpy moved(&model, &RowModel::rowsMoved);
        QSignalSpy changed(&model, &RowModel::dataChanged);

        // The same rows again: nothing to tell.
        model.setRows({row("a", 1), row("b", 2), row("c", 3)});
        QCOMPARE(removed.count() + inserted.count() + moved.count() + changed.count(), 0);

        // b gone, d new, c before a with another value.
        model.setRows({row("c", 30), row("a", 1), row("d", 4)});
        QCOMPARE(reset.count(), 0);
        QCOMPARE(removed.count(), 1);
        QCOMPARE(inserted.count(), 1);
        QCOMPARE(moved.count(), 1);
        QCOMPARE(changed.count(), 1);
        QStringList keys;
        for (int i = 0; i < model.count(); ++i)
            keys.append(model.get(i).value("key").toString());
        QCOMPARE(keys, QStringList({"c", "a", "d"}));
        QCOMPARE(model.get(0).value("value").toInt(), 30);
        QCOMPARE(model.indexOf("d"), 2);
        QCOMPARE(model.indexOf("b"), -1);
    }

    // ---------- Processes ----------

    void namesInFull()
    {
        // Cut at 15 letters by the kernel: the rest from the command line.
        QCOMPARE(Processes::displayName("xdg-desktop-por", QByteArray("/usr/lib/xdg-desktop-portal-hyprland\0", 37)),
                 QString("xdg-desktop-portal-hyprland"));
        // A name the process gave itself stays.
        QCOMPARE(Processes::displayName("Web Content", QByteArray("/usr/lib/firefox/firefox\0-contentproc\0", 38)), QString("Web Content"));
        QCOMPARE(Processes::displayName("kworker/0:1", {}), QString("kworker/0:1"));
        QCOMPARE(Processes::commandLine(QByteArray("sleep\0" "300\0", 10)), QString("sleep 300"));
    }

    void groupsAsWindowsDoes()
    {
        const int me = 1000;
        const auto p = [](int pid, int ppid, const QString &name, int uid, bool kernel = false) {
            Processes::Process x;
            x.pid = pid;
            x.ppid = ppid;
            x.name = x.comm = name;
            x.uid = uid;
            x.kernel = kernel;
            return x;
        };
        QHash<int, Processes::Process> all;
        for (const auto &x : {p(1, 0, "systemd", 0), p(2, 0, "kthreadd", 0, true), p(3, 2, "kworker/0:0", 0, true),
                              p(50, 1, "sshd", 0), p(51, 50, "sshd-session", 0),
                              p(100, 1, "systemd", me), p(110, 100, "Hyprland", me),
                              p(200, 100, "foot", me), p(201, 200, "bash", me), p(202, 201, "firefox", me),
                              p(203, 202, "Web Content", me), p(204, 201, "sleep", me),
                              p(300, 110, "quickshell", me), p(301, 300, "helper", me),
                              p(400, 100, "pipewire", me)})
            all.insert(x.pid, x);
        const QList<Processes::Window> windows{{200, "foot", "~", "0x1"}, {202, "firefox", "Mozilla Firefox", "0x2"},
                                               {202, "firefox", "Another window", "0x3"}, {999, "gone", "", "0x4"}};
        const auto groups = Processes::groupProcesses(all, windows, me);
        QHash<int, Processes::Group> byRoot;
        for (const auto &g : groups)
            byRoot.insert(g.root, g);

        // An app is what has a window, with what it started; an app started
        // from another (a browser from a terminal) is its own.
        QCOMPARE(byRoot[200].section, QString("apps"));
        QCOMPARE(byRoot[200].pids, QList<int>({200, 201, 204}));
        QCOMPARE(byRoot[202].section, QString("apps"));
        QCOMPARE(byRoot[202].pids, QList<int>({202, 203}));
        QCOMPARE(byRoot[202].appClass, QString("firefox"));
        // What the session starts stands on its own, with its helpers.
        QCOMPARE(byRoot[300].section, QString("background"));
        QCOMPARE(byRoot[300].pids, QList<int>({300, 301}));
        QCOMPARE(byRoot[400].pids, QList<int>({400}));
        QCOMPARE(byRoot[110].pids, QList<int>({110}));
        QCOMPARE(byRoot[100].section, QString("background"));
        // Somebody else's: the system's.
        QCOMPARE(byRoot[50].section, QString("system"));
        QCOMPARE(byRoot[50].pids, QList<int>({50, 51}));
        QCOMPARE(byRoot[1].section, QString("system"));
        // The kernel's threads as one.
        QCOMPARE(byRoot[2].section, QString("system"));
        QCOMPARE(byRoot[2].pids, QList<int>({2, 3}));
        QCOMPARE(groups.size(), 9);
    }

    void appsByTheirDesktopEntries()
    {
        QTemporaryDir dir;
        write(dir.filePath("org.mozilla.firefox.desktop"), "[Desktop Entry]\nName=Firefox\nIcon=firefox\nExec=/usr/lib/firefox/firefox %u\n"
                                                             "[Desktop Action new]\nName=New Window\n");
        write(dir.filePath("code.desktop"), "[Desktop Entry]\nName=Visual Studio Code\nIcon=vscode\nStartupWMClass=Code\nExec=env A=b /opt/code/code\n");
        write(dir.filePath("hidden.desktop"), "[Desktop Entry]\nIcon=x\n");
        const auto apps = Processes::readApplications({dir.path()});
        QCOMPARE(Processes::appFor(apps, "org.mozilla.firefox").name, QString("Firefox"));
        // By the last part of the id, by StartupWMClass, by the program run.
        QCOMPARE(Processes::appFor(apps, "firefox").icon, QString("firefox"));
        QCOMPARE(Processes::appFor(apps, "Code").name, QString("Visual Studio Code"));
        QCOMPARE(Processes::appFor(apps, "com.example.Firefox").name, QString("Firefox"));
        QVERIFY(Processes::appFor(apps, "nothing").name.isEmpty());

        const auto windows = Processes::parseClients(R"([{"address":"0xabc","mapped":true,"class":"foot","title":"~","pid":12},
            {"address":"0xdef","mapped":false,"class":"x","title":"","pid":13},
            {"address":"0x123","class":"","initialClass":"kitty","title":"t","pid":14}])");
        QCOMPARE(windows.size(), 2);
        QCOMPARE(windows[0].address, QString("0xabc"));
        QCOMPARE(windows[1].appClass, QString("kitty"));
    }

    void samplesAMadeUpProc()
    {
        QTemporaryDir dir;
        fakeProc(dir, 1000);
        Processes::Tools tools;
        tools.proc = dir.path();
        tools.interval = 0;
        tools.applicationDirs = {dir.filePath("applications")};
        write(dir.filePath("applications/foot.desktop"), "[Desktop Entry]\nName=Foot\nIcon=foot\n");
        Processes processes(tools);
        processes.sample();
        QCOMPARE(processes.processCount(), 5);
        QCOMPARE(processes.threadCount(), 8);
        QCOMPARE(processes.processes()[200].name, QString("foot"));
        QCOMPARE(processes.processes()[201].command, QString("sleep 300"));
        // Resident less shared, in bytes.
        QCOMPARE(processes.processes()[200].memory, double(300 - 100) * ::sysconf(_SC_PAGESIZE));
        QCOMPARE(processes.processes()[200].cpu, 0.0);

        // A second later: foot used 50 of the 1000 ticks there were, and read 3 MB.
        fakeProc(dir, 2000, 50, 3 * 1024 * 1024);
        QTest::qWait(120);
        processes.sample();
        QCOMPARE(processes.processes()[200].cpu, 5.0);
        QVERIFY(processes.processes()[200].disk > 1024 * 1024);

        // No windows: nothing is an app.
        QStringList types, names;
        const auto list = [&] {
            types.clear();
            names.clear();
            for (const auto &row : processes.grouped()->rows()) {
                types.append(row.value("type").toString());
                names.append(row.value("name").toString());
            }
        };
        list();
        QVERIFY(!names.contains("Apps"));
        QVERIFY(names.contains("Background processes"));

        processes.setWindows({{200, "foot", "A terminal", "0x1"}});
        list();
        QCOMPARE(names.mid(0, 2), QStringList({"Apps", "Foot"}));
        const QVariantMap foot = processes.grouped()->get(1);
        QCOMPARE(foot.value("key").toString(), QString("g:200"));
        QCOMPARE(foot.value("icon").toString(), QString("foot"));
        QCOMPARE(foot.value("count").toInt(), 2);
        QCOMPARE(foot.value("cpuText").toString(), QString("5.0%"));
        QCOMPARE(foot.value("pids").toList(), QVariantList({200, 201}));
        QVERIFY(foot.value("expandable").toBool());
        QVERIFY(!foot.value("expanded").toBool());
        QVERIFY(!foot.value("critical").toBool());
        // The kernel's threads: one row, which asks before it is ended.
        const QVariantMap kernel = processes.grouped()->get(processes.grouped()->indexOf("g:2"));
        QCOMPARE(kernel.value("name").toString(), QString("Linux kernel"));
        QVERIFY(kernel.value("critical").toBool());
        QVERIFY(!kernel.value("expandable").toBool());

        // Opened: its processes under it, the window by its title.
        processes.toggle("g:200");
        list();
        QCOMPARE(names.mid(0, 4), QStringList({"Apps", "Foot", "A terminal", "sleep"}));
        QCOMPARE(types.mid(0, 4), QStringList({"section", "group", "process", "process"}));
        processes.setExpanded("g:200", false);
        QCOMPARE(processes.grouped()->indexOf("p:201"), -1);

        // Search: by a process inside a group, and by number.
        processes.setFilter("sleep");
        list();
        QCOMPARE(names, QStringList({"Apps", "Foot"}));
        processes.setFilter("300");
        QCOMPARE(processes.details()->count(), 2);  // pid 300, and "sleep 300"
        processes.setFilter("");

        // Details: every process, the kernel's as one, sorted as asked.
        QCOMPARE(processes.details()->count(), 4);
        processes.setDetailsSortKey("cpu");
        processes.setDetailsSortDescending(true);
        QCOMPARE(processes.details()->get(0).value("key").toString(), QString("d:200"));
        processes.setDetailsSortKey("pid");
        processes.setDetailsSortDescending(false);
        QCOMPARE(processes.details()->get(0).value("pid").toInt(), 2);
        QCOMPARE(processes.details()->get(0).value("threads").toInt(), 2);

        // Processes sorted by memory, the most first, within each section.
        processes.setSortKey("memory");
        processes.setSortDescending(true);
        const int background = processes.grouped()->indexOf("s:background");
        QCOMPARE(processes.grouped()->get(background + 1).value("name").toString(), QString("pipewire"));

        // A process that ends is gone from both.
        QDir(dir.filePath("300")).removeRecursively();
        processes.sample();
        QCOMPARE(processes.grouped()->indexOf("g:300"), -1);
        QCOMPARE(processes.details()->indexOf("d:300"), -1);
    }

    // ---------- Performance ----------

    void namesFromPciIds()
    {
        const QByteArray ids = "# comment\n1002  Advanced Micro Devices, Inc. [AMD/ATI]\n\t13c0  Granite Ridge [Radeon 610M]\n"
                               "\t\t1043 8877  Subsystem\n\t7550  Navi 48\n10ec  Realtek Semiconductor Co., Ltd.\n"
                               "\t8125  RTL8125 2.5GbE Controller\n";
        QCOMPARE(Performance::pciName(ids, "0x1002", "0x13c0"), QString("AMD Radeon 610M"));
        QCOMPARE(Performance::pciName(ids, "0x1002", "0x7550"), QString("AMD Navi 48"));
        QCOMPARE(Performance::pciName(ids, "0x10ec", "0x8125"), QString("Realtek RTL8125 2.5GbE Controller"));
        // Not another vendor's device of the same number, and nothing for the unknown.
        QCOMPARE(Performance::pciName(ids, "0x1002", "0x8125"), QString());
        QCOMPARE(Performance::pciName(ids, "0xffff", "0x0001"), QString());
        QCOMPARE(Performance::pciName({}, "", ""), QString());
    }

    void graphTopsAndCaches()
    {
        QCOMPARE(Performance::niceCeiling(0, 100), 100.0);
        QCOMPARE(Performance::niceCeiling(150, 100), 200.0);
        QCOMPARE(Performance::niceCeiling(201, 100), 500.0);
        QCOMPARE(Performance::niceCeiling(7000, 100), 10000.0);
        QCOMPARE(Performance::cacheBytes("48K\n"), qint64(48) * 1024);
        QCOMPARE(Performance::cacheBytes("32M"), qint64(32) * 1024 * 1024);
        QCOMPARE(Performance::cacheBytes(""), qint64(0));
    }

    void nvidiaLines()
    {
        const auto card = Performance::parseNvidiaLine("00000000:01:00.0, NVIDIA GeForce RTX 5090, 30, 3442, 32607, 38.32, 45.90, [N/A], 620.73.04, 0, 12");
        QCOMPARE(card.value("address").toString(), QString("0000:01:00.0"));
        QCOMPARE(card.value("name").toString(), QString("NVIDIA GeForce RTX 5090"));
        QCOMPARE(card.value("busy").toDouble(), 30.0);
        QCOMPARE(card.value("memoryTotal").toDouble(), 32607.0);
        QCOMPARE(card.value("decode").toDouble(), 12.0);
        // What the card doesn't report is left out.
        QVERIFY(!card.value("fan").isValid());
        QVERIFY(Performance::parseNvidiaLine("No devices were found").isEmpty());
        QCOMPARE(Performance::NvidiaColumns.size(), 11);
    }

    void performanceOnAMadeUpComputer()
    {
        QTemporaryDir dir;
        fakeProc(dir, 1000);
        fakeSys(dir, 1000, 500);
        Performance::Tools tools;
        tools.proc = dir.path();
        tools.sys = dir.filePath("sys");
        tools.pciIds = dir.filePath("pci.ids");
        tools.interval = 0;
        write(tools.pciIds, "1002  Advanced Micro Devices, Inc. [AMD/ATI]\n\t13c0  Granite Ridge [Radeon 610M]\n");
        Performance perf(tools);
        perf.setCounts(5, 8);
        perf.sample();
        // A second later: half of the time busy, 2 MB read, the disk busy for a quarter of it.
        fakeProc(dir, 2000, 50);
        fakeSys(dir, 1000 + 4096, 750);
        QTest::qWait(1000);
        perf.sample();

        QHash<QString, QVariantMap> devices;
        QStringList ids;
        for (const QVariant &d : perf.devices()) {
            devices.insert(d.toMap().value("id").toString(), d.toMap());
            ids.append(d.toMap().value("id").toString());
        }
        // In Windows' order; the loop device and the empty card reader left out.
        QCOMPARE(ids, QStringList({"cpu", "memory", "disk:nvme0n1", "gpu:0000:7a:00.0"}));
        const auto value = [](const QVariantMap &device, const QString &list, const QString &label) {
            for (const QVariant &item : device.value(list).toList())
                if (item.toMap().value("label").toString() == label)
                    return item.toMap().value("value").toString();
            return QString("(none)");
        };

        const QVariantMap cpu = devices["cpu"];
        QCOMPARE(cpu.value("name").toString(), QString("Made-up Processor @ 3.50GHz"));
        QCOMPARE(qRound(perf.cpuPercent()), 50);
        QCOMPARE(value(cpu, "stats", "Utilization"), QString("50%"));
        QCOMPARE(value(cpu, "stats", "Speed"), QString("4.20 GHz"));
        QCOMPARE(value(cpu, "stats", "Processes"), QString("5"));
        QCOMPARE(value(cpu, "stats", "Threads"), QString("8"));
        QCOMPARE(value(cpu, "stats", "Up time"), QString("1:02:03:04"));
        QCOMPARE(value(cpu, "facts", "Base speed:"), QString("3.50 GHz"));
        QCOMPARE(value(cpu, "facts", "Sockets:"), QString("1"));
        QCOMPARE(value(cpu, "facts", "Cores:"), QString("1"));
        QCOMPARE(value(cpu, "facts", "Logical processors:"), QString("2"));
        QCOMPARE(value(cpu, "facts", "Virtualization:"), QString("Enabled"));
        // Data and instructions together, once for the two threads that share them.
        QCOMPARE(value(cpu, "facts", "L1 cache:"), QString("80 KB"));
        QCOMPARE(value(cpu, "facts", "L3 cache:"), QString("32.0 MB"));
        QCOMPARE(cpu.value("cores").toList().size(), 2);
        QCOMPARE(cpu.value("history").toList().size(), 2);
        QCOMPARE(cpu.value("history").toList().last().toDouble(), 0.5);

        const QVariantMap memory = devices["memory"];
        QCOMPARE(qRound(perf.memoryPercent()), 75);
        QCOMPARE(value(memory, "stats", "In use"), QString("12.0 GB"));
        QCOMPARE(value(memory, "stats", "Available"), QString("4.0 GB"));
        QCOMPARE(memory.value("summary").toStringList(), QStringList({"12.0/16.0 GB (75%)"}));
        QCOMPARE(memory.value("composition").toList().size(), 4);

        const QVariantMap disk = devices["disk:nvme0n1"];
        QCOMPARE(disk.value("title").toString(), QString("Disk 0 (nvme0n1)"));
        QCOMPARE(disk.value("name").toString(), QString("Made-up SSD"));
        QCOMPARE(value(disk, "facts", "Capacity:"), QString("1.0 GB"));
        QCOMPARE(value(disk, "facts", "Type:"), QString("SSD (NVMe)"));
        QVERIFY(perf.diskPercent() > 15 && perf.diskPercent() < 30);
        QVERIFY(value(disk, "stats", "Read speed").endsWith("MB/s"));
        QCOMPARE(disk.value("graphs").toList().size(), 2);
        QCOMPARE(disk.value("graphs").toList()[1].toMap().value("series").toList().size(), 2);

        const QVariantMap gpu = devices["gpu:0000:7a:00.0"];
        QCOMPARE(gpu.value("title").toString(), QString("GPU 0"));
        QCOMPARE(gpu.value("name").toString(), QString("AMD Radeon 610M"));
        QCOMPARE(value(gpu, "stats", "Utilization"), QString("37%"));
        QCOMPARE(value(gpu, "stats", "Dedicated GPU memory"), QString("0.5/2.0 GB"));
        QCOMPARE(value(gpu, "stats", "GPU temperature"), QString("49 °C"));
        QCOMPARE(value(gpu, "facts", "Physical location:"), QString("PCI bus 122, device 0, function 0"));
        QCOMPARE(gpu.value("summary").toStringList(), QStringList({"AMD Radeon 610M", "37% (49 °C)"}));
    }

    // ---------- Services ----------

    void servicesFromSystemctl()
    {
        const auto units = Services::parseUnits(R"([
            {"unit":"cups.service","load":"loaded","active":"active","sub":"running","description":"CUPS Scheduler"},
            {"unit":"alsa-restore.service","load":"loaded","active":"active","sub":"exited","description":"Save/Restore Sound Card State"},
            {"unit":"broken.service","load":"loaded","active":"failed","sub":"failed","description":"Broken"},
            {"unit":"ghost.service","load":"not-found","active":"inactive","sub":"dead","description":"ghost.service"}])", "system");
        QCOMPARE(units.size(), 3);
        QCOMPARE(units[0].value("name").toString(), QString("cups"));
        QCOMPARE(units[0].value("unit").toString(), QString("cups.service"));
        QCOMPARE(units[0].value("status").toString(), QString("Running"));
        QCOMPARE(units[1].value("status").toString(), QString("Stopped"));
        QCOMPARE(units[2].value("status").toString(), QString("Failed"));
        QCOMPARE(units[0].value("key").toString(), QString("system:cups"));
        QCOMPARE(units[0].value("group").toString(), QString("System"));

        // Asked of systemctl, the system's and the user's; started with the unit's full name.
        QTemporaryDir dir;
        const QString log = dir.filePath("log");
        const QString systemctl = dir.filePath("systemctl");
        write(systemctl, QString("#!/bin/sh\necho \"$*\" >> '%1'\ncase \"$*\" in\n"
                                 "*--user*list-units*) echo '[{\"unit\":\"mine.service\",\"load\":\"loaded\",\"active\":\"inactive\",\"sub\":\"dead\",\"description\":\"Mine\"}]';;\n"
                                 "*list-units*) echo '[{\"unit\":\"cups.service\",\"load\":\"loaded\",\"active\":\"active\",\"sub\":\"running\",\"description\":\"CUPS Scheduler\"}]';;\n"
                                 "*stop*) echo 'Access denied' >&2; exit 1;;\nesac\n").arg(log).toUtf8());
        QFile::setPermissions(systemctl, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
        Services services(systemctl);
        services.refresh();
        QTRY_COMPARE(services.model()->count(), 2);
        QCOMPARE(services.model()->get(0).value("name").toString(), QString("cups"));
        QCOMPARE(services.model()->get(1).value("group").toString(), QString("User"));
        services.setFilter("scheduler");
        QCOMPARE(services.model()->count(), 1);
        services.setFilter("");
        services.act("mine.service", "user", "start");
        QTRY_VERIFY(read(log).contains("--user start -- mine.service"));
        services.act("cups.service", "system", "stop");
        QTRY_COMPARE(services.error(), QString("Access denied"));
        // Nothing but start, stop and restart is passed on.
        services.act("cups.service", "system", "mask");
        QTest::qWait(150);
        QVERIFY(!read(log).contains("mask"));
    }

    // ---------- What other programs say ----------

    void parsesSs()
    {
        const QByteArray out =
            "0      0      192.168.1.5:40468   192.0.2.28:443   bbr bytes_sent:5939 bytes_acked:5940 bytes_received:19109 segs_out:1\n"
            "0      0      192.168.1.5:40858 192.0.2.188:5228  users:((\"chrome\",pid=4271,fd=31)) bbr bytes_sent:2963 bytes_acked:2964 bytes_received:7639\n"
            "0      0      127.0.0.1:631 127.0.0.1:50000  users:((\"cupsd\",pid=9,fd=3)) bytes_sent:10 bytes_received:10\n"
            "0      0      [::1]:631 [::1]:50001  users:((\"cupsd\",pid=9,fd=4)) bytes_sent:10 bytes_received:10\n";
        const auto sockets = ProcExtras::parseSs(out);
        // Somebody else's (no users) and this computer's own are left out.
        QCOMPARE(sockets.size(), 1);
        QCOMPARE(sockets[0].pid, 4271);
        QCOMPARE(sockets[0].sent, quint64(2963));
        QCOMPARE(sockets[0].received, quint64(7639));
    }

    void parsesNvidiaPmon()
    {
        const QByteArray out =
            "# gpu         pid   type     sm    mem    enc    dec    jpg    ofa     fb   ccpm    command \n"
            "# Idx           #    C/G      %      %      %      %      %      %     MB     MB    name \n"
            "    0       2583     G      7      0      -      -      -      -    128      0    Hyprland       \n"
            "    0       2986   C+G      3      0     30      -      -      -    982      0    retro-streamhos\n"
            "    0       4262   C+G      -      -      -      -      -      -     20      0    1Password      \n"
            "    1        900     C     50      -      -      -      -      -      0      0    python\n";
        const auto uses = ProcExtras::parsePmon(out);
        QCOMPARE(uses.size(), 4);
        QCOMPARE(uses[0].pid, 2583);
        QCOMPARE(uses[0].percent, 7.0);
        QCOMPARE(uses[0].engine, QString("3D"));
        QCOMPARE(uses[0].memoryMb, 128.0);
        QCOMPARE(uses[1].engine, QString("Video Encode"));
        QCOMPARE(uses[1].percent, 30.0);
        QCOMPARE(uses[2].percent, 0.0);
        QCOMPARE(uses[3].gpu, 1);
        QCOMPARE(uses[3].engine, QString("Compute"));
    }

    void parsesFdinfo()
    {
        const auto c = ProcExtras::parseFdinfo("pos:\t0\ndrm-driver:\tamdgpu\ndrm-pdev:\t0000:7a:00.0\ndrm-client-id:\t17\n"
                                               "drm-engine-gfx:\t123456 ns\ndrm-engine-compute:\t0 ns\ndrm-engine-capacity-gfx:\t1\n"
                                               "drm-total-vram0:\t2048 KiB\n");
        QCOMPARE(c.id, QString("0000:7a:00.0/17"));
        QCOMPARE(c.pdev, QString("0000:7a:00.0"));
        QCOMPARE(c.engines.value("gfx"), quint64(123456));
        QVERIFY(!c.engines.contains("capacity-gfx"));
        QCOMPARE(c.memory, quint64(2048 * 1024));
        QVERIFY(ProcExtras::parseFdinfo("pos: 0\n").id.isEmpty());
    }

    void parsesPacman()
    {
        const auto owners = ProcExtras::parseOwners("/usr/bin/foot is owned by foot 1.28.0-2\n"
                                                    "/opt/google/chrome/chrome is owned by google-chrome 159.0-1\n");
        QCOMPARE(owners.value("/usr/bin/foot"), QString("foot"));
        QCOMPARE(owners.value("/opt/google/chrome/chrome"), QString("google-chrome"));
        const auto repos = ProcExtras::parseRepositories("core bash 5.2-1 [installed]\nextra foot 1.28.0-2 [installed]\n"
                                                         "omarchy google-chrome 159.0-1 [installed: 158.0-1]\nextra kitty 0.40-1\n");
        QCOMPARE(repos.value("foot"), QString("extra"));
        QCOMPARE(repos.value("google-chrome"), QString("omarchy"));
        QVERIFY(!repos.contains("kitty"));
        QCOMPARE(ProcExtras::publisher(repos.value("foot")), QString("Arch Linux"));
        QCOMPARE(ProcExtras::publisher(repos.value("google-chrome")), QString("Omarchy"));
        QCOMPARE(ProcExtras::publisher(repos.value("surfshark")), QString("AUR or local"));
        const auto descriptions = ProcExtras::parseDescriptions("Name            : foot\nVersion         : 1.28.0-2\n"
                                                                "Description     : Fast, lightweight terminal emulator\n\n"
                                                                "Name            : bash\nDescription     : The GNU Bourne Again shell\n");
        QCOMPARE(descriptions.value("foot"), QString("Fast, lightweight terminal emulator"));
        QCOMPARE(descriptions.value("bash"), QString("The GNU Bourne Again shell"));
    }

    void biosTimeAndWords()
    {
        // 72.3 s from the firmware's start to the boot loader's.
        QCOMPARE(TmStartup::parseBios("FirmwareTimestampMonotonic=78629744\nLoaderTimestampMonotonic=6378000\n"), 72.251744);
        QCOMPARE(TmStartup::parseBios("FirmwareTimestampMonotonic=0\nLoaderTimestampMonotonic=0\n"), -1.0);
        QCOMPARE(Processes::priorityText(19), QString("Low"));
        QCOMPARE(Processes::priorityText(5), QString("Below normal"));
        QCOMPARE(Processes::priorityText(0), QString("Normal"));
        QCOMPARE(Processes::priorityText(-5), QString("Above normal"));
        QCOMPARE(Processes::priorityText(-10), QString("High"));
        QCOMPARE(Processes::networkText(0), QString("0 Mbps"));
        QCOMPARE(Processes::networkText(125000), QString("1.0 Mbps"));
        QCOMPARE(Services::parseUnits(R"([{"unit":"app-gtk\\x2dlaunch@autostart.service","load":"loaded","active":"active","sub":"running"}])", "user")
                     .value(0).value("name").toString(), QString("app-gtk-launch@autostart"));
    }

    void usersTreesAndViews()
    {
        QTemporaryDir dir;
        fakeProc(dir, 1000);
        Processes::Tools tools;
        tools.proc = dir.path();
        tools.interval = 0;
        Processes processes(tools);
        processes.sample();
        processes.setWindows({{200, "foot", "A terminal", "0x1"}});
        // End process tree: foot and the sleep it started.
        QCOMPARE(processes.tree(200), QVariantList({200, 201}));
        // Group by type off: no headings.
        processes.setGroupByType(false);
        for (const auto &row : processes.grouped()->rows())
            QVERIFY(row.value("type").toString() != "section");
        processes.setGroupByType(true);
        QCOMPARE(processes.grouped()->get(0).value("type").toString(), QString("section"));
        // Memory as a percent of the whole (16 GiB here).
        processes.setPercents({"memory"});
        const QVariantMap foot = processes.grouped()->get(processes.grouped()->indexOf("g:200"));
        QVERIFY(foot.value("memoryText").toString().endsWith("%"));
        QCOMPARE(foot.value("typeText").toString(), QString("App"));
        processes.setPercents({});
        QVERIFY(processes.grouped()->get(processes.grouped()->indexOf("g:200")).value("memoryText").toString().endsWith("MB"));
        // Expand all, collapse all.
        processes.setAllExpanded(true);
        QVERIFY(processes.grouped()->indexOf("p:201") >= 0);
        processes.setAllExpanded(false);
        QCOMPARE(processes.grouped()->indexOf("p:201"), -1);
        // Nothing to set efficiency mode with here (no systemd, no cgroups).
        QVERIFY(!processes.canSetEfficiency({200}));
    }

    // ---------- The window ----------

    void taskManagerLoads()
    {
        QTemporaryDir dir;
        fakeProc(dir, 1000);
        fakeSys(dir, 1000, 500);
        Processes::Tools tools;
        tools.proc = dir.path();
        tools.interval = 0;
        Performance::Tools perfTools;
        perfTools.proc = dir.path();
        perfTools.sys = dir.filePath("sys");
        perfTools.pciIds = dir.filePath("pci.ids");
        perfTools.interval = 0;
        Theme theme(dir.path());
        Processes processes(tools);
        Performance perf(perfTools);
        Services services{QString()};
        processes.sample();
        processes.setWindows({{200, "foot", "A terminal", "0x1"}});
        perf.sample();
        // Its own files (and your systemd services, read only).
        StartupApps apps(false);
        write(dir.filePath("autostart/x.desktop"), "[Desktop Entry]\nName=Made-up\nExec=/usr/bin/made-up\n");
        apps.setPaths(dir.filePath("autostart.lua"), dir.filePath("autostart"), {});
        apps.refresh();
        TmStartup startup(&apps, &processes);

        qInstallMessageHandler(collectWarnings);
        warnings.clear();
        QQmlApplicationEngine engine;
        engine.addImageProvider("icon", new IconProvider);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("processes", &processes);
        engine.rootContext()->setContextProperty("perf", &perf);
        engine.rootContext()->setContextProperty("services", &services);
        engine.rootContext()->setContextProperty("startup", &startup);
        engine.load(QUrl("qrc:/TaskManager.qml"));
        QCOMPARE(engine.rootObjects().size(), 1);
        QObject *window = engine.rootObjects().first();
        auto eval = [&](const QString &js) { return QQmlExpression(qmlContext(window), window, js).evaluate(); };
        QCOMPARE(window->property("title").toString(), QString("Task Manager"));
        QCOMPARE(window->property("pageId").toString(), QString("processes"));
        // Each device in a color: the theme's, or its accent where it has none.
        QCOMPARE(eval("String(tone('cpu'))").toString().toLower(), QString("#ffd60a"));

        // Every page shows without a complaint, and search goes to the lists.
        for (const char *page : {"performance", "startup", "users", "details", "services", "settings", "processes"}) {
            eval(QString("go('%1')").arg(page));
            QTest::qWait(60);
            QCOMPARE(window->property("pageId").toString(), QString(page));
        }
        eval("stepPage(1)");
        QCOMPARE(window->property("pageId").toString(), QString("performance"));
        perf.sample();
        QTest::qWait(60);
        eval("showDetails(201)");
        QTRY_COMPARE(window->property("pageId").toString(), QString("details"));

        // Ending what would take the system with it asks first; one's own does not.
        eval("endTask({ name: 'Linux kernel', pids: [], critical: true }, false)");
        QTRY_VERIFY(eval("confirm.opened").toBool());
        eval("confirm.reject()");
        // End process tree, and efficiency mode, ask first too.
        eval("endTree({ name: 'foot', pid: 200, pids: [200] })");
        QTRY_VERIFY(eval("confirm.opened").toBool());
        eval("confirm.reject()");
        QTRY_VERIFY(!eval("confirm.visible").toBool());
        eval("toggleEfficiency({ name: 'foot', pids: [200], efficient: false })");
        QTRY_VERIFY(eval("confirm.opened").toBool());
        eval("confirm.reject()");

        // Startup apps lists the autostart entry; Performance's summary view
        // puts the window's frame away.
        eval("go('startup')");
        QTRY_VERIFY(startup.model()->indexOf("xdg:x.desktop") >= 0);
        const QVariantMap madeUp = startup.model()->get(startup.model()->indexOf("xdg:x.desktop"));
        QCOMPARE(madeUp.value("name").toString(), QString("Made-up"));
        QCOMPARE(madeUp.value("status").toString(), QString("Enabled"));
        eval("go('performance')");
        eval("performancePage.summary = true");
        QVERIFY(eval("summary").toBool());
        QVERIFY(!eval("titleRow.visible").toBool());
        eval("performancePage.summary = false");
        eval("runNewTask()");
        QTRY_VERIFY(eval("runDialog.opened").toBool());
        eval("runDialog.reject()");
        qInstallMessageHandler(nullptr);
        QVERIFY2(warnings.isEmpty(), qPrintable(warnings.join("\n")));
    }

private:
    static void write(const QString &path, const QByteArray &content)
    {
        QDir().mkpath(QFileInfo(path).absolutePath());
        QFile file(path);
        QVERIFY(file.open(QIODevice::WriteOnly | QIODevice::Truncate));
        file.write(content);
    }

    static QString read(const QString &path)
    {
        QFile file(path);
        return file.open(QIODevice::ReadOnly) ? QString::fromUtf8(file.readAll()) : QString();
    }

    // A /proc with a kernel thread or two, a terminal with a sleep in it, and
    // two background processes: `total` ticks gone by in all (half of the
    // new ones busy), foot having used `footTicks` and read `footBytes`.
    static void fakeProc(const QTemporaryDir &dir, int total, int footTicks = 0, qint64 footBytes = 0)
    {
        const int busy = total / 2, idle = total - busy;
        write(dir.filePath("stat"), QString("cpu  %1 0 0 %2 0 0 0 0 0 0\ncpu0 %3 0 0 %4 0 0 0 0 0 0\ncpu1 %3 0 0 %4 0 0 0 0 0 0\n")
                                        .arg(busy).arg(idle).arg(busy / 2).arg(idle / 2).toUtf8());
        const auto process = [&](int pid, int ppid, const QString &comm, const QByteArray &cmdline, int ticks, int threads,
                                 int resident, int shared, qint64 io, bool kernel = false) {
            const QString base = dir.filePath(QString::number(pid));
            write(base + "/stat", QString("%1 (%2) S %3 1 1 0 -1 %4 0 0 0 0 %5 0 0 0 20 0 %6 0 %7 0 0\n")
                                      .arg(pid).arg(comm).arg(ppid).arg(kernel ? 0x00200000 : 0).arg(ticks).arg(threads).arg(pid * 10).toUtf8());
            write(base + "/statm", QString("1000 %1 %2 1 0 1 0\n").arg(resident).arg(shared).toUtf8());
            write(base + "/cmdline", cmdline);
            write(base + "/io", QString("rchar: 1\nwchar: 1\nread_bytes: %1\nwrite_bytes: 0\ncancelled_write_bytes: 0\n").arg(io).toUtf8());
        };
        process(2, 0, "kthreadd", {}, 0, 1, 0, 0, 0, true);
        process(3, 2, "kworker/0:0", {}, 0, 1, 0, 0, 0, true);
        process(200, 1, "foot", QByteArray("foot\0", 5), footTicks, 2, 300, 100, footBytes);
        process(201, 200, "sleep", QByteArray("sleep\0" "300\0", 10), 0, 1, 20, 10, 0);
        if (!QFileInfo::exists(dir.filePath("applications/gone")) || QFileInfo::exists(dir.filePath("300")))
            process(300, 1, "pipewire", QByteArray("/usr/bin/pipewire\0", 18), 0, 3, 5000, 1000, 0);
        write(dir.filePath("applications/gone"), "");
        write(dir.filePath("meminfo"), "MemTotal:       16777216 kB\nMemFree:         2097152 kB\nMemAvailable:    4194304 kB\n"
                                       "Buffers:               0 kB\nCached:          2097152 kB\nDirty:                 0 kB\n"
                                       "SwapTotal:             0 kB\nSwapFree:              0 kB\nCommitted_AS:    8388608 kB\n"
                                       "CommitLimit:    16777216 kB\n");
        write(dir.filePath("cpuinfo"), "processor\t: 0\nmodel name\t: Made-up Processor @ 3.50GHz\nflags\t\t: fpu svm sse\n\n"
                                       "processor\t: 1\nmodel name\t: Made-up Processor @ 3.50GHz\nflags\t\t: fpu svm sse\n");
        write(dir.filePath("uptime"), "93784.55 12345.67\n");
        write(dir.filePath("sys/fs/file-nr"), "4321\t0\t9223372036854775807\n");
    }

    // A /sys with one processor of two threads, an NVMe disk (and a loop
    // device and an empty card reader), and an AMD graphics card.
    static void fakeSys(const QTemporaryDir &dir, qint64 readSectors, int busyMs)
    {
        const QString sys = dir.filePath("sys");
        for (int cpu = 0; cpu < 2; ++cpu) {
            const QString base = QString("%1/devices/system/cpu/cpu%2/").arg(sys).arg(cpu);
            write(base + "topology/physical_package_id", "0\n");
            write(base + "topology/core_id", "0\n");
            write(base + "cpufreq/scaling_cur_freq", "4200000\n");
            write(base + "cpufreq/cpuinfo_max_freq", "5000000\n");
            const auto cache = [&](int index, int level, const char *type, const char *size) {
                const QString at = base + QString("cache/index%1/").arg(index);
                write(at + "level", QByteArray::number(level) + "\n");
                write(at + "type", QByteArray(type) + "\n");
                write(at + "size", QByteArray(size) + "\n");
                write(at + "shared_cpu_list", "0-1\n");
            };
            cache(0, 1, "Data", "48K");
            cache(1, 1, "Instruction", "32K");
            cache(2, 2, "Unified", "1024K");
            cache(3, 3, "Unified", "32768K");
        }
        write(sys + "/devices/system/cpu/cpufreq/policy0/x", "");

        write(sys + "/block/nvme0n1/size", "2097152\n");
        write(sys + "/block/nvme0n1/device/model", "Made-up SSD                 \n");
        write(sys + "/block/nvme0n1/queue/rotational", "0\n");
        write(sys + "/block/loop0/size", "1000\n");
        write(sys + "/block/sdb/size", "0\n");
        write(dir.filePath("diskstats"), QString(" 259 0 nvme0n1 10 0 %1 5 0 0 0 0 0 %2 5 0 0 0 0 0 0\n"
                                                 "   7 0 loop0 1 0 8 0 0 0 0 0 0 0 0 0 0 0 0 0 0\n"
                                                 "   8 16 sdb 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0\n").arg(readSectors).arg(busyMs).toUtf8());

        const QString card = sys + "/devices/pci0000:00/0000:7a:00.0/";
        write(card + "vendor", "0x1002\n");
        write(card + "device", "0x13c0\n");
        write(card + "gpu_busy_percent", "37\n");
        write(card + "mem_info_vram_used", QByteArray::number(qint64(512) * 1024 * 1024) + "\n");
        write(card + "mem_info_vram_total", QByteArray::number(qint64(2048) * 1024 * 1024) + "\n");
        write(card + "hwmon/hwmon3/temp1_input", "49000\n");
        QDir().mkpath(sys + "/class/drm/card1");
        QFile::link(card.chopped(1), sys + "/class/drm/card1/device");
        QDir().mkpath(sys + "/class/drm/card1-DP-1");
        QDir().mkpath(sys + "/class/net");
    }

    static inline QStringList warnings;
    static void collectWarnings(QtMsgType type, const QMessageLogContext &, const QString &message)
    {
        if (type == QtWarningMsg || type == QtCriticalMsg)
            warnings.append(message);
    }
};

QTEST_MAIN(TaskManagerTests)
#include "task-manager_tests.moc"
