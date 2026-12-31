// windows-like-settings — Settings, laid out like Windows 11's: the displays
// (arranged and set up on one page, as Windows does), and what omarchy-windows-like
// changes: the taskbar and Start, snapping, tabs, and more.
//
// This PC is in Files (Folio), as a view of this package's plugin there:
// `windows-like-settings --this-pc-json` prints the folders, drives and
// network locations with the space on each, for the plugin to list, and
// `windows-like-settings --this-pc` opens Files, where This PC is in the
// sidebar (Files doesn't start on a plugin's view yet; it is asked anyway).
//
// `windows-like-settings --task-manager` is Task Manager: what is running, as
// Windows groups it, and the processor, memory, disks, network and graphics
// cards over the last minute. Started again, it brings the one open forward.
//
// `windows-like-settings --file-explorer [folder]` is File Explorer, laid out
// like Windows 11's: Home (Quick access and recent files), This PC (every
// drive with the space used and free), folders in any view, Properties on one
// page, and Cut, Copy and Paste that Files understands too. Each is a window
// of its own; "this-pc" or "home" for the folder starts there.
//
// `windows-like-settings --info <file>…` is File Explorer's Get Info window for
// each, on its own; `--file-manager-service` is org.freedesktop.FileManager1;
// `--file-chooser-service` is the xdg-desktop-portal FileChooser backend
// (filechooser.h): every app's Open and Save As dialogs as File Explorer.
// `--file-chooser-demo open|save --screenshot <file.png>` shows one such
// dialog without D-Bus, for a look at it.
//
// `windows-like-settings --page <id> [--setting <title>]` opens Settings on that
// page, pointing at the setting (as the Start menu's search does); a
// Settings already open is handed the page instead. `--search-index [file]`
// writes what search finds on every page (config/settings-index.json);
// `--screenshot <file.png>` takes a picture of the window and quits.
// `windows-like-settings --page compatibility` opens Settings on that page;
// `--page compatibility/files/<program>` on what one Windows program created
// (Files' right-click menu opens it so).
//
// `windows-like-settings --desktop` is the desktop: the desktop folder's files
// as icons over the wallpaper, and its right-click menus (desktopshell.h).
//
// `windows-like-settings --run` is the Run box (Super + R; runbox.h).
//
// `windows-like-settings --setup-progress <file>` is the small window the
// runner shows while Windows is set up for a first run (see setup.h).

#include <QGuiApplication>
#include <QDir>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QTimer>
#include <cstdio>
#include <QDBusConnection>
#include <QIcon>
#include <QLocalServer>
#include <QLocalSocket>
#include <QLockFile>
#include <QProcess>
#include <QQmlApplicationEngine>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QSaveFile>
#include <QStandardPaths>
#include <QThread>
#include <QUrl>
#include <chrono>
#include <memory>
#include <thread>

#include <csignal>
#include <sys/socket.h>
#include <unistd.h>

#include "areas.h"
#include "backend.h"
#include "compat.h"
#include "desktopshell.h"
#include "drives.h"
#include "explorer.h"
#include "recyclebin.h"
#include "undohistory.h"
#include "filetransfer.h"
#include "foldertree.h"
#include "titletabs.h"
#include "networkdrives.h"
#include "remote.h"
#include "launcherprogress.h"
#include "filechooser.h"
#include "fileactions.h"
#include "popupplacer.h"
#include "filemanager.h"
#include "foldermodel.h"
#include "iconprovider.h"
#include "monitors.h"
#include "performance.h"
#include "processes.h"
#include "services.h"
#include "tmstartup.h"
#include "areas/apps/appsmodels.h"
#include "runbox.h"
#include "setup.h"
#include "shortcuts.h"
#include "systools.h"
#include "theme.h"
#include "translator.h"

// What This PC shows, as one line of JSON, as soon as the drives are read (or
// after a few seconds with whatever is known: Files gives a poll ten).
static int printThisPc(int argc, char *argv[]) {
    QCoreApplication app(argc, argv);
    app.setApplicationName("windows-like-settings");
    Drives::Tools tools = Drives::defaultTools();
    tools.watch = false;
    Drives drives(tools);
    bool printed = false;
    auto print = [&] {
        if (printed)
            return;
        printed = true;
        const QJsonObject all{{"folders", QJsonArray::fromVariantList(drives.folders())},
                              {"drives", QJsonArray::fromVariantList(drives.drives())},
                              {"network", QJsonArray::fromVariantList(drives.network())}};
        std::fputs(QJsonDocument(all).toJson(QJsonDocument::Compact).constData(), stdout);
        std::fputc('\n', stdout);
        std::fflush(stdout);
        app.quit();
    };
    QObject::connect(&drives, &Drives::changed, &app, print);
    QTimer::singleShot(5000, &app, print);
    return app.exec();
}

