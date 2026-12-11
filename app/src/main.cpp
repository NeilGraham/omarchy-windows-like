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
// each, on its own; `--file-manager-service` is org.freedesktop.FileManager1.
//
// `windows-like-settings --page compatibility` opens Settings on that page;
// `--page compatibility/files/<program>` on what one Windows program created
// (Files' right-click menu opens it so).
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
#include <QLockFile>
#include <QProcess>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickStyle>
#include <QStandardPaths>
#include <QUrl>
#include <memory>

#include "backend.h"
#include "compat.h"
#include "drives.h"
#include "explorer.h"
#include "filemanager.h"
#include "foldermodel.h"
#include "iconprovider.h"
#include "monitors.h"
#include "performance.h"
#include "processes.h"
#include "services.h"
#include "setup.h"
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

int main(int argc, char *argv[]) {
    for (int i = 1; i < argc; ++i) {
        if (qstrcmp(argv[i], "--this-pc-json") == 0)
            return printThisPc(argc, argv);
        if (qstrcmp(argv[i], "--file-manager-service") == 0)
            return fileManagerService(argc, argv);
    }

    QGuiApplication app(argc, argv);
    app.setApplicationName("windows-like-settings");
    app.setApplicationVersion("0.3.0");

    // This PC is a view in Files: its launcher entry, and anything that still
    // asks for it here, opens Files there.
    if (app.arguments().contains("--this-pc")) {
        const bool uwsm = !QStandardPaths::findExecutable("uwsm-app").isEmpty();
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
    // Get Info on its own (what an app's "Properties" asks for) is File Explorer's too.
    const qsizetype infoFor = app.arguments().indexOf("--info");
    const qsizetype fileExplorer = infoFor >= 0 ? infoFor : app.arguments().indexOf("--file-explorer");
    const QString id = taskManager ? "windows-like-task-manager"
                     : fileExplorer >= 0 ? "windows-like-file-explorer"
                     : "windows-like-settings";
    app.setDesktopFileName(id);
    app.setWindowIcon(QIcon::fromTheme(id));

    // One Task Manager, as on Windows: Ctrl + Shift + Esc with it open brings
    // it forward (Hyprland is asked; a Wayland window can't raise itself).
    QString runtime = QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation);
    QLockFile only((runtime.isEmpty() ? QDir::tempPath() : runtime) + "/windows-like-task-manager.lock");
    only.setStaleLockTime(0);
    if (taskManager && !only.tryLock()) {
        QProcess::startDetached("hyprctl", {"eval", Processes::focusLua("class:^windows-like-task-manager$")});
        return 0;
    }

    QQuickStyle::setStyle("Material");
    // File Explorer is dense, as Windows' is: shorter menus, rows and buttons.
    if (fileExplorer >= 0 && qEnvironmentVariableIsEmpty("QT_QUICK_CONTROLS_MATERIAL_VARIANT"))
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
    std::unique_ptr<Drives> drives;
    std::unique_ptr<Explorer> explorer;
    std::unique_ptr<FolderModel> folder;
    const qsizetype setupFile = app.arguments().indexOf("--setup-progress");

    QQmlApplicationEngine engine;
    QObject::connect(&translator, &Translator::changed, &engine, &QQmlEngine::retranslate);
    engine.rootContext()->setContextProperty("translator", &translator);
    engine.rootContext()->setContextProperty("theme", &theme);
    if (setupFile >= 0) {
        setup = std::make_unique<SetupProgress>(app.arguments().value(setupFile + 1));
        engine.rootContext()->setContextProperty("setup", setup.get());
        engine.load(QUrl("qrc:/SetupProgress.qml"));
    } else if (fileExplorer >= 0) {
        drives = std::make_unique<Drives>();
        explorer = std::make_unique<Explorer>();
        folder = std::make_unique<FolderModel>();
        // A folder, a file:// address, or where to start: home (the default) or this-pc.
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
            engine.load(QUrl("qrc:/FileExplorer.qml"));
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
        engine.addImageProvider("icon", new IconProvider);
        engine.rootContext()->setContextProperty("processes", processes.get());
        engine.rootContext()->setContextProperty("perf", performance.get());
        engine.rootContext()->setContextProperty("services", services.get());
        // Where the tables' columns are kept: their widths and which show.
        engine.rootContext()->setContextProperty(
            "columnsFile", QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + "/omarchy-windows-like/task-manager.ini");
        engine.load(QUrl("qrc:/TaskManager.qml"));
    } else {
        backend = std::make_unique<Backend>();
        monitors = std::make_unique<Monitors>();
        compat = std::make_unique<Compat>();
        const qsizetype page = app.arguments().indexOf("--page");
        engine.rootContext()->setContextProperty("backend", backend.get());
        engine.rootContext()->setContextProperty("monitors", monitors.get());
        engine.rootContext()->setContextProperty("compat", compat.get());
        engine.rootContext()->setContextProperty("startPage", page >= 0 ? app.arguments().value(page + 1) : QString());
        engine.load(QUrl("qrc:/Main.qml"));
    }
    if (engine.rootObjects().isEmpty())
        return 1;

    return app.exec();
}
