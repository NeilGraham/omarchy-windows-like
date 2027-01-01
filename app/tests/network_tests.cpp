// Network drives against real servers, which network_drives.py starts (it
// passes where they are in the environment): connecting, listing, and copying
// both ways, each file compared byte for byte.
#include "explorer.h"
#include "foldermodel.h"
#include "foldertree.h"
#include "networkdrives.h"
#include "remote.h"

#include <QtTest>
#include <csignal>
#include <sys/prctl.h>

class NetworkTests : public QObject {
    Q_OBJECT

    QTemporaryDir m_dir;
    std::unique_ptr<NetworkDrives> m_drives;
    QString m_near, m_far, m_ftp, m_data;

    static Explorer::Tools tools() {
        Explorer::Tools t;
        t.systemClipboard = false;
        return t;
    }
    static QByteArray bytes(const QString &path) {
        QFile file(path);
        return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray("(none)");
    }
    static void write(const QString &path, const QByteArray &what) {
        QDir().mkpath(QFileInfo(path).absolutePath());
        QFile file(path);
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write(what);
    }
    static QByteArray noise(qsizetype size) {
        QByteArray out(size, Qt::Uninitialized);
        QRandomGenerator(7).fillRange(reinterpret_cast<quint32 *>(out.data()), size / 4);
        return out;
    }
    QString run(Explorer &explorer, std::function<void()> what) {
        QSignalSpy done(&explorer, &Explorer::jobFinished);
        what();
        return done.wait(120000) ? done.first().at(0).toString() : QString("never finished");
    }
    // On the server, seen without going through the drive.
    QString here(const QString &name) const { return m_data + "/" + name; }

private slots:
    void initTestCase() {
        ::prctl(PR_SET_PTRACER, PR_SET_PTRACER_ANY); // gdb, to see where one is stuck
        m_data = qEnvironmentVariable("OWL_NET_DATA");
        QVERIFY(!m_data.isEmpty());
        m_drives = std::make_unique<NetworkDrives>(m_dir.filePath("drives.json"));
        QCOMPARE(m_drives->missing(), QString());
    }

    void connectsAnSshHost_data() {
        QTest::addColumn<QString>("host");
        QTest::newRow("near") << "near";
        QTest::newRow("far") << "far";
    }
    void connectsAnSshHost() {
        QFETCH(QString, host);
        const QVariantList hosts = m_drives->sshHosts();
        QVERIFY(std::any_of(hosts.begin(), hosts.end(), [&](const QVariant &h) { return h.toMap().value("name") == host; }));
        const QString id = m_drives->save({{"protocol", "sftp"}, {"sshHost", host}, {"folder", m_data}});
        QVERIFY(!id.isEmpty());
        QSignalSpy connected(m_drives.get(), &NetworkDrives::connected), failed(m_drives.get(), &NetworkDrives::failed);
        QSignalSpy asked(m_drives.get(), &NetworkDrives::questionAsked);
        m_drives->connectPlace(id);
        QTRY_VERIFY_WITH_TIMEOUT(connected.count() + failed.count() + asked.count() > 0, 20000);
        // A server never seen before is asked about.
        if (asked.count() > 0) {
            QVERIFY(asked.first().at(2).toStringList().size() >= 2);
            m_drives->answerQuestion(0);
        }
        qInfo() << "asked about the server:" << asked.count();
        QTRY_VERIFY_WITH_TIMEOUT(connected.count() + failed.count() > 0, 20000);
        QVERIFY2(failed.isEmpty(), failed.isEmpty() ? "" : qPrintable(failed.first().at(1).toString()));
        const QString path = connected.first().at(1).toString();
        QVERIFY2(path.endsWith(m_data) && Remote::is(path), qPrintable(path));
        (host == "near" ? m_near : m_far) = path;
    }

