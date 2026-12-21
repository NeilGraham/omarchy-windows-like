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

#include "desktopshell.h"
#include "drives.h"
#include "explorer.h"
#include "filedrag.h"
#include "fileactions.h"
#include "iconprovider.h"
#include "popupplacer.h"
#include "filechooser.h"
#include "filemanager.h"
#include "foldergroups.h"
#include "foldermodel.h"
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
        QVERIFY(launcher.contains("Exec=xdg-open \"" + plan + "\""));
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
        eval("conflictDialog.answer('replace')");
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
};

QTEST_MAIN(FileExplorerTests)
#include "file-explorer_tests.moc"
