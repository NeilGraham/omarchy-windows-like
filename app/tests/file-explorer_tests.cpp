#include <QDir>
#include <QFile>
#include <QGuiApplication>
#include <QImage>
#include <QStyleHints>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQmlExpression>
#include <QQuickStyle>
#include <QQuickItem>
#include <QQuickWindow>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QtQml>
#include <QtTest>
#include <sys/stat.h>
#include <unistd.h>

#include "desktopshell.h"
#include "drives.h"
#include "explorer.h"
#include "titletabs.h"
#include "remote.h"
#include <QScopeGuard>
#include <QLocalServer>
#include <QLocalSocket>
#include <QTemporaryDir>
#include "filedrag.h"
#include "fileactions.h"
#include "iconprovider.h"
#include "popupplacer.h"
#include "filechooser.h"
#include "filemanager.h"
#include "foldergroups.h"
#include "foldermodel.h"
#include "recyclebin.h"
#include "undohistory.h"
#include "filetransfer.h"
#include "foldertree.h"
#include "iconitem.h"
#include "networkdrives.h"
#include "launcherprogress.h"
#include "desktopentry.h"
#include "runbox.h"
#include "shortcuts.h"
#include "theme.h"
#include "translator.h"

// File Explorer: how a folder is listed, sorted, filtered and searched; what
// copying, moving, renaming and deleting do on real files in a scratch
// folder; Properties' facts; and that the window loads and can be used.
class FileExplorerTests : public QObject {
    Q_OBJECT

    static void write(const QString &path, const QByteArray &contents = "x")
    {
        QDir().mkpath(QFileInfo(path).absolutePath());
        QFile file(path);
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write(contents);
    }

    static QByteArray readBytes(const QString &path)
    {
        QFile file(path);
        return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray();
    }

    // FileActions on scratch files only, running nothing.
    static FileActions *scratchActions(const QString &dir, QObject *parent = nullptr)
    {
        FileActions::Tools tools;
        tools.settingsFile = dir + "/actions/file-explorer.ini";
        tools.startSettings = dir + "/actions/settings.json";
        tools.pinDirectory = dir + "/actions/applications";
        tools.applicationDirs = {dir + "/actions/applications"};
        tools.editorFile = dir + "/actions/editor";
        tools.bsdtar = QStandardPaths::findExecutable("bsdtar");
        tools.dryRun = true;
        return new FileActions(tools, parent);
    }

    static QStringList names(const FolderModel &model)
    {
        QStringList out;
        for (int i = 0; i < model.count(); ++i)
            out << model.get(i).value("name").toString();
        return out;
    }