// org.freedesktop.FileManager1, started by D-Bus when an app asks to show a
// file in its folder (see filemanager.h); it leaves after a minute idle.
static int fileManagerService(int argc, char *argv[]) {
    QCoreApplication app(argc, argv);
    app.setApplicationName("windows-like-settings");
    const QString self = QCoreApplication::applicationFilePath();
    const bool uwsm = !QStandardPaths::findExecutable("uwsm-app").isEmpty();
    FileManagerService service(uwsm ? QStringList{"uwsm-app", "--", self} : QStringList{self});
    QObject::connect(&service, &FileManagerService::idle, &app, &QCoreApplication::quit);
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (!bus.registerObject("/org/freedesktop/FileManager1", &service, QDBusConnection::ExportAllSlots)
        || !bus.registerService("org.freedesktop.FileManager1")) {
        std::fputs("org.freedesktop.FileManager1 is taken, or there is no session bus\n", stderr);
        return 1;
    }
    return app.exec();
}

static QString argumentAfter(const QStringList &arguments, const QString &flag) {
    const qsizetype at = arguments.indexOf(flag);
    if (at < 0)
        return {};
    const QString value = arguments.value(at + 1);
    return value.startsWith("--") ? QString() : value;
}

// Whether a process has a window open, as Hyprland says (without Hyprland to
// ask, it is taken to).
static bool hasWindow(qint64 pid) {
    QProcess hyprctl;
    hyprctl.start("hyprctl", {"clients", "-j"});
    if (!hyprctl.waitForFinished(1500) || hyprctl.exitCode() != 0)
        return true;
    const QJsonDocument clients = QJsonDocument::fromJson(hyprctl.readAllStandardOutput());
    if (!clients.isArray())
        return true;
    for (const QJsonValue &client : clients.array())
        if (client.toObject().value("pid").toInteger() == pid)
            return true;
    return false;
}

// The one already running, when it has no window: started while the graphics
// memory was full, it goes on without one, and would keep every later start
// from opening. Given a few seconds (it may only just be starting), then
// ended; true when it is gone.
static bool endWindowless(qint64 pid) {
    if (pid <= 0 || pid == getpid())
        return false;
    for (int tries = 0; tries < 12; ++tries) {
        if (hasWindow(pid))
            return false;
        QThread::msleep(250);
    }
    kill(pid_t(pid), SIGTERM);
    for (int tries = 0; tries < 20; ++tries) {
        if (kill(pid_t(pid), 0) != 0)
            return true;
        QThread::msleep(100);
    }
    kill(pid_t(pid), SIGKILL);
    QThread::msleep(200);
    return true;
}

static QString settingsServerName() {
    return QString("windows-like-settings-%1").arg(getuid());
}

// Hands a page to the Settings already open; false when there is none.
static bool forwardToRunning(const QString &serverName, const QString &page, const QString &setting) {
    QLocalSocket socket;
    socket.connectToServer(serverName);
    if (!socket.waitForConnected(300))
        return false;
    ucred peer{};
    socklen_t size = sizeof(peer);
    if (getsockopt(int(socket.socketDescriptor()), SOL_SOCKET, SO_PEERCRED, &peer, &size) == 0 && endWindowless(peer.pid))
        return false;
    const QJsonObject ask{{"page", page}, {"setting", setting}};
    socket.write(QJsonDocument(ask).toJson(QJsonDocument::Compact) + "\n");
    socket.waitForBytesWritten(500);
    socket.waitForDisconnected(1000);
    return true;
}

// settings-index.json, built into the app from the plugin's config/.
static QVariantList loadSearchIndex() {
    QFile file(":/settings-index.json");
    if (!file.open(QIODevice::ReadOnly))
        return {};
    return QJsonDocument::fromJson(file.readAll()).array().toVariantList();
}