    void asksForThePassword() {
        const QString id = m_drives->save({{"protocol", "ftp"}, {"host", "127.0.0.1"}, {"port", qEnvironmentVariableIntValue("OWL_NET_FTP")}, {"user", "bob"}, {"name", "Bob's"}});
        QSignalSpy wanted(m_drives.get(), &NetworkDrives::passwordWanted), connected(m_drives.get(), &NetworkDrives::connected), failed(m_drives.get(), &NetworkDrives::failed);
        m_drives->connectPlace(id);
        QTRY_COMPARE_WITH_TIMEOUT(wanted.count(), 1, 10000);
        QCOMPARE(wanted.first().at(4).toBool(), false);
        m_drives->answerPassword("bob", "wrong", false);
        // Not right: asked again, and told so.
        QTRY_VERIFY_WITH_TIMEOUT(wanted.count() == 2 || failed.count() > 0, 10000);
        QVERIFY2(failed.isEmpty(), failed.isEmpty() ? "" : qPrintable(failed.first().at(1).toString()));
        QCOMPARE(wanted.last().at(4).toBool(), true);
        m_drives->answerPassword("bob", "s3cret", false);
        QTRY_COMPARE_WITH_TIMEOUT(connected.count(), 1, 10000);
        m_ftp = connected.first().at(1).toString();
        // Never in the file.
        QVERIFY(!bytes(m_dir.filePath("drives.json")).contains("s3cret"));
        // Given up: said to be neither connected nor wrong.
        const QString other = m_drives->save({{"protocol", "ftp"}, {"host", "localhost"}, {"port", qEnvironmentVariableIntValue("OWL_NET_FTP")}, {"user", "eve"}});
        m_drives->connectPlace(other);
        QTRY_COMPARE_WITH_TIMEOUT(wanted.count(), 3, 10000);
        m_drives->cancel();
        QTRY_COMPARE_WITH_TIMEOUT(failed.count(), 1, 10000);
        QCOMPARE(failed.first().at(1).toString(), QString());
    }

    void listsAFolderInOneGo() {
        FolderModel model;
        QElapsedTimer clock;
        clock.start();
        model.setPath(m_far + "/many");
        // The window isn't held up for it.
        QVERIFY2(clock.elapsed() < 700, qPrintable(QString::number(clock.elapsed())));
        QTRY_COMPARE_WITH_TIMEOUT(model.count(), 1000, 10000);
        QVERIFY(!model.loading());
        qInfo() << "1000 files listed in" << clock.elapsed() << "ms, 30 ms away";
        model.setPath(m_near);
        QTRY_VERIFY(model.indexOf(m_near + "/many") >= 0);
        QCOMPARE(model.get(model.indexOf(m_near + "/many")).value("isDir").toBool(), true);
        // The link to a folder is one to go into.
        QCOMPARE(model.get(model.indexOf(m_near + "/way")).value("isDir").toBool(), true);
        QCOMPARE(model.get(model.indexOf(m_near + "/way")).value("isLink").toBool(), true);
        model.setPath(m_near + "/gone");
        QTRY_VERIFY(!model.error().isEmpty());
    }

    void theTreeHasItsFolders() {
        FolderTree tree;
        QSignalSpy listed(&tree, &FolderTree::listed);
        tree.open(m_near, false);
        QTRY_COMPARE(listed.count(), 1);
        QStringList names;
        for (const QVariant &f : listed.first().at(1).toList())
            names << f.toMap().value("name").toString();
        QCOMPARE(names, (QStringList{"many", "way"}));
    }