    // An Explorer that keeps to the scratch folder: its own settings, no
    // system clipboard, and openers that write down what they were given.
    static Explorer::Tools tools(const QTemporaryDir &dir)
    {
        Explorer::Tools t;
        t.settingsFile = dir.filePath("settings/file-explorer.ini");
        t.recentFile = dir.filePath("recently-used.xbel");
        t.systemClipboard = false;
        const QString opener = dir.filePath("open.sh");
        write(opener, ("#!/bin/sh\necho \"$1\" >> '" + dir.filePath("opened.log") + "'\n").toUtf8());
        QFile::setPermissions(opener, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
        t.opener = {opener};
        t.terminal = {opener, "{dir}"};
        t.newWindow = {opener};
        return t;
    }

    static bool finish(Explorer &explorer, QSignalSpy &spy, int jobs = 1)
    {
        return QTest::qWaitFor([&] { return spy.count() >= jobs && !explorer.busy(); }, 10000);
    }

    // The window of the dialog that is open (AppDialog), which has the keys.
    static QQuickWindow *dialogWindow()
    {
        for (QWindow *w : QGuiApplication::topLevelWindows())
            if (w->isVisible() && (w->flags() & Qt::WindowType_Mask) == Qt::Dialog && w->inherits("QQuickPopupWindow"))
                return qobject_cast<QQuickWindow *>(w);
        return nullptr;
    }

    static void type(QWindow *window, const char *text)
    {
        for (const char *c = text; *c; ++c)
            QTest::keyClick(window, *c);
    }

    static inline QStringList warnings;
    static void collectWarnings(QtMsgType type, const QMessageLogContext &, const QString &message)
    {
        // The offscreen platform says this of any window with a smallest size; a real one doesn't.
        if (type != QtDebugMsg && type != QtInfoMsg && !message.contains("propagateSizeHints"))
            warnings << message;
    }

private slots:
    void initTestCase()
    {
        QQuickStyle::setStyle("Material");
        QLocale::setDefault(QLocale(QLocale::English, QLocale::UnitedStates));
    }

    // ---------- Listing ----------

    void foldersFirstThenNamesAsPeopleCount()
    {
        QTemporaryDir dir;
        for (const char *name : {"b.txt", "a10.png", "a2.png", ".hidden", "notes"})
            write(dir.filePath(name));
        QDir(dir.path()).mkdir("Zeta");
        QDir(dir.path()).mkdir("alpha");
        FolderModel model;
        model.setPath(dir.path());
        QCOMPARE(names(model), (QStringList{"alpha", "Zeta", "a2.png", "a10.png", "b.txt", "notes"}));
        QCOMPARE(model.get(0).value("typeText").toString(), QString("File folder"));
        QCOMPARE(model.get(0).value("kind").toString(), QString("folder"));
        QCOMPARE(model.get(2).value("kind").toString(), QString("image"));
        QCOMPARE(model.get(4).value("kind").toString(), QString("document"));
        QCOMPARE(model.get(2).value("sizeText").toString(), QString("1 bytes"));
        QVERIFY(model.get(0).value("sizeText").toString().isEmpty());

        // Hidden items, on and off.
        model.setShowHidden(true);
        QCOMPARE(model.count(), 7);
        QVERIFY(model.get(model.indexOf(dir.filePath(".hidden"))).value("hidden").toBool());
        model.setShowHidden(false);
        QCOMPARE(model.count(), 6);

        // Extensions show by default; hidden, the name stops at its last dot.
        QCOMPARE(model.get(2).value("displayName").toString(), QString("a2.png"));
        model.setShowExtensions(false);
        QCOMPARE(model.get(2).value("displayName").toString(), QString("a2"));
        QCOMPARE(model.get(5).value("displayName").toString(), QString("notes"));

        // Descending keeps folders first, as Windows does.
        model.setSortDescending(true);
        QCOMPARE(names(model), (QStringList{"Zeta", "alpha", "notes", "b.txt", "a10.png", "a2.png"}));
        model.setSortDescending(false);
        // By type (plain text, then PNG image), then by name.
        model.setSortKey("type");
        QCOMPARE(names(model), (QStringList{"alpha", "Zeta", "b.txt", "notes", "a2.png", "a10.png"}));

        // A filter: what isn't ticked goes, and the total says how many there are.
        model.setKinds({"image"});
        QCOMPARE(names(model), (QStringList{"a2.png", "a10.png"}));
        QCOMPARE(model.unfilteredCount(), 7);
        model.setKinds({"image", "folder"});
        QCOMPARE(model.count(), 4);
        model.setKinds({});

        // Typing a name's start finds it, from the row after the one given.
        model.setSortKey("name");
        QCOMPARE(model.find("a", 0), 0);
        QCOMPARE(model.find("a", 1), 2);
        QCOMPARE(model.find("B", 0), 4);
        QCOMPARE(model.find("q", 0), -1);
    }

    void aFolderFollowsChangesWithoutStartingOver()
    {
        QTemporaryDir dir;
        write(dir.filePath("one.txt"));
        FolderModel model;
        model.setPath(dir.path());
        QCOMPARE(model.count(), 1);
        QSignalSpy resets(&model, &QAbstractItemModel::modelReset);
        QSignalSpy inserted(&model, &QAbstractItemModel::rowsInserted);
        write(dir.filePath("two.txt"));
        QTRY_COMPARE(model.count(), 2);
        QCOMPARE(resets.count(), 0);
        QVERIFY(inserted.count() >= 1);
        QFile::remove(dir.filePath("one.txt"));
        QTRY_COMPARE(names(model), QStringList{"two.txt"});
        QCOMPARE(resets.count(), 0);
    }

    void aFolderThatIsntThereSaysSo()
    {
        FolderModel model;
        model.setPath("/no/such/folder");
        QCOMPARE(model.count(), 0);
        QVERIFY(model.error().contains("isn't there"));
    }

    void searchLooksInEveryFolderBelow()
    {
        QTemporaryDir dir;
        write(dir.filePath("top.png"));
        write(dir.filePath("Pictures/Holiday/beach.PNG"));
        write(dir.filePath("Pictures/notes.txt"));
        write(dir.filePath(".secret/hidden.png"));
        FolderModel model;
        model.setPath(dir.path());
        model.setSearch("png");
        QTRY_VERIFY(!model.searching() && model.count() == 2);
        // Nearest first, with where each is.
        QCOMPARE(names(model), (QStringList{"top.png", "beach.PNG"}));
        QCOMPARE(model.get(1).value("location").toString(), dir.filePath("Pictures/Holiday"));
        // Hidden folders only when hidden items show.
        model.setShowHidden(true);
        QTRY_VERIFY(!model.searching() && model.count() == 3);
        // Patterns, as Windows takes them.
        model.setSearch("*.txt");
        QTRY_VERIFY(!model.searching() && model.count() == 1);
        QCOMPARE(names(model), QStringList{"notes.txt"});
        // An empty box is the folder again.
        model.setSearch("");
        QCOMPARE(model.count(), 3);
        // Going somewhere else clears the search.
        model.setSearch("beach");
        model.setPath(dir.filePath("Pictures"));
        QCOMPARE(model.search(), QString());
        QCOMPARE(model.count(), 2);
    }

    void kindsNamesAndMatches()
    {
        QCOMPARE(FolderModel::kindOf("video/mp4", false), QString("video"));
        QCOMPARE(FolderModel::kindOf("audio/flac", false), QString("audio"));
        QCOMPARE(FolderModel::kindOf("application/zip", false), QString("archive"));
        QCOMPARE(FolderModel::kindOf("application/vnd.openxmlformats-officedocument.wordprocessingml.document", false), QString("document"));
        QCOMPARE(FolderModel::kindOf("text/x-c++src", false), QString("code"));
        QCOMPARE(FolderModel::kindOf("application/x-ms-dos-executable", false), QString("program"));
        QCOMPARE(FolderModel::kindOf("application/octet-stream", false), QString("other"));
        QCOMPARE(FolderModel::kindOf("inode/directory", true), QString("folder"));
        FolderModel::Entry e;
        e.name = ".bashrc";
        e.suffix = "bashrc";
        QCOMPARE(FolderModel::displayName(e, false), QString(".bashrc"));
        e.name = "archive.tar.gz";
        e.suffix = "gz";
        QCOMPARE(FolderModel::displayName(e, false), QString("archive.tar"));
        QVERIFY(FolderModel::matches("Holiday Photo.JPG", "photo"));
        QVERIFY(FolderModel::matches("Holiday Photo.JPG", "*.jpg"));
        QVERIFY(FolderModel::matches("a1.txt", "a?.txt"));
        QVERIFY(!FolderModel::matches("a12.txt", "a?.txt"));
        QVERIFY(!FolderModel::matches("readme", "photo"));
    }

    // ---------- Changes ----------

    void namesForCopiesAndNewThings()
    {
        QTemporaryDir dir;
        write(dir.filePath("a.txt"));
        QCOMPARE(Explorer::uniqueName(dir.path(), "a.txt", "copy"), QString("a - Copy.txt"));
        write(dir.filePath("a - Copy.txt"));
        QCOMPARE(Explorer::uniqueName(dir.path(), "a.txt", "copy"), QString("a - Copy (2).txt"));
        QCOMPARE(Explorer::uniqueName(dir.path(), "a.txt", "number"), QString("a (2).txt"));
        QCOMPARE(Explorer::uniqueName(dir.path(), "b.txt", "number"), QString("b.txt"));
        write(dir.filePath("x.tar.gz"));
        QCOMPARE(Explorer::uniqueName(dir.path(), "x.tar.gz", "copy"), QString("x - Copy.tar.gz"));
        QDir(dir.path()).mkdir("v1.2");
        QCOMPARE(Explorer::uniqueName(dir.path(), "v1.2", "number"), QString("v1.2 (2)"));
        write(dir.filePath(".env"));
        QCOMPARE(Explorer::uniqueName(dir.path(), ".env", "number"), QString(".env (2)"));
    }

    void copyingMovingAndDeleting()
    {
        QTemporaryDir dir;
        Explorer explorer(tools(dir));
        QSignalSpy done(&explorer, &Explorer::jobFinished);
        write(dir.filePath("src/report.txt"), "report");
        write(dir.filePath("src/Album/song.flac"), QByteArray(300000, 'a'));
        QFile::link("report.txt", dir.filePath("src/link"));
        QDir().mkpath(dir.filePath("dest"));

        explorer.copyTo({dir.filePath("src/report.txt"), dir.filePath("src/Album"), dir.filePath("src/link")}, dir.filePath("dest"));
        QVERIFY(finish(explorer, done));
        QCOMPARE(done.last().at(0).toString(), QString());
        QCOMPARE(done.last().at(1).toStringList(), (QStringList{dir.filePath("dest/report.txt"), dir.filePath("dest/Album"), dir.filePath("dest/link")}));
        QCOMPARE(readBytes(dir.filePath("dest/report.txt")), QByteArray("report"));
        QCOMPARE(QFileInfo(dir.filePath("dest/Album/song.flac")).size(), 300000);
        // A link is copied as a link.
        QCOMPARE(QFileInfo(dir.filePath("dest/link")).symLinkTarget(), dir.filePath("dest/report.txt"));
        QCOMPARE(QFileInfo(dir.filePath("dest/report.txt")).lastModified(), QFileInfo(dir.filePath("src/report.txt")).lastModified());

        // Again: what's there is kept, skipped or replaced.
        write(dir.filePath("src/report.txt"), "newer");
        explorer.copyTo({dir.filePath("src/report.txt")}, dir.filePath("dest"), "keep");
        QVERIFY(finish(explorer, done, 2));
        QCOMPARE(readBytes(dir.filePath("dest/report (2).txt")), QByteArray("newer"));
        explorer.copyTo({dir.filePath("src/report.txt")}, dir.filePath("dest"), "skip");
        QVERIFY(finish(explorer, done, 3));
        QCOMPARE(readBytes(dir.filePath("dest/report.txt")), QByteArray("report"));
        explorer.copyTo({dir.filePath("src/report.txt")}, dir.filePath("dest"), "replace");
        QVERIFY(finish(explorer, done, 4));
        QCOMPARE(readBytes(dir.filePath("dest/report.txt")), QByteArray("newer"));

        // Into its own folder: "- Copy".
        explorer.copyTo({dir.filePath("src/report.txt")}, dir.filePath("src"));
        QVERIFY(finish(explorer, done, 5));
        QVERIFY(QFile::exists(dir.filePath("src/report - Copy.txt")));

        // Never into itself.
        explorer.copyTo({dir.filePath("src/Album")}, dir.filePath("src/Album"));
        QVERIFY(finish(explorer, done, 6));
        QVERIFY(done.last().at(0).toString().contains("inside it"));

        // A folder onto a folder of the same name merges into it (replace).
        write(dir.filePath("more/Album/cover.jpg"));
        explorer.moveTo({dir.filePath("more/Album")}, dir.filePath("dest"), "replace");
        QVERIFY(finish(explorer, done, 7));
        QVERIFY(QFile::exists(dir.filePath("dest/Album/cover.jpg")));
        QVERIFY(QFile::exists(dir.filePath("dest/Album/song.flac")));
        QVERIFY(!QFile::exists(dir.filePath("more/Album")));

        // Moving.
        explorer.moveTo({dir.filePath("src/report - Copy.txt")}, dir.filePath("dest"));
        QVERIFY(finish(explorer, done, 8));
        QVERIFY(!QFile::exists(dir.filePath("src/report - Copy.txt")));
        QVERIFY(QFile::exists(dir.filePath("dest/report - Copy.txt")));

        // Deleting outright.
        explorer.remove({dir.filePath("dest/Album"), dir.filePath("dest/report.txt")});
        QVERIFY(finish(explorer, done, 9));
        QVERIFY(!QFile::exists(dir.filePath("dest/Album")));
        QVERIFY(!QFile::exists(dir.filePath("dest/report.txt")));
        QCOMPARE(done.last().at(0).toString(), QString());
    }

    // The window for a copy under way: what it says, Pause, Cancel.
    void theTransferWindow()
    {
        QTemporaryDir dir;
        Explorer explorer(tools(dir));
        Theme theme(SRCDIR "/data");
        QQmlApplicationEngine engine;
        engine.rootContext()->setContextProperty("theme", &theme);
        FileTransfer transfer(&explorer, nullptr, &engine);
        QSignalSpy done(&explorer, &Explorer::jobFinished);
        QStringList files;
        for (int i = 0; i < 6; ++i) {
            files << dir.filePath(QString("From <here>/%1.bin").arg(i));
            write(files.last(), QByteArray(3 << 20, 'a'));
        }
        QDir().mkpath(dir.filePath("To"));
        explorer.copyTo(files, dir.filePath("To"));
        explorer.setPaused(true);
        QVERIFY(explorer.paused());
        QTRY_VERIFY(!transfer.counting());
        QTRY_VERIFY(QGuiApplication::topLevelWindows().size() > 0);
        QWindow *window = nullptr;
        for (QWindow *w : QGuiApplication::topLevelWindows())
            if (w->title().endsWith("% complete"))
                window = w;
        QVERIFY(window);
        QTRY_VERIFY(window->isVisible());
        QVERIFY(window->title().startsWith("Paused - "));
        const QString heading = transfer.heading("#0066cc");
        QVERIFY2(heading.startsWith("Copying 6 items from <a "), qPrintable(heading));
        QVERIFY(heading.contains("From &lt;here&gt;</a> to <a "));
        QVERIFY(transfer.itemsText().contains(" MB)"));
        // Paused: nothing moves.
        QTest::qWait(150);
        const double at = transfer.progress();
        QTest::qWait(300);
        QCOMPARE(transfer.progress(), at);
        QVERIFY(at < 1);
        // Folded and unfolded, and kept so.
        QCOMPARE(window->height(), 164);
        transfer.setDetails(true);
        QCOMPARE(window->height(), 289);
        QVERIFY(explorer.setting("transfer/details", false).toBool());
        transfer.togglePause();
        QVERIFY(finish(explorer, done));
        QCOMPARE(QDir(dir.filePath("To")).entryList(QDir::Files).size(), 6);
        // Cancelled while paused: what was done stays, nothing half done does.
        QDir().mkpath(dir.filePath("Again"));
        explorer.copyTo(files, dir.filePath("Again"));
        explorer.setPaused(true);
        transfer.cancel();
        QVERIFY(finish(explorer, done, 2));
        QCOMPARE(done.last().at(0).toString(), QString());
        for (const QFileInfo &file : QDir(dir.filePath("Again")).entryInfoList(QDir::Files))
            QCOMPARE(file.size(), 3 << 20);

        QCOMPARE(FileTransfer::about(3), QString("About 5 seconds"));
        QCOMPARE(FileTransfer::about(61), QString("About 1 minute and 5 seconds"));
        QCOMPARE(FileTransfer::about(120), QString("About 2 minutes"));
        QCOMPARE(FileTransfer::about(1500), QString("About 25 minutes"));
        QCOMPARE(FileTransfer::about(3600 * 2 + 60 * 5), QString("About 2 hours and 5 minutes"));
        QCOMPARE(LauncherProgress::message(true, 0.5, false, true).arguments()[1].toMap().value("progress-state").toString(), QString("paused"));
    }

    // Making and opening an archive: how far it is, held and given up.
    void archivesInTheTransferWindow()
    {
        if (QStandardPaths::findExecutable("bsdtar").isEmpty())
            QSKIP("bsdtar isn't installed");
        QTemporaryDir dir;
        FileActions::Tools tools;
        tools.settingsFile = dir.filePath("s.ini");
        tools.bsdtar = QStandardPaths::findExecutable("bsdtar");
        FileActions actions(tools);
        QByteArray noise(4 << 20, Qt::Uninitialized);
        QRandomGenerator(3).fillRange(reinterpret_cast<quint32 *>(noise.data()), noise.size() / 4);
        QByteArray big;
        for (int i = 0; i < 40; ++i)
            big += noise;
        write(dir.filePath("Work/big.bin"), big);
        write(dir.filePath("Work/note.txt"), "note");
        QSignalSpy done(&actions, &FileActions::finished);
        actions.compress({dir.filePath("Work")}, "zip");
        QVERIFY(actions.job());
        QTRY_VERIFY(!actions.job() || actions.job()->done > 0);
        QVERIFY(actions.job());
        actions.job()->paused = true;
        QTest::qWait(400);
        QVERIFY(actions.job());
        const qint64 at = actions.job()->done;
        QTest::qWait(500);
        QVERIFY(done.isEmpty());
        QCOMPARE(actions.job()->done.load(), at);
        QVERIFY(at < actions.job()->total);
        QCOMPARE(actions.job()->items.load(), 2);
        actions.job()->paused = false;
        QVERIFY(done.wait(60000));
        QCOMPARE(done.first().at(0).toString(), QString());
        const QString zip = done.first().at(1).toStringList().value(0);
        QVERIFY(QFile::exists(zip));
        // Given up: no half of it is left.
        actions.compress({dir.filePath("Work")}, "zip");
        QTRY_VERIFY(!actions.job() || actions.job()->done > 0);
        QVERIFY(actions.job());
        actions.job()->cancel = true;
        QVERIFY(done.wait(5000));
        QCOMPARE(done.last().at(0).toString(), QString());
        QCOMPARE(QDir(dir.path()).entryList({"*.zip"}, QDir::Files).size(), 1);
        // And out of it again.
        actions.extract(zip);
        QVERIFY(done.wait(60000));
        const QString out = done.last().at(1).toStringList().value(0);
        QCOMPARE(readBytes(out + "/Work/note.txt"), QByteArray("note"));
        QCOMPARE(QFileInfo(out + "/Work/big.bin").size(), big.size());
    }

    // The tree at the left, and SSH hosts, as they are read.
    void theTreeAndTheSshHosts()
    {
        QTemporaryDir dir;
        QDir().mkpath(dir.filePath("b/inner"));
        QDir().mkpath(dir.filePath("a10"));
        QDir().mkpath(dir.filePath("a2/.only hidden"));
        QDir().mkpath(dir.filePath(".hidden"));
        write(dir.filePath("file.txt"));
        FolderTree tree;
        QSignalSpy listed(&tree, &FolderTree::listed);
        tree.open(dir.path(), false);
        QTRY_COMPARE(listed.count(), 1);
        QStringList seen;
        for (const QVariant &f : listed.first().at(1).toList())
            seen << f.toMap().value("name").toString() + (f.toMap().value("folders").toBool() ? "+" : "");
        QCOMPARE(seen, (QStringList{"a2", "a10", "b+"}));
        // One made there shows by itself; and gone is said.
        QDir(dir.path()).mkdir("new");
        QTRY_COMPARE(listed.count(), 2);
        QCOMPARE(listed.last().at(1).toList().size(), 4);
        tree.open(dir.filePath("nowhere"), false);
        QTRY_COMPARE(listed.count(), 3);
        QCOMPARE(listed.last().at(2).toBool(), false);

        write(dir.filePath("more"), "Host extra\n  Port 2200\n");
        write(dir.filePath("config"), "Host home\n  HostName 10.0.0.2\n  User me\nHost *.lan !x two \"three\"\n  User=you\nHost *\n  User all\nInclude " + dir.filePath("mo*").toUtf8() + "\n");
        QStringList hosts;
        for (const QVariant &h : NetworkDrives::parseSshConfig(dir.filePath("config")))
            hosts << h.toMap().value("name").toString() + "=" + h.toMap().value("detail").toString();
        QCOMPARE(hosts, (QStringList{"home=me@10.0.0.2", "two=you@two", "three=you@three", "extra=extra:2200"}));

        // Kept and changed; an address given whole is taken apart.
        NetworkDrives drives(dir.filePath("drives.json"));
        const QString id = drives.save({{"protocol", "sftp"}, {"host", "sftp://bob@example.com:2222/srv/files"}});
        QCOMPARE(NetworkDrives::uriOf(drives.place(id)), QString("sftp://bob@example.com:2222/"));
        QCOMPARE(drives.place(id).value("folder").toString(), QString("/srv/files"));
        QCOMPARE(drives.save({{"protocol", "ftp"}, {"host", " "}}), QString());
        QVERIFY(!drives.problem().isEmpty());
        QCOMPARE(drives.save({{"protocol", "ftp"}, {"host", "-oProxyCommand=x"}}), QString());
        QCOMPARE(drives.places().size(), 1);
        // Not connected: among the drives all the same; connected, in its place.
        QVariantList merged = drives.merge({});
        QCOMPARE(merged.size(), 1);
        QCOMPARE(merged.first().toMap().value("mounted").toBool(), false);
        merged = drives.merge({QVariantMap{{"id", "sftp:host=example.com,port=2222,user=bob"}}, QVariantMap{{"id", "sftp:host=other"}}});
        QCOMPARE(merged.size(), 2);
        QCOMPARE(merged.first().toMap().value("mounted").toBool(), true);
        QVERIFY(merged.first().toMap().value("path").toString().endsWith("/sftp:host=example.com,port=2222,user=bob/srv/files"));
    }

    void theClipboardAndWhatIsThereAlready()
    {
        QTemporaryDir dir;
        Explorer explorer(tools(dir));
        QSignalSpy done(&explorer, &Explorer::jobFinished);
        write(dir.filePath("a/one.txt"), "1");
        write(dir.filePath("a/two.txt"), "2");
        write(dir.filePath("b/one.txt"), "old");
        QVERIFY(!explorer.canPaste());
        explorer.copy({dir.filePath("a/one.txt"), dir.filePath("a/two.txt")});
        QVERIFY(explorer.canPaste());
        QVERIFY(!explorer.clipboardCut());
        QCOMPARE(explorer.pasteConflicts(dir.filePath("b")), QStringList{"one.txt"});
        // In their own folder there's nothing to ask: they become copies.
        QCOMPARE(explorer.pasteConflicts(dir.filePath("a")), QStringList());
        explorer.paste(dir.filePath("b"), "skip");
        QVERIFY(finish(explorer, done));
        QCOMPARE(readBytes(dir.filePath("b/one.txt")), QByteArray("old"));
        QCOMPARE(readBytes(dir.filePath("b/two.txt")), QByteArray("2"));
        // Cut and pasted once, then the clipboard is empty.
        explorer.cut({dir.filePath("a/one.txt")});
        QVERIFY(explorer.clipboardCut());
        explorer.paste(dir.filePath("b"), "replace");
        QVERIFY(finish(explorer, done, 2));
        QCOMPARE(readBytes(dir.filePath("b/one.txt")), QByteArray("1"));
        QVERIFY(!QFile::exists(dir.filePath("a/one.txt")));
        QVERIFY(!explorer.canPaste());
    }

    void renamingAndNewFolders()
    {
        QTemporaryDir dir;
        Explorer explorer(tools(dir));
        write(dir.filePath("a.txt"));
        write(dir.filePath("b.txt"));
        QCOMPARE(explorer.rename(dir.filePath("a.txt"), "c.txt"), QString());
        QVERIFY(QFile::exists(dir.filePath("c.txt")));
        QVERIFY(explorer.rename(dir.filePath("c.txt"), "b.txt").contains("already"));
        QVERIFY(!explorer.rename(dir.filePath("c.txt"), "x/y").isEmpty());
        QVERIFY(!explorer.rename(dir.filePath("c.txt"), "  ").isEmpty());
        QCOMPARE(explorer.rename(dir.filePath("c.txt"), "c.txt"), QString());

        QCOMPARE(explorer.createFolder(dir.path()), dir.filePath("New folder"));
        QCOMPARE(explorer.createFolder(dir.path()), dir.filePath("New folder (2)"));
        QVERIFY(QFileInfo(dir.filePath("New folder (2)")).isDir());
        QCOMPARE(explorer.createFile(dir.path()), dir.filePath("New Text Document.txt"));
        QCOMPARE(QFileInfo(dir.filePath("New Text Document.txt")).size(), 0);
        QCOMPARE(explorer.createFolder("/proc"), QString());
        QVERIFY(!explorer.lastError().isEmpty());
    }

    void deletingGoesToTheTrash()
    {
        QTemporaryDir dir;
        qputenv("XDG_DATA_HOME", dir.filePath("data").toUtf8());
        QDir().mkpath(dir.filePath("data"));
        Explorer explorer(tools(dir));
        write(dir.filePath("old.txt"), "bye");
        QCOMPARE(explorer.trash({dir.filePath("old.txt")}), QStringList());
        QVERIFY(!QFile::exists(dir.filePath("old.txt")));
        QDir trash(dir.filePath("data/Trash/files"));
        QCOMPARE(trash.entryList(QDir::Files), QStringList{"old.txt"});
        qunsetenv("XDG_DATA_HOME");
    }

    // ---------- Places ----------

    void quickAccessIsKept()
    {
        QTemporaryDir dir;
        Explorer::Tools t = tools(dir);
        {
            Explorer explorer(t);
            QSignalSpy changed(&explorer, &Explorer::pinnedChanged);
            const QStringList start = explorer.pinned();
            explorer.pin(dir.path());
            QCOMPARE(explorer.pinned(), start + QStringList{dir.path()});
            QVERIFY(explorer.isPinned(dir.path()));
            explorer.pin(dir.path());
            QCOMPARE(changed.count(), 1);
            // A pinned folder renamed stays pinned under its new name.
            QDir().mkdir(dir.filePath("Work"));
            explorer.pin(dir.filePath("Work"));
            QCOMPARE(explorer.rename(dir.filePath("Work"), "Job"), QString());
            QVERIFY(explorer.isPinned(dir.filePath("Job")));
            for (const QString &path : explorer.pinned())
                explorer.unpin(path);
        }
        // Unpinning everything is kept as nothing, not as the defaults.
        Explorer again(t);
        QCOMPARE(again.pinned(), QStringList());
        again.setSetting("view/mode", "tiles");
        QCOMPARE(Explorer(t).setting("view/mode", "details").toString(), QString("tiles"));
        QCOMPARE(Explorer(t).setting("view/showHidden", false).toBool(), false);
    }

    void recentFilesNewestFirst()
    {
        QTemporaryDir dir;
        write(dir.filePath("old.txt"));
        write(dir.filePath("new.png"));
        const QByteArray xbel = "<?xml version=\"1.0\"?><xbel version=\"1.0\">"
            "<bookmark href=\"file://" + dir.filePath("old.txt").toUtf8() + "\" added=\"2026-01-01T10:00:00Z\" visited=\"2026-01-02T10:00:00Z\"/>"
            "<bookmark href=\"file://" + dir.filePath("gone.txt").toUtf8() + "\" added=\"2026-06-01T10:00:00Z\"/>"
            "<bookmark href=\"https://example.com/x\" added=\"2026-06-01T10:00:00Z\"/>"
            "<bookmark href=\"file://" + dir.filePath("new.png").toUtf8() + "\" added=\"2026-03-01T10:00:00.123456Z\"/>"
            "</xbel>";
        const QVariantList recent = Explorer::parseRecent(xbel, 10);
        QCOMPARE(recent.size(), 2);
        QCOMPARE(recent[0].toMap().value("name").toString(), QString("new.png"));
        QCOMPARE(recent[0].toMap().value("kind").toString(), QString("image"));
        QCOMPARE(recent[1].toMap().value("name").toString(), QString("old.txt"));
        QCOMPARE(Explorer::parseRecent(xbel, 1).size(), 1);
    }

    void addressesTyped()
    {
        QTemporaryDir dir;
        Explorer explorer(tools(dir));
        QDir().mkpath(dir.filePath("a/b"));
        QCOMPARE(explorer.resolve("~", ""), QDir::homePath());
        QCOMPARE(explorer.resolve("b", dir.filePath("a")), dir.filePath("a/b"));
        QCOMPARE(explorer.resolve("..", dir.filePath("a/b")), dir.filePath("a"));
        QCOMPARE(explorer.resolve("file://" + dir.filePath("a"), ""), dir.filePath("a"));
        QCOMPARE(explorer.resolve(dir.filePath("nope"), ""), QString());
        QCOMPARE(explorer.parentOf("/"), QString());
        QCOMPARE(explorer.parentOf(dir.filePath("a/b")), dir.filePath("a"));
        QCOMPARE(explorer.subfolders(dir.path()).size(), 1);
        QVERIFY(explorer.open(dir.filePath("a/b")));
        QTRY_COMPARE(readBytes(dir.filePath("opened.log")).trimmed(), dir.filePath("a/b").toUtf8());
    }

    // ---------- Properties ----------

    void propertiesOfAFileAndAFolder()
    {
        QTemporaryDir dir;
        Explorer explorer(tools(dir));
        write(dir.filePath("Docs/letter.txt"), QByteArray(5000, 'x'));
        write(dir.filePath("Docs/Old/memo.md"), QByteArray(1000, 'y'));
        QFile::setPermissions(dir.filePath("Docs/letter.txt"), QFile::ReadOwner | QFile::WriteOwner | QFile::ReadGroup | QFile::ReadOther);
        const QVariantMap info = explorer.info(dir.filePath("Docs/letter.txt"));
        QCOMPARE(info.value("name").toString(), QString("letter.txt"));
        QCOMPARE(info.value("folder").toString(), dir.filePath("Docs"));
        QCOMPARE(info.value("mime").toString(), QString("text/plain"));
        QCOMPARE(info.value("size").toLongLong(), 5000);
        QCOMPARE(info.value("sizeBytes").toString(), QString("5,000 bytes"));
        QCOMPARE(info.value("permissions").toString(), QString("rw-r--r--"));
        QCOMPARE(info.value("mode").toString(), QString("644"));
        QVERIFY(!info.value("modified").toString().isEmpty());
        QVERIFY(!info.value("volumeRoot").toString().isEmpty());
        QVERIFY(info.value("writable").toBool());
        QVERIFY(!info.value("executable").toBool());

        QSignalSpy measured(&explorer, &Explorer::measured);
        explorer.measure({dir.filePath("Docs")});
        QVERIFY(QTest::qWaitFor([&] { return !measured.isEmpty() && measured.last().at(1).toMap().value("done").toBool(); }, 5000));
        const QVariantMap size = measured.last().at(1).toMap();
        QCOMPARE(measured.last().at(0).toString(), dir.filePath("Docs"));
        QCOMPARE(size.value("bytes").toLongLong(), 6000);
        QCOMPARE(size.value("files").toInt(), 2);
        QCOMPARE(size.value("folders").toInt(), 1);

        QSignalSpy hashed(&explorer, &Explorer::checksummed);
        write(dir.filePath("abc"), "abc");
        explorer.checksum(dir.filePath("abc"));
        QTRY_COMPARE(hashed.count(), 1);
        QCOMPARE(hashed.first().at(1).toString(), QString("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"));
        QCOMPARE(Explorer::permissionText(04755), QString("rwsr-xr-x"));
        QCOMPARE(Explorer::permissionText(01777), QString("rwxrwxrwt"));
    }

    void moreAboutEachFile()
    {
        QTemporaryDir dir;
        write(dir.filePath("notes.txt"), "line one\nline two\n");
        QDir().mkdir(dir.filePath("Folder"));
        FolderModel model;
        model.setPath(dir.path());
        const QVariantMap folderRow = model.get(model.indexOf(dir.filePath("Folder")));
        QVERIFY(folderRow.value("permissions").toString().startsWith("d"));
        QCOMPARE(folderRow.value("owner").toString(), qEnvironmentVariable("USER"));
        QVERIFY(folderRow.value("created").toDateTime().isValid() || folderRow.value("createdText").toString().isEmpty());
        model.setSortKey("created");
        QCOMPARE(model.sortKey(), QString("created"));

        Explorer explorer(tools(dir));
        QSignalSpy previewed(&explorer, &Explorer::previewed);
        explorer.preview(dir.filePath("notes.txt"));
        QTRY_COMPARE(previewed.count(), 1);
        QCOMPARE(previewed.first().at(1).toMap().value("text").toString(), QString("line one\nline two\n"));

        // The owner can change who may do what.
        QCOMPARE(explorer.info(dir.filePath("notes.txt")).value("isMine").toBool(), true);
        QCOMPARE(explorer.setPermissions(dir.filePath("notes.txt"), 0600), QString());
        QCOMPARE(explorer.info(dir.filePath("notes.txt")).value("permissions").toString(), QString("rw-------"));
        QVERIFY(!explorer.setPermissions(dir.filePath("gone"), 0600).isEmpty());
    }

    void showInFolderFromOtherApps()
    {
        QCOMPARE(FileManagerService::localPaths({"file:///home/me/a%20b.txt", "https://x/y", "/tmp/c", "/tmp/c"}),
                 (QStringList{"/home/me/a b.txt", "/tmp/c"}));
        QCOMPARE(FileManagerService::folderCommands({"/a", "/b"}),
                 (QList<QStringList>{{"--file-explorer", "/a"}, {"--file-explorer", "/b"}}));
        // One window for each folder, with the first of its items selected.
        QCOMPARE(FileManagerService::itemCommands({"/a/x", "/a/y", "/b/z"}),
                 (QList<QStringList>{{"--file-explorer", "/a/x"}, {"--file-explorer", "/b/z"}}));
        QCOMPARE(FileManagerService::propertiesCommands({"/a/x", "/b/z"}), (QList<QStringList>{{"--info", "/a/x", "/b/z"}}));
        QCOMPARE(FileManagerService::propertiesCommands({}), QList<QStringList>());
    }

    void getInfoOnItsOwn()
    {
        QTemporaryDir dir;
        write(dir.filePath("song.txt"), "la la");
        warnings.clear();
        const auto previous = qInstallMessageHandler(collectWarnings);
        Translator translator(dir.filePath("language"), ":/i18n");
        Theme theme(dir.path());
        Drives::Tools driveTools;
        driveTools.watch = false;
        Drives drives(driveTools);
        Explorer explorer(tools(dir));
        QQmlApplicationEngine engine;
        engine.rootContext()->setContextProperty("translator", &translator);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("drives", &drives);
        engine.rootContext()->setContextProperty("explorer", &explorer);
        engine.rootContext()->setContextProperty("fileActions", scratchActions(QDir::tempPath() + "/owl-fe-tests", &engine));
        engine.addImageProvider("icon", new IconProvider);
        engine.setInitialProperties({{"path", dir.filePath("song.txt")}});
        engine.load(QUrl("qrc:/FeInfo.qml"));
        QCOMPARE(engine.rootObjects().size(), 1);
        QObject *window = engine.rootObjects().first();
        auto eval = [&](const QString &js) { return QQmlExpression(qmlContext(window), window, js).evaluate(); };
        QCOMPARE(window->property("title").toString(), QString("song.txt Info"));
        QVERIFY(eval("generalRows.some(r => r[0] === 'Kind' && r[1].includes('text/plain'))").toBool());
        QTRY_VERIFY(eval("generalRows.some(r => r[0] === 'Opens with')").toBool());
        // The name at the top renames it: its name is selected without the extension.
        eval("startRename()");
        QCOMPARE(eval("nameEdit.selectedText").toString(), QString("song"));
        eval("nameEdit.text = 'tune.txt'; nameEdit.accepted()");
        QVERIFY(QFile::exists(dir.filePath("tune.txt")));
        QCOMPARE(window->property("title").toString(), QString("tune.txt Info"));
        eval("startRename()");
        eval("nameEdit.text = 'nope.txt'; finishRename(false)");
        QVERIFY(QFile::exists(dir.filePath("tune.txt")));
        write(dir.filePath("taken.txt"));
        eval("startRename(); nameEdit.text = 'taken.txt'; nameEdit.accepted()");
        QVERIFY(eval("renameError").toString().contains("already"));
        // Sections remember whether they're open.
        QCOMPARE(explorer.setting("info/permissions", false).toBool(), false);
        explorer.setSetting("info/permissions", true);
        QCOMPARE(explorer.setting("info/permissions", false).toBool(), true);

        // A drive's Info: its space, with the ring.
        engine.setInitialProperties({{"drive", QVariantMap{{"id", "/dev/sdz1"}, {"kind", "usb"}, {"title", "STICK (/run/media/me/STICK)"},
                                                            {"mounted", true}, {"path", "/run/media/me/STICK"}, {"hasUsage", true},
                                                            {"usedFraction", 0.5}, {"sizeText", "64 GB"}, {"freeText", "32 GB"},
                                                            {"usedText", "32 GB"}, {"fstype", "exfat"}}}});
        engine.load(QUrl("qrc:/FeInfo.qml"));
        QCOMPARE(engine.rootObjects().size(), 2);
        QObject *driveWindow = engine.rootObjects().last();
        QCOMPARE(driveWindow->property("title").toString(), QString("STICK (/run/media/me/STICK) Info"));
        QVERIFY(QQmlExpression(qmlContext(driveWindow), driveWindow, "generalRows.some(r => r[0] === 'File system' && r[1] === 'EXFAT')").evaluate().toBool());
        qInstallMessageHandler(previous);
        QVERIFY2(warnings.isEmpty(), qPrintable(warnings.join('\n')));
    }

    void whatIsInsideASongOrAVideo()
    {
        const QByteArray json = R"json({"streams": [
            {"codec_type": "video", "codec_long_name": "H.264 / AVC / MPEG-4 AVC / MPEG-4 part 10", "width": 1920, "height": 1080,
             "avg_frame_rate": "30000/1001", "disposition": {"attached_pic": 0}},
            {"codec_type": "audio", "codec_long_name": "AAC (Advanced Audio Coding)", "sample_rate": "48000", "channels": 2}],
            "format": {"duration": "185.4", "bit_rate": "4500000", "tags": {"title": "Trip", "ARTIST": "Me", "date": "2024-05-01"}}})json";
        QStringList rows;
        for (const QVariant &row : Explorer::mediaRows(json))
            rows << row.toMap().value("label").toString() + ": " + row.toMap().value("value").toString();
        QCOMPARE(rows, (QStringList{"Length: 3:05", "Title: Trip", "Contributing artists: Me", "Year: 2024",
                                    "Frame size: 1920 × 1080", "Frame rate: 29.97 frames/second", "Video: H.264",
                                    "Audio: AAC, 48 kHz, stereo", "Bit rate: 4500 kbps"}));
        QCOMPARE(Explorer::mediaRows("not json").size(), 0);
    }

    // ---------- The window ----------

    void theWindowLoadsAndCanBeUsed()
    {
        QTemporaryDir dir;
        write(dir.filePath("Docs/report.txt"), "report");
        QImage picture(8, 8, QImage::Format_RGB32);
        picture.fill(Qt::red);
        QVERIFY(picture.save(dir.filePath("Docs/photo.png")));
        write(dir.filePath("Docs/.hidden"));
        QDir().mkpath(dir.filePath("Docs/Old"));
        warnings.clear();
        const auto previous = qInstallMessageHandler(collectWarnings);

        Translator translator(dir.filePath("language"), ":/i18n");
        Theme theme(dir.path());
        Drives::Tools driveTools;
        driveTools.watch = false;
        Drives drives(driveTools);
        Explorer explorer(tools(dir));
        FolderModel folder;
        QQmlApplicationEngine engine;
        engine.rootContext()->setContextProperty("translator", &translator);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("drives", &drives);
        engine.rootContext()->setContextProperty("explorer", &explorer);
        engine.rootContext()->setContextProperty("fileActions", scratchActions(QDir::tempPath() + "/owl-fe-tests", &engine));
        engine.addImageProvider("icon", new IconProvider);
        engine.rootContext()->setContextProperty("folder", &folder);
        engine.rootContext()->setContextProperty("startLocation", dir.filePath("Docs"));
        engine.load(QUrl("qrc:/FileExplorer.qml"));
        QCOMPARE(engine.rootObjects().size(), 1);
        auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().first());
        QVERIFY(window);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        window->requestActivate();
        auto eval = [&](const QString &js) { return QQmlExpression(qmlContext(window), window, js).evaluate(); };

        QCOMPARE(window->property("title").toString(), QString("Docs - File Explorer"));
        QCOMPARE(folder.path(), dir.filePath("Docs"));
        QCOMPARE(folder.count(), 3);
        QCOMPARE(eval("crumbs.map(c => c.label).join('/')").toString().endsWith("/Docs"), true);

        // Home, This PC, back, forward and up.
        eval("go('home')");
        QCOMPARE(window->property("location").toString(), QString("home"));
        QCOMPARE(folder.path(), QString());
        eval("go('thispc')");
        eval("back(); back()");
        QCOMPARE(window->property("location").toString(), dir.filePath("Docs"));
        QCOMPARE(eval("forwardStack.length").toInt(), 2);
        eval("forward()");
        QCOMPARE(window->property("location").toString(), QString("home"));
        eval("back()");
        eval("up()");
        QCOMPARE(window->property("location").toString(), dir.path());
        // Up leaves the folder you came from selected, as Windows does.
        QTRY_COMPARE(eval("selection.map(i => i.name).join()").toString(), QString("Docs"));
        eval("typedAddress('Docs')");
        QCOMPARE(window->property("location").toString(), dir.filePath("Docs"));
        eval("typedAddress('nowhere')");
        QVERIFY(window->property("message").toString().contains("Can't find"));

        // A network drive that opens at your own folder: the trail is the
        // drive and every folder from the server's top, wherever you are on it.
        const QString server = dir.filePath("server");
        QDir().mkpath(server + "/home/bob/Projects");
        drives.setPlaces([&](const QVariantList &) {
            return QVariantList{QVariantMap{{"id", "place:x"}, {"place", "x"}, {"kind", "network"}, {"name", "box"}, {"title", "box"},
                                            {"mount", server}, {"root", server}, {"path", server + "/home/bob"}, {"mounted", true}}};
        });
        drives.refresh();
        QTRY_COMPARE(drives.network().size(), 1);
        const auto trail = [&] { return eval("crumbs.map(c => c.label).join('/')").toString(); };
        eval("go(drives.network[0].path + '/Projects')");
        QCOMPARE(trail(), QString("box/home/bob/Projects"));
        for (const QString up : {"box/home/bob", "box/home", "box"}) {
            eval("up()");
            QCOMPARE(trail(), up);
        }
        QCOMPARE(eval("crumbs[0].target").toString(), server);
        QVERIFY(!eval("crumbs[0].icon").toString().isEmpty());
        eval("up()");
        QCOMPARE(window->property("location").toString(), QString("thispc"));
        drives.setPlaces({});
        drives.refresh();
        QTRY_COMPARE(drives.network().size(), 0);
        QDir(server).removeRecursively();
        eval("go(startLocation)");
        QTRY_COMPARE(folder.count(), 3);

        // The sidebar made anew while one of its rows is pressed (a drive has
        // less room now): the click counts all the same.
        const QPoint home = eval("navPane.itemAtIndex(0).mapToItem(null, 90, 16)").toPointF().toPoint();
        QTest::mousePress(window, Qt::LeftButton, {}, home);
        const int rows = eval("navPane.rows.length").toInt();
        explorer.pin(dir.filePath("Docs/Old"));
        QVERIFY(eval("navPane.rows.length").toInt() > rows);
        QTest::qWait(30);
        QTest::mouseRelease(window, Qt::LeftButton, {}, home);
        QTRY_COMPARE(window->property("location").toString(), QString("home"));
        QTRY_COMPARE(eval("navPane.count").toInt(), eval("navPane.rows.length").toInt());
        explorer.unpin(dir.filePath("Docs/Old"));
        QTRY_COMPARE(eval("navPane.count").toInt(), rows);
        eval("go(startLocation)");
        QTRY_COMPARE(folder.count(), 3);

        // Selecting, and what the status bar counts.
        eval("folderView.selectAll()");
        QCOMPARE(eval("selection.length").toInt(), 3);
        eval("folderView.invert()");
        QCOMPARE(eval("selection.length").toInt(), 0);

        // The keyboard: Ctrl + H shows hidden items; typing selects by name.
        eval("folderView.focusView()");
        QTest::keyClick(window, Qt::Key_H, Qt::ControlModifier);
        QCOMPARE(folder.showHidden(), true);
        QCOMPARE(folder.count(), 4);
        QCOMPARE(explorer.setting("view/showHidden", false).toBool(), true);
        QTest::keyClick(window, Qt::Key_H, Qt::ControlModifier);
        type(window, "re");
        QCOMPARE(eval("selection.map(i => i.name).join()").toString(), QString("report.txt"));

        // The right-click menu, opened by a right-click on a file: the line
        // under the pointer lights up.
        const QVariantList row = eval("(function() { const i = folder.indexOf(folder.path + '/report.txt'); const it = folderView.activeView.itemAtIndex(i);"
                                      " const p = it.mapToItem(null, 60, it.height / 2); return [p.x, p.y] })()").toList();
        QCOMPARE(row.size(), 2);
        QTest::mouseMove(window, QPoint(row[0].toInt(), row[1].toInt()));
        QTest::mousePress(window, Qt::RightButton, {}, QPoint(row[0].toInt(), row[1].toInt()));
        QTest::mouseRelease(window, Qt::RightButton, {}, QPoint(row[0].toInt(), row[1].toInt()));
        QTRY_VERIFY(eval("itemMenu.opened").toBool());
        const QVariantList at = eval("(function() { for (let i = 0; i < itemMenu.count; ++i) { const it = itemMenu.itemAt(i);"
                                     " if (it && it.text === 'Copy as path') { const p = it.mapToItem(null, it.width / 2, it.height / 2);"
                                     " return [i, p.x, p.y] } } return [] })()").toList();
        QCOMPARE(at.size(), 3);
        // A menu in a window of its own (it may reach past this one's
        // edges): the pointer and the keys go to that window.
        QWindow *menuWindow = nullptr;
        for (QWindow *w : QGuiApplication::topLevelWindows())
            if (w != window && w->isVisible() && (w->flags() & Qt::Popup) == Qt::Popup)
                menuWindow = w;
        QVERIFY2(menuWindow, "the menu has no window of its own");
        QTest::mouseMove(menuWindow, QPoint(at[1].toInt() - 10, at[2].toInt()));
        QTest::mouseMove(menuWindow, QPoint(at[1].toInt(), at[2].toInt()));
        QTRY_VERIFY2(eval(QString("itemMenu.itemAt(%1).hovered").arg(at[0].toInt())).toBool(), "not hovered");
        QTRY_VERIFY2(eval(QString("itemMenu.itemAt(%1).highlighted").arg(at[0].toInt())).toBool(), "not highlighted");
        // Open with: the pointer on it opens its submenu.
        const QVariantList openWith = eval("(function() { for (let i = 0; i < itemMenu.count; ++i) { const it = itemMenu.itemAt(i);"
                                           " if (it && it.text === 'Open with') { const p = it.mapToItem(null, it.width / 2, it.height / 2);"
                                           " return [i, p.x, p.y] } } return [] })()").toList();
        if (openWith.size() == 3 && eval(QString("itemMenu.itemAt(%1).visible").arg(openWith[0].toInt())).toBool()) {
            QTest::mouseMove(menuWindow, QPoint(openWith[1].toInt(), openWith[2].toInt()));
            QTRY_VERIFY2(eval("openWithMenu.visible").toBool(), "Open with didn't open");
        }
        // Esc closes the submenu, then the menu.
        QTest::keyClick(menuWindow, Qt::Key_Escape);
        QTRY_VERIFY(!eval("openWithMenu.visible").toBool());
        QTest::keyClick(menuWindow, Qt::Key_Escape);
        QTRY_VERIFY(!eval("itemMenu.visible").toBool());
        // The compositor gives the window the keys back; offscreen, the test does.
        window->requestActivate();
        QVERIFY(QTest::qWaitForWindowActive(window));
        QTRY_COMPARE(QGuiApplication::focusWindow(), static_cast<QWindow *>(window));

        // Views, each of them.
        for (const QString mode : {"large", "medium", "small", "list", "tiles", "details"}) {
            eval("setView('" + mode + "')");
            QCOMPARE(window->property("viewMode").toString(), mode);
        }
        eval("zoom(1)");
        QCOMPARE(window->property("viewMode").toString(), QString("list"));
        QCOMPARE(explorer.setting("view/mode", "").toString(), QString("list"));
        eval("setView('details')");

        // A new folder, named where it is.
        eval("newFolder()");
        QTRY_COMPARE(eval("folderView.renaming").toString(), dir.filePath("Docs/New folder"));
        // The name is ready to type over once the field has the keys.
        QTRY_VERIFY(eval("typing").toBool());
        type(window, "Taxes");
        QTest::keyClick(window, Qt::Key_Return);
        QTRY_VERIFY(QFileInfo(dir.filePath("Docs/Taxes")).isDir());
        QTRY_COMPARE(eval("selection.map(i => i.name).join()").toString(), QString("Taxes"));

        // Copy and paste into it, and Properties.
        eval("folderView.selectPaths(['" + dir.filePath("Docs/report.txt") + "'])");
        QTest::keyClick(window, Qt::Key_C, Qt::ControlModifier);
        eval("paste('" + dir.filePath("Docs/Taxes") + "')");
        QTRY_VERIFY(QFile::exists(dir.filePath("Docs/Taxes/report.txt")));
        // Get Info: a window of its own for each thing selected.
        eval("showProperties()");
        QTRY_COMPARE(eval("infoWindows.length").toInt(), 1);
        QCOMPARE(eval("infoWindows[0].title").toString(), QString("report.txt Info"));
        QVERIFY(eval("infoWindows[0].generalRows.some(r => r[0] === 'Size' && r[1].startsWith('6 bytes'))").toBool());
        QTRY_COMPARE(eval("infoWindows[0].previewed ? infoWindows[0].previewed.text : ''").toString(), QString("report"));
        // Esc closes it, as a Mac's Get Info closes with Cmd + W.
        auto *infoWindow = qobject_cast<QQuickWindow *>(eval("infoWindows[0]").value<QObject *>());
        QVERIFY(infoWindow);
        infoWindow->requestActivate();
        QTRY_VERIFY(infoWindow->isActive());
        QTest::keyClick(infoWindow, Qt::Key_Escape);
        QTRY_COMPARE(eval("infoWindows.length").toInt(), 0);
        QVERIFY(window->property("location").toString() == dir.filePath("Docs"));

        // Details' columns: one more shown, one moved, both kept.
        eval("folderView.toggleColumn('owner')");
        QVERIFY(eval("folderView.shownColumns.map(c => c.id).join()").toString().endsWith("owner"));
        eval("folderView.moveColumn('size', 'modified')");
        QCOMPARE(eval("folderView.shownColumns.map(c => c.id).join()").toString(), QString("size,modified,type,owner"));
        QVERIFY(explorer.setting("details/columns", "").toString().contains("\"owner\",\"width\":110,\"shown\":true"));
        QCOMPARE(eval("folderView.loadColumns().map(c => c.id).slice(0, 3).join()").toString(), QString("location,size,modified"));
        QCOMPARE(eval("folderView.dropAt(folderView.nameWidth + 5).before").toString(), QString("size"));
        // Dragging an edge, step by step: every step counts, and the width is kept.
        for (int w = 170; w <= 260; w += 10)
            eval(QString("folderView.resizeColumn('type', %1)").arg(w));
        QCOMPARE(eval("folderView.widthOf(folderView.shownColumns.find(c => c.id === 'type'))").toInt(), 260);
        eval("folderView.keepWidths()");
        QCOMPARE(eval("folderView.columns.find(c => c.id === 'type').width").toInt(), 260);
        QVERIFY(explorer.setting("details/columns", "").toString().contains("\"type\",\"width\":260"));
        // And with the mouse: the edge after Type, dragged 80 pixels in steps.
        QTest::qWait(100); // the headings laid out again after the widths were kept
        {
            const QPoint edge = eval("(function() { let x = 12 + folderView.nameWidth; for (const c of folderView.shownColumns) { x += folderView.widthOf(c); if (c.id === 'type') break }"
                                     " const p = folderView.mapToItem(null, x - 1, 16); return Qt.point(p.x, p.y) })()").toPoint();
            const int before = eval("folderView.columns.find(c => c.id === 'type').width").toInt();
            QTest::mousePress(window, Qt::LeftButton, {}, edge);
            for (int dx = 10; dx <= 80; dx += 10)
                QTest::mouseMove(window, edge + QPoint(dx, 0));
            QTest::mouseRelease(window, Qt::LeftButton, {}, edge + QPoint(80, 0));
            QCOMPARE(eval("folderView.columns.find(c => c.id === 'type').width").toInt(), before + 80);
        }
        // Name resizes like the rest.
        eval("folderView.nameColumnWidth = 333");
        QCOMPARE(eval("folderView.nameWidth").toInt(), 333);
        QCOMPARE(eval("folderView.rowWidth").toInt(), 333 + eval("folderView.columnsWidth").toInt());

        // A second, slower click on the selected name renames it in place.
        eval("folderView.selectPaths(['" + dir.filePath("Docs/report.txt") + "'])");
        eval("folderView.focusView()");
        const QPoint name = eval("(function() { const v = folderView.activeView; const i = folder.indexOf('" + dir.filePath("Docs/report.txt")
                                 + "'); const p = v.itemAtIndex(i).nameItem.mapToItem(null, 6, 8); return Qt.point(p.x, p.y) })()").toPoint();
        QTest::mouseClick(window, Qt::LeftButton, {}, name);
        QTRY_COMPARE_WITH_TIMEOUT(eval("folderView.renaming").toString(), dir.filePath("Docs/report.txt"), 3000);
        // The field keeps to the Name column.
        QTRY_VERIFY(eval("(function() { const f = activeFocusItem; return f && f.cursorPosition !== undefined"
                         " && f.mapToItem(folderView, f.width, 0).x <= 12 - folderView.activeView.contentX + folderView.nameWidth + 1 })()").toBool());
        QTest::keyClick(window, Qt::Key_Escape);
        QTRY_COMPARE(eval("folderView.renaming").toString(), QString());
        // A double click opens rather than renames.
        QTest::mouseDClick(window, Qt::LeftButton, {}, name);
        QTest::qWait(QGuiApplication::styleHints()->mouseDoubleClickInterval() + 300);
        QCOMPARE(eval("folderView.renaming").toString(), QString());

        // The keys in the menu: → opens a line's submenu, Esc closes it.
        eval("folderView.selectPaths(['" + dir.filePath("Docs/report.txt") + "']); updateSelection(); showItemMenu(folderView, 80, 80, false)");
        QTRY_VERIFY(eval("itemMenu.opened").toBool());
        {
            QWindow *menuWindow = nullptr;
            for (QWindow *w : QGuiApplication::topLevelWindows())
                if (w != window && w->isVisible() && (w->flags() & Qt::Popup) == Qt::Popup)
                    menuWindow = w;
            QVERIFY(menuWindow);
            const int line = eval("(function() { for (let i = 0; i < itemMenu.count; ++i) { const it = itemMenu.itemAt(i);"
                                  " if (it && it.text === 'Open with' && it.visible) return i } return -1 })()").toInt();
            if (line >= 0) {
                eval(QString("itemMenu.currentIndex = %1").arg(line));
                QTest::keyClick(menuWindow, Qt::Key_Right);
                QTRY_VERIFY2(eval("openWithMenu.visible").toBool(), "Right didn't open Open with");
                QTest::keyClick(menuWindow, Qt::Key_Escape);
                QTRY_VERIFY(!eval("openWithMenu.visible").toBool());
            }
            QTest::keyClick(menuWindow, Qt::Key_Escape);
            QTRY_VERIFY(!eval("itemMenu.visible").toBool());
        }

        // A search, and Esc clears it.
        eval("search('report')");
        QTRY_VERIFY(!folder.searching() && folder.count() == 2);
        QTRY_COMPARE(eval("crumbs[crumbs.length - 1].label").toString(), QString("Search results"));
        eval("search('')");
        QCOMPARE(folder.count(), 4);

        // Filter: pictures only.
        eval("toggleKind('image')");
        QCOMPARE(folder.count(), 1);
        eval("go('home')");
        QCOMPARE(folder.kinds(), QStringList());

        qInstallMessageHandler(previous);
        QVERIFY2(warnings.isEmpty(), qPrintable(warnings.join('\n')));
    }

    // The desktop: the folder's files as icons, down then across; an icon
    // moved stays where it was put (the next free cell when that one is
    // taken); Sort by lines them up again; New puts a folder where the menu
    // was opened, and its name can be typed at once.
    void theDesktopShowsMovesSortsAndMakes()
    {
        QTemporaryDir dir;
        const QString desk = dir.filePath("Desktop");
        write(desk + "/a.txt", "a");
        write(desk + "/b.txt", QByteArray(4096, 'b'));
        QDir().mkpath(desk + "/Folder");
        warnings.clear();
        const auto previous = qInstallMessageHandler(collectWarnings);

        Translator translator(dir.filePath("language"), ":/i18n");
        Theme theme(dir.path());
        Drives::Tools driveTools;
        driveTools.watch = false;
        Drives drives(driveTools);
        Explorer explorer(tools(dir));
        FolderModel folder;
        folder.setPath(desk);
        DesktopShell shell(desk);
        QQmlApplicationEngine engine;
        engine.rootContext()->setContextProperty("translator", &translator);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("drives", &drives);
        engine.rootContext()->setContextProperty("explorer", &explorer);
        engine.rootContext()->setContextProperty("fileActions", scratchActions(QDir::tempPath() + "/owl-fe-tests", &engine));
        engine.rootContext()->setContextProperty("popups", new PopupPlacer(&engine));
        engine.addImageProvider("icon", new IconProvider);
        engine.rootContext()->setContextProperty("desktop", &shell);
        engine.rootContext()->setContextProperty("folder", &folder);
        engine.load(QUrl("qrc:/Desktop.qml"));
        QCOMPARE(engine.rootObjects().size(), 1);
        QObject *made = nullptr;
        QMetaObject::invokeMethod(engine.rootObjects().first(), "objectAt", Q_RETURN_ARG(QObject *, made), Q_ARG(int, 0));
        auto *window = qobject_cast<QQuickWindow *>(made);
        QVERIFY(window);
        window->resize(1000, 700);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        auto eval = [&](const QString &js) { return QQmlExpression(qmlContext(window), window, js).evaluate(); };
        auto at = [&](const QString &name) {
            return eval("(i => i ? i.x + ',' + i.y : 'none')(items.find(i => i.name === '" + name + "'))").toString();
        };
        const int w = eval("metrics.w").toInt(), h = eval("metrics.h").toInt(), pad = eval("pad").toInt();
        auto cell = [&](int c, int r) { return QString("%1,%2").arg(pad + c * w).arg(pad + r * h); };

        QTRY_COMPARE(eval("items.length").toInt(), 3);
        QCOMPARE(eval("items.map(i => i.name).join('/')").toString(), QString("Folder/a.txt/b.txt"));
        QCOMPARE(at("Folder"), cell(0, 0));
        QCOMPARE(at("a.txt"), cell(0, 1));
        QCOMPARE(at("b.txt"), cell(0, 2));

        // Dragged three cells across: kept there, in the settings too.
        eval("selectOnly(items.find(i => i.name === 'a.txt').path); dragDX = 3 * metrics.w + 10; dragDY = 5; finishDrag(); layout()");
        QCOMPARE(at("a.txt"), cell(3, 1));
        QVERIFY(explorer.setting("desktop/positions", "").toString().contains("a.txt"));
        // The rest close up behind it.
        QCOMPARE(at("b.txt"), cell(0, 1));
        // Onto a.txt's cell: the next free one below it.
        eval("(b => { selectOnly(b.path); dragDX = 3 * metrics.w; dragDY = 0; finishDrag(); layout() })(items.find(i => i.name === 'b.txt'))");
        QCOMPARE(at("b.txt"), cell(3, 2));

        // Sort by size: lined up again, the biggest first.
        eval("sortBy('size')");
        QTRY_COMPARE(at("b.txt"), cell(0, 1));
        QCOMPARE(at("a.txt"), cell(0, 2));

        // New ▸ Folder at the menu's point, named at once.
        eval("menuPoint = Qt.point(pad + 5 * metrics.w, pad); newFolder()");
        const QString renaming = eval("renaming").toString();
        QVERIFY(renaming.startsWith(desk + "/"));
        eval("finishRename(renaming, 'Projects')");
        QVERIFY(QFileInfo(desk + "/Projects").isDir());
        QTRY_COMPARE(at("Projects"), cell(5, 0));
        QCOMPARE(eval("selectedPaths[0]").toString(), desk + "/Projects");

        // Large icons: a bigger grid.
        eval("iconSize = 'large'");
        QVERIFY(eval("metrics.w").toInt() > w);

        qInstallMessageHandler(previous);
        for (const QString &warning : std::as_const(warnings))
            QVERIFY2(!warning.contains("qrc:/"), qPrintable(warning));
    }

    // ---------- The file dialog (the portal's FileChooser) ----------

    void chooserOptionsParsed() {
        FileChooserService::registerTypes();
        QVariantMap options;
        options["accept_label"] = "_Export";
        options["multiple"] = true;
        options["filters"] = QVariant::fromValue(PortalFilters{{"Images", {{0, "*.png"}, {1, "image/jpeg"}}}, {"All", {{0, "*"}}}});
        // A current filter that isn't among the filters is added and picked.
        options["current_filter"] = QVariant::fromValue(PortalFilter{"Text", {{1, "text/plain"}}});
        options["choices"] = QVariant::fromValue(PortalChoices{{"enc", "Encoding", {{"utf8", "UTF-8"}}, "utf8"}, {"ro", "Read-only", {}, "true"}});
        options["current_folder"] = QByteArray("/tmp/a b\0", 9);
        options["files"] = QVariant::fromValue(QByteArrayList{QByteArray("/x/one.txt\0", 11), QByteArray("two.txt\0", 8)});

        const QVariantMap open = FileChooserService::parseOptions("OpenFile", "Pick", options);
        QCOMPARE(open["mode"].toString(), QString("open"));
        QCOMPARE(open["title"].toString(), QString("Pick"));
        QCOMPARE(open["acceptLabel"].toString(), QString("_Export"));
        QVERIFY(open["multiple"].toBool());
        const QVariantList filters = open["filters"].toList();
        QCOMPARE(filters.size(), 3);
        QCOMPARE(filters[0].toMap()["patterns"].toStringList(), QStringList{"*.png"});
        QCOMPARE(filters[0].toMap()["mimes"].toStringList(), QStringList{"image/jpeg"});
        QCOMPARE(filters[2].toMap()["name"].toString(), QString("Text"));
        QCOMPARE(open["currentFilter"].toInt(), 2);
        const QVariantList choices = open["choices"].toList();
        QCOMPARE(choices.size(), 2);
        QCOMPARE(choices[0].toMap()["options"].toList()[0].toMap()["label"].toString(), QString("UTF-8"));
        QCOMPARE(choices[1].toMap()["options"].toList().size(), 0);
        QCOMPARE(open["currentFolder"].toString(), QString("/tmp/a b"));

        // Save: never several, never a folder; the files of SaveFiles by name.
        const QVariantMap save = FileChooserService::parseOptions("SaveFile", "", options);
        QCOMPARE(save["mode"].toString(), QString("save"));
        QVERIFY(!save["multiple"].toBool());
        const QVariantMap saveFiles = FileChooserService::parseOptions("SaveFiles", "", options);
        QCOMPARE(saveFiles["mode"].toString(), QString("saveFiles"));
        QCOMPARE(saveFiles["files"].toStringList(), (QStringList{"one.txt", "two.txt"}));

        // A current file names the file and its folder.
        const QVariantMap named = FileChooserService::parseOptions("SaveFile", "", {{"current_file", QByteArray("/tmp/r.pdf\0", 11)}});
        QCOMPARE(named["currentName"].toString(), QString("r.pdf"));
        QCOMPARE(named["currentFile"].toString(), QString("/tmp/r.pdf"));
        QCOMPARE(named["currentFilter"].toInt(), -1);
    }

    void chooserResults() {
        FileChooserService::registerTypes();
        QVariantMap options;
        options["filters"] = QVariant::fromValue(PortalFilters{{"Images", {{0, "*.png"}, {1, "image/jpeg"}}}});
        options["choices"] = QVariant::fromValue(PortalChoices{{"enc", "Encoding", {{"utf8", "UTF-8"}, {"l1", "Western"}}, "utf8"}, {"ro", "Read-only", {}, "false"}});
        const QVariantMap parsed = FileChooserService::parseOptions("OpenFile", "", options);
        const QVariantMap results = FileChooserService::results({"/tmp/a b.png", "/tmp/c.png"}, parsed, 0, {{"ro", "true"}});
        QCOMPARE(results["uris"].toStringList(), (QStringList{"file:///tmp/a%20b.png", "file:///tmp/c.png"}));
        const PortalFilter filter = results["current_filter"].value<PortalFilter>();
        QCOMPARE(filter.name, QString("Images"));
        QCOMPARE(filter.rules.size(), 2);
        QCOMPARE(filter.rules[1].type, 1u);
        const PortalPairs picked = results["choices"].value<PortalPairs>();
        QCOMPARE(picked.size(), 2);
        QCOMPARE(picked[0].value, QString("utf8")); // as it was
        QCOMPARE(picked[1].value, QString("true")); // as ticked
        // No filter picked: none goes back.
        QVERIFY(!FileChooserService::results({"/tmp/x"}, parsed, -1, {}).contains("current_filter"));
    }

    void chooserStartFolder() {
        QTemporaryDir home;
        qputenv("XDG_CONFIG_HOME", (home.path() + "/config").toUtf8());
        QDir(home.path()).mkpath("docs");
        const QString docs = home.path() + "/docs";
        QCOMPARE(ChooserRequest::startFolderFor("app", {{"mode", "open"}, {"currentFolder", docs}}), docs);
        QCOMPARE(ChooserRequest::startFolderFor("app", {{"mode", "save"}, {"currentFile", docs + "/x.txt"}}), docs);
        ChooserRequest::rememberFolder("org.example.App", docs);
        QCOMPARE(ChooserRequest::startFolderFor("org.example.App", {{"mode", "open"}}), docs);
        QCOMPARE(ChooserRequest::startFolderFor("other", {{"mode", "open"}}), QDir::homePath());

        // Accepting answers 0 with the uris and remembers the folder; cancelling answers 1.
        ChooserRequest request("org.example.Second", {{"mode", "open"}});
        QSignalSpy finished(&request, &ChooserRequest::finished);
        request.accept({docs + "/a.txt"}, -1, {});
        request.cancel(); // once only
        QCOMPARE(finished.size(), 1);
        QCOMPARE(finished[0][0].toUInt(), 0u);
        QCOMPARE(ChooserRequest::rememberedFolder("org.example.Second"), docs);
        ChooserRequest other("x", {{"mode", "save"}});
        QSignalSpy cancelled(&other, &ChooserRequest::finished);
        other.cancel();
        QCOMPARE(cancelled[0][0].toUInt(), 1u);
        qunsetenv("XDG_CONFIG_HOME");
    }

    void typeFilter() {
        QMimeDatabase db;
        QVERIFY(FolderModel::passesTypeFilter("a.PNG", "image/png", {"*.png"}, {}, db));
        QVERIFY(!FolderModel::passesTypeFilter("a.txt", "text/plain", {"*.png"}, {}, db));
        QVERIFY(FolderModel::passesTypeFilter("a.jpg", "image/jpeg", {}, {"image/*"}, db));
        QVERIFY(FolderModel::passesTypeFilter("a.c", "text/x-csrc", {}, {"text/plain"}, db)); // a kind of text
        QVERIFY(FolderModel::passesTypeFilter("anything", "", {}, {}, db));
    }

    // ---------- Right-click menus ----------

    void compressExtractAndShortcuts()
    {
        if (QStandardPaths::findExecutable("bsdtar").isEmpty())
            QSKIP("bsdtar is not installed");
        QTemporaryDir dir;
        write(dir.filePath("work/Report.pdf"), "pdf");
        write(dir.filePath("work/notes/a.txt"), "aaa");
        FileActions::Tools tools;
        tools.settingsFile = dir.filePath("explorer.ini");
        tools.bsdtar = QStandardPaths::findExecutable("bsdtar");
        FileActions actions(tools);
        QSignalSpy done(&actions, &FileActions::finished);

        // Compress to ZIP: named after the first, beside it.
        actions.compress({dir.filePath("work/Report.pdf"), dir.filePath("work/notes")}, "zip");
        QTRY_COMPARE(done.size(), 1);
        QCOMPARE(done[0][0].toString(), QString());
        QCOMPARE(done[0][1].toStringList(), QStringList{dir.filePath("work/Report.zip")});
        // Again: Report (2).zip, as Windows numbers them.
        actions.compress({dir.filePath("work/Report.pdf")}, "tar.gz");
        QTRY_COMPARE(done.size(), 2);
        QVERIFY(QFileInfo::exists(dir.filePath("work/Report.tar.gz")));

        // Extract all: into a folder named after it, everything there.
        QVERIFY(actions.isArchive(dir.filePath("work/Report.zip")));
        QVERIFY(!actions.isArchive(dir.filePath("work/Report.pdf")));
        actions.extract(dir.filePath("work/Report.zip"));
        QTRY_COMPARE(done.size(), 3);
        QCOMPARE(done[2][1].toStringList(), QStringList{dir.filePath("work/Report")});
        QCOMPARE(readBytes(dir.filePath("work/Report/notes/a.txt")), QByteArray("aaa"));
        QCOMPARE(readBytes(dir.filePath("work/Report/Report.pdf")), QByteArray("pdf"));
        QCOMPARE(FileActions::archiveStem("photos.tar.zst"), QString("photos"));

        // Create shortcut: a link beside it, numbered when there is one.
        const QString link = actions.createShortcut(dir.filePath("work/Report.pdf"));
        QCOMPARE(link, dir.filePath("work/Report - Shortcut.pdf"));
        QCOMPARE(QFileInfo(link).symLinkTarget(), dir.filePath("work/Report.pdf"));
        QCOMPARE(actions.createShortcut(dir.filePath("work/Report.pdf")), dir.filePath("work/Report - Shortcut (2).pdf"));
        QCOMPARE(actions.createShortcut(dir.filePath("work/notes"), dir.filePath("Desktop")), dir.filePath("Desktop/notes - Shortcut"));
    }

    void startPinsFavoritesAndOpenWith()
    {
        QTemporaryDir dir;
        write(dir.filePath("work/Plan.md"), "# plan");
        write(dir.filePath("settings.json"), R"({"taskbar":{"pinned":["foot"]},"start":{"pinned":["foot"],"layout":"new"}})");
        write(dir.filePath("apps/editor.desktop"), "[Desktop Entry]\nName=An Editor\nIcon=ed\nExec=ed %F\nMimeType=text/markdown;text/plain;\n");
        write(dir.filePath("apps/viewer.desktop"), "[Desktop Entry]\nName=A Viewer\nExec=v %F\nMimeType=text/plain;\n");
        write(dir.filePath("apps/hidden.desktop"), "[Desktop Entry]\nName=Hidden\nExec=h\nNoDisplay=true\nMimeType=text/markdown;\n");
        write(dir.filePath("apps/images.desktop"), "[Desktop Entry]\nName=Images\nExec=i\nMimeType=image/png;\n");
        FileActions::Tools tools;
        tools.settingsFile = dir.filePath("explorer.ini");
        tools.startSettings = dir.filePath("settings.json");
        tools.pinDirectory = dir.filePath("apps");
        tools.applicationDirs = {dir.filePath("apps")};
        tools.dryRun = true;
        FileActions actions(tools);

        // Pin to Start: a launcher made for it, and its id among Start's
        // pins; the rest of settings.json as it was.
        const QString plan = dir.filePath("work/Plan.md");
        QVERIFY(!actions.isPinnedToStart(plan));
        QVERIFY(actions.setPinnedToStart(plan, true));
        QVERIFY(actions.isPinnedToStart(plan));
        QString id = actions.startId(plan);
        QVERIFY(id.startsWith("windows-like-pin-"));
        const QString launcher = QString::fromUtf8(readBytes(dir.filePath("apps/" + id)));
        QVERIFY(launcher.contains("Name=Plan\n"));
        QVERIFY(launcher.contains("NoDisplay=true"));
        QVERIFY(launcher.contains("Exec=gio open \"" + plan + "\""));
        id.chop(8);
        QCOMPARE(actions.startPins(), QStringList({"foot", id}));
        const QJsonObject saved = QJsonDocument::fromJson(readBytes(dir.filePath("settings.json"))).object();
        QCOMPARE(saved.value("taskbar").toObject().value("pinned").toArray().first().toString(), QString("foot"));
        QCOMPARE(saved.value("start").toObject().value("layout").toString(), QString("new"));
        QVERIFY(actions.setPinnedToStart(plan, false));
        QCOMPARE(actions.startPins(), QStringList({"foot"}));
        QVERIFY(!QFileInfo::exists(dir.filePath("apps/" + actions.startId(plan))));
        // An installed app's own entry is pinned as itself.
        QCOMPARE(actions.startId(dir.filePath("apps/editor.desktop")), QString("editor.desktop"));
        QCOMPARE(FileActions::execQuote("a \"b\" $c 100%"), QString("\"a \\\"b\\\" \\$c 100%%\""));

        // Favorites: newest first, gone when the file is.
        actions.setFavorite(plan, true);
        actions.setFavorite(dir.filePath("work"), true);
        QCOMPARE(actions.favorites(), QStringList({dir.filePath("work"), plan}));
        actions.setFavorite(plan, false);
        QCOMPARE(actions.favorites(), QStringList({dir.filePath("work")}));

        // Open with: what says it opens Markdown, or text (what Markdown is
        // a kind of), not hidden entries or other types.
        QStringList apps;
        for (const QVariant &v : actions.openWithApps(plan))
            apps << v.toMap().value("name").toString();
        QCOMPARE(apps, QStringList({"An Editor", "A Viewer"}));
        QVERIFY(actions.openWith("editor.desktop", {plan}));
        QCOMPARE(actions.ran().last().mid(0, 3), QStringList({"gtk-launch", "editor", plan}));

        // Your own commands: {path} quoted, and only where they apply.
        actions.setCustomCommands({QVariantMap{{"name", "Count lines"}, {"command", "wc -l {path}"}, {"files", true}, {"folders", false}}});
        const QVariantList tools2 = actions.integrations();
        QVERIFY(!tools2.isEmpty());
        const QVariantMap mine = tools2.last().toMap();
        QCOMPARE(mine.value("label").toString(), QString("Count lines"));
        QCOMPARE(mine.value("folders").toBool(), false);
        QVERIFY(actions.runIntegration(mine.value("id").toString(), {dir.filePath("work/it's.md")}));
        QCOMPARE(actions.ran().last(), QStringList({"/bin/sh", "-c", "wc -l '" + dir.filePath("work/it'\\''s.md") + "'"}));
        // Share goes to LocalSend through omarchy share, files and folders apart.
        QVERIFY(actions.share({plan, dir.filePath("work")}));
        QCOMPARE(actions.ran().last(), QStringList({"omarchy", "share", "folder", dir.filePath("work")}));
        QCOMPARE(actions.ran().at(actions.ran().size() - 2), QStringList({"omarchy", "share", "file", plan}));

        // Settings' switches.
        QCOMPARE(actions.setting("classic", false).toBool(), false);
        actions.setSetting("classic", true);
        QCOMPARE(actions.setting("classic", false).toBool(), true);
        actions.setSetting("view/showHidden", true);
        QSettings ini(dir.filePath("explorer.ini"), QSettings::IniFormat);
        QCOMPARE(ini.value("view/showHidden").toBool(), true);
        QCOMPARE(ini.value("contextMenu/classic").toBool(), true);
    }

    // ---------- New > Shortcut ----------

