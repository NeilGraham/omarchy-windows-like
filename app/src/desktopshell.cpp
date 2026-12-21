#include "desktopshell.h"
#include "hyprfocus.h"

#include <LayerShellQt/Window>
#include <QCoreApplication>
#include <QDir>
#include <QEvent>
#include <QGuiApplication>
#include <QLocalSocket>
#include <QMouseEvent>
#include <QPointer>
#include <QProcess>
#include <QQuickWindow>
#include <QScreen>
#include <QStandardPaths>
#include <QTimer>

DesktopShell::DesktopShell(const QString &folder, QObject *parent)
    : QObject(parent), m_folder(folder.isEmpty() ? desktopFolder() : folder) {
    for (QScreen *screen : QGuiApplication::screens())
        m_screens.append(screen->name());
    m_primary = QGuiApplication::primaryScreen() ? QGuiApplication::primaryScreen()->name() : QString();
    connect(qApp, &QGuiApplication::screenAdded, this, &DesktopShell::screensMayHaveChanged);
    connect(qApp, &QGuiApplication::screenRemoved, this, &DesktopShell::screensMayHaveChanged);
    connect(qApp, &QGuiApplication::primaryScreenChanged, this, &DesktopShell::screensMayHaveChanged);
    watchActiveWindow();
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
    m_keyboards.insert(window, {});
    window->installEventFilter(this);
    connect(window, &QObject::destroyed, this, [this, window] { m_keyboards.remove(window); });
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
    // The keys once the desktop is clicked (rename, Delete, Ctrl + C): ask().
    layer->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityNone);
    layer->setActivateOnShow(false);
    return true;
}

bool DesktopShell::eventFilter(QObject *watched, QEvent *event) {
    const auto type = event->type();
    if (type == QEvent::MouseButtonPress || type == QEvent::Enter || type == QEvent::Leave) {
        auto *window = qobject_cast<QQuickWindow *>(watched);
        if (window && m_keyboards.contains(window)) {
            m_keyboards[window].inside = type != QEvent::Leave;
            // Not as a menu opens: asking then has Hyprland close it at once
            // (and a menu has the keyboard by itself).
            const bool menu = type == QEvent::MouseButtonPress && static_cast<QMouseEvent *>(event)->button() == Qt::RightButton;
            if (menu)
                m_keyboards[window].after = true;
            else if (type == QEvent::MouseButtonPress)
                prepare(window);
            else if (type == QEvent::Leave)
                letGoSoon(window);
        }
    }
    // With the button up again: asked for with it down, Hyprland lets go of
    // the button for the desktop, and no icon could be dragged.
    if (type == QEvent::MouseButtonRelease && static_cast<QMouseEvent *>(event)->button() == Qt::LeftButton) {
        auto *window = qobject_cast<QQuickWindow *>(watched);
        if (window && m_keyboards.value(window).inside)
            ask(window, true);
    }
    return QObject::eventFilter(watched, event);
}

// The button is down: a click, or a drag, which wants the keys too (Ctrl to
// copy, Esc to stop) but never comes to a release here. On demand, Hyprland
// gives them with the pointer's next move.
void DesktopShell::prepare(QQuickWindow *window) {
    if (m_keyboards[window].held || m_keyboards[window].ready)
        return;
    m_keyboards[window].ready = true;
    if (LayerShellQt::Window *layer = LayerShellQt::Window::get(window)) {
        layer->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityOnDemand);
        window->update();
    }
}

void DesktopShell::ask(QQuickWindow *window, bool held) {
    if (!m_keyboards.contains(window) || (m_keyboards[window].held == held && !(m_keyboards[window].ready && !held)))
        return;
    m_keyboards[window].ready = false;
    m_keyboards[window].held = held;
    if (LayerShellQt::Window *layer = LayerShellQt::Window::get(window)) {
        // Hyprland gives an on-demand layer the keyboard with the pointer's
        // next move, an exclusive one at once: exclusive for a moment.
        layer->setKeyboardInteractivity(held ? LayerShellQt::Window::KeyboardInteractivityExclusive
                                             : LayerShellQt::Window::KeyboardInteractivityNone);
        // Sent with the next frame: draw one.
        window->update();
        if (held)
            QTimer::singleShot(80, this, [this, window] {
                LayerShellQt::Window *layer = m_keyboards.value(window).held ? LayerShellQt::Window::get(window) : nullptr;
                if (!layer)
                    return;
                layer->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityOnDemand);
                window->update();
            });
    }
}

