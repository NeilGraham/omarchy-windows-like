#pragma once

#include <QObject>
#include <QPointer>
#include <QRect>
#include <QSet>

class QQuickItem;
class QQuickWindow;
class QWindow;

// Where a menu in a window of its own (Popup.Window) opens, on Wayland.
//
// Qt Quick doesn't tell Qt's Wayland shell where to anchor such a popup, and
// left to itself it anchors it to a corner of the window it belongs to
// rather than to the point asked for. This sets what the shell reads
// (_q_waylandPopupAnchorRect and the rest) on the next popup window shown,
// just before it is: the point in the parent window, the popup below and to
// the right of it, and the compositor free to slide or flip it to keep it
// on the screen, past the window's edges if need be, as Windows' menus go.
//
// FeMenu.openAt() calls expect() before opening; File Explorer's menus, and
// the desktop's later, use it. Elsewhere than Wayland it does nothing.
class PopupPlacer : public QObject {
    Q_OBJECT
    // A dialog (AppDialog) is open: Esc and the like are its own.
    Q_PROPERTY(bool dialogOpen READ dialogOpen NOTIFY dialogOpenChanged)

public:
    explicit PopupPlacer(QObject *parent = nullptr);

    // The next popup window shown opens at this point of the window it
    // belongs to (window coordinates).
    Q_INVOKABLE void expect(qreal x, qreal y);
    // The next popup window shown is a submenu of this line (an item in a
    // menu's own window): beside it, on the left if there is no room, lying
    // `over` the line's end and `up` above its top by that much.
    Q_INVOKABLE void expectBeside(QQuickItem *line, qreal over = 0, qreal up = 0);

    // A dialog's window (AppDialog), by an item in it: this size and no other.
    Q_INVOKABLE void holdSize(QQuickItem *inside, qreal width, qreal height);

    // What a menu or a dialog had, let go of (FeLater), goes back to the system.
    Q_INVOKABLE void tidy();

    bool dialogOpen() const { return !m_dialogs.isEmpty(); }

    // Where windows that have nothing to do with each other are one program
    // (File Explorer's), a dialog holds up its own, not all of them.
    void keepDialogsToTheirWindow() { m_apart = true; }

    bool eventFilter(QObject *watched, QEvent *event) override;

signals:
    void dialogOpenChanged();

private:
    void expectUnderBox(QQuickWindow *window);
    void setDialog(QObject *window, bool open);
    QSet<QObject *> m_dialogs;
    QRect m_rect;
    bool m_pending = false, m_beside = false, m_under = false, m_apart = false;
};
