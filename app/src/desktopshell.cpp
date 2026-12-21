#include "desktopshell.h"

#include <LayerShellQt/Window>
#include <QCoreApplication>
#include <QDir>
#include <QGuiApplication>
#include <QProcess>
#include <QQuickWindow>
#include <QScreen>
#include <QStandardPaths>

DesktopShell::DesktopShell(const QString &folder, QObject *parent)
    : QObject(parent), m_folder(folder.isEmpty() ? desktopFolder() : folder) {
    for (QScreen *screen : QGuiApplication::screens())
        m_screens.append(screen->name());
    m_primary = QGuiApplication::primaryScreen() ? QGuiApplication::primaryScreen()->name() : QString();
    connect(qApp, &QGuiApplication::screenAdded, this, &DesktopShell::screensMayHaveChanged);
    connect(qApp, &QGuiApplication::screenRemoved, this, &DesktopShell::screensMayHaveChanged);
    connect(qApp, &QGuiApplication::primaryScreenChanged, this, &DesktopShell::screensMayHaveChanged);
}

void DesktopShell::screensMayHaveChanged() {
    QStringList names;
    for (QScreen *screen : QGuiApplication::screens())
        names.append(screen->name());
    const QString primary = QGuiApplication::primaryScreen() ? QGuiApplication::primaryScreen()->name() : QString();
    if (names == m_screens && primary == m_primary)
        return;
    m_screens = names;
    m_primary = primary;
    emit screensChanged();
}

QString DesktopShell::desktopFolder() {
    const QString home = QDir::homePath();
    QString folder = QDir::cleanPath(QStandardPaths::writableLocation(QStandardPaths::DesktopLocation));
    if (folder.isEmpty() || folder == QDir::cleanPath(home)) {
        folder = home + "/Desktop";
        QDir().mkpath(folder);
    }
    return folder;
}

QStringList DesktopShell::screens() const {
    return m_screens;
}

QString DesktopShell::primaryScreen() const {
    return m_primary;
}

bool DesktopShell::attach(QQuickWindow *window, const QString &screenName) {
    if (!window)
        return false;
    QScreen *on = nullptr;
    for (QScreen *screen : QGuiApplication::screens())
        if (screen->name() == screenName)
            on = screen;
    LayerShellQt::Window *layer = LayerShellQt::Window::get(window);
    if (!layer)
        return false;
    if (on) {
        window->setScreen(on);
        // The layer's own: the output the surface is made on.
        layer->setScreen(on);
        layer->setWantsToBeOnActiveScreen(false);
    }
    layer->setScope("windows-like-desktop");
    layer->setLayer(LayerShellQt::Window::LayerBottom);
    layer->setAnchors(LayerShellQt::Window::Anchors(LayerShellQt::Window::AnchorTop | LayerShellQt::Window::AnchorBottom
                                                    | LayerShellQt::Window::AnchorLeft | LayerShellQt::Window::AnchorRight));
    // Zero: within what the taskbar and other panels keep, not under them.
    layer->setExclusiveZone(0);
    // The keys while the desktop was clicked (rename, Delete, Ctrl + C).
    layer->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityOnDemand);
    layer->setActivateOnShow(false);
    return true;
}

void DesktopShell::showInfo(const QStringList &paths) {
    if (!paths.isEmpty())
        QProcess::startDetached(QCoreApplication::applicationFilePath(), QStringList{"--info"} + paths);
}

void DesktopShell::run(const QStringList &command) {
    if (command.isEmpty())
        return;
    QStringList argv = command;
    if (!QStandardPaths::findExecutable("uwsm-app").isEmpty())
        argv = QStringList{"uwsm-app", "--"} + argv;
    const QString program = argv.takeFirst();
    QProcess::startDetached(program, argv, QDir::homePath());
}