// A moment later, as a menu closing sends the pointer back to the desktop
// just after.
void DesktopShell::letGoSoon(QQuickWindow *window) {
    QTimer::singleShot(150, this, [this, window] {
        const auto now = m_keyboards.value(window);
        if (now.busy || !m_keyboards.contains(window))
            return;
        m_keyboards[window].after = false;
        if ((now.held || now.ready) && !now.inside)
            ask(window, false);
        else if (now.after && now.inside)
            ask(window, true);
    });
}

// After the menu it was chosen from has closed, if one was: that has
// Hyprland give the keyboard to the window used last.
void DesktopShell::takeKeyboard(QQuickWindow *window) {
    const bool menu = m_keyboards.value(window).after || m_menuClosing;
    QTimer::singleShot(menu ? 200 : 0, this, [this, window, menu] {
        if (!m_keyboards.value(window).busy)
            return;
        m_keyboards[window].after = false;
        // Anew, had it been held: it went with the menu.
        if (menu)
            ask(window, false);
        ask(window, true);
    });
}

void DesktopShell::menuClosed() {
    m_menuClosing = true;
    QTimer::singleShot(150, this, [this] { m_menuClosing = false; });
}

void DesktopShell::setBusy(QQuickWindow *window, bool busy) {
    if (!m_keyboards.contains(window))
        return;
    m_keyboards[window].busy = busy;
    if (!busy)
        letGoSoon(window);
}

bool DesktopShell::letGo() {
    bool held = false;
    for (QQuickWindow *window : m_keyboards.keys()) {
        held = held || m_keyboards.value(window).held;
        m_keyboards[window].after = false;
        ask(window, false);
    }
    return held;
}

// Over the other layers on the bottom level: the newest is on top, so the
// windows are put up anew. (Moved to another level and back, Hyprland keeps
// them where they were in the order.)
void DesktopShell::raise() {
    for (QQuickWindow *window : m_keyboards.keys()) {
        ask(window, false);
        window->hide();
        window->show();
    }
}

// Hyprland's events: a window made the active one (a new one, one brought
// forward with the keys) has the keyboard, not the desktop clicked before.
void DesktopShell::watchActiveWindow() {
    const QString instance = qEnvironmentVariable("HYPRLAND_INSTANCE_SIGNATURE");
    const QString runtime = qEnvironmentVariable("XDG_RUNTIME_DIR");
    if (instance.isEmpty() || runtime.isEmpty())
        return;
    m_events = new QLocalSocket(this);
    connect(m_events, &QLocalSocket::readyRead, this, [this] {
        while (m_events->canReadLine()) {
            const QByteArray line = m_events->readLine().trimmed();
            // Omarchy's own layer for clicks, which comes with a video
            // wallpaper: on the same level, the newest on top.
            if (line == "openlayer>>omarchy-background")
                raise();
            // "activewindowv2>>" alone: no window is.
            // (Nor is one made active that a closing menu gives it back to.)
            if (line.startsWith("activewindowv2>>") && line.size() > 16 && !m_menuClosing && !m_dragging)
                letGo();
            // One that opens while a layer has the keyboard isn't given it:
            // done here, as it would have been without the desktop clicked.
            if (line.startsWith("openwindow>>") && letGo()) {
                const QString address = QString::fromLatin1(line.mid(12, line.indexOf(',') - 12));
                QTimer::singleShot(50, this, [address] {
                    QProcess::startDetached("hyprctl", {"eval", hyprFocusLua("address:0x" + address)});
                });
            }
        }
    });
    m_events->connectToServer(runtime + "/hypr/" + instance + "/.socket2.sock", QIODevice::ReadOnly);
}

void DesktopShell::showInfo(const QStringList &paths) {
    if (paths.isEmpty())
        return;
    letGo();
    QProcess::startDetached(QCoreApplication::applicationFilePath(), QStringList{"--info"} + paths);
}

void DesktopShell::run(const QStringList &command) {
    if (command.isEmpty())
        return;
    letGo();
    QStringList argv = command;
    if (!QStandardPaths::findExecutable("uwsm-app").isEmpty())
        argv = QStringList{"uwsm-app", "--"} + argv;
    const QString program = argv.takeFirst();
    QProcess::startDetached(program, argv, QDir::homePath());
}