    void copiesBothWays_data() {
        QTest::addColumn<QString>("drive");
        QTest::newRow("near") << "near";
        QTest::newRow("far") << "far";
        QTest::newRow("ftp") << "ftp";
    }
    void copiesBothWays() {
        QFETCH(QString, drive);
        const QString there = drive == "near" ? m_near : drive == "far" ? m_far : m_ftp;
        const QString real = drive == "ftp" ? qEnvironmentVariable("OWL_NET_FTPROOT") : m_data;
        QVERIFY(!there.isEmpty());
        const QByteArray big = noise(40 << 20), small = noise(5000);
        const QString from = m_dir.filePath("up-" + drive), back = m_dir.filePath("back-" + drive);
        write(from + "/big.bin", big);
        write(from + "/empty", {});
        write(from + "/a folder/größe #1 & 100%.txt", small);
        for (int i = 0; i < 30; ++i)
            write(from + QString("/a folder/deeper/%1.txt").arg(i), QByteArray::number(i));
        QFile::setPermissions(from + "/a folder/größe #1 & 100%.txt", QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
        Explorer explorer(tools());
        QElapsedTimer clock;
        clock.start();
        QCOMPARE(run(explorer, [&] { explorer.copyTo({from}, there); }), QString());
        qInfo() << drive << "up: 40 MB and 32 files in" << clock.elapsed() << "ms";
        const QString made = real + "/up-" + drive;
        QCOMPARE(bytes(made + "/big.bin"), big);
        QCOMPARE(bytes(made + "/empty"), QByteArray());
        QCOMPARE(bytes(made + "/a folder/größe #1 & 100%.txt"), small);
        QCOMPARE(bytes(made + "/a folder/deeper/29.txt"), QByteArray("29"));
        QCOMPARE(QDir(made).entryList(QDir::AllEntries | QDir::Hidden | QDir::NoDotAndDotDot).size(), 3);
        // And back.
        QDir().mkpath(back);
        clock.start();
        QCOMPARE(run(explorer, [&] { explorer.copyTo({there + "/up-" + drive}, back); }), QString());
        qInfo() << drive << "down:" << clock.elapsed() << "ms";
        const QString again = back + "/up-" + drive;
        QCOMPARE(bytes(again + "/big.bin"), big);
        QCOMPARE(bytes(again + "/a folder/größe #1 & 100%.txt"), small);
        QCOMPARE(QDir(again + "/a folder/deeper").entryList(QDir::Files).size(), 30);
        QCOMPARE(QDir(again).entryList(QDir::AllEntries | QDir::Hidden | QDir::NoDotAndDotDot).size(), 3);
        if (drive != "ftp") {
            QVERIFY(QFileInfo(again + "/a folder/größe #1 & 100%.txt").isExecutable());
            QCOMPARE(QFileInfo(again + "/big.bin").lastModified().toSecsSinceEpoch(), QFileInfo(from + "/big.bin").lastModified().toSecsSinceEpoch());
        }
        // Over what is there: replaced, whole; skipped, left.
        write(from + "/big.bin", small);
        explorer.copy({from + "/big.bin"});
        QCOMPARE(explorer.pasteConflicts(there + "/up-" + drive), QStringList{"big.bin"});
        QCOMPARE(run(explorer, [&] { explorer.copyTo({from + "/big.bin"}, there + "/up-" + drive, "skip"); }), QString());
        QCOMPARE(QFileInfo(made + "/big.bin").size(), big.size());
        QCOMPARE(run(explorer, [&] { explorer.copyTo({from + "/big.bin"}, there + "/up-" + drive, "replace"); }), QString());
        QCOMPARE(bytes(made + "/big.bin"), small);
        // Moved there: gone from here once it is there.
        write(from + "/moved.txt", "moved");
        QCOMPARE(run(explorer, [&] { explorer.moveTo({from + "/moved.txt"}, there); }), QString());
        QCOMPARE(bytes(real + "/moved.txt"), QByteArray("moved"));
        QVERIFY(!QFile::exists(from + "/moved.txt"));
        QCOMPARE(run(explorer, [&] { explorer.moveTo({there + "/moved.txt"}, back); }), QString());
        QVERIFY(!QFile::exists(real + "/moved.txt"));
        QCOMPARE(bytes(back + "/moved.txt"), QByteArray("moved"));
        // A new folder, renamed, and all of it deleted.
        const QString fresh = explorer.createFolder(there);
        QVERIFY(!fresh.isEmpty());
        QCOMPARE(explorer.rename(fresh, "Named"), QString());
        QVERIFY(QFileInfo(real + "/Named").isDir());
        QCOMPARE(run(explorer, [&] { explorer.remove({there + "/up-" + drive, there + "/Named"}); }), QString());
        QVERIFY(!QFile::exists(made));
        QVERIFY(!QFile::exists(real + "/Named"));
    }

    void pausesAndCancels_data() {
        QTest::addColumn<QString>("drive");
        QTest::addColumn<bool>("up");
        for (const char *drive : {"far", "ftp"})
            for (const bool up : {true, false})
                QTest::newRow(qPrintable(QString("%1 %2").arg(drive, up ? "up" : "down"))) << drive << up;
    }
    void pausesAndCancels() {
        QFETCH(QString, drive);
        QFETCH(bool, up);
        const QString there = drive == "far" ? m_far : m_ftp, real = drive == "far" ? m_data : qEnvironmentVariable("OWL_NET_FTPROOT");
        const QByteArray big = noise(60 << 20);
        const QString from = up ? m_dir.filePath("long.bin") : there + "/long.bin", to = up ? there : m_dir.filePath("down");
        write(up ? from : real + "/long.bin", big);
        QDir().mkpath(m_dir.filePath("down"));
        const QString end = up ? real : m_dir.filePath("down");
        Explorer explorer(tools());
        QSignalSpy done(&explorer, &Explorer::jobFinished);
        explorer.copyTo({from}, to);
        QTRY_VERIFY_WITH_TIMEOUT(explorer.jobProgress() > 0.1, 20000);
        explorer.setPaused(true);
        QTest::qWait(700);
        const double at = explorer.jobProgress();
        QTest::qWait(700);
        QCOMPARE(explorer.jobProgress(), at);
        QVERIFY(done.isEmpty());
        explorer.setPaused(false);
        QVERIFY(done.wait(60000));
        QCOMPARE(done.first().at(0).toString(), QString());
        QCOMPARE(bytes(end + "/long.bin"), big);
        // Again, given up half way: the one that is there stays as it was, and
        // no part of the other is left.
        const QStringList before = QDir(end).entryList(QDir::AllEntries | QDir::Hidden | QDir::NoDotAndDotDot);
        explorer.copyTo({from}, to, "replace");
        QTRY_VERIFY_WITH_TIMEOUT(explorer.jobProgress() > 0.1, 20000);
        QElapsedTimer clock;
        clock.start();
        explorer.cancel();
        QVERIFY(done.wait(20000));
        QVERIFY2(clock.elapsed() < 3000, qPrintable(QString::number(clock.elapsed())));
        QCOMPARE(bytes(end + "/long.bin"), big);
        QTRY_COMPARE_WITH_TIMEOUT(QDir(end).entryList(QDir::AllEntries | QDir::Hidden | QDir::NoDotAndDotDot), before, 5000);
        QFile::remove(end + "/long.bin");
        QFile::remove(real + "/long.bin");
    }

    void disconnects() {
        QSignalSpy gone(m_drives.get(), &NetworkDrives::disconnected);
        const QString id = m_drives->places().first().toMap().value("id").toString();
        m_drives->disconnectPlace(id);
        QTRY_COMPARE_WITH_TIMEOUT(gone.count(), 1, 10000);
        QVERIFY(m_near.startsWith(gone.first().at(1).toString()));
        m_drives->remove(id);
        QCOMPARE(m_drives->place(id), QVariantMap());
    }

    // gvfs stuck, as a search of the whole computer leaves it: all that File
    // Explorer does on the drive goes on, over its own connection.
    void worksWhileGvfsIsStuck() {
        const QByteArray big = noise(20 << 20);
        write(here("stuck/a.bin"), big);
        write(here("stuck/sub/b.txt"), "b");
        QList<pid_t> stuck;
        const QByteArray mine = qgetenv("XDG_RUNTIME_DIR");
        for (const QString &pid : QDir("/proc").entryList(QDir::Dirs)) {
            if (!pid.at(0).isDigit())
                continue;
            const QByteArray line = bytes("/proc/" + pid + "/cmdline");
            if (line.contains("gvfsd") && bytes("/proc/" + pid + "/environ").contains("XDG_RUNTIME_DIR=" + mine) && !line.contains("ssh\0"))
                stuck << pid.toInt();
        }
        QVERIFY(stuck.size() >= 2);
        const auto free = qScopeGuard([&] {
            for (const pid_t pid : stuck)
                ::kill(pid, SIGCONT);
        });
        for (const pid_t pid : stuck)
            ::kill(pid, SIGSTOP);
        QVERIFY(!Remote::answers(m_far));
        QElapsedTimer clock;
        clock.start();
        const QString folder = m_far + "/stuck";
        Explorer explorer(tools());
        QVERIFY(explorer.isDir(folder));
        QVERIFY(explorer.exists(folder + "/a.bin"));
        QVERIFY(!explorer.exists(folder + "/nothing"));
        QCOMPARE(explorer.subfolders(folder, false).size(), 1);
        QCOMPARE(explorer.info(folder + "/a.bin").value("size").toLongLong(), big.size());
        QList<Remote::Item> items;
        QString error;
        QVERIFY(Remote::list(folder, &items, &error));
        QCOMPARE(items.size(), 2);
        FolderModel found;
        found.setPath(folder);
        found.setSearch("b.txt");
        QTRY_COMPARE_WITH_TIMEOUT(found.count(), 1, 5000);
        const QString fresh = explorer.createFolder(folder);
        QVERIFY(!fresh.isEmpty());
        QCOMPARE(explorer.rename(fresh, "Named"), QString());
        QVERIFY(QFileInfo(here("stuck/Named")).isDir());
        QCOMPARE(explorer.rename(folder + "/Named", "sub").isEmpty(), false);
        QCOMPARE(run(explorer, [&] { explorer.copyTo({folder + "/a.bin"}, m_dir.filePath("")); }), QString());
        QCOMPARE(bytes(m_dir.filePath("a.bin")), big);
        write(m_dir.filePath("c.bin"), big);
        QCOMPARE(run(explorer, [&] { explorer.copyTo({m_dir.filePath("c.bin")}, folder); }), QString());
        QCOMPARE(bytes(here("stuck/c.bin")), big);
        // On the server, from one folder to another, and a folder with it.
        QCOMPARE(run(explorer, [&] { explorer.copyTo({folder + "/a.bin", folder + "/sub"}, folder + "/Named"); }), QString());
        QCOMPARE(bytes(here("stuck/Named/a.bin")), big);
        QCOMPARE(bytes(here("stuck/Named/sub/b.txt")), QByteArray("b"));
        QCOMPARE(run(explorer, [&] { explorer.moveTo({folder + "/c.bin"}, folder + "/sub"); }), QString());
        QCOMPARE(bytes(here("stuck/sub/c.bin")), big);
        QVERIFY(!QFile::exists(here("stuck/c.bin")));
        // gvfs's login stuck too, and a connection still to be made: one of its own.
        QList<pid_t> logins;
        for (const QString &pid : QDir("/proc").entryList(QDir::Dirs))
            if (pid.at(0).isDigit() && bytes("/proc/" + pid + "/cmdline").contains("gvfsd-sftp/") && bytes("/proc/" + pid + "/environ").contains("XDG_RUNTIME_DIR=" + mine)) {
                if (bytes("/proc/" + pid + "/cmdline").contains("-oControlMaster=no")) {
                    ::kill(pid.toInt(), SIGKILL);
                } else {
                    logins << pid.toInt();
                    ::kill(logins.last(), SIGSTOP);
                }
            }
        QVERIFY(!logins.isEmpty());
        QTest::qWait(300);
        items.clear();
        QVERIFY2(Remote::list(folder, &items, &error), qPrintable(error));
        QCOMPARE(items.size(), 3);
        // The login it came by is gone: it signs in by itself.
        for (const QString &pid : QDir("/proc").entryList(QDir::Dirs))
            if (pid.at(0).isDigit() && bytes("/proc/" + pid + "/cmdline").contains("gvfsd-sftp/") && bytes("/proc/" + pid + "/environ").contains("XDG_RUNTIME_DIR=" + mine))
                ::kill(pid.toInt(), SIGKILL);
        QVERIFY(explorer.exists(folder + "/sub/c.bin"));
        QCOMPARE(run(explorer, [&] { explorer.remove({folder}); }), QString());
        QVERIFY(!QFile::exists(here("stuck")));
        qInfo() << "all of it in" << clock.elapsed() << "ms";
        QVERIFY(clock.elapsed() < 15000);
    }
};

QTEST_GUILESS_MAIN(NetworkTests)
#include "network_tests.moc"
