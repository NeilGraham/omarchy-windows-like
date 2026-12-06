// windows-like-settings — Settings, laid out like Windows 11's: the displays
// (arranged and set up on one page, as Windows does), and what omarchy-windows-like
// changes: the taskbar and Start, snapping, tabs, and more.
//
// `windows-like-settings --this-pc` is This PC instead: folders, drives and
// network locations with the space on each, opened in Files.
//
// `windows-like-settings --task-manager` is Task Manager: what is running, as
// Windows groups it, and the processor, memory, disks, network and graphics
// cards over the last minute. Started again, it brings the one open forward.
//
// `windows-like-settings --page compatibility` opens Settings on that page;
// `--page compatibility/files/<program>` on what one Windows program created
// (Files' right-click menu opens it so).
//
// `windows-like-settings --setup-progress <file>` is the small window the
// runner shows while Windows is set up for a first run (see setup.h).

#include <QGuiApplication>
#include <QDir>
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
#include "iconprovider.h"
#include "monitors.h"
#include "performance.h"
#include "processes.h"
#include "services.h"
#include "setup.h"
#include "theme.h"
#include "translator.h"

int main(int argc, char *argv[]) {
    QGuiApplication app(argc, argv);
    app.setApplicationName("windows-like-settings");
    app.setApplicationVersion("0.2.0");

    // Matches the window to windows-like-settings.desktop (or
    // windows-like-this-pc.desktop), so the compositor (Wayland app_id), the
    // taskbar and the launcher tell the two apart and pick up their icons.
    const bool thisPc = app.arguments().contains("--this-pc");
    const bool taskManager = app.arguments().contains("--task-manager");
    const QString id = thisPc ? "windows-like-this-pc" : taskManager ? "windows-like-task-manager" : "windows-like-settings";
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

    // Installed before anything is translated, and every qsTr() binding is
    // re-evaluated when the Omarchy language changes.
    Translator translator;
    app.installTranslator(&translator);

    Theme theme;
    // Each window gets only what it uses.
    std::unique_ptr<Backend> backend;
    std::unique_ptr<Monitors> monitors;
    std::unique_ptr<Compat> compat;
    std::unique_ptr<Drives> drives;
    std::unique_ptr<SetupProgress> setup;
    std::unique_ptr<Processes> processes;
    std::unique_ptr<Performance> performance;
    std::unique_ptr<Services> services;
    const qsizetype setupFile = app.arguments().indexOf("--setup-progress");

    QQmlApplicationEngine engine;
    QObject::connect(&translator, &Translator::changed, &engine, &QQmlEngine::retranslate);
    engine.rootContext()->setContextProperty("translator", &translator);
    engine.rootContext()->setContextProperty("theme", &theme);
    if (setupFile >= 0) {
        setup = std::make_unique<SetupProgress>(app.arguments().value(setupFile + 1));
        engine.rootContext()->setContextProperty("setup", setup.get());
        engine.load(QUrl("qrc:/SetupProgress.qml"));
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
    } else if (thisPc) {
        drives = std::make_unique<Drives>();
        engine.rootContext()->setContextProperty("drives", drives.get());
        engine.load(QUrl("qrc:/ThisPC.qml"));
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
