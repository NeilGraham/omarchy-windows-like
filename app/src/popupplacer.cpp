#include "popupplacer.h"

#include <QCoreApplication>
#include <QEvent>
#include <QVariant>
#include <QQuickItem>
#include <QQuickWindow>
#include <QWindow>

PopupPlacer::PopupPlacer(QObject *parent) : QObject(parent) {
    if (QCoreApplication *app = QCoreApplication::instance())
        app->installEventFilter(this);
}

void PopupPlacer::expect(qreal x, qreal y) {
    m_rect = QRect(QPoint(qRound(x), qRound(y)), QSize(1, 1));
    m_pending = true;
    m_beside = false;
}

void PopupPlacer::expectBeside(QQuickItem *line, qreal over, qreal up) {
    if (!line || !line->window())
        return;
    // The line in its menu's window: the submenu's parent surface, which
    // its anchor is measured from (as xdg-shell has it), not the app's.
    const QRectF inMenu = line->mapRectToScene(QRectF(0, 0, line->width(), line->height()));
    // The line's top edge only: Qt's shell anchors to the rectangle's bottom
    // where it is asked for its top, so one pixel high is right either way.
    const QRect rect = inMenu.toAlignedRect();
    // Narrower than the line by `over` at each end, so the submenu lies that
    // much over the menu on whichever side there is room.
    const int in = qBound(0, qRound(over), qMax(0, rect.width() / 2 - 1));
    m_rect = QRect(rect.x() + in, rect.y() - qRound(up), rect.width() - 2 * in, 1);
    m_pending = true;
    m_beside = true;
}

bool PopupPlacer::eventFilter(QObject *watched, QEvent *event) {
    const QEvent::Type type = event->type();
    if (type == QEvent::Show) {
        auto *window = qobject_cast<QWindow *>(watched);
        if (window && window->transientParent() && (window->flags() & Qt::Popup) == Qt::Popup
            && !window->property("_q_waylandPopupAnchorRect").isValid()) {
            // A menu opened with expect(): that point. Anything else (a
            // submenu, which Qt puts beside its line): where Qt put it,
            // from the window it belongs to.
            // Against the window it opens from, as the compositor measures it.
            const QRect at = m_pending ? m_rect : QRect(window->position() - window->transientParent()->position(), QSize(1, 1));
            const bool beside = m_pending && m_beside;
            if (qEnvironmentVariableIsSet("OWL_POPUP_DEBUG"))
                qWarning("OWLPOP pending=%d beside=%d rect=%d,%d %dx%d parent=%s", m_pending, beside, at.x(), at.y(), at.width(), at.height(),
                         window->transientParent()->metaObject()->className());
            m_pending = false;
            // Read by Qt's xdg-shell plugin as it makes the xdg_popup.
            window->setProperty("_q_waylandPopupAnchorRect", at);
            // A submenu from its line's top right corner; a menu from the point.
            window->setProperty("_q_waylandPopupAnchor", QVariant::fromValue(beside ? Qt::Edges(Qt::TopEdge | Qt::RightEdge)
                                                                                     : Qt::Edges(Qt::TopEdge | Qt::LeftEdge)));
            window->setProperty("_q_waylandPopupGravity", QVariant::fromValue(Qt::Edges(Qt::BottomEdge | Qt::RightEdge)));
            // xdg_positioner: slide_x 1, slide_y 2, flip_x 4, flip_y 8.
            // Without room on the right a submenu opens on the left.
            window->setProperty("_q_waylandPopupConstraintAdjustment", 1u | 2u | 4u | 8u);
        }
    }
    // Shown again (a menu reopened): placed afresh.
    if (type == QEvent::Hide) {
        if (auto *window = qobject_cast<QWindow *>(watched); window && (window->flags() & Qt::Popup) == Qt::Popup) {
            window->setProperty("_q_waylandPopupAnchorRect", QVariant());
        }
    }
    return QObject::eventFilter(watched, event);
}
