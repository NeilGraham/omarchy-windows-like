#include "popupplacer.h"

#include <QCoreApplication>
#include <QEvent>
#include <QVariant>
#include <QWindow>

PopupPlacer::PopupPlacer(QObject *parent) : QObject(parent) {
    if (QCoreApplication *app = QCoreApplication::instance())
        app->installEventFilter(this);
}

void PopupPlacer::expect(qreal x, qreal y) {
    m_point = QPoint(qRound(x), qRound(y));
    m_pending = true;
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
            const QPoint at = m_pending ? m_point : window->position() - window->transientParent()->position();
            m_pending = false;
            // Read by Qt's xdg-shell plugin as it makes the xdg_popup.
            window->setProperty("_q_waylandPopupAnchorRect", QRect(at, QSize(1, 1)));
            window->setProperty("_q_waylandPopupAnchor", QVariant::fromValue(Qt::Edges(Qt::TopEdge | Qt::LeftEdge)));
            window->setProperty("_q_waylandPopupGravity", QVariant::fromValue(Qt::Edges(Qt::BottomEdge | Qt::RightEdge)));
            // xdg_positioner: slide_x 1, slide_y 2, flip_x 4, flip_y 8.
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