private:
    // A context for the windows below: everything on scratch files.
    struct Scratch {
        QTemporaryDir dir;
        Translator translator{dir.filePath("language"), ":/i18n"};
        Theme theme{dir.path()};
        Drives drives{[] { Drives::Tools t; t.watch = false; return t; }()};
        Explorer explorer{tools(dir)};
        FolderModel folder;
        FileActions *actions = nullptr;
        QQmlApplicationEngine engine;
        Scratch()
        {
            actions = scratchActions(dir.path(), &engine);
            auto *root = engine.rootContext();
            root->setContextProperty("translator", &translator);
            root->setContextProperty("theme", &theme);
            root->setContextProperty("drives", &drives);
            root->setContextProperty("explorer", &explorer);
            root->setContextProperty("fileActions", actions);
            root->setContextProperty("popups", new PopupPlacer(&engine));
            root->setContextProperty("folder", &folder);
            engine.addImageProvider("icon", new IconProvider);
        }
    };

private slots:
    void shortcutLocations()
    {
        QTemporaryDir dir;
        write(dir.filePath("a file.txt"));
        write(dir.filePath("tool"), "#!/bin/sh\n");
        QFile::setPermissions(dir.filePath("tool"), QFile::ReadOwner | QFile::ExeOwner);
        // Executable, but no program: as every file is on some drives.
        QFile::setPermissions(dir.filePath("a file.txt"), QFile::ReadOwner | QFile::ExeOwner);
        Shortcuts &s = *scratchActions(dir.path(), this)->shortcuts();
        auto kind = [&](const QString &typed) { return s.check(typed).value("kind").toString(); };

        QCOMPARE(kind(dir.filePath("a file.txt")), QString("file"));
        QCOMPARE(kind("\"" + dir.filePath("a file.txt") + "\""), QString("file"));
        QCOMPARE(kind(QUrl::fromLocalFile(dir.filePath("a file.txt")).toString()), QString("file"));
        QCOMPARE(kind(dir.path()), QString("folder"));
        QCOMPARE(kind("~"), QString("folder"));
        QCOMPARE(kind(dir.filePath("tool")), QString("program"));
        QCOMPARE(kind(dir.filePath("tool") + " --with 'an argument'"), QString("program"));
        QCOMPARE(kind("sh -c \"echo hi\""), QString("program"));
        QCOMPARE(kind("https://example.com/a?b=c"), QString("web"));
        QCOMPARE(kind("www.example.com"), QString("web"));
        for (const QString &bad : {QString(), QString("   "), QString("no-such-program-here"), QString("/no/such/file"), QString("https://"),
                                   QString("javascript:alert(1)"), QString("ftp://example.com"), QString("sh -c \"open"),
                                   QString("sh\nExec=evil"), dir.filePath("a file.txt") + " arg"})
            QVERIFY2(kind(bad).isEmpty(), qPrintable(bad));
        QVERIFY(!s.check("no-such-program-here").value("hint").toString().isEmpty());

        QCOMPARE(s.suggest("https://www.example.com/x"), QString("example.com"));
        QCOMPARE(s.suggest(dir.filePath("a file.txt")), QString("a file.txt"));
        QCOMPARE(s.suggest("sh -c true"), QString("sh"));
        QCOMPARE(s.cleanName("../a/b\n\x07" "c"), QString("-a-b c"));
        QVERIFY(s.cleanName(QString(500, QChar(0xe9))).toUtf8().size() <= 200);
    }

    void shortcutsMade()
    {
        QTemporaryDir dir;
        const QString desk = dir.filePath("Desktop");
        QDir().mkpath(desk);
        write(dir.filePath("Report.pdf"));
        write(dir.filePath("actions/applications/shell.desktop"), "[Desktop Entry]\nType=Application\nName=The Shell\nIcon=shell-icon\nExec=sh %U\nTerminal=true\n");
        write(dir.filePath("actions/applications/other.desktop"), "[Desktop Entry]\nType=Application\nName=Other\nIcon=other-icon\nExec=sh other.sh\n");
        FileActions *actions = scratchActions(dir.path(), this);
        Shortcuts &s = *actions->shortcuts();

        // A link for a file or a folder, its extension kept, numbered when taken.
        QCOMPARE(s.create(desk, dir.filePath("Report.pdf"), "My report"), desk + "/My report.pdf");
        QCOMPARE(QFile::symLinkTarget(desk + "/My report.pdf"), dir.filePath("Report.pdf"));
        QCOMPARE(s.create(desk, dir.filePath("Report.pdf"), "My report.pdf"), desk + "/My report (2).pdf");
        QCOMPARE(s.create(desk, dir.path(), "Folder"), desk + "/Folder");

        // A program: its own name and icon, its words quoted, executable.
        QCOMPARE(s.suggest("sh"), QString("The Shell"));
        const QString made = s.create(desk, "sh -c 'echo \"$HOME\" 100% \\done'", "Say it");
        QCOMPARE(made, desk + "/Say it.desktop");
        QVERIFY(QFileInfo(made).isExecutable());
        const DesktopEntry e = DesktopEntry::read(made);
        QCOMPARE(e.type, QString("Application"));
        QCOMPARE(e.name, QString("Say it"));
        QCOMPARE(e.icon, QString("shell-icon"));
        QVERIFY(e.terminal);
        QCOMPARE(e.words(), QStringList({"sh", "-c", "echo \"$HOME\" 100% \\done"}));
        QVERIFY(readBytes(made).contains(R"(Exec=sh -c "echo \\"\\$HOME\\" 100%% \\\\done")"));
        // GLib, which starts it, reads the same words.
        const QString gio = QStandardPaths::findExecutable("gio");
        if (!gio.isEmpty()) {
            const QString put = s.create(desk, "sh -c 'printf %s \"$1\" > \"" + dir.filePath("out") + "\"' x 'a \"b\" $c \\d 5%'", "Really");
            // (Not in a terminal, which the entry above would have it use.)
            write(put, readBytes(put).replace("Terminal=true\n", ""));
            QCOMPARE(QProcess::execute(gio, {"launch", put}), 0);
            QTRY_COMPARE(readBytes(dir.filePath("out")), QByteArray("a \"b\" $c \\d 5%"));
        }

        // A web address.
        const QString web = s.create(desk, "https://example.com/a b", "Site");
        QCOMPARE(web, QString()); // a space: no address, and no program
        QVERIFY(!s.lastError().isEmpty());
        const QString site = s.create(desk, "HTTPS://example.com/%0Ax?y=1", "Site");
        QCOMPARE(readBytes(site), QByteArray("[Desktop Entry]\nVersion=1.0\nName=Site\nType=Link\nURL=https://example.com/%0Ax?y=1\nIcon=text-html\n"));
        QCOMPARE(s.create(desk, "https://example.com", "Site"), desk + "/Site (2).desktop");
        QCOMPARE(DesktopEntry::read(desk + "/Site (2).desktop").name, QString("Site (2)"));

        // Nothing typed adds a line of its own.
        const QString sly = s.create(desk, "sh", "Sly\nExec=evil\r\n[Other]");
        QVERIFY(!sly.isEmpty());
        QCOMPARE(readBytes(sly).count("\nExec="), 1);
        QCOMPARE(readBytes(sly).count('['), 2); // [Desktop Entry] and the name's own
        QCOMPARE(s.create(desk, "sh\nExec=evil", "x"), QString());
        QCOMPARE(DesktopEntry::line("Icon", "a\nExec=evil"), QString("Icon=aExec=evil\n"));
        // Nowhere to put it: said, not made.
        QCOMPARE(s.create(dir.filePath("nowhere"), "sh", "x"), QString());
        QVERIFY(!s.lastError().isEmpty());

        // Pinned to Start, one starts what it is for.
        QVERIFY(actions->setPinnedToStart(site, true));
        const DesktopEntry pin = DesktopEntry::read(dir.filePath("actions/applications/") + actions->startId(site));
        QCOMPARE(pin.name, QString("Site"));
        QCOMPARE(pin.words(), QStringList({"xdg-open", "https://example.com/%0Ax?y=1"}));
    }

    void shortcutsShownOpenedAndRenamed()
    {
        QTemporaryDir dir;
        const QString desk = dir.filePath("Desktop");
        QDir().mkpath(desk);
        FileActions *actions = scratchActions(dir.path(), this);
        Shortcuts &s = *actions->shortcuts();
        const QString made = s.create(desk, "sh", "Shell");
        const QString site = s.create(desk, "https://example.com", "Site");
        // As one is downloaded: a name and an icon to pass for a document.
        const QString sly = desk + "/invoice.desktop";
        write(sly, "[Desktop Entry]\nType=Application\nName=Invoice.pdf\nIcon=application-pdf\nExec=sh -c \"touch /tmp/x\"\n");
        write(desk + "/file.desktop", "[Desktop Entry]\nType=Link\nName=F\nURL=file:///etc/passwd\n");

        FolderModel folder;
        folder.setPath(desk);
        auto shown = [&](const QString &path, const char *role) { return folder.get(folder.indexOf(path)).value(role).toString(); };
        QCOMPARE(shown(made, "displayName"), QString("Shell"));
        QCOMPARE(shown(made, "appIcon"), QString("application-x-executable"));
        QCOMPARE(shown(site, "displayName"), QString("Site"));
        QCOMPARE(shown(site, "appIcon"), QString("text-html"));
        QCOMPARE(shown(sly, "displayName"), QString("invoice.desktop"));
        QCOMPARE(shown(sly, "appIcon"), QString());

        // Ours start; the web one in the browser; other files aren't ours to open.
        QVERIFY(s.open(made).value("handled").toBool());
        QCOMPARE(actions->ran().last(), QStringList({"gio", "launch", made}));
        s.open(site);
        QCOMPARE(actions->ran().last(), QStringList({"xdg-open", "https://example.com"}));
        write(desk + "/a.txt");
        QVERIFY(!s.open(desk + "/a.txt").value("handled").toBool());
        const qsizetype before = actions->ran().size();
        QVERIFY(!s.open(desk + "/file.desktop").value("error").toString().isEmpty());

        // The downloaded one asks, by itself or through a link, and starts nothing.
        QVERIFY(QFile::link(sly, desk + "/link.desktop"));
        for (const QString &path : {sly, desk + "/link.desktop"}) {
            QVERIFY(s.open(path).value("ask").toBool());
            QCOMPARE(s.open(path).value("command").toString(), QString("sh -c \"touch /tmp/x\""));
        }
        // Nor when it isn't the command that was shown any more.
        QVERIFY(!s.allow(sly, "something else").isEmpty());
        QCOMPARE(actions->ran().size(), before);
        QVERIFY(!QFileInfo(sly).isExecutable());
        QCOMPARE(s.allow(sly, "sh -c \"touch /tmp/x\""), QString());
        QVERIFY(QFileInfo(sly).isExecutable());
        QCOMPARE(actions->ran().last(), QStringList({"gio", "launch", sly}));
        QVERIFY(!s.open(sly).value("ask").toBool());

        // Renamed by its Name, its file with it; still executable, the rest as it was.
        write(made, readBytes(made).replace("Name=Shell\n", "Name=Shell\nName[en]=Shell\n"));
        const QVariantMap renamed = s.rename(made, "My/Shell");
        QCOMPARE(renamed.value("path").toString(), desk + "/My-Shell.desktop");
        QVERIFY(QFileInfo(desk + "/My-Shell.desktop").isExecutable());
        QCOMPARE(readBytes(desk + "/My-Shell.desktop"),
                 QByteArray("[Desktop Entry]\nName=My-Shell\nVersion=1.0\nType=Application\nExec=sh\nIcon=application-x-executable\n"));
        QVERIFY(!s.rename(site, "My-Shell").value("error").toString().isEmpty());
        QCOMPARE(DesktopEntry::read(site).name, QString("Site"));
        QVERIFY(!s.rename(desk + "/a.txt", "b").value("handled").toBool());
        // Properties say what it starts.
        Explorer explorer(tools(dir));
        QCOMPARE(explorer.info(site).value("shortcutTarget").toString(), QString("https://example.com"));
        QCOMPARE(explorer.info(site).value("label").toString(), QString("Site"));
    }

    // The wizard with the keys, in File Explorer.
    void theShortcutWizard()
    {
        warnings.clear();
        const auto previous = qInstallMessageHandler(collectWarnings);
        Scratch at;
        QDir().mkpath(at.dir.filePath("Docs"));
        at.engine.rootContext()->setContextProperty("startLocation", at.dir.filePath("Docs"));
        at.engine.load(QUrl("qrc:/FileExplorer.qml"));
        QCOMPARE(at.engine.rootObjects().size(), 1);
        auto *window = qobject_cast<QQuickWindow *>(at.engine.rootObjects().first());
        QVERIFY(QTest::qWaitForWindowExposed(window));
        window->requestActivate();
        // Narrow, as a window can be.
        window->resize(640, 420);
        auto eval = [&](const QString &js) { return QQmlExpression(qmlContext(window), window, js).evaluate(); };

        eval("shortcuts.create(folderPath)");
        QTRY_VERIFY(eval("shortcuts.wizard.opened").toBool());
        QVERIFY(eval("popupOpen").toBool());
        // In a window of its own, whole, however small this one is.
        QQuickWindow *dialog = dialogWindow();
        QVERIFY(dialog);
        dialog->requestActivate();
        QTRY_COMPARE(QGuiApplication::focusWindow(), static_cast<QWindow *>(dialog));
        QCOMPARE(dialog->height(), eval("shortcuts.wizard.wantedHeight").toInt());
        // Nothing yet to go on with: Enter does nothing.
        QTest::keyClick(dialog, Qt::Key_Return);
        type(dialog, "https://exampl");
        QCOMPARE(eval("shortcuts.wizard.ready").toBool(), true);
        type(dialog, "e.com");
        QTest::keyClick(dialog, Qt::Key_Return);
        QCOMPARE(eval("shortcuts.wizard.step").toInt(), 1);
        // Back, and on again.
        QTest::keyClick(dialog, Qt::Key_Left, Qt::AltModifier);
        QCOMPARE(eval("shortcuts.wizard.step").toInt(), 0);
        QTest::keyClick(dialog, Qt::Key_Return);
        // The name offered is selected: typed over.
        type(dialog, "My site");
        QTest::keyClick(dialog, Qt::Key_Return);
        const QString made = at.dir.filePath("Docs/My site.desktop");
        QTRY_VERIFY(QFileInfo::exists(made));
        QTRY_COMPARE(eval("selection.map(i => i.displayName).join()").toString(), QString("My site"));
        QTRY_VERIFY(!eval("shortcuts.busy").toBool());
        // The compositor gives the window the keys back; offscreen, the test does.
        window->requestActivate();
        QTRY_COMPARE(QGuiApplication::focusWindow(), static_cast<QWindow *>(window));
        // Enter opens it, F2 renames it by its Name.
        QTest::keyClick(window, Qt::Key_Return);
        QCOMPARE(at.actions->ran().last(), QStringList({"xdg-open", "https://example.com"}));
        QTest::keyClick(window, Qt::Key_F2);
        QTest::qWait(50);
        type(window, "Ours");
        QTest::keyClick(window, Qt::Key_Return);
        QTRY_COMPARE(eval("selection.map(i => i.name).join()").toString(), QString("Ours.desktop"));
        // Esc gives up.
        eval("shortcuts.create(folderPath)");
        QTRY_VERIFY(eval("shortcuts.wizard.opened").toBool());
        QTest::keyClick(dialogWindow(), Qt::Key_Escape);
        QTRY_VERIFY(!eval("shortcuts.busy").toBool());
        QCOMPARE(at.folder.count(), 1);

        // Two downloaded ones, opened together: asked about one, then the other.
        for (const char *name : {"one", "two"})
            write(at.dir.filePath(QString("Docs/%1.desktop").arg(name)), "[Desktop Entry]\nType=Application\nName=<b>x</b>\nExec=sh\n");
        at.folder.reload();
        const qsizetype before = at.actions->ran().size();
        eval("folderView.selectPaths([folderPath + '/one.desktop', folderPath + '/two.desktop']); openSelection()");
        QTRY_VERIFY(eval("shortcuts.question.opened").toBool());
        QVERIFY(eval("shortcuts.question.path").toString().endsWith("one.desktop"));
        // Cancel has the focus: Enter starts nothing.
        QTest::keyClick(dialogWindow(), Qt::Key_Return);
        QTRY_VERIFY(eval("shortcuts.question.opened && shortcuts.question.path.endsWith('two.desktop')").toBool());
        QCOMPARE(at.actions->ran().size(), before);
        eval("shortcuts.question.accept()");
        QTRY_VERIFY(!eval("shortcuts.busy").toBool());
        QCOMPARE(at.actions->ran().last(), QStringList({"gio", "launch", at.dir.filePath("Docs/two.desktop")}));
        QVERIFY(!QFileInfo(at.dir.filePath("Docs/one.desktop")).isExecutable());

        qInstallMessageHandler(previous);
        const QStringList qml = warnings.filter("qrc:/");
        QVERIFY2(qml.isEmpty(), qPrintable(qml.join("\n")));
    }

    // On the desktop: put where the menu was opened, renamed by its Name and
    // still there after.
    void shortcutsOnTheDesktop()
    {
        warnings.clear();
        const auto previous = qInstallMessageHandler(collectWarnings);
        Scratch at;
        const QString desk = at.dir.filePath("Desktop");
        QDir().mkpath(desk);
        at.folder.setPath(desk);
        at.engine.rootContext()->setContextProperty("desktop", new DesktopShell(desk, &at.engine));
        at.engine.load(QUrl("qrc:/Desktop.qml"));
        QObject *made = nullptr;
        QMetaObject::invokeMethod(at.engine.rootObjects().first(), "objectAt", Q_RETURN_ARG(QObject *, made), Q_ARG(int, 0));
        auto *window = qobject_cast<QQuickWindow *>(made);
        QVERIFY(window);
        window->resize(1000, 700);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        window->requestActivate();
        auto eval = [&](const QString &js) { return QQmlExpression(qmlContext(window), window, js).evaluate(); };

        eval("menuPoint = Qt.point(pad + 4 * metrics.w, pad); shortcuts.create(desktop.folder)");
        QTRY_VERIFY(eval("shortcuts.wizard.opened").toBool());
        QVERIFY(eval("dialogOpen && !keysFree").toBool());
        type(dialogWindow(), "sh -c true");
        QTest::keyClick(dialogWindow(), Qt::Key_Return);
        type(dialogWindow(), "Yes");
        QTest::keyClick(dialogWindow(), Qt::Key_Return);
        QTRY_COMPARE(eval("items.map(i => i.displayName + ' ' + (i.x - pad) / metrics.w).join()").toString(), QString("Yes 4"));
        QCOMPARE(eval("renaming").toString(), QString());
        QTRY_VERIFY(!eval("dialogOpen").toBool());
        eval("openSelection()");
        QCOMPARE(at.actions->ran().last(), QStringList({"gio", "launch", desk + "/Yes.desktop"}));
        eval("finishRename(selectedPaths[0], 'No')");
        QTRY_COMPARE(eval("items.map(i => i.displayName + ' ' + (i.x - pad) / metrics.w).join()").toString(), QString("No 4"));
        QCOMPARE(eval("selectedPaths[0]").toString(), desk + "/No.desktop");

        qInstallMessageHandler(previous);
        const QStringList qml = warnings.filter("qrc:/");
        QVERIFY2(qml.isEmpty(), qPrintable(qml.join("\n")));
    }

    // ---------- The Run box ----------

    // Not xdg-open, which doesn't know a .bat, .lnk or .msi for what it is.
    void filesOpenWithGio()
    {
        QCOMPARE(Explorer::defaultTools().opener.last(2), QStringList({"gio", "open"}));
    }

    void theRunBoxOpensWhatIsTyped()
    {
        QTemporaryDir dir;
        const QByteArray home = qgetenv("HOME");
        qputenv("HOME", dir.path().toUtf8());
        const auto back = qScopeGuard([home] { qputenv("HOME", home); });
        write(dir.filePath("Documents/a plan.txt"));
        write(dir.filePath("actions/applications/shell.desktop"), "[Desktop Entry]\nType=Application\nName=S\nExec=sh\n");
        FileActions *actions = scratchActions(dir.path(), this);
        const QString file = dir.filePath("state/run-history.json");
        RunBox box(actions, file);
        // What a line starts, or its error.
        auto runs = [&](const QString &typed) {
            const qsizetype before = actions->ran().size();
            const QString error = box.run(typed);
            return actions->ran().size() > before ? actions->ran().last() : QStringList{"error", error};
        };
        const QString self = "windows-like-settings";

        QCOMPARE(runs("https://example.com/x"), QStringList({"xdg-open", "https://example.com/x"}));
        QCOMPARE(runs("www.example.com"), QStringList({"xdg-open", "https://www.example.com"}));
        QCOMPARE(runs("~"), QStringList({self, "--file-explorer", dir.path()}));
        QCOMPARE(runs("documents"), (QStringList{"error", box.run("documents")})); // names here have their case
        QCOMPARE(runs("Documents"), QStringList({self, "--file-explorer", dir.filePath("Documents")}));
        QCOMPARE(runs(dir.filePath("Documents/a plan.txt")), QStringList({"gio", "open", dir.filePath("Documents/a plan.txt")}));
        // A program's words go as they are, never through a shell.
        QCOMPARE(runs("sh -c 'echo \"$HOME\"; true' \"a b\""), QStringList({"sh", "-c", "echo \"$HOME\"; true", "a b"}));
        // One that only prints, in a terminal.
        QCOMPARE(runs("ls -l ; rm"), QStringList({"omarchy-launch-tui", "ls", "-l", ";", "rm"}));
        // Windows' names.
        QCOMPARE(runs("cmd"), QStringList({"omarchy-launch-terminal", "--dir=" + dir.path()}));
        QCOMPARE(runs("Explorer.exe ~/Documents"), QStringList({self, "--file-explorer", dir.filePath("Documents")}));
        QCOMPARE(runs("taskmgr"), QStringList({self, "--task-manager"}));
        QCOMPARE(runs("control"), QStringList({self, "--page", "home"}));
        QCOMPARE(runs("ms-settings:display"), QStringList({self, "--page", "display"}));
        QCOMPARE(runs("ms-settings:cortana"), QStringList({self, "--page", "home"}));
        QCOMPARE(runs("notepad ~/new file.txt"), QStringList({"omarchy-launch-editor", dir.filePath("new file.txt")}));
        // A downloaded shortcut isn't run from here either.
        write(dir.filePath("bad.desktop"), "[Desktop Entry]\nType=Application\nName=x\nExec=sh\n");
        QCOMPARE(runs("~/bad.desktop"), QStringList({self, "--file-explorer", dir.filePath("bad.desktop")}));
        for (const QString &bad : {QString("no-such-program"), QString("/no/such"), QString("javascript:alert(1)"), QString("sh \"x")}) {
            const QStringList said = runs(bad);
            QCOMPARE(said.first(), QString("error"));
            QVERIFY(said.last().startsWith("Cannot find '" + bad + "'"));
        }

        // What was opened, newest first, once each, 26 at most, and kept.
        QCOMPARE(box.history().first(), QString("~/bad.desktop"));
        QVERIFY(!box.history().contains("no-such-program"));
        for (int i = 0; i < 30; ++i)
            box.run(QString("sh %1").arg(i));
        box.run("taskmgr");
        box.run("sh 20");
        QCOMPARE(box.history().size(), 26);
        QCOMPARE(box.history().mid(0, 3), QStringList({"sh 20", "taskmgr", "sh 29"}));
        QCOMPARE(box.history().count("sh 20"), 1);
        QCOMPARE(RunBox(actions, file).history(), box.history());
        QCOMPARE(QFile::permissions(file) & (QFile::ReadGroup | QFile::ReadOther), QFile::Permissions());
    }

    // sys.chooseFile's window in Settings: File Explorer's QML with an
    // Explorer and Drives of its own, answered as a person would.
    void dialogWindowOfItsOwn() {
        QTemporaryDir dir;
        qputenv("XDG_CONFIG_HOME", dir.filePath("config").toUtf8());
        write(dir.filePath("Docs/report.txt"), "report");
        warnings.clear();
        const auto previous = qInstallMessageHandler(collectWarnings);
        Translator translator(dir.filePath("language"), ":/i18n");
        Theme theme(dir.path());
        QQmlApplicationEngine engine;
        engine.rootContext()->setContextProperty("translator", &translator);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("fileActions", scratchActions(dir.path(), &engine));
        auto *request = new ChooserRequest("windows-like-settings",
                                           FileChooserService::parseOptions("OpenFile", "Choose", {{"current_folder", dir.filePath("Docs").toUtf8()}}), &engine);
        QSignalSpy finished(request, &ChooserRequest::finished);
        QObject *window = request->openWindow(&engine, true);
        QVERIFY(window);
        QTRY_VERIFY(window->property("location").toString() == dir.filePath("Docs"));
        QMetaObject::invokeMethod(window, "testChoose", Q_ARG(QVariant, QString("report.txt")));
        QCOMPARE(finished.size(), 1);
        QCOMPARE(finished[0][0].toUInt(), 0u);
        QCOMPARE(request->chosenPaths(), QStringList{dir.filePath("Docs/report.txt")});
        QCoreApplication::processEvents();
        qInstallMessageHandler(previous);
        qunsetenv("XDG_CONFIG_HOME");
        const QStringList qml = warnings.filter("qrc:/");
        QVERIFY2(qml.isEmpty(), qPrintable(qml.join("\n")));
    }

    // ---------- Tabs ----------

    // The model puts a tab's folder aside and brings it back as it was:
    // nothing listed again unless it changed, a search with what it found.
    void aTabsFolderIsPutAsideAndBroughtBack()
    {
        QTemporaryDir dir;
        write(dir.filePath("A/one.txt"));
        write(dir.filePath("A/two.txt"));
        write(dir.filePath("B/sub/find me.txt"));
        write(dir.filePath("B/.hidden me"));
        FolderModel folder;
        QSignalSpy listed(&folder, &FolderModel::listed);
        folder.setPath(dir.filePath("A"));
        folder.setSortDescending(true);
        QCOMPARE(names(folder), QStringList({"two.txt", "one.txt"}));

        const int a = folder.exchange(0);
        QVERIFY(a > 0);
        QCOMPARE(folder.path(), QString());
        QCOMPARE(folder.count(), 0);
        folder.setPath(dir.filePath("B"));
        folder.setSortDescending(false);
        // A search only just typed goes on behind the other tab.
        folder.setSearch("me");
        const int b = folder.exchange(a);
        QCOMPARE(folder.path(), dir.filePath("A"));
        QCOMPARE(folder.search(), QString());
        QVERIFY(!folder.searching());
        QCOMPARE(folder.sortDescending(), true);
        QCOMPARE(names(folder), QStringList({"two.txt", "one.txt"}));
        QTest::qWait(400);
        QCOMPARE(names(folder), QStringList({"two.txt", "one.txt"}));

        const int again = folder.exchange(b);
        QCOMPARE(folder.search(), QString("me"));
        QVERIFY(!folder.searching());
        QCOMPARE(names(folder), QStringList({"find me.txt"}));
        QCOMPARE(listed.count(), 2);

        // What changes in a folder behind is there when it is in front again.
        write(dir.filePath("A/three.txt"));
        QTest::qWait(200);
        const int found = folder.exchange(again);
        QCOMPARE(names(folder), QStringList({"two.txt", "three.txt", "one.txt"}));
        // And it is still followed.
        QVERIFY(QFile::remove(dir.filePath("A/one.txt")));
        QTRY_COMPARE(names(folder), QStringList({"two.txt", "three.txt"}));
        // Hidden items show in every tab or in none: the search looks again.
        folder.setShowHidden(true);
        const int last = folder.exchange(found);
        QTRY_VERIFY(!folder.searching() && folder.count() == 2);
        folder.discard(last);
        QVERIFY(folder.exchange(last) > last); // not there any more: an empty one
        QCOMPARE(folder.count(), 0);
    }

    // Each tab groups its files its own way, headings and all.
    void aTabKeepsItsGrouping()
    {
        QTemporaryDir dir;
        write(dir.filePath("A/one.txt"));
        write(dir.filePath("A/two.md"));
        write(dir.filePath("B/three.txt"));
        FolderModel folder;
        folder.setPath(dir.filePath("A"));
        folder.setGroupKey("type");
        const auto headings = [&] { return folder.layout()->property("groups").toList().size(); };
        QCOMPARE(headings(), 2);
        const int a = folder.exchange(0);
        folder.setPath(dir.filePath("B"));
        folder.setGroupKey("");
        QCOMPARE(headings(), 0);
        const int b = folder.exchange(a);
        QCOMPARE(folder.property("groupKey").toString(), QString("type"));
        QCOMPARE(headings(), 2);
        folder.exchange(b);
        QCOMPARE(folder.property("groupKey").toString(), QString());
        QCOMPARE(headings(), 0);
    }

    // Tabs, as Windows 11's: each keeps its own place, histories, selection,
    // scrolling, search and view; the keys, the strip and its menu.
    void tabsKeepWhatEachHad()
    {
        QTemporaryDir dir;
        for (int i = 0; i < 200; ++i)
            write(dir.filePath(QString("Docs/file %1.txt").arg(i)));
        QDir().mkpath(dir.filePath("Docs/Inner"));
        write(dir.filePath("Pics/a.txt"));
        write(dir.filePath("Pics/b.txt"));
        warnings.clear();
        const auto previous = qInstallMessageHandler(collectWarnings);
        Translator translator(dir.filePath("language"), ":/i18n");
        Theme theme(dir.path());
        Drives::Tools driveTools;
        driveTools.watch = false;
        Drives drives(driveTools);
        Explorer explorer(tools(dir));
        FolderModel folder;
        QQmlApplicationEngine engine;
        engine.rootContext()->setContextProperty("translator", &translator);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("drives", &drives);
        engine.rootContext()->setContextProperty("explorer", &explorer);
        engine.rootContext()->setContextProperty("fileActions", scratchActions(dir.path(), &engine));
        engine.addImageProvider("icon", new IconProvider);
        engine.rootContext()->setContextProperty("folder", &folder);
        engine.rootContext()->setContextProperty("startLocation", dir.filePath("Docs"));
        engine.load(QUrl("qrc:/FileExplorer.qml"));
        QCOMPARE(engine.rootObjects().size(), 1);
        auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().first());
        QVERIFY(window);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        window->requestActivate();
        QVERIFY(QTest::qWaitForWindowActive(window));
        auto eval = [&](const QString &js) { return QQmlExpression(qmlContext(window), window, js).evaluate(); };
        const QString docs = dir.filePath("Docs"), pics = dir.filePath("Pics");
        // Every tab's name, the one in front in brackets.
        auto strip = [&] {
            return eval("(function() { const out = []; for (let i = 0; i < tabs.count; ++i) { const n = tabs.nameFor(tabs.locationAt(i));"
                        " out.push(i === tabs.current ? '[' + n + ']' : n) } return out.join(' ') })()").toString();
        };
        // The middle of a tab (or the × at its end), in the window.
        auto at = [&](int index, bool cross = false) {
            return eval(QString("(function() { let v = null; const look = i => { if (i.positionViewAtIndex && i.itemAtIndex) v = i; else for (const c of i.children) look(c) }; look(tabStrip);"
                                " const it = v.itemAtIndex(%1); const p = it.mapToItem(null, %2, it.height / 2); return Qt.point(p.x, p.y) })()")
                            .arg(index).arg(cross ? "it.width - 18" : "it.width / 2")).toPoint();
        };

        // One alone shows the strip.
        QVERIFY(eval("tabStrip.visible && tabStrip.height > 30").toBool());
        QCOMPARE(strip(), QString("[Docs]"));

        // Something of everything in the first.
        eval("go('" + pics + "'); back()");
        eval("folderView.selectPaths(['" + docs + "/file 150.txt', '" + docs + "/file 151.txt'])");
        const double y = eval("folderView.activeView.contentY").toDouble();
        QVERIFY(y > 1000);

        // Ctrl + T: Home, in front.
        QTest::keyClick(window, Qt::Key_T, Qt::ControlModifier);
        QCOMPARE(strip(), QString("Docs [Home]"));
        QCOMPARE(window->property("location").toString(), QString("home"));
        QCOMPARE(eval("backStack.length + forwardStack.length").toInt(), 0);
        eval("go('" + pics + "')");
        QCOMPARE(strip(), QString("Docs [Pics]"));
        eval("setView('large'); folder.sortDescending = true");
        eval("folderView.selectPaths(['" + pics + "/b.txt'])");
        QCOMPARE(names(folder), QStringList({"b.txt", "a.txt"}));

        // Ctrl + Tab, back to the first: all of it as it was, at once.
        QTest::keyClick(window, Qt::Key_Tab, Qt::ControlModifier);
        QCOMPARE(strip(), QString("[Docs] Pics"));
        QCOMPARE(folder.path(), docs);
        QCOMPARE(folder.sortDescending(), false);
        QCOMPARE(window->property("viewMode").toString(), QString("details"));
        QCOMPARE(eval("selection.map(i => i.name).join()").toString(), QString("file 150.txt,file 151.txt"));
        QCOMPARE(eval("folderView.activeView.contentY").toDouble(), y);
        QCOMPARE(eval("forwardStack.join()").toString(), pics);
        QTest::qWait(100);
        QCOMPARE(eval("folderView.activeView.contentY").toDouble(), y);
        // Coming back to a tab is no new choice of a view.
        QCOMPARE(explorer.setting("view/mode", "").toString(), QString("large"));
        QCOMPARE(explorer.setting("view/sortDescending", false).toBool(), true);
        // The keys are the folder's: ↓ goes on from there.
        QTest::keyClick(window, Qt::Key_Down);
        QCOMPARE(eval("selection.map(i => i.name).join()").toString(), QString("file 151.txt"));

        // A search is kept with what it found.
        eval("searchField.text = 'file 1'; search('file 1')");
        QTRY_VERIFY(!folder.searching() && folder.count() == 111);
        QTest::keyClick(window, Qt::Key_2, Qt::ControlModifier);
        QCOMPARE(strip(), QString("Docs [Pics]"));
        QCOMPARE(eval("searchField.text").toString(), QString());
        QCOMPARE(eval("selection.map(i => i.name).join()").toString(), QString("b.txt"));
        QCOMPARE(window->property("viewMode").toString(), QString("large"));
        QTest::keyClick(window, Qt::Key_Tab, Qt::ControlModifier | Qt::ShiftModifier);
        QCOMPARE(eval("searchField.text").toString(), QString("file 1"));
        QCOMPARE(folder.count(), 111);
        QVERIFY(!folder.searching());
        eval("searchField.text = ''; search('')");
        QCOMPARE(folder.count(), 201);

        // A middle click on a folder: a tab behind this one.
        eval("folderView.activeView.positionViewAtIndex(0, 0)");
        const QPoint inner = eval("(function() { const it = folderView.activeView.itemAtIndex(folder.indexOf('" + docs + "/Inner'));"
                                  " const p = it.mapToItem(null, 60, it.height / 2); return Qt.point(p.x, p.y) })()").toPoint();
        QTest::mouseClick(window, Qt::MiddleButton, {}, inner);
        QCOMPARE(strip(), QString("[Docs] Pics Inner"));
        // From the menus: in front.
        QVERIFY(eval("openTab('thispc')").toBool());
        QCOMPARE(strip(), QString("Docs Pics Inner [This PC]"));
        QVERIFY(!eval("openTab('" + dir.filePath("nowhere") + "')").toBool());
        QCOMPARE(eval("tabs.count").toInt(), 4);

        // Dragged along the strip, the first goes third; and Ctrl + Shift + PgUp.
        QTest::qWait(200);
        const QPoint from = at(0), to = at(2);
        QTest::mousePress(window, Qt::LeftButton, {}, from);
        QCOMPARE(strip(), QString("[Docs] Pics Inner This PC"));
        for (int i = 1; i <= 10; ++i)
            QTest::mouseMove(window, from + (to - from) * i / 10);
        QTest::mouseRelease(window, Qt::LeftButton, {}, to);
        QCOMPARE(strip(), QString("Pics Inner [Docs] This PC"));
        QTest::keyClick(window, Qt::Key_PageUp, Qt::ControlModifier | Qt::ShiftModifier);
        QCOMPARE(strip(), QString("Pics [Docs] Inner This PC"));

        // Closed with the middle button, the ×, and Ctrl + W; each opened again
        // where it was, with where it had been.
        QTest::qWait(200);
        QTest::mouseClick(window, Qt::MiddleButton, {}, at(3));
        QCOMPARE(strip(), QString("Pics [Docs] Inner"));
        QTest::mouseClick(window, Qt::LeftButton, {}, at(0, true));
        QCOMPARE(strip(), QString("[Docs] Inner"));
        QTest::keyClick(window, Qt::Key_W, Qt::ControlModifier);
        QCOMPARE(strip(), QString("[Inner]"));
        QCOMPARE(folder.path(), docs + "/Inner");
        QTest::keyClick(window, Qt::Key_T, Qt::ControlModifier | Qt::ShiftModifier);
        QCOMPARE(strip(), QString("[Docs] Inner"));
        QCOMPARE(eval("forwardStack.join()").toString(), pics);
        QCOMPARE(folder.count(), 201);
        QTest::keyClick(window, Qt::Key_T, Qt::ControlModifier | Qt::ShiftModifier);
        QCOMPARE(strip(), QString("[Pics] Docs Inner"));
        QCOMPARE(window->property("viewMode").toString(), QString("large"));

        // The strip's menu, by a right-click: on a tab behind, which stays there.
        QTest::qWait(200);
        QTest::mouseClick(window, Qt::RightButton, {}, at(1));
        QTRY_VERIFY(eval("tabStrip.menuOpen && popupOpen").toBool());
        QCOMPARE(strip(), QString("[Pics] Docs Inner"));
        QWindow *menuWindow = nullptr;
        for (QWindow *w : QGuiApplication::topLevelWindows())
            if (w != window && w->isVisible() && (w->flags() & Qt::Popup) == Qt::Popup)
                menuWindow = w;
        QVERIFY(menuWindow);
        // Close tab, Close other tabs, Close tabs to the right.
        for (int i = 0; i < 3; ++i)
            QTest::keyClick(menuWindow, Qt::Key_Down);
        QTest::keyClick(menuWindow, Qt::Key_Return);
        QTRY_COMPARE(strip(), QString("[Pics] Docs"));
        QTRY_VERIFY(!eval("popupOpen").toBool());
        window->requestActivate();
        QTRY_COMPARE(QGuiApplication::focusWindow(), static_cast<QWindow *>(window));

        // Duplicate, Move to new window, Close other tabs.
        eval("tabs.duplicate(1)");
        QCOMPARE(strip(), QString("Pics Docs [Docs]"));
        QCOMPARE(eval("forwardStack.join()").toString(), pics);
        eval("tabs.moveToNewWindow(0)");
        QCOMPARE(strip(), QString("Docs [Docs]"));
        QTRY_COMPARE(readBytes(dir.filePath("opened.log")).trimmed(), pics.toUtf8());
        eval("openTab('home'); tabs.closeOthers(0)");
        QCOMPARE(strip(), QString("[Docs]"));

        // Many: narrower, then they scroll, the one in front in sight; in the
        // smallest window too.
        window->resize(640, 480);
        for (int i = 0; i < 11; ++i)
            eval("openTab('home')");
        QTRY_VERIFY(eval("tabStrip.width === 640 && tabStrip.crowded && tabStrip.tabWidth === tabStrip.narrowest").toBool());
        QVERIFY(eval("tabStrip.parent.width === 640 && tabStrip.parent.implicitWidth <= 640").toBool()); // nothing past the edge
        QTRY_VERIFY(at(11).x() < 600);
        QTRY_VERIFY(at(11).x() > 400);
        QTest::keyClick(window, Qt::Key_1, Qt::ControlModifier);
        QTRY_VERIFY(at(0).x() > 0);

        // The keyboard on the strip.
        eval("tabStrip.forceActiveFocus()");
        QTest::keyClick(window, Qt::Key_Right);
        QCOMPARE(eval("tabs.current").toInt(), 1);
        QVERIFY(eval("tabStrip.activeFocus").toBool());
        QTest::keyClick(window, Qt::Key_Return);
        QVERIFY(!eval("tabStrip.activeFocus").toBool());
        eval("tabs.closeOthers(0)");

        // One closed whose folder has gone since opens Home, and says so.
        eval("openTab('" + pics + "'); tabs.close(1)");
        QVERIFY(QDir(pics).removeRecursively());
        eval("tabs.reopen()");
        QCOMPARE(strip(), QString("Docs [Home]"));
        QVERIFY(window->property("message").toString().contains("isn't there any more"));
        // The last one closed closes the window.
        QTest::keyClick(window, Qt::Key_W, Qt::ControlModifier);
        QVERIFY(window->isVisible());
        QTest::keyClick(window, Qt::Key_W, Qt::ControlModifier);
        QTRY_VERIFY(!window->isVisible());

        qInstallMessageHandler(previous);
        // Qt says this of a list emptied while its next rows were being made; it lets them go.
        const QStringList ours = warnings.filter(QRegularExpression("^(?!DelegateModel::cancel)"));
        QVERIFY2(ours.isEmpty(), qPrintable(ours.join('\n')));
    }

    // A file dialog has no tabs: no strip, no keys for them, nothing in menus.
    void dialogsHaveNoTabs()
    {
        QTemporaryDir dir;
        qputenv("XDG_CONFIG_HOME", dir.filePath("config").toUtf8());
        QDir().mkpath(dir.filePath("Docs/Inner"));
        Translator translator(dir.filePath("language"), ":/i18n");
        Theme theme(dir.path());
        QQmlApplicationEngine engine;
        engine.rootContext()->setContextProperty("translator", &translator);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("fileActions", scratchActions(dir.path(), &engine));
        auto *request = new ChooserRequest("test", FileChooserService::parseOptions("OpenFile", "Choose", {{"current_folder", dir.filePath("Docs").toUtf8()}}), &engine);
        auto *window = qobject_cast<QQuickWindow *>(request->openWindow(&engine, true));
        QVERIFY(window);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        window->requestActivate();
        QVERIFY(QTest::qWaitForWindowActive(window));
        auto eval = [&](const QString &js) { return QQmlExpression(qmlContext(window), window, js).evaluate(); };
        QTRY_COMPARE(window->property("location").toString(), dir.filePath("Docs"));
        QVERIFY(!eval("tabStrip.visible").toBool());
        QTest::keyClick(window, Qt::Key_T, Qt::ControlModifier);
        QVERIFY(!eval("openTab('home')").toBool());
        QCOMPARE(eval("tabs.count").toInt(), 1);
        QCOMPARE(window->property("location").toString(), dir.filePath("Docs"));
        request->cancel();
        QCoreApplication::processEvents();
        qunsetenv("XDG_CONFIG_HOME");
    }

    // ---------- The preview pane ----------

    void thePreviewPaneShowsTheFileSelected()
    {
        QTemporaryDir dir;
        write(dir.filePath("Docs/a.txt"), "first line\nsecond");
        write(dir.filePath("Docs/b.bin"), QByteArray(16, '\0'));
        QImage red(80, 60, QImage::Format_RGB32);
        red.fill(Qt::red);
        QVERIFY(red.save(dir.filePath("Docs/c.png")));
        {
            QFile huge(dir.filePath("Docs/huge.txt")); // no more than its size on disk
            QVERIFY(huge.open(QIODevice::WriteOnly) && huge.resize(200ll * 1024 * 1024));
        }
        QDir().mkpath(dir.filePath("Docs/Inner"));
        warnings.clear();
        const auto previous = qInstallMessageHandler(collectWarnings);
        Translator translator(dir.filePath("language"), ":/i18n");
        Theme theme(dir.path());
        Drives::Tools driveTools;
        driveTools.watch = false;
        Drives drives(driveTools);
        Explorer explorer(tools(dir));
        FolderModel folder;
        QQmlApplicationEngine engine;
        engine.rootContext()->setContextProperty("translator", &translator);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("drives", &drives);
        engine.rootContext()->setContextProperty("explorer", &explorer);
        engine.rootContext()->setContextProperty("fileActions", scratchActions(dir.path(), &engine));
        engine.addImageProvider("icon", new IconProvider);
        engine.rootContext()->setContextProperty("folder", &folder);
        engine.rootContext()->setContextProperty("startLocation", dir.filePath("Docs"));
        engine.load(QUrl("qrc:/FileExplorer.qml"));
        QCOMPARE(engine.rootObjects().size(), 1);
        auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().first());
        QVERIFY(window && QTest::qWaitForWindowExposed(window));
        window->requestActivate();
        QVERIFY(QTest::qWaitForWindowActive(window));
        auto eval = [&](const QString &js) { return QQmlExpression(qmlContext(window), window, js).evaluate(); };
        auto pick = [&](const char *name) { eval("folderView.selectPaths(['" + dir.filePath("Docs/") + name + "'])"); };
        QSignalSpy previews(&explorer, &Explorer::previewed);

        // Off to begin with, and nothing is made for it then.
        pick("a.txt");
        QTest::qWait(400);
        QVERIFY(!eval("previewPane.visible").toBool());
        QCOMPARE(previews.count(), 0);
        QTest::keyClick(window, Qt::Key_P, Qt::AltModifier);
        QVERIFY(eval("previewPane.visible").toBool());
        QCOMPARE(explorer.setting("view/previewPane", false).toBool(), true);
        QTRY_COMPARE(eval("previewPane.text").toString(), QString("first line\nsecond"));
        QCOMPARE(previews.count(), 1);

        // Files passed by aren't made; one too big isn't either.
        pick("b.bin");
        pick("a.txt");
        pick("huge.txt");
        QTRY_VERIFY(eval("previewPane.tooBig").toBool());
        QTest::qWait(300);
        QCOMPARE(previews.count(), 1);
        pick("c.png");
        QTRY_VERIFY(eval("previewPane.image !== '' && !previewPane.waiting").toBool());
        QTRY_VERIFY(eval("previewPane.facts !== null && previewPane.facts.media[0].value === '80 × 60'").toBool());
        pick("Inner");
        QCOMPARE(eval("previewPane.wanted").toString(), QString());

        // The tab in front's: another has nothing selected, back it is there.
        pick("a.txt");
        QTRY_VERIFY(eval("previewPane.text !== ''").toBool());
        eval("openTab('home')");
        QCOMPARE(eval("previewPane.text").toString(), QString());
        eval("tabs.activate(0)");
        QTRY_COMPARE(eval("previewPane.text").toString(), QString("first line\nsecond"));

        // Its edge dragged, 60 to the left; kept.
        QTest::qWait(50);
        const QPoint edge = eval("(function() { const p = previewPane.mapToItem(null, -3, 100); return Qt.point(p.x, p.y) })()").toPoint();
        const int before = eval("previewPane.width").toInt();
        QTest::mousePress(window, Qt::LeftButton, {}, edge);
        for (int dx = 10; dx <= 60; dx += 10)
            QTest::mouseMove(window, edge - QPoint(dx, 0));
        QTest::mouseRelease(window, Qt::LeftButton, {}, edge - QPoint(60, 0));
        QTRY_COMPARE(eval("previewPane.width").toInt(), before + 60);
        QCOMPARE(explorer.setting("view/previewWidth", 0).toInt(), before + 60);

        // Too narrow: away by itself, and back.
        window->resize(700, 500);
        QTRY_VERIFY(!eval("previewPane.visible").toBool());
        QVERIFY(eval("previewVisible").toBool());
        window->resize(1180, 760);
        QTRY_VERIFY(eval("previewPane.visible").toBool());

        qInstallMessageHandler(previous);
        const QStringList ours = warnings.filter(QRegularExpression("^(?!DelegateModel::cancel)"));
        QVERIFY2(ours.isEmpty(), qPrintable(ours.join('\n')));
    }

    // ---------- The Recycle Bin ----------

    // A thing in a trash directory, with what is written about it.
    static void bin(const QString &trash, const QString &name, const QByteArray &path,
                    const QByteArray &date = "2026-05-04T10:20:30", const QByteArray &contents = "x")
    {
        write(trash + "/files/" + name, contents);
        write(trash + "/info/" + name + ".trashinfo", "[Trash Info]\nPath=" + path + "\nDeletionDate=" + date + "\n");
    }
    // Only the scratch trash, and the drives given.
    static RecycleBin::Tools binTools(const QTemporaryDir &dir, const QStringList &drives = {})
    {
        return {dir.filePath("data/Trash"), false, drives};
    }
    static QString binId(const RecycleBin &recycle, const QString &title)
    {
        for (int i = 0; i < recycle.count(); ++i)
            if (recycle.get(i).value("name").toString() == title)
                return recycle.idAt(i);
        return {};
    }
    static QStringList binTitles(const RecycleBin &recycle)
    {
        QStringList out;
        for (int i = 0; i < recycle.count(); ++i)
            out << recycle.get(i).value("name").toString();
        return out;
    }

    void whatATrashInfoMayName()
    {
        QByteArray path;
        QDateTime when;
        QVERIFY(RecycleBin::parseInfo("[Trash Info]\nPath=/a%20b/c%C3%A9\nPath=/second\nDeletionDate=2026-05-04T10:20:30\n", &path, &when));
        QCOMPARE(path, QByteArray("/a%20b/c%C3%A9"));
        QCOMPARE(when, QDateTime(QDate(2026, 5, 4), QTime(10, 20, 30)));
        QVERIFY(!RecycleBin::parseInfo("Path=/a\n", &path, &when));
        QVERIFY(!RecycleBin::parseInfo("[Trash Info]\nDeletionDate=2026-05-04T10:20:30\n", &path, &when));
        QVERIFY(!RecycleBin::parseInfo("", &path, &when));

        // Where to look: drives, not automounts nobody opened, nor what isn't one.
        const RecycleBin::Mounts mounts = RecycleBin::mounts(
            "22 1 0:20 / / rw - btrfs /dev/mapper/root rw\n23 22 0:21 / /proc rw - proc proc rw\n"
            "30 22 0:40 / /mnt/disk rw - autofs systemd-1 rw\n31 30 8:1 / /mnt/disk rw shared:1 - ntfs3 /dev/sda1 rw\n"
            "32 22 0:41 / /mnt/share rw - autofs systemd-1 rw\n33 22 0:42 / /run/media/me/My\\040Stick rw - vfat /dev/sdb1 rw\n"
            "34 22 0:43 / /mnt/nas rw - nfs4 nas:/x rw\ngarbage\n");
        QCOMPARE(mounts.local, (QStringList{"/", "/mnt/disk", "/run/media/me/My Stick"}));
        QCOMPARE(mounts.remote, QStringList{"/mnt/nas"});

        const RecycleBin::Root home{"/h/.local/share/Trash", {}, true}, drive{"/media/stick/.Trash-1000", "/media/stick", false};
        QCOMPARE(RecycleBin::originOf(home, "/a%20b/c%C3%A9"), QString::fromUtf8("/a b/cé"));
        QCOMPARE(RecycleBin::originOf(home, "docs/a"), QString());
        QCOMPARE(RecycleBin::originOf(home, "/"), QString());
        QCOMPARE(RecycleBin::originOf(home, "/a%00b"), QString());
        QCOMPARE(RecycleBin::originOf(drive, "docs/a.txt"), QString("/media/stick/docs/a.txt"));
        QCOMPARE(RecycleBin::originOf(drive, "/media/stick/a.txt"), QString("/media/stick/a.txt"));
        // Off the drive: not a place it can speak for.
        QCOMPARE(RecycleBin::originOf(drive, "../../home/me/.bashrc"), QString());
        QCOMPARE(RecycleBin::originOf(drive, "a/%2E%2E/%2E%2E/stick2/x"), QString());
        QCOMPARE(RecycleBin::originOf(drive, "/home/me/.bashrc"), QString());
        QCOMPARE(RecycleBin::originOf(drive, "."), QString());
    }

    void theRecycleBinListsAndRestores()
    {
        QTemporaryDir dir;
        qputenv("XDG_DATA_HOME", dir.filePath("data").toUtf8());
        const QString trash = dir.filePath("data/Trash"), home = dir.filePath("home"), stick = dir.filePath("stick");
        const QString uid = QString::number(getuid());
        const QByteArray at = home.toUtf8();
        bin(trash, "report.txt", at + "/gone/deep/report.txt", "2026-05-04T10:20:30", "report");
        bin(trash, "a.2.txt", at + "/a.txt", "2026-05-05T10:20:30", "old a");
        write(home + "/a.txt", "new a");
        write(trash + "/files/orphan.dat", "12345"); // nothing written about it
        write(trash + "/info/ghost.trashinfo", "[Trash Info]\nPath=/nowhere\n"); // nothing there
        write(trash + "/files/Photos/one.bin", QByteArray(3000, 'p'));
        write(trash + "/files/Photos/sub/two.bin", QByteArray(5000, 'p'));
        write(trash + "/info/Photos.trashinfo", "[Trash Info]\nPath=" + at + "/Photos\nDeletionDate=2026-05-01T00:00:00\n");
        // A drive's: its own .Trash (sticky) and .Trash-uid, relative paths.
        bin(stick + "/.Trash/" + uid, "shared.txt", "docs/shared.txt");
        QVERIFY(::chmod((stick + "/.Trash").toUtf8().constData(), 01777) == 0);
        bin(stick + "/.Trash-" + uid, "mine.txt", "docs/mine.txt");
        bin(stick + "/.Trash-" + uid, "evil.txt", "../home/owned.txt");
        // A link on the drive that leads off it.
        QVERIFY(QFile::link(home, stick + "/out"));
        bin(stick + "/.Trash-" + uid, "sly.txt", "out/sly.txt");
        // One whose .Trash isn't sticky, and one whose files are a link: neither is looked in.
        const QString loose = dir.filePath("loose"), linked = dir.filePath("linked");
        bin(loose + "/.Trash/" + uid, "no.txt", "no.txt");
        QVERIFY(::chmod((loose + "/.Trash").toUtf8().constData(), 0755) == 0);
        QDir().mkpath(linked + "/.Trash-" + uid + "/info");
        QVERIFY(QFile::link(home, linked + "/.Trash-" + uid + "/files"));

        {
            RecycleBin recycle(binTools(dir, {stick, loose, linked}));
            recycle.setMeasuring(true);
            QTRY_VERIFY(recycle.loaded());
            QCOMPARE(binTitles(recycle), (QStringList{"Photos", "a.txt", "evil.txt", "mine.txt", "orphan.dat", "report.txt", "shared.txt", "sly.txt"}));
            QVERIFY(recycle.full());
            QCOMPARE(recycle.get(recycle.indexOf(binId(recycle, "mine.txt"))).value("origin").toString(), stick + "/docs");
            QCOMPARE(recycle.get(recycle.indexOf(binId(recycle, "evil.txt"))).value("origin").toString(), QString());
            QVERIFY(!recycle.get(recycle.indexOf(binId(recycle, "a.txt"))).value("deletedText").toString().isEmpty());
            // A folder's size, counted meanwhile.
            QTRY_COMPARE(recycle.get(recycle.indexOf(binId(recycle, "Photos"))).value("size").toLongLong(), 8000);
            recycle.setSortKey("size");
            recycle.setSortDescending(true);
            QCOMPARE(binTitles(recycle).first(), QString("Photos"));
            recycle.setSortKey("deleted");
            QCOMPARE(binTitles(recycle).first(), QString("a.txt"));
            recycle.setSearch("sh");
            QCOMPARE(binTitles(recycle), QStringList{"shared.txt"});
            QCOMPARE(recycle.total(), 8);
            recycle.setSearch({});

            // Back, its folders made again; what was written about it gone.
            QSignalSpy done(&recycle, &RecycleBin::finished);
            recycle.restore({binId(recycle, "report.txt")});
            QTRY_COMPARE(done.size(), 1);
            QCOMPARE(done[0][1].toString(), QString());
            QCOMPARE(done[0][2].toStringList(), QStringList{home + "/gone/deep/report.txt"});
            QCOMPARE(readBytes(home + "/gone/deep/report.txt"), QByteArray("report"));
            QVERIFY(!QFile::exists(trash + "/info/report.txt.trashinfo"));
            QTRY_COMPARE(recycle.total(), 7);

            // Something is there: told, and never written over.
            const QString a = binId(recycle, "a.txt");
            QCOMPARE(recycle.conflicts({a, binId(recycle, "mine.txt")}), QStringList{"a.txt"});
            recycle.restore({a}, "skip");
            QTRY_COMPARE(done.size(), 2);
            QVERIFY(QFile::exists(a));
            recycle.restore({a}, "keep");
            QTRY_COMPARE(done.size(), 3);
            QCOMPARE(readBytes(home + "/a.txt"), QByteArray("new a"));
            QCOMPARE(readBytes(home + "/a (2).txt"), QByteArray("old a"));

            // Drives' go back on the drive; what leads off it doesn't.
            recycle.restore({binId(recycle, "mine.txt"), binId(recycle, "shared.txt"), binId(recycle, "Photos")});
            QTRY_COMPARE(done.size(), 4);
            QCOMPARE(done[3][1].toString(), QString());
            QVERIFY(QFile::exists(stick + "/docs/mine.txt"));
            QVERIFY(QFile::exists(stick + "/docs/shared.txt"));
            QCOMPARE(readBytes(home + "/Photos/sub/two.bin").size(), 5000);
            for (const char *name : {"evil.txt", "sly.txt", "orphan.dat"}) {
                const qsizetype before = done.size();
                recycle.restore({binId(recycle, name)});
                QTRY_COMPARE(done.size(), before + 1);
                QVERIFY(!done.last()[1].toString().isEmpty());
                QVERIFY(done.last()[2].toStringList().isEmpty());
            }
            QVERIFY(!QFile::exists(home + "/owned.txt"));
            QVERIFY(!QFile::exists(home + "/sly.txt"));

            // Replace: what was there goes to the bin, not away.
            bin(trash, "b.txt", at + "/b.txt", "2026-05-05T10:20:30", "old b");
            write(home + "/b.txt", "new b");
            QTRY_VERIFY(!binId(recycle, "b.txt").isEmpty()); // seen without being told
            const qsizetype before = done.size();
            recycle.restore({trash + "/files/b.txt"}, "replace");
            QTRY_COMPARE(done.size(), before + 1);
            QCOMPARE(done.last()[1].toString(), QString());
            QCOMPARE(readBytes(home + "/b.txt"), QByteArray("old b"));
            QTRY_VERIFY(!binId(recycle, "b.txt").isEmpty());
            QCOMPARE(readBytes(binId(recycle, "b.txt")), QByteArray("new b"));
        }
        qunsetenv("XDG_DATA_HOME");
    }

    void theRecycleBinDeletesOnlyItsOwn()
    {
        QTemporaryDir dir;
        qputenv("XDG_DATA_HOME", dir.filePath("data").toUtf8());
        const QString trash = dir.filePath("data/Trash");
        write(dir.filePath("keep/precious.txt"), "precious");
        bin(trash, "file.txt", "/x/file.txt");
        bin(trash, ".hidden", "/x/.hidden");
        // Links to a folder outside, straight in the bin and in a folder in it.
        QVERIFY(QFile::link(dir.filePath("keep"), trash + "/files/link"));
        write(trash + "/files/Folder/a.txt");
        QVERIFY(QFile::link(dir.filePath("keep"), trash + "/files/Folder/inner"));
        // A folder that can't be written to.
        write(trash + "/files/Locked/sub/b.txt");
        QVERIFY(::chmod((trash + "/files/Locked/sub").toUtf8().constData(), 0500) == 0);
        QVERIFY(::chmod((trash + "/files/Locked").toUtf8().constData(), 0) == 0);
        {
            RecycleBin recycle(binTools(dir));
            QTRY_COMPARE(recycle.total(), 5);
            QSignalSpy done(&recycle, &RecycleBin::finished);
            // Not in the bin: not touched, whatever is asked.
            recycle.remove({dir.filePath("keep/precious.txt"), trash + "/files/../../../keep", trash + "/files/link/precious.txt", trash + "/files", trash + "/info"});
            QTRY_COMPARE(done.size(), 1);
            QVERIFY(QFile::exists(dir.filePath("keep/precious.txt")));
            QVERIFY(QFile::exists(trash + "/files/file.txt"));
            recycle.remove({trash + "/files/file.txt", trash + "/files/link"});
            QTRY_COMPARE(done.size(), 2);
            QVERIFY(!QFile::exists(trash + "/info/file.txt.trashinfo"));
            QTRY_COMPARE(recycle.total(), 3);
            recycle.empty();
            QTRY_COMPARE(done.size(), 3);
            QCOMPARE(done[2][1].toString(), QString());
            QTRY_VERIFY(!recycle.full());
            QCOMPARE(QDir(trash + "/files").entryList(QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System), QStringList());
            QCOMPARE(QDir(trash + "/info").entryList(QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System), QStringList());
            QCOMPARE(readBytes(dir.filePath("keep/precious.txt")), QByteArray("precious"));
        }
        qunsetenv("XDG_DATA_HOME");
    }

    // In the window: the sidebar's and the address bar's Recycle Bin, a delete
    // undone with Ctrl + Z, then selecting, restoring and deleting there.
    void theRecycleBinInTheWindow()
    {
        QTemporaryDir dir;
        qputenv("XDG_DATA_HOME", dir.filePath("data").toUtf8());
        QDir().mkpath(dir.filePath("data"));
        for (const char *name : {"one.txt", "two.txt", "three.txt"})
            write(dir.filePath(QString("Docs/") + name), name);
        warnings.clear();
        const auto previous = qInstallMessageHandler(collectWarnings);
        {
            Translator translator(dir.filePath("language"), ":/i18n");
            Theme theme(dir.path());
            Drives::Tools driveTools;
            driveTools.watch = false;
            Drives drives(driveTools);
            Explorer explorer(tools(dir));
            FolderModel folder;
            RecycleBin recycle(binTools(dir));
            UndoHistory undos(&explorer, &recycle);
            QQmlApplicationEngine engine;
            engine.rootContext()->setContextProperty("translator", &translator);
            engine.rootContext()->setContextProperty("theme", &theme);
            engine.rootContext()->setContextProperty("drives", &drives);
            engine.rootContext()->setContextProperty("explorer", &explorer);
            engine.rootContext()->setContextProperty("fileActions", scratchActions(dir.filePath("actions"), &engine));
            engine.addImageProvider("icon", new IconProvider);
            engine.rootContext()->setContextProperty("folder", &folder);
            engine.rootContext()->setContextProperty("recycleBin", &recycle);
            engine.rootContext()->setContextProperty("undoHistory", &undos);
            engine.rootContext()->setContextProperty("startLocation", dir.filePath("Docs"));
            engine.load(QUrl("qrc:/FileExplorer.qml"));
            QCOMPARE(engine.rootObjects().size(), 1);
            auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().first());
            QVERIFY(window);
            QVERIFY(QTest::qWaitForWindowExposed(window));
            window->requestActivate();
            auto eval = [&](const QString &js) { return QQmlExpression(qmlContext(window), window, js).evaluate(); };

            // Deleted, and back with Ctrl + Z, selected.
            eval("folderView.selectPaths([folder.path + '/one.txt', folder.path + '/two.txt']); folderView.focusView()");
            QTest::keyClick(window, Qt::Key_Delete);
            QCOMPARE(names(folder), QStringList{"three.txt"});
            QTRY_VERIFY(recycle.full());
            QTest::keyClick(window, Qt::Key_Z, Qt::ControlModifier);
            QTRY_COMPARE(names(folder), (QStringList{"one.txt", "three.txt", "two.txt"}));
            QTRY_COMPARE(eval("selection.map(i => i.name).join()").toString(), QString("one.txt,two.txt"));
            QVERIFY(!undos.canUndo());

            // To the bin by its name; Up from there is Home.
            eval("folderView.selectAll()");
            QTest::keyClick(window, Qt::Key_Delete);
            QTRY_COMPARE(recycle.total(), 3);
            eval("typedAddress('recycle bin')");
            QCOMPARE(window->property("location").toString(), QString("recycle-bin"));
            QCOMPARE(window->property("title").toString(), QString("Recycle Bin - File Explorer"));
            QVERIFY(!window->property("atFolder").toBool());
            QCOMPARE(eval("upTarget()").toString(), QString("home"));
            QCOMPARE(eval("navPane.model[navPane.model.length - 1].target").toString(), QString("recycle-bin"));

            // The keyboard: down, then more with Shift; Ctrl + A.
            QTest::keyClick(window, Qt::Key_Down);
            QCOMPARE(eval("selection.map(i => i.name).join()").toString(), QString("one.txt"));
            QTest::keyClick(window, Qt::Key_Down, Qt::ShiftModifier);
            QCOMPARE(eval("selection.map(i => i.name).join()").toString(), QString("one.txt,three.txt"));
            QTest::keyClick(window, Qt::Key_A, Qt::ControlModifier);
            QCOMPARE(eval("selection.length").toInt(), 3);
            type(window, "tw");
            QCOMPARE(eval("selection.map(i => i.name).join()").toString(), QString("two.txt"));
            // The mouse: the first row.
            const QPoint row = eval("binView.mapToItem(null, 60, 32 + binView.rowHeight / 2)").toPointF().toPoint();
            QTest::mouseClick(window, Qt::LeftButton, {}, row);
            QCOMPARE(eval("selection.map(i => i.name).join()").toString(), QString("one.txt"));
            // Copy does nothing here; Cut is there to paste from.
            eval("copySelection()");
            QVERIFY(!explorer.canPaste());
            eval("cutSelection()");
            QCOMPARE(explorer.clipboardPaths(), QStringList{dir.filePath("data/Trash/files/one.txt")});
            // Alt + Enter: what it was.
            QTest::keyClick(window, Qt::Key_Return, Qt::AltModifier);
            QTRY_VERIFY(eval("binView.popupOpen").toBool());
            QTest::keyClick(dialogWindow(), Qt::Key_Escape);
            QTRY_VERIFY(!eval("binView.popupOpen").toBool());

            // Restore: gone from here, there again.
            eval("binView.restoreSelected()");
            QTRY_COMPARE(recycle.total(), 2);
            QVERIFY(QFile::exists(dir.filePath("Docs/one.txt")));
            QTRY_COMPARE(eval("selection.length").toInt(), 0);
            // Delete asks; Cancel (which has the focus) leaves it.
            eval("binView.focusView(); binView.selectOnly(0)");
            QTest::keyClick(window, Qt::Key_Delete);
            QTRY_VERIFY(eval("binView.popupOpen").toBool());
            QTest::keyClick(dialogWindow(), Qt::Key_Escape);
            QTRY_VERIFY(!eval("binView.popupOpen").toBool());
            QCOMPARE(recycle.total(), 2);
            // In place of what is there now: asked.
            write(dir.filePath("Docs/two.txt"), "newer");
            eval("binView.restoreAll()");
            QTRY_VERIFY(eval("binView.popupOpen").toBool());
            QTest::qWait(300);
            QTest::keyClick(dialogWindow(), Qt::Key_Space); // Keep both has the focus
            QTRY_COMPARE(recycle.total(), 0);
            QCOMPARE(readBytes(dir.filePath("Docs/two.txt")), QByteArray("newer"));
            QCOMPARE(readBytes(dir.filePath("Docs/two (2).txt")), QByteArray("two.txt"));
            eval("back()");
            QCOMPARE(window->property("location").toString(), dir.filePath("Docs"));
        }
        qInstallMessageHandler(previous);
        qunsetenv("XDG_DATA_HOME");
        const QStringList qml = warnings.filter("qrc:/");
        QVERIFY2(qml.isEmpty(), qPrintable(qml.join("\n")));
    }

    // On the desktop: an icon among the files that isn't one of them.
    void theRecycleBinOnTheDesktop()
    {
        QTemporaryDir dir;
        qputenv("XDG_DATA_HOME", dir.filePath("data").toUtf8());
        QDir().mkpath(dir.filePath("data"));
        const QString desk = dir.filePath("Desktop");
        write(desk + "/a.txt", "a");
        write(desk + "/Recycle Bin", "a file of that name");
        warnings.clear();
        const auto previous = qInstallMessageHandler(collectWarnings);
        {
            Translator translator(dir.filePath("language"), ":/i18n");
            Theme theme(dir.path());
            Drives::Tools driveTools;
            driveTools.watch = false;
            Drives drives(driveTools);
            Explorer explorer(tools(dir));
            FolderModel folder;
            folder.setPath(desk);
            DesktopShell shell(desk);
            RecycleBin recycle(binTools(dir));
            UndoHistory undos(&explorer, &recycle);
            QQmlApplicationEngine engine;
            engine.rootContext()->setContextProperty("translator", &translator);
            engine.rootContext()->setContextProperty("theme", &theme);
            engine.rootContext()->setContextProperty("drives", &drives);
            engine.rootContext()->setContextProperty("explorer", &explorer);
            engine.rootContext()->setContextProperty("fileActions", scratchActions(dir.filePath("actions"), &engine));
            engine.rootContext()->setContextProperty("popups", new PopupPlacer(&engine));
            engine.addImageProvider("icon", new IconProvider);
            engine.rootContext()->setContextProperty("desktop", &shell);
            engine.rootContext()->setContextProperty("folder", &folder);
            engine.rootContext()->setContextProperty("recycleBin", &recycle);
            engine.rootContext()->setContextProperty("undoHistory", &undos);
            engine.load(QUrl("qrc:/Desktop.qml"));
            QObject *made = nullptr;
            QMetaObject::invokeMethod(engine.rootObjects().first(), "objectAt", Q_RETURN_ARG(QObject *, made), Q_ARG(int, 0));
            auto *window = qobject_cast<QQuickWindow *>(made);
            QVERIFY(window);
            window->resize(1000, 700);
            QVERIFY(QTest::qWaitForWindowExposed(window));
            auto eval = [&](const QString &js) { return QQmlExpression(qmlContext(window), window, js).evaluate(); };
            const int w = eval("metrics.w").toInt(), h = eval("metrics.h").toInt(), pad = eval("pad").toInt();
            auto cell = [&](int c, int r) { return QString("%1,%2").arg(pad + c * w).arg(pad + r * h); };
            auto place = [&](const QString &test) { return eval("(i => i ? i.x + ',' + i.y : 'none')(items.find(i => " + test + "))").toString(); };

            QTRY_COMPARE(eval("items.length").toInt(), 3);
            QCOMPARE(place("i.isBin"), cell(0, 0));
            // Moved: kept, apart from the file's of the same name.
            eval("selectOnly(binKey); dragDX = 4 * metrics.w; dragDY = 0; finishDrag(); layout()");
            QCOMPARE(place("i.isBin"), cell(4, 0));
            QCOMPARE(place("i.name === 'Recycle Bin'").startsWith(QString::number(pad) + ","), true);
            QVERIFY(explorer.setting("desktop/positions", "").toString().contains("recycle-bin:/"));
            // Not renamed, cut, or deleted.
            eval("selectOnly(binKey); renameSelection(); cutSelection(); deleteSelection(false); deleteSelection(true)");
            QCOMPARE(eval("renaming").toString(), QString());
            QVERIFY(!explorer.canPaste());
            QVERIFY(!eval("typing").toBool());
            QVERIFY(!undos.canUndo());
            // Opened: File Explorer at the bin.
            eval("openSelection()");
            QTRY_COMPARE(readBytes(dir.filePath("opened.log")).trimmed(), QByteArray("recycle-bin"));
            // A file dropped on it is deleted, and undone.
            eval("binned([items.find(i => i.name === 'a.txt').path])");
            QVERIFY(!QFile::exists(desk + "/a.txt"));
            QTRY_VERIFY(recycle.full());
            eval("undos.undo()");
            QTRY_VERIFY(QFile::exists(desk + "/a.txt"));
            QTRY_COMPARE(eval("selectedPaths.join()").toString(), desk + "/a.txt");
            // Hidden, and kept hidden.
            eval("showBin = false; layout()");
            QCOMPARE(place("i.isBin"), QString("none"));
            QCOMPARE(explorer.setting("desktop/recycleBin", true).toBool(), false);
            eval("showBin = true; layout()");
            QCOMPARE(place("i.isBin"), cell(4, 0));
        }
        qInstallMessageHandler(previous);
        qunsetenv("XDG_DATA_HOME");
        const QStringList qml = warnings.filter("qrc:/");
        QVERIFY2(qml.isEmpty(), qPrintable(qml.join("\n")));
    }

    // What the taskbar is told (nothing is sent here).
    void progressForTheTaskbar()
    {
        const QDBusMessage half = LauncherProgress::message(true, 0.5, false);
        QCOMPARE(half.interface(), QString("com.canonical.Unity.LauncherEntry"));
        QCOMPARE(half.member(), QString("Update"));
        QCOMPARE(half.arguments()[0].toString(), QString("application://windows-like-file-explorer.desktop"));
        QCOMPARE(half.arguments()[1].toMap().value("progress").toDouble(), 0.5);
        QCOMPARE(half.arguments()[1].toMap().value("progress-visible").toBool(), true);
        QCOMPARE(half.arguments()[1].toMap().value("progress-state").toString(), QString("normal"));
        const QVariantMap counting = LauncherProgress::message(true, -1, false).arguments()[1].toMap();
        QCOMPARE(counting.value("progress").toDouble(), 0.0);
        QCOMPARE(counting.value("progress-state").toString(), QString("indeterminate"));
        QCOMPARE(LauncherProgress::message(true, 1, true).arguments()[1].toMap().value("urgent").toBool(), true);
    }

    // Undo and redo of each kind of change; nothing written over or lost.
    void undoAndRedo()
    {
        QTemporaryDir dir;
        qputenv("XDG_DATA_HOME", dir.filePath("data").toUtf8());
        QDir().mkpath(dir.filePath("data"));
        const QString a = dir.filePath("a"), b = dir.filePath("b");
        write(a + "/one.txt", "one");
        write(a + "/Folder/in.txt", "in");
        QDir().mkpath(b);
        {
            Explorer explorer(tools(dir));
            RecycleBin recycle(binTools(dir));
            UndoHistory undos(&explorer, &recycle);
            QSignalSpy done(&undos, &UndoHistory::finished), jobs(&explorer, &Explorer::jobFinished);
            int steps = 0;
            auto undo = [&] { undos.undo(); return QTest::qWaitFor([&] { return done.size() == steps + 1; }, 5000) && ++steps; };
            auto redo = [&] { undos.redo(); return QTest::qWaitFor([&] { return done.size() == steps + 1; }, 5000) && ++steps; };
            auto error = [&] { return done.last()[0].toString(); };
            QVERIFY(!undos.canUndo());

            // Move, there and back and there again.
            explorer.moveTo({a + "/one.txt", a + "/Folder"}, b);
            QVERIFY(finish(explorer, jobs));
            QCOMPARE(undos.undoText(), QString("Undo Move"));
            QVERIFY(undo());
            QCOMPARE(error(), QString());
            QCOMPARE(readBytes(a + "/Folder/in.txt"), QByteArray("in"));
            QVERIFY(!QFile::exists(b + "/one.txt"));
            QVERIFY(redo());
            QCOMPARE(readBytes(b + "/one.txt"), QByteArray("one"));
            // Its old place taken meanwhile: that one stays, the other goes back.
            write(a + "/one.txt", "newer");
            QVERIFY(undo());
            QVERIFY(!error().isEmpty());
            QCOMPARE(readBytes(a + "/one.txt"), QByteArray("newer"));
            QCOMPARE(readBytes(b + "/one.txt"), QByteArray("one"));
            QVERIFY(QFile::exists(a + "/Folder/in.txt"));

            // Copy: the copy goes to the bin, and comes back.
            jobs.clear();
            explorer.copyTo({b + "/one.txt"}, a, "keep");
            QVERIFY(finish(explorer, jobs));
            QVERIFY(QFile::exists(a + "/one (2).txt"));
            QVERIFY(!undos.canRedo());
            QVERIFY(undo());
            QVERIFY(!QFile::exists(a + "/one (2).txt"));
            QVERIFY(QFile::exists(b + "/one.txt"));
            QCOMPARE(QDir(dir.filePath("data/Trash/files")).entryList(QDir::Files), QStringList{"one (2).txt"});
            QVERIFY(redo());
            QCOMPARE(readBytes(a + "/one (2).txt"), QByteArray("one"));

            // Rename, and one whose old name is taken.
            QCOMPARE(explorer.rename(a + "/one (2).txt", "two.txt"), QString());
            QCOMPARE(undos.undoText(), QString("Undo Rename"));
            QVERIFY(undo());
            QVERIFY(QFile::exists(a + "/one (2).txt"));
            QVERIFY(redo());
            QVERIFY(QFile::exists(a + "/two.txt"));
            write(a + "/one (2).txt", "taken");
            QVERIFY(undo());
            QVERIFY(!error().isEmpty());
            QCOMPARE(readBytes(a + "/two.txt"), QByteArray("one"));
            QCOMPARE(readBytes(a + "/one (2).txt"), QByteArray("taken"));

            // New folder; and a file made and gone some other way.
            const QString made = explorer.createFolder(a);
            QCOMPARE(undos.undoText(), QString("Undo New"));
            QVERIFY(undo());
            QVERIFY(!QFile::exists(made));
            QVERIFY(redo());
            QVERIFY(QFileInfo(made).isDir());
            const QString text = explorer.createFile(a);
            QFile::remove(text);
            QVERIFY(undo());
            QVERIFY(!error().isEmpty());

            // Delete, back, gone again; then its place taken.
            QCOMPARE(explorer.trash({a + "/two.txt"}), QStringList());
            QVERIFY(undo());
            QCOMPARE(readBytes(a + "/two.txt"), QByteArray("one"));
            QVERIFY(redo());
            QVERIFY(!QFile::exists(a + "/two.txt"));
            write(a + "/two.txt", "other");
            QVERIFY(undo());
            QVERIFY(!error().isEmpty());
            QCOMPARE(readBytes(a + "/two.txt"), QByteArray("other"));

            // What replaced something isn't undone: that would lose it twice.
            jobs.clear();
            while (undos.canUndo())
                QVERIFY(undo());
            write(b + "/two.txt", "b's");
            explorer.copyTo({b + "/two.txt"}, a, "replace");
            QVERIFY(finish(explorer, jobs));
            QVERIFY(!undos.canUndo());
        }
        qunsetenv("XDG_DATA_HOME");
    }

    // ---------- Dragging files between windows ----------

    void whatADropWouldDo()
    {
        QTemporaryDir dir;
        write(dir.filePath("From/a.txt"));
        write(dir.filePath("From/Box/in.txt"));
        QDir().mkpath(dir.filePath("To"));
        QFile::link(dir.filePath("From/Box"), dir.filePath("BoxLink"));
        FileDrag drag;
        const QString a = dir.filePath("From/a.txt"), box = dir.filePath("From/Box"), to = dir.filePath("To");
        const int any = Qt::CopyAction | Qt::MoveAction;
        auto action = [&](const QStringList &paths, const QString &folder, int allowed, int keys) {
            return drag.judge(paths, folder, allowed, keys).value("action").toString();
        };
        // The same drive moves; Ctrl copies; Alt, or Ctrl + Shift, links.
        QCOMPARE(action({a}, to, any, 0), QString("move"));
        QCOMPARE(drag.judge({a}, to, any, 0).value("caption").toString(), QString("Move to To"));
        QCOMPARE(action({a}, to, any, Qt::ControlModifier), QString("copy"));
        QCOMPARE(action({a}, to, any, Qt::ShiftModifier), QString("move"));
        QCOMPARE(action({a}, to, any, Qt::AltModifier), QString("link"));
        QCOMPARE(action({a}, to, any, Qt::ControlModifier | Qt::ShiftModifier), QString("link"));
        // An app that only lends them: copied, even with Shift.
        QCOMPARE(action({a}, to, Qt::CopyAction, Qt::ShiftModifier), QString("copy"));
        // Another drive copies, unless Shift says otherwise.
        const QString other = "/dev/shm";
        if (QFileInfo(other).isWritable() && QStorageInfo(other).device() != QStorageInfo(dir.path()).device()) {
            QCOMPARE(action({a}, other, any, 0), QString("copy"));
            QCOMPARE(action({a}, other, any, Qt::ShiftModifier), QString("move"));
        }
        // Where it is already: nothing, or a copy beside it with Ctrl.
        QCOMPARE(action({a}, dir.filePath("From"), any, 0), QString("stay"));
        QCOMPARE(action({a}, dir.filePath("From"), any, Qt::ControlModifier), QString("copy"));
        // Never into itself, nor by a link to it; nor into what isn't a folder.
        QCOMPARE(action({box}, box, any, 0), QString());
        QCOMPARE(action({a, box}, dir.filePath("BoxLink"), any, Qt::ControlModifier), QString());
        QCOMPARE(action({box}, a, any, 0), QString());
        QCOMPARE(action({}, to, any, 0), QString());

        write(dir.filePath("To/a.txt"));
        QCOMPARE(drag.conflicts({a, box}, to), QStringList{"a.txt"});
        QCOMPARE(drag.conflicts({a}, dir.filePath("From")), QStringList());

        // Only files of this machine, whatever an app sends.
        QCOMPARE(drag.localPaths({QUrl("https://example.com/x.sh"), QUrl("file:///tmp/a%20b/../c"), QUrl("file://elsewhere/tmp/x"),
                                  QUrl("file:///"), QUrl("javascript:alert(1)"), QUrl("file://localhost/tmp/d")}),
                 QStringList({"/tmp/c", "/tmp/d"}));
        const std::unique_ptr<QMimeData> data(FileDrag::mimeFor({dir.filePath("From/a b.txt")}));
        QCOMPARE(data->urls(), QList<QUrl>{QUrl::fromLocalFile(dir.filePath("From/a b.txt"))});
        QVERIFY(data->data("x-special/gnome-copied-files").startsWith("copy\nfile://"));
        // The keys come from a number, never from a path.
        QCOMPARE(drag.modifiers("../../etc/passwd"), int(QGuiApplication::focusWindow() ? QGuiApplication::queryKeyboardModifiers() : Qt::NoModifier));
    }

    // Files let go of over the window: on a folder in the list, and on the rest.
    void filesDroppedOnTheWindow()
    {
        QTemporaryDir dir;
        write(dir.filePath("Docs/Old/o.txt"));
        write(dir.filePath("Docs/z.txt"), "docs");
        for (const char *name : {"a.txt", "b.txt", "z.txt"})
            write(dir.filePath(QString("Else/") + name), "else");
        warnings.clear();
        const auto previous = qInstallMessageHandler(collectWarnings);
        Translator translator(dir.filePath("language"), ":/i18n");
        Theme theme(dir.path());
        Drives::Tools driveTools;
        driveTools.watch = false;
        Drives drives(driveTools);
        Explorer explorer(tools(dir));
        FolderModel folder;
        QQmlApplicationEngine engine;
        engine.rootContext()->setContextProperty("translator", &translator);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("drives", &drives);
        engine.rootContext()->setContextProperty("explorer", &explorer);
        engine.rootContext()->setContextProperty("fileActions", scratchActions(QDir::tempPath() + "/owl-fe-tests", &engine));
        engine.addImageProvider("icon", new IconProvider);
        engine.rootContext()->setContextProperty("folder", &folder);
        engine.rootContext()->setContextProperty("startLocation", dir.filePath("Docs"));
        engine.load(QUrl("qrc:/FileExplorer.qml"));
        auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().value(0));
        QVERIFY(window);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        auto eval = [&](const QString &js) { return QQmlExpression(qmlContext(window), window, js).evaluate(); };
        QTRY_COMPARE(folder.count(), 2);

        auto drop = [&](const QString &name, const QPointF &at) {
            QMimeData data;
            data.setUrls({QUrl::fromLocalFile(dir.filePath("Else/" + name))});
            const Qt::DropActions any = Qt::CopyAction | Qt::MoveAction;
            QDragEnterEvent enter(at.toPoint(), any, &data, Qt::LeftButton, Qt::NoModifier);
            QCoreApplication::sendEvent(window, &enter);
            QDragMoveEvent move(at.toPoint(), any, &data, Qt::LeftButton, Qt::NoModifier);
            QCoreApplication::sendEvent(window, &move);
            QDropEvent let(at, any, &data, Qt::LeftButton, Qt::NoModifier);
            QCoreApplication::sendEvent(window, &let);
        };
        auto row = [&](int i) {
            return eval(QString("(p => p)(folderView.activeView.mapToItem(null, 60, %1 * folderView.rowHeight + 8))").arg(i)).toPointF();
        };
        QTRY_VERIFY(eval("folderView.activeView.itemAtIndex(1) !== null").toBool());
        QSignalSpy done(&explorer, &Explorer::jobFinished);
        drop("a.txt", row(0));
        QTRY_COMPARE(done.size(), 1);
        QVERIFY(QFileInfo::exists(dir.filePath("Docs/Old/a.txt")));
        QVERIFY(!QFileInfo::exists(dir.filePath("Else/a.txt")));
        drop("b.txt", row(6));
        QTRY_COMPARE(done.size(), 2);
        QVERIFY(QFileInfo::exists(dir.filePath("Docs/b.txt")));
        // A name that is there: asked first.
        drop("z.txt", row(6));
        QVERIFY(eval("conflictDialog.visible").toBool());
        QCOMPARE(readBytes(dir.filePath("Docs/z.txt")), QByteArray("docs"));
        eval("conflictDialog.made.answer('replace')");
        QTRY_COMPARE(done.size(), 3);
        QCOMPARE(readBytes(dir.filePath("Docs/z.txt")), QByteArray("else"));

        qInstallMessageHandler(previous);
        const QStringList qml = warnings.filter("qrc:/");
        QVERIFY2(qml.isEmpty(), qPrintable(qml.join("\n")));
    }

    // ---------- Group by ----------

    void whichGroupAFileIsIn()
    {
        const QLocale before;
        QLocale::setDefault(QLocale(QLocale::English, QLocale::UnitedStates)); // weeks from Sunday
        FolderModel::Entry e;
        // Thursday the 17th of December.
        const QDateTime now(QDate(2026, 12, 17), QTime(15, 0));
        const FolderGrouper dates("modified", now);
        auto when = [&](int y, int m, int d) {
            e.modified = QDateTime(QDate(y, m, d), QTime(9, 0));
            return dates.label(e);
        };
        QCOMPARE(when(2026, 12, 17), QString("Today"));
        QCOMPARE(when(2027, 1, 1), QString("Today")); // a clock that was wrong
        QCOMPARE(when(2026, 12, 16), QString("Yesterday"));
        QCOMPARE(when(2026, 12, 15), QString("Earlier this week"));
        QCOMPARE(when(2026, 12, 13), QString("Earlier this week"));
        QCOMPARE(when(2026, 12, 12), QString("Last week"));
        QCOMPARE(when(2026, 12, 6), QString("Last week"));
        QCOMPARE(when(2026, 12, 5), QString("Earlier this month"));
        QCOMPARE(when(2026, 11, 30), QString("Last month"));
        QCOMPARE(when(2026, 10, 31), QString("Earlier this year"));
        QCOMPARE(when(2025, 12, 31), QString("A long time ago"));
        e.modified = {};
        QCOMPARE(dates.label(e), QString("Unspecified"));
        // Sunday the 3rd of January: yesterday was last week, and this month.
        const FolderGrouper january("modified", QDateTime(QDate(2027, 1, 3), QTime(1, 0)));
        e.modified = QDateTime(QDate(2027, 1, 2), QTime(23, 0));
        QCOMPARE(january.label(e), QString("Yesterday"));
        e.modified = QDateTime(QDate(2026, 12, 20), QTime(9, 0));
        QCOMPARE(january.label(e), QString("Last month"));

        const FolderGrouper sizes("size");
        auto big = [&](qint64 size) { e.size = size; return sizes.label(e).section(' ', 0, 0); };
        const qint64 K = 1024, M = K * K, G = M * K;
        QCOMPARE(big(0), QString("Empty"));
        QCOMPARE(big(1), QString("Tiny"));
        QCOMPARE(big(16 * K), QString("Tiny"));
        QCOMPARE(big(16 * K + 1), QString("Small"));
        QCOMPARE(big(M + 1), QString("Medium"));
        QCOMPARE(big(128 * M + 1), QString("Large"));
        QCOMPARE(big(G + 1), QString("Huge"));
        QCOMPARE(big(4 * G + 1), QString("Gigantic"));
        e.dir = true;
        QCOMPARE(big(5), QString("Unspecified"));

        const FolderGrouper letters("name");
        auto named = [&](const char *name) { e.name = QString::fromUtf8(name); return letters.label(e); };
        QCOMPARE(named("7 up"), QString("0 – 9"));
        QCOMPARE(named("hat"), QString("A – H"));
        QCOMPARE(named("École"), QString("A – H"));
        QCOMPARE(named("ink"), QString("I – P"));
        QCOMPARE(named("Zoo"), QString("Q – Z"));
        QCOMPARE(named("_x"), QString("Other"));
        QCOMPARE(named("日本"), QString("Other"));
        QLocale::setDefault(before);
    }

    void groupsLaidOutAndGoneThrough()
    {
        QTemporaryDir dir;
        for (const char *name : {"1.txt", "a.txt", "b.txt", "c.txt", "d.txt", "e.txt", "k.txt", "z.txt", "y.txt"})
            write(dir.filePath(name));
        FolderModel model;
        model.setPath(dir.path());
        model.setGroupKey("name");
        QCOMPARE(names(model), QStringList({"1.txt", "a.txt", "b.txt", "c.txt", "d.txt", "e.txt", "k.txt", "y.txt", "z.txt"}));
        QCOMPARE(model.groups().size(), 4);
        // The groups the other way, their files as they were; and the reverse.
        model.setGroupDescending(true);
        QCOMPARE(names(model), QStringList({"y.txt", "z.txt", "k.txt", "a.txt", "b.txt", "c.txt", "d.txt", "e.txt", "1.txt"}));
        model.setGroupDescending(false);
        model.setSortDescending(true);
        QCOMPARE(names(model).mid(0, 3), QStringList({"1.txt", "e.txt", "d.txt"}));
        model.setSortDescending(false);

        auto &layout = *qobject_cast<GroupLayout *>(model.layout());
        // Two across, each 100 x 50, headings 20: 20+50, 20+3*50, 20+50, 20+50.
        layout.arrange(2, 100, 50, 20);
        QCOMPARE(layout.height(), 380.0);
        QCOMPARE(layout.itemRect(0), QRectF(0, 20, 100, 50));
        QCOMPARE(layout.itemRect(4), QRectF(100, 140, 100, 50)); // d
        QCOMPARE(layout.rowAt(150, 145), 4);
        QCOMPARE(layout.rowAt(150, 200), -1); // beside e, the last of its group
        QCOMPARE(layout.rowAt(10, 75), -1);
        QCOMPARE(layout.headingAt(75), 1);
        QCOMPARE(layout.rowsIn(QRectF(110, 30, 20, 120)), QList<int>({2, 4}));
        QCOMPARE(layout.rowsIn(QRectF(10, 60, 150, 40)), QList<int>({0, 1, 2}));

        // The keys: to a heading, over it, and along short lines.
        auto go = [&](const char *way, int row, int group = -1) {
            const QVariantMap to = layout.step(way, row, group, 100);
            return to.value("row").toInt() >= 0 ? to.value("row").toString() : "g" + to.value("group").toString();
        };
        QCOMPARE(go("down", 0), QString("g1"));
        QCOMPARE(go("down", -1, 1), QString("1"));
        QCOMPARE(go("down", 4), QString("5"));  // d to e, the shorter last line
        QCOMPARE(go("up", 1), QString("g1"));
        QCOMPARE(go("up", -1, 1), QString("0"));
        QCOMPARE(go("right", 5), QString("g2"));
        QCOMPARE(go("left", 0), QString("g0"));
        QCOMPARE(go("up", -1, 0), QString("g0"));
        QCOMPARE(go("end", 0), QString("8"));
        QCOMPARE(go("down", 8), QString("8"));
        QCOMPARE(go("pagedown", 1), QString("5")); // a to e, two lines down
        QCOMPARE(go("pageup", 5), QString("1"));

        // Folded: nothing under the heading, and passed over.
        layout.fold(1, true);
        QCOMPARE(layout.height(), 230.0);
        QVERIFY(layout.folded(3));
        QVERIFY(layout.itemRect(3).isEmpty());
        QCOMPARE(layout.rowsIn(QRectF(0, 0, 200, 400)), QList<int>({0, 6, 7, 8}));
        QCOMPARE(go("down", -1, 1), QString("g2"));
        QCOMPARE(go("up", -1, 2), QString("g1"));
        // Still folded after a change on disk, not in another folder.
        write(dir.filePath("bb.txt"));
        model.reload();
        QCOMPARE(model.groups().at(1).count, 6);
        QVERIFY(layout.folded(3));
        QDir().mkpath(dir.filePath("Apart"));
        write(dir.filePath("Apart/a.txt"));
        model.setPath(dir.filePath("Apart"));
        QVERIFY(!layout.folded(0));
        model.setGroupKey("");
        QCOMPARE(layout.groupCount(), 0);
    }

    // Twenty thousand files: only those on screen are places, and going
    // through them, folding and laying out don't wait on the number.
    void aLargeFolderGroupedStaysQuick()
    {
        QTemporaryDir dir;
        for (int i = 0; i < 20000; ++i) {
            QFile file(dir.filePath(QString("%1 file.txt").arg(QChar('a' + i % 26)) + QString::number(i)));
            QVERIFY(file.open(QIODevice::WriteOnly));
        }
        FolderModel model;
        model.setPath(dir.path());
        auto &layout = *qobject_cast<GroupLayout *>(model.layout());
        layout.arrange(5, 100, 100, 30);
        layout.look(0, 800);
        QElapsedTimer clock;
        clock.start();
        model.setGroupKey("name");
        const qint64 grouping = clock.restart();
        for (int y = 0; y < 300000; y += 100)
            layout.look(y, 800);
        const qint64 scrolling = clock.restart();
        for (int i = 0; i < 100; ++i)
            layout.fold(1, i % 2 == 0);
        const qint64 folding = clock.elapsed();
        qInfo("grouping %lld ms, 3000 steps of scrolling %lld ms, 100 folds %lld ms", grouping, scrolling, folding);
        QVERIFY(layout.rowCount() <= 60);
        QVERIFY(grouping < 3000);
        QVERIFY(scrolling < 1500);
        QVERIFY(folding < 500);
    }

    // In the window: headings, a group picked and folded, in every view.
    void theWindowGroups()
    {
        QTemporaryDir dir;
        for (const char *name : {"apple.txt", "bread.txt", "iris.txt", "tea.txt"})
            write(dir.filePath(QString("Docs/") + name));
        QDir().mkpath(dir.filePath("Docs/Box"));
        warnings.clear();
        const auto previous = qInstallMessageHandler(collectWarnings);
        Translator translator(dir.filePath("language"), ":/i18n");
        Theme theme(dir.path());
        Drives::Tools driveTools;
        driveTools.watch = false;
        Drives drives(driveTools);
        Explorer explorer(tools(dir));
        explorer.setSetting("view/groupKey", "name");
        explorer.setSetting("view/showHidden", true);
        FolderModel folder;
        QQmlApplicationEngine engine;
        engine.rootContext()->setContextProperty("translator", &translator);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("drives", &drives);
        engine.rootContext()->setContextProperty("explorer", &explorer);
        engine.rootContext()->setContextProperty("fileActions", scratchActions(QDir::tempPath() + "/owl-fe-tests", &engine));
        engine.addImageProvider("icon", new IconProvider);
        engine.rootContext()->setContextProperty("folder", &folder);
        engine.rootContext()->setContextProperty("startLocation", dir.filePath("Docs"));
        engine.load(QUrl("qrc:/FileExplorer.qml"));
        auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().value(0));
        QVERIFY(window);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        window->requestActivate();
        auto eval = [&](const QString &js) { return QQmlExpression(qmlContext(window), window, js).evaluate(); };
        auto picked = [&] { return eval("selection.map(i => i.name).join('/')").toString(); };
        QCOMPARE(folder.groupKey(), QString("name")); // kept from last time
        for (const QString mode : {"details", "large", "list", "tiles"}) {
            eval("setView('" + mode + "')");
            QTRY_COMPARE(folder.layout()->property("groupCount").toInt(), 3);
            QTRY_VERIFY(eval("folderView.activeView.itemAtIndex(4) !== null").toBool());
            auto click = [&](int row, bool heading, int dx = 40, Qt::KeyboardModifiers keys = Qt::NoModifier) {
                const QString rect = heading ? QString("folder.layout.headingRect(%1)").arg(row) : QString("folder.layout.itemRect(%1)").arg(row);
                const QPointF at = eval("(r => folderView.activeView.mapToItem(null, r.x + " + QString::number(dx) + ", r.y + r.height / 2))(" + rect + ")").toPointF();
                QTest::mouseClick(window, Qt::LeftButton, keys, at.toPoint());
                QTest::qWait(QGuiApplication::styleHints()->mouseDoubleClickInterval() + 20);
            };
            click(0, true);
            QCOMPARE(picked(), QString("Box/apple.txt/bread.txt"));
            click(2, true, 40, Qt::ControlModifier);
            QCOMPARE(picked(), QString("Box/apple.txt/bread.txt/tea.txt"));
            click(3, false);
            QCOMPARE(picked(), QString("iris.txt"));
            // Down: the next heading; ← folds it, → unfolds it; on to its file.
            QTest::keyClick(window, Qt::Key_Down);
            QCOMPARE(picked(), QString());
            QTest::keyClick(window, Qt::Key_Left);
            QVERIFY(eval("folder.layout.folded(4)").toBool());
            QTest::keyClick(window, Qt::Key_Right);
            QVERIFY(!eval("folder.layout.folded(4)").toBool());
            QTest::keyClick(window, Qt::Key_Down);
            QCOMPARE(picked(), QString("tea.txt"));
            // Shift goes over a heading.
            QTest::keyClick(window, Qt::Key_Up);
            QTest::keyClick(window, Qt::Key_Up);
            QTest::keyClick(window, Qt::Key_Down, Qt::ShiftModifier);
            QCOMPARE(picked(), QString("iris.txt/tea.txt"));
            click(0, true, 14); // its arrow
            QVERIFY(eval("folder.layout.folded(0)").toBool());
            click(0, true, 14);
            QVERIFY(!eval("folder.layout.folded(0)").toBool());
        }
        eval("folder.groupKey = ''");
        QTRY_VERIFY(eval("folderView.activeView.itemAtIndex(1) !== null").toBool());
        qInstallMessageHandler(previous);
        const QStringList qml = warnings.filter("qrc:/");
        QVERIFY2(qml.isEmpty(), qPrintable(qml.join("\n")));
    }

    // A path on a network drive, as people write it, and back.
    void networkAddresses()
    {
        const QByteArray runtime = qgetenv("XDG_RUNTIME_DIR");
        qputenv("XDG_RUNTIME_DIR", "/run/user/7");
        const auto back = qScopeGuard([&] { qputenv("XDG_RUNTIME_DIR", runtime); });
        const QString in = "/run/user/7/gvfs/";
        const QList<std::pair<QString, QString>> both{
            {in + "sftp:host=home/home/bob", "sftp://home/home/bob"},
            {in + "sftp:host=home", "sftp://home/"},
            {in + "sftp:host=box.example,user=bob,port=2222/srv/a b%c#d?.txt", "sftp://bob@box.example:2222/srv/a%20b%25c%23d%3F.txt"},
            {in + QStringLiteral("sftp:host=home/Übersicht/é.txt"), QStringLiteral("sftp://home/Übersicht/é.txt")},
            {in + "sftp:host=%5Bfe80::1%5D/x", "sftp://[fe80::1]/x"},
            {in + "ftp:host=10.0.0.2,user=eve/pub", "ftp://eve@10.0.0.2/pub"},
            {in + "ftpis:host=f,port=990/x", "ftpis://f/x"},
            {in + "smb-share:server=nas,share=my%20music/Albums", "smb://nas/my%20music/Albums"},
        };
        for (const auto &[path, address] : both) {
            QCOMPARE(Remote::addressOf(path), address);
            QCOMPARE(Remote::pathOf(address, path), path);
        }
        // What is on a disk stays as it is.
        QCOMPARE(Remote::addressOf("/home/bob/a b"), QString("/home/bob/a b"));
        const QString home = in + "sftp:host=home", bob = in + "sftp:host=home,user=bob";
        QCOMPARE(Remote::pathOf("SFTP://HOME/srv/../etc/", home), home + "/etc");
        QCOMPARE(Remote::pathOf("sftp://home", home), home);
        QCOMPARE(Remote::pathOf("sftp://home:22/x", home), home + "/x");
        QCOMPARE(Remote::pathOf("sftp://home/x", bob), bob + "/x");
        QCOMPARE(Remote::pathOf("sftp://bob:secret@home/x", bob), bob + "/x");
        for (const QString other : {"sftp://eve@home/x", "sftp://home:23/x", "sftp://away/x", "ftp://home/x", "sftp:///x", "home:/x", "/x", ""})
            QCOMPARE(Remote::pathOf(other, bob), QString());
        QCOMPARE(Remote::pathOf("smb://nas/other/x", in + "smb-share:server=nas,share=media"), QString());

        const auto versions = [](const QStringList &paths) {
            QStringList out;
            for (const QVariant &v : Remote::versionsOf(paths))
                out << v.toMap().value("id").toString() + "|" + v.toMap().value("text").toString();
            return out;
        };
        QCOMPARE(versions({home + "/srv/it's here.txt"}),
                 QStringList({"address|sftp://home/srv/it's%20here.txt", "scp|'home:/srv/it'\\''s here.txt'", "server|/srv/it's here.txt",
                              "local|\"" + home + "/srv/it's here.txt\""}));
        QCOMPARE(versions({home + "/a", home + "/b"}).first(), QString("address|sftp://home/a\nsftp://home/b"));
        QCOMPARE(versions({home + "/a", home + "/b"}).at(1), QString("scp|home:/a\nhome:/b"));
        // scp is told a port another way, and FTP isn't its business.
        QCOMPARE(versions({in + "sftp:host=home,port=2222/a"}).size(), 3);
        QCOMPARE(versions({in + "ftp:host=home/a"}).size(), 3);
        QCOMPARE(versions({"/home/bob/a b"}), QStringList({"path|\"/home/bob/a b\""}));
    }

    // Icons' paths, as SVG has them.
    void iconPaths()
    {
        const auto box = [](const char *d) {
            const QRectF r = IconItem::parse(d).boundingRect();
            return QString("%1 %2 %3 %4").arg(r.left(), 0, 'f', 2).arg(r.top(), 0, 'f', 2).arg(r.right(), 0, 'f', 2).arg(r.bottom(), 0, 'f', 2);
        };
        QCOMPARE(box("M5 12.5l4.5 4.5L19 7.5"), QString("5.00 7.50 19.00 17.00"));
        QCOMPARE(box("M4,4 h16 v-2 H2 V8 z"), QString("2.00 2.00 20.00 8.00"));
        // Points after the first are lines, and numbers need nothing between them.
        QCOMPARE(box("M0 0 10 0 10-5.5.5"), QString("0.00 -5.50 10.00 0.00"));
        QCOMPARE(box("m3 3 2 0m1 1.5.5 0"), QString("3.00 3.00 6.50 4.50"));
        // Circles of two arcs, a quarter, and one whose flags run into the rest.
        QCOMPARE(box("M12 3a9 9 0 1 1 0 18a9 9 0 1 1 0-18z"), QString("3.00 3.00 21.00 21.00"));
        QCOMPARE(box("M4 3h16a1 1 0 0 1 1 1v7"), QString("4.00 3.00 21.00 11.00"));
        QCOMPARE(box("M12 3a9 9 0 110 18"), QString("12.00 3.00 21.00 21.00"));
        // One too small for the way is made as large as it must be.
        QCOMPARE(box("M0 0A1 1 0 0 1 10 0"), QString("0.00 -5.00 10.00 0.00"));
        QCOMPARE(box("M0 0C0 4 4 4 4 0S8-4 8 0"), QString("0.00 -3.00 8.00 3.00"));
        // Nonsense ends it, and draws nothing.
        QCOMPARE(box("M1 1L5 5 L7"), QString("1.00 1.00 5.00 5.00"));
        QVERIFY(IconItem::parse("").isEmpty());
        QVERIFY(IconItem::parse("nonsense").isEmpty());
        QVERIFY(IconItem::parse("M1 1zz 5").length() == 0);

        IconItem icon;
        icon.setSize_(16);
        QCOMPARE(icon.implicitWidth(), 16.0);
        icon.setProperty("path", "M0 12h24");
        icon.setProperty("color", QColor(Qt::red));
        QCOMPARE(icon.duoColor().alpha(), 77); // (30%)
        const QImage drawn = icon.picture(2);
        QCOMPARE(drawn.width(), 32 + 2 * 3);
        QCOMPARE(drawn.pixelColor(19, 19).rgb(), QColor(Qt::red).rgb());
        QCOMPARE(qAlpha(drawn.pixel(19, 5)), 0);
    }

    // What is said between a window and its title bar, whatever is in it.
    void titleBarTabs()
    {
        const QStringList said{"tabs", "3", "a\tb\\t\nc\\", "", QStringLiteral("Übersicht 📁"), "\\n"};
        const QByteArray line = TitleTabs::line(said);
        QCOMPARE(line.count('\n'), 1);
        QCOMPARE(line.count('\t'), said.size() - 1);
        QCOMPARE(TitleTabs::fields(line), said);

        QTemporaryDir dir;
        const QString path = dir.filePath("tabs.sock");
        QVERIFY(!TitleTabs(path).available());
        QLocalServer server;
        QVERIFY(server.listen(path));
        TitleTabs tabs(path);
        QVERIFY(tabs.available());
        QVERIFY(server.waitForNewConnection(1000));
        QLocalSocket *plugin = server.nextPendingConnection();
        plugin->write("hello\t1\t0\n"); // title bars without tabs
        QTRY_VERIFY(!tabs.available());
        plugin->write("hello\t1\t1\n");
        QTRY_VERIFY(tabs.available());
        plugin->disconnectFromServer();
        QTRY_VERIFY(!tabs.available());
        QTRY_VERIFY_WITH_TIMEOUT(tabs.available(), 3000);
    }
};

QTEST_MAIN(FileExplorerTests)
#include "file-explorer_tests.moc"