// --search-index [file]: every page made, and what search can find on each
// written as JSON (to stdout without a file). Fails when a page can't be made.
static int writeSearchIndex(QObject *root, const QString &path) {
    QVariant result;
    if (!QMetaObject::invokeMethod(root, "buildIndex", Q_RETURN_ARG(QVariant, result)) || result.toList().isEmpty()) {
        std::fputs("the index couldn't be built (see the warnings above)\n", stderr);
        return 1;
    }
    QVariant sources = root->property("sources");
    QVariant made = root->property("madeCount");
    const QJsonArray index = QJsonArray::fromVariantList(result.toList());
    const int expected = sources.toMap().size();
    if (made.toInt() != expected) {
        std::fprintf(stderr, "only %d of %d pages could be made\n", made.toInt(), expected);
        return 1;
    }
    const QByteArray json = QJsonDocument(index).toJson(QJsonDocument::Indented);
    if (path.isEmpty()) {
        std::fwrite(json.constData(), 1, json.size(), stdout);
        return 0;
    }
    QSaveFile out(path);
    if (!out.open(QIODevice::WriteOnly) || out.write(json) != json.size() || !out.commit()) {
        std::fprintf(stderr, "can't write %s\n", qPrintable(path));
        return 1;
    }
    return 0;
}

// --screenshot <file.png> [--size WxH] [--wait ms]: the window as it is
// after a wait, as a picture, then quits. For checking pages by eye with no
// compositor: QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software.
static int takeScreenshot(QGuiApplication &app, QObject *root, const QString &path, const QString &size, int waitMs) {
    auto *window = qobject_cast<QQuickWindow *>(root);
    if (!window)
        return 1;
    const QStringList wh = size.split('x');
    if (wh.size() == 2 && wh[0].toInt() > 0 && wh[1].toInt() > 0)
        window->resize(wh[0].toInt(), wh[1].toInt());
    int code = 1;
    QTimer::singleShot(waitMs > 0 ? waitMs : 2500, &app, [&] {
        code = window->grabWindow().save(path) ? 0 : 1;
        app.exit(code);
    });
    app.exec();
    return code;
}

