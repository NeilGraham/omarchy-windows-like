#pragma once

#include <QHash>
#include <QObject>
#include <QStringList>

class QLocalSocket;
class QQuickWindow;

// The desktop, as Windows has it: the files in the desktop folder as icons
// over the wallpaper, under every window, with its right-click menus.
//
// A window on each screen, on the layer-shell's bottom layer (over the
// wallpaper, under the windows, taking clicks where no window is); the icons
// on the primary screen. `windows-like-settings --desktop` runs it; the
// plugin starts it with the shell, so it is always above the shell's own
// desktop layer and goes when the shell does.
class DesktopShell : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString folder READ folder CONSTANT)
    Q_PROPERTY(QStringList screens READ screens NOTIFY screensChanged)
    Q_PROPERTY(QString primaryScreen READ primaryScreen NOTIFY screensChanged)
    // Tests only (OWL_DESKTOP_DEMO): a menu to open by itself once the icons
    // are laid out, where nothing can click: "menu", "classic", "item", "new".
    Q_PROPERTY(QString demo READ demo CONSTANT)
    // An icon is being dragged: the keyboard stays, over the windows too.
    Q_PROPERTY(bool dragging MEMBER m_dragging)

public:
    // The desktop folder is desktopFolder() unless given (tests).
    explicit DesktopShell(const QString &folder = QString(), QObject *parent = nullptr);

    QString folder() const { return m_folder; }
    QString demo() const { return qEnvironmentVariable("OWL_DESKTOP_DEMO"); }
    QStringList screens() const;
    QString primaryScreen() const;

    // The desktop folder: XDG's, unless that is the home folder itself
    // (Omarchy's), which would put everything in it on the desktop: then
    // ~/Desktop, made if it isn't there.
    static QString desktopFolder();

    // Puts a window (not yet shown) on a screen's bottom layer, the whole
    // screen less what panels keep for themselves.
    Q_INVOKABLE bool attach(QQuickWindow *window, const QString &screenName);
    // Get Info on these (File Explorer's own window).
    Q_INVOKABLE void showInfo(const QStringList &paths);
    // A command, left to run (Next background, Display settings).
    Q_INVOKABLE void run(const QStringList &command);
    // For a name to type or a question to answer.
    Q_INVOKABLE void takeKeyboard(QQuickWindow *window);
    Q_INVOKABLE void menuClosed();
    // A name being typed or a menu open on it: the keyboard stays.
    Q_INVOKABLE void setBusy(QQuickWindow *window, bool busy);
    // The keyboard back to the window used last, or the one about to open;
    // whether the desktop had it.
    Q_INVOKABLE bool letGo();
    bool hasKeyboard(QQuickWindow *window) const { return m_keyboards.value(window).held; }

signals:
    void screensChanged();

protected:
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    // The keyboard is asked for with a click on the desktop, not kept: a
    // layer that would take it always is given it by Hyprland whenever the
    // pointer passes over the wallpaper, and a click in the window used
    // before doesn't bring it back. Let go of as the pointer leaves (not
    // while a name is typed or a menu is open), as something is opened, and
    // as any window becomes the active one.
    struct Keyboard {
        bool held = false;
        bool inside = false;
        bool busy = false;
        bool after = false; // once the menu opened with a right-click closes
        bool ready = false; // the button is down: on demand, not asked for yet
    };
    void ask(QQuickWindow *window, bool held);
    void prepare(QQuickWindow *window);
    void letGoSoon(QQuickWindow *window);
    void raise();
    void watchActiveWindow();
    QHash<QQuickWindow *, Keyboard> m_keyboards;
    QLocalSocket *m_events = nullptr;
    bool m_menuClosing = false;
    bool m_dragging = false;
    // Told only when the screens really change: a new list remakes every window.
    void screensMayHaveChanged();
    QString m_folder;
    QStringList m_screens;
    QString m_primary;
};
