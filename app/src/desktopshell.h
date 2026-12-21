#pragma once

#include <QObject>
#include <QStringList>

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

signals:
    void screensChanged();

private:
    // Told only when the screens really change: a new list remakes every window.
    void screensMayHaveChanged();
    QString m_folder;
    QStringList m_screens;
    QString m_primary;
};