int main(int argc, char *argv[]) {
    for (int i = 1; i < argc; ++i) {
        if (qstrcmp(argv[i], "--this-pc-json") == 0)
            return printThisPc(argc, argv);
        if (qstrcmp(argv[i], "--file-manager-service") == 0)
            return fileManagerService(argc, argv);
    }

    // The portal starts the file dialogs' service and waits for it, answering
    // nobody meanwhile. Qt's platform themes ask the portal things as the app
    // starts, so each would wait for the other until the portal gave up (25 s)
    // and had no file dialogs at all. The dialog has its own theme: no other.
    for (int i = 1; i < argc; ++i)
        if (qstrcmp(argv[i], "--file-chooser-service") == 0)
            qputenv("QT_QPA_PLATFORMTHEME", "none");

    // Hover on buttons, menus and the rest, as on Windows. Qt turns it on only
    // where the platform theme asks for it, and Omarchy's (qtengine) doesn't:
    // without this nothing would light up under the pointer.
    if (qEnvironmentVariableIsEmpty("QT_QUICK_CONTROLS_HOVER_ENABLED"))
        qputenv("QT_QUICK_CONTROLS_HOVER_ENABLED", "1");

    QGuiApplication app(argc, argv);
    app.setApplicationName("windows-like-settings");
    app.setApplicationVersion("0.4.0");

    // This PC is a view in Files: its launcher entry, and anything that still
    // asks for it here, opens Files there.
    if (app.arguments().contains("--this-pc")) {
        const bool uwsm = !QStandardPaths::findExecutable("uwsm-app").isEmpty();
        // File Explorer's own This PC while it is the one that opens folders.
        if (FileManagerService::fileManager() == "explorer") {
            const QString self = QCoreApplication::applicationFilePath();
            QProcess::startDetached(uwsm ? "uwsm-app" : self, uwsm ? QStringList{"--", self, "--file-explorer", "this-pc"}
                                                                   : QStringList{"--file-explorer", "this-pc"});
            return 0;
        }
        if (!QStandardPaths::findExecutable("folio").isEmpty())
            QProcess::startDetached(uwsm ? "uwsm-app" : "folio",
                                    uwsm ? QStringList{"--", "folio", "plugin:windows-like"} : QStringList{"plugin:windows-like"});
        else
            QProcess::startDetached("xdg-open", {QDir::homePath()});
        return 0;
    }

    // Matches the window to windows-like-settings.desktop (or
    // windows-like-task-manager.desktop), so the compositor (Wayland app_id),
    // the taskbar and the launcher tell the two apart and pick up their icons.
    const bool taskManager = app.arguments().contains("--task-manager");
    const bool desktopMode = app.arguments().contains("--desktop");
    // The Run box's only window is Browse's: a file dialog, floating as they do.
    const bool runMode = app.arguments().contains("--run");
    const bool fileChooser = app.arguments().contains("--file-chooser-service") || app.arguments().contains("--file-chooser-demo");
    // Get Info on its own (what an app's "Properties" asks for) is File Explorer's too.
    const qsizetype infoFor = app.arguments().indexOf("--info");
    const qsizetype fileExplorer = infoFor >= 0 ? infoFor : app.arguments().indexOf("--file-explorer");
    const QString id = desktopMode ? "windows-like-desktop"
                     : taskManager ? "windows-like-task-manager"
                     : fileChooser || runMode ? "windows-like-file-chooser"
                     : fileExplorer >= 0 ? "windows-like-file-explorer"
                     : "windows-like-settings";
    app.setDesktopFileName(id);
    app.setWindowIcon(QIcon::fromTheme(fileChooser ? "windows-like-file-explorer" : id));

    // One Task Manager, as on Windows: Ctrl + Shift + Esc with it open brings
    // it forward (Hyprland is asked; a Wayland window can't raise itself).
    QString runtime = QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation);
    QLockFile only((runtime.isEmpty() ? QDir::tempPath() : runtime) + "/windows-like-task-manager.lock");
    only.setStaleLockTime(0);
    const bool taskManagerShot = taskManager && app.arguments().contains("--screenshot");
    qint64 running = 0;
    QString host, name;
    if (taskManager && !taskManagerShot && !only.tryLock()
        && !(only.getLockInfo(&running, &host, &name) && endWindowless(running) && only.tryLock(1000))) {
        QProcess::startDetached("hyprctl", {"eval", Processes::focusLua("class:^windows-like-task-manager$")});
        return 0;
    }

    QQuickStyle::setStyle("Material");
    // Dense, as Windows' own apps are: shorter menus, rows, drop-downs and buttons.
    if (qEnvironmentVariableIsEmpty("QT_QUICK_CONTROLS_MATERIAL_VARIANT"))
        qputenv("QT_QUICK_CONTROLS_MATERIAL_VARIANT", "Dense");

    // Installed before anything is translated, and every qsTr() binding is
    // re-evaluated when the Omarchy language changes.
    Translator translator;
    app.installTranslator(&translator);

    Theme theme;
    // Each window gets only what it uses.
    std::unique_ptr<Backend> backend;
    std::unique_ptr<Monitors> monitors;
    std::unique_ptr<Compat> compat;
    std::unique_ptr<SetupProgress> setup;
    std::unique_ptr<Processes> processes;
    std::unique_ptr<Performance> performance;
    std::unique_ptr<Services> services;
    std::unique_ptr<StartupApps> startupApps;
    std::unique_ptr<TmStartup> startup;
    std::unique_ptr<Drives> drives;
    std::unique_ptr<NetworkDrives> networkDrives;
    std::unique_ptr<FolderTree> folderTree;
    std::unique_ptr<TitleTabs> titleTabs;
    std::unique_ptr<Explorer> explorer;
    std::unique_ptr<FolderModel> folder;
    std::unique_ptr<RecycleBin> recycleBin;
    std::unique_ptr<UndoHistory> undoHistory;
    std::unique_ptr<LauncherProgress> launcherProgress;
    std::unique_ptr<FileTransfer> fileTransfer;
    std::unique_ptr<SystemTools> tools;
    std::unique_ptr<QLocalServer> server;
    std::unique_ptr<DesktopShell> desktopShell;
    std::unique_ptr<RunBox> runBox;
    std::unique_ptr<QLockFile> desktopLock;
    const qsizetype setupFile = app.arguments().indexOf("--setup-progress");

    QQmlApplicationEngine engine;
    QObject::connect(&translator, &Translator::changed, &engine, &QQmlEngine::retranslate);
    engine.rootContext()->setContextProperty("translator", &translator);
    engine.rootContext()->setContextProperty("theme", &theme);
    // File Explorer's right-click menus (Open with, Compress to, Pin to Start,
    // Open with Code, …), and Settings' File Explorer page for them.
    FileActions fileActions;
    engine.rootContext()->setContextProperty("fileActions", &fileActions);
    // The Create Shortcut wizard's Browse: File Explorer's Open dialog, in this
    // process, over the wizard's window.
    fileActions.shortcuts()->setBrowser([&engine](QWindow *over, const QVariantMap &options, std::function<void(const QString &)> done) {
        auto *request = new ChooserRequest("windows-like-shortcut", options, &engine);
        QObject::connect(request, &ChooserRequest::finished, request, [request, done](uint response) {
            done(response == 0 ? request->chosenPaths().value(0) : QString());
            request->deleteLater();
        });
        // It goes with the window it was asked from.
        if (over)
            QObject::connect(over, &QWindow::visibleChanged, request, [request](bool visible) {
                if (!visible)
                    request->cancel();
            });
        request->openWindow(&engine, true, over);
    });
    // Menus in windows of their own open where asked, on Wayland too.
    PopupPlacer popups;
    engine.rootContext()->setContextProperty("popups", &popups);
    // Apps' icons by name, for those menus and Task Manager.
    engine.addImageProvider("icon", new IconProvider);
    if (desktopMode) {
        // The desktop: one for the session, its windows on the bottom layer.
        desktopLock = std::make_unique<QLockFile>((runtime.isEmpty() ? QDir::tempPath() : runtime) + "/windows-like-desktop.lock");
        desktopLock->setStaleLockTime(0);
        if (!desktopLock->tryLock())
            return 0;
        app.setQuitOnLastWindowClosed(false);
        desktopShell = std::make_unique<DesktopShell>();
        drives = std::make_unique<Drives>();
        explorer = std::make_unique<Explorer>();
        folder = std::make_unique<FolderModel>();
        folder->setPath(desktopShell->folder());
        folder->setShowExtensions(explorer->setting("view/showExtensions", true).toBool());
        engine.rootContext()->setContextProperty("desktop", desktopShell.get());
        engine.rootContext()->setContextProperty("drives", drives.get());
        engine.rootContext()->setContextProperty("explorer", explorer.get());
        engine.rootContext()->setContextProperty("folder", folder.get());
        recycleBin = std::make_unique<RecycleBin>();
        undoHistory = std::make_unique<UndoHistory>(explorer.get(), recycleBin.get());
        launcherProgress = std::make_unique<LauncherProgress>(explorer.get());
        QObject::connect(drives.get(), &Drives::changed, recycleBin.get(), &RecycleBin::refresh);
        engine.rootContext()->setContextProperty("recycleBin", recycleBin.get());
        engine.rootContext()->setContextProperty("undoHistory", undoHistory.get());
        QObject::connect(explorer.get(), &Explorer::launched, desktopShell.get(), &DesktopShell::letGo);
        QObject::connect(&fileActions, &FileActions::launched, desktopShell.get(), &DesktopShell::letGo);
        fileTransfer = std::make_unique<FileTransfer>(explorer.get(), &fileActions, &engine);
        engine.load(QUrl("qrc:/Desktop.qml"));
        // The windows go first, while what their menus read is still there.
        QObject::connect(&app, &QCoreApplication::aboutToQuit, &engine, [&engine] {
            qDeleteAll(engine.rootObjects());
        });
    } else if (runMode) {
        // One box: Super + R again gives the one open the keyboard.
        const QString name = QString("windows-like-run-%1").arg(getuid());
        QLocalSocket other;
        other.connectToServer(name);
        if (other.waitForConnected(200))
            return 0;
        QLocalServer::removeServer(name);
        server = std::make_unique<QLocalServer>();
        server->setSocketOptions(QLocalServer::UserAccessOption);
        server->listen(name);
        app.setQuitOnLastWindowClosed(false);
        explorer = std::make_unique<Explorer>();
        runBox = std::make_unique<RunBox>(&fileActions);
        QObject::connect(server.get(), &QLocalServer::newConnection, runBox.get(), [&server, &runBox] {
            while (QLocalSocket *socket = server->nextPendingConnection())
                socket->deleteLater();
            emit runBox->askedAgain();
        });
        engine.rootContext()->setContextProperty("explorer", explorer.get());
        engine.rootContext()->setContextProperty("runBox", runBox.get());
        engine.load(QUrl("qrc:/RunBox.qml"));
        // The window goes first, while what it reads is still there.
        QObject::connect(&app, &QCoreApplication::aboutToQuit, &engine, [&engine] {
            qDeleteAll(engine.rootObjects());
        });
    } else if (fileChooser) {
        // File dialogs: one File Explorer window for each request, with a
        // folder of its own; the process stays while any is open, and a
        // minute after.
        app.setQuitOnLastWindowClosed(false);
        drives = std::make_unique<Drives>();
        explorer = std::make_unique<Explorer>();
        engine.rootContext()->setContextProperty("drives", drives.get());
        engine.rootContext()->setContextProperty("explorer", explorer.get());
        // Tests answer the dialog without a person: what to type in the
        // name box and accept (OWL_FILE_CHOOSER_TEST).
        const QString testAnswer = qEnvironmentVariable("OWL_FILE_CHOOSER_TEST");
        QObject *lastWindow = nullptr;
        auto open = [&engine, testAnswer, &lastWindow](ChooserRequest *request) {
            QObject *window = request->openWindow(&engine, false);
            if (!window)
                return;
            lastWindow = window;
            if (!testAnswer.isNull())
                QTimer::singleShot(700, window, [window, testAnswer] {
                    QMetaObject::invokeMethod(window, "testChoose", Q_ARG(QVariant, testAnswer));
                });
        };
        if (app.arguments().contains("--file-chooser-demo")) {
            const QString kind = argumentAfter(app.arguments(), "--file-chooser-demo");
            const QString method = kind == "save" ? "SaveFile" : kind == "folder" ? "OpenFile" : "OpenFile";
            FileChooserService::registerTypes();
            QVariantMap options{{"current_name", kind == "save" ? "Report.pdf" : ""}};
            if (kind == "folder")
                options["directory"] = true;
            PortalFilters filters{{"PDF documents", {{0, "*.pdf"}}}, {"Pictures", {{1, "image/*"}}}, {"All files", {{0, "*"}}}};
            options["filters"] = QVariant::fromValue(filters);
            options["choices"] = QVariant::fromValue(PortalChoices{{"encoding", "Encoding", {{"utf8", "Unicode (UTF-8)"}, {"latin1", "Western"}}, "utf8"},
                                                                   {"readonly", "Open read-only", {}, "false"}});
            auto *request = new ChooserRequest("demo", FileChooserService::parseOptions(method, kind == "save" ? "Save As" : "Open", options), &app);
            open(request);
            if (!lastWindow)
                return 1;
            const int code = takeScreenshot(app, lastWindow, argumentAfter(app.arguments(), "--screenshot"),
                                            argumentAfter(app.arguments(), "--size"), argumentAfter(app.arguments(), "--wait").toInt());
            // Gone while the app still is, so nothing of theirs outlives it.
            delete lastWindow;
            delete request;
            return code;
        }
        auto *service = new FileChooserService(open, &app);
        QObject::connect(service, &FileChooserService::idle, &app, &QCoreApplication::quit);
        QDBusConnection bus = QDBusConnection::sessionBus();
        if (!bus.registerObject("/org/freedesktop/portal/desktop", service, QDBusConnection::ExportAllSlots)
            || !bus.registerService("org.freedesktop.impl.portal.desktop.windowslike")) {
            std::fputs("org.freedesktop.impl.portal.desktop.windowslike is taken, or there is no session bus\n", stderr);
            return 1;
        }
        return app.exec();
    } else if (setupFile >= 0) {
        setup = std::make_unique<SetupProgress>(app.arguments().value(setupFile + 1));
        engine.rootContext()->setContextProperty("setup", setup.get());
        engine.load(QUrl("qrc:/SetupProgress.qml"));
    } else if (fileExplorer >= 0) {
        drives = std::make_unique<Drives>();
        explorer = std::make_unique<Explorer>();
        folder = std::make_unique<FolderModel>();
        // A folder, a file:// address, or where to start: home (the default), this-pc or recycle-bin.
        QString start = app.arguments().value(fileExplorer + 1);
        if (start.startsWith("file:"))
            start = QUrl(start).toLocalFile();
        else if (start.startsWith("--"))
            start.clear();
        engine.rootContext()->setContextProperty("drives", drives.get());
        engine.rootContext()->setContextProperty("explorer", explorer.get());
        engine.rootContext()->setContextProperty("folder", folder.get());
        engine.rootContext()->setContextProperty("startLocation", start);
        if (infoFor >= 0) {
            // A Get Info window for each item; the last one closed quits.
            for (QString path : app.arguments().mid(infoFor + 1)) {
                if (path.startsWith("file:"))
                    path = QUrl(path).toLocalFile();
                engine.setInitialProperties({{"path", QDir::cleanPath(QDir(QDir::currentPath()).absoluteFilePath(path))}});
                engine.load(QUrl("qrc:/FeInfo.qml"));
            }
        } else {
            recycleBin = std::make_unique<RecycleBin>();
            undoHistory = std::make_unique<UndoHistory>(explorer.get(), recycleBin.get());
            launcherProgress = std::make_unique<LauncherProgress>(explorer.get());
            titleTabs = std::make_unique<TitleTabs>();
            engine.rootContext()->setContextProperty("titleTabs", titleTabs.get());
            QObject::connect(drives.get(), &Drives::changed, recycleBin.get(), &RecycleBin::refresh);
            engine.rootContext()->setContextProperty("recycleBin", recycleBin.get());
            engine.rootContext()->setContextProperty("undoHistory", undoHistory.get());
            fileTransfer = std::make_unique<FileTransfer>(explorer.get(), &fileActions, &engine);
            // Network drives kept in This PC, and the tree at the left.
            networkDrives = std::make_unique<NetworkDrives>();
            drives->setPlaces([&networkDrives](const QVariantList &network) { return networkDrives->merge(network); });
            QObject::connect(networkDrives.get(), &NetworkDrives::changed, drives.get(), &Drives::refresh);
            drives->refresh();
            folderTree = std::make_unique<FolderTree>();
            engine.rootContext()->setContextProperty("networkDrives", networkDrives.get());
            engine.rootContext()->setContextProperty("folderTree", folderTree.get());
            engine.load(QUrl("qrc:/FileExplorer.qml"));
            if (!engine.rootObjects().isEmpty())
                fileTransfer->setOver(qobject_cast<QWindow *>(engine.rootObjects().first()));
        }
    } else if (taskManager) {
        processes = std::make_unique<Processes>();
        performance = std::make_unique<Performance>();
        services = std::make_unique<Services>();
        // Processes counts the processes and threads the CPU page shows.
        QObject::connect(processes.get(), &Processes::sampled, performance.get(), [&] {
            performance->setCounts(processes->processCount(), processes->threadCount());
        });
        performance->setCounts(processes->processCount(), processes->threadCount());
        // Performance tells Processes how busy the disks are, the network's
        // speed and the cards' names, for the percents and GPU engines.
        QObject::connect(performance.get(), &Performance::changed, processes.get(), [&] {
            processes->setDevices(performance->diskPercent(), performance->linkBits(), performance->gpuTitles());
        });
        processes->setDevices(performance->diskPercent(), performance->linkBits(), performance->gpuTitles());
        startupApps = std::make_unique<StartupApps>(false);
        startupApps->refresh();
        startup = std::make_unique<TmStartup>(startupApps.get(), processes.get());
        engine.rootContext()->setContextProperty("startup", startup.get());
        engine.rootContext()->setContextProperty("startPageId", argumentAfter(app.arguments(), "--page"));
        engine.rootContext()->setContextProperty("processes", processes.get());
        engine.rootContext()->setContextProperty("perf", performance.get());
        engine.rootContext()->setContextProperty("services", services.get());
        // Where the tables' columns are kept: their widths and which show.
        engine.rootContext()->setContextProperty(
            "columnsFile", QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + "/omarchy-windows-like/task-manager.ini");
        engine.load(QUrl("qrc:/TaskManager.qml"));
        if (engine.rootObjects().isEmpty())
            return 1;
        if (taskManagerShot)
            return takeScreenshot(app, engine.rootObjects().first(), argumentAfter(app.arguments(), "--screenshot"),
                                  argumentAfter(app.arguments(), "--size"), argumentAfter(app.arguments(), "--wait").toInt());
    } else {
        const QString startPage = argumentAfter(app.arguments(), "--page");
        const QString startSetting = argumentAfter(app.arguments(), "--setting");
        const QString indexOut = argumentAfter(app.arguments(), "--search-index");
        const QString screenshot = argumentAfter(app.arguments(), "--screenshot");
        const bool writingIndex = app.arguments().contains("--search-index");
        const bool dryRun = writingIndex || app.arguments().contains("--dry-run");
        const bool onlyOne = !writingIndex && screenshot.isEmpty();

        // One Settings, as on Windows: started again (the Start menu's search
        // opening a setting), it hands the page to the one open and leaves.
        const QString serverName = settingsServerName();
        if (onlyOne && forwardToRunning(serverName, startPage, startSetting))
            return 0;

        // The index is the same on every machine: the plugin's defaults, not
        // the settings of whoever writes it.
        backend = writingIndex ? std::make_unique<Backend>(QDir::tempPath() + "/windows-like-settings-index/none.json")
                               : std::make_unique<Backend>();
        monitors = std::make_unique<Monitors>();
        compat = std::make_unique<Compat>();
        tools = std::make_unique<SystemTools>(dryRun);
        // sys.chooseFile: File Explorer's Open / Save As dialog, in this
        // process, over the Settings window.
        tools->setChooser([&engine](const QVariantMap &options, std::function<void(const QStringList &, bool)> done) {
            auto *request = new ChooserRequest("windows-like-settings", options, &engine);
            QObject::connect(request, &ChooserRequest::finished, request, [request, done](uint response) {
                done(request->chosenPaths(), response == 0);
                request->deleteLater();
            });
            QWindow *parent = QGuiApplication::focusWindow();
            if (!parent && !QGuiApplication::topLevelWindows().isEmpty())
                parent = QGuiApplication::topLevelWindows().first();
            request->openWindow(&engine, true, parent);
        });
        tools->setEngine(&engine);
        engine.rootContext()->setContextProperty("backend", backend.get());
        engine.rootContext()->setContextProperty("monitors", monitors.get());
        engine.rootContext()->setContextProperty("compat", compat.get());
        engine.rootContext()->setContextProperty("sys", tools.get());
        engine.rootContext()->setContextProperty("startPage", startPage);
        engine.rootContext()->setContextProperty("startSetting", startSetting);
        engine.rootContext()->setContextProperty("screenshotMode", !screenshot.isEmpty() || writingIndex);
        // What search finds: written from every page by --search-index (and
        // not read while it is being written).
        engine.rootContext()->setContextProperty("searchIndex", writingIndex ? QVariantList() : loadSearchIndex());
        registerSystemArea(engine, dryRun);
        registerConnectArea(engine, dryRun);
        registerPersonalArea(engine, dryRun);
        registerAppsArea(engine, dryRun);
        engine.load(QUrl("qrc:/Main.qml"));
        if (engine.rootObjects().isEmpty())
            return 1;
        QObject *root = engine.rootObjects().first();

        if (writingIndex)
            return writeSearchIndex(root, indexOut);
        if (!screenshot.isEmpty())
            return takeScreenshot(app, root, screenshot, argumentAfter(app.arguments(), "--size"),
                                  argumentAfter(app.arguments(), "--wait").toInt());

        server = std::make_unique<QLocalServer>();
        QLocalServer::removeServer(serverName);
        server->setSocketOptions(QLocalServer::UserAccessOption);
        if (server->listen(serverName)) {
            QObject::connect(server.get(), &QLocalServer::newConnection, root, [&server, root] {
                while (QLocalSocket *socket = server->nextPendingConnection()) {
                    QObject::connect(socket, &QLocalSocket::disconnected, socket, &QObject::deleteLater);
                    QObject::connect(socket, &QLocalSocket::readyRead, root, [socket, root] {
                        if (!socket->canReadLine())
                            return;
                        const QJsonObject ask = QJsonDocument::fromJson(socket->readLine()).object();
                        QMetaObject::invokeMethod(root, "openFromOutside", Q_ARG(QVariant, ask.value("page").toString()),
                                                  Q_ARG(QVariant, ask.value("setting").toString()));
                        // A Wayland window can't raise itself: Hyprland is asked.
                        QProcess::startDetached("hyprctl", {"eval", Processes::focusLua("class:^windows-like-settings$")});
                        socket->disconnectFromServer();
                    });
                }
            });
        }
    }
    if (engine.rootObjects().isEmpty())
        return 1;

    // Its window goes before the engine it was made with.
    QObject::connect(&app, &QCoreApplication::aboutToQuit, &app, [&fileTransfer] { fileTransfer.reset(); });

    const int code = app.exec();
    // What still reads a network drive is waited for as everything here ends,
    // but not for a server that has gone silent: that has no end.
    std::thread([code] {
        do
            std::this_thread::sleep_for(std::chrono::seconds(3));
        while (!Remote::anySilent());
        ::_exit(code);
    }).detach();
    return code;
}
