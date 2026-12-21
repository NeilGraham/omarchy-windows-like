#pragma once

#include <QObject>
#include <QPointer>
#include <QRect>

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

public:
    explicit PopupPlacer(QObject *parent = nullptr);

    // The next popup window shown opens at this point of the window it
    // belongs to (window coordinates).
    Q_INVOKABLE void expect(qreal x, qreal y);

    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    QPoint m_point;
    bool m_pending = false;
};
