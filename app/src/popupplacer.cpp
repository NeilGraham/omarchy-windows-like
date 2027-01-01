#include "popupplacer.h"

#include <QCoreApplication>
#include <QEvent>
#include <QVariant>
#include <QQuickItem>
#include <QQuickWindow>
#include <QTimer>
#include <QWindow>

#include <malloc.h>

PopupPlacer::PopupPlacer(QObject *parent) : QObject(parent) {
    if (QCoreApplication *app = QCoreApplication::instance())
        app->installEventFilter(this);
}

void PopupPlacer::expect(qreal x, qreal y) {
    m_rect = QRect(QPoint(qRound(x), qRound(y)), QSize(1, 1));
    m_pending = true;
    m_beside = m_under = false;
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
    m_under = false;
}

// A drop-down's list: under its box, which has the focus as it opens.
void PopupPlacer::expectUnderBox(QQuickWindow *window) {
    QQuickItem *box = window ? window->activeFocusItem() : nullptr;
    if (!box || !box->inherits("QQuickComboBox"))
        return;
    m_rect = box->mapRectToScene(QRectF(0, 0, box->width(), box->height())).toAlignedRect();
    m_pending = true;
    m_beside = false;
    m_under = true;
}

void PopupPlacer::tidy() {
    // (Once its window and the drawing of it are gone.)
    QTimer::singleShot(1000, this, [] { malloc_trim(0); });
}

void PopupPlacer::setDialog(QObject *window, bool open) {
    const bool was = dialogOpen();
    if (open && !m_dialogs.contains(window)) {
        m_dialogs.insert(window);
        // Gone with its page, without having been hidden.
        connect(window, &QObject::destroyed, this, [this](QObject *gone) { setDialog(gone, false); });
    } else if (!open && m_dialogs.remove(window)) {
        disconnect(window, &QObject::destroyed, this, nullptr);
    }
    if (dialogOpen() != was)
        emit dialogOpenChanged();
}

void PopupPlacer::holdSize(QQuickItem *inside, qreal width, qreal height) {
    QQuickWindow *window = inside ? inside->window() : nullptr;
    if (!window || !window->transientParent() || (window->flags() & Qt::WindowType_Mask) != Qt::Dialog)
        return;
    const QSize size(qRound(width), qRound(height));
    window->setMinimumSize(size);
    window->setMaximumSize(size);
    window->resize(size);
}

bool PopupPlacer::eventFilter(QObject *watched, QEvent *event) {
    const QEvent::Type type = event->type();
    // (Before it is shown: Qt has the others wait from then on.)
    if (m_apart && (type == QEvent::PlatformSurface || type == QEvent::Show))
        if (auto *window = qobject_cast<QWindow *>(watched); window && window->modality() == Qt::ApplicationModal && window->transientParent())
            window->setModality(Qt::WindowModal);
    if (type == QEvent::Show) {
        auto *window = qobject_cast<QWindow *>(watched);
        // A dialog's window: told its one size before it is first shown, which
        // also has the compositor float it.
        if (window && window->transientParent() && window->inherits("QQuickPopupWindow")
            && (window->flags() & Qt::WindowType_Mask) == Qt::Dialog) {
            window->setMinimumSize(window->size());
            window->setMaximumSize(window->size());
            setDialog(window, true);
        }
        if (window && window->transientParent() && (window->flags() & Qt::Popup) == Qt::Popup
            && !window->property("_q_waylandPopupAnchorRect").isValid()) {
            // A menu opened with expect(): that point. Anything else (a
            // submenu, which Qt puts beside its line): where Qt put it,
            // from the window it belongs to.
            // Against the window it opens from, as the compositor measures it.
            if (!m_pending)
                expectUnderBox(qobject_cast<QQuickWindow *>(window->transientParent()));
            const QRect at = m_pending ? m_rect : QRect(window->position() - window->transientParent()->position(), QSize(1, 1));
            const bool beside = m_pending && m_beside;
            if (qEnvironmentVariableIsSet("OWL_POPUP_DEBUG"))
                qWarning("OWLPOP pending=%d beside=%d rect=%d,%d %dx%d parent=%s", m_pending, beside, at.x(), at.y(), at.width(), at.height(),
                         window->transientParent()->metaObject()->className());
            const bool under = m_pending && m_under;
            m_pending = m_under = false;
            // Read by Qt's xdg-shell plugin as it makes the xdg_popup.
            window->setProperty("_q_waylandPopupAnchorRect", at);
            // A submenu from its line's top right corner; a list from its box's
            // bottom left one (above the box without room below); a menu from the point.
            window->setProperty("_q_waylandPopupAnchor", QVariant::fromValue(beside ? Qt::Edges(Qt::TopEdge | Qt::RightEdge)
                                                                              : under ? Qt::Edges(Qt::BottomEdge | Qt::LeftEdge)
                                                                                     : Qt::Edges(Qt::TopEdge | Qt::LeftEdge)));
            window->setProperty("_q_waylandPopupGravity", QVariant::fromValue(Qt::Edges(Qt::BottomEdge | Qt::RightEdge)));
            // xdg_positioner: slide_x 1, slide_y 2, flip_x 4, flip_y 8.
            // Without room on the right a submenu opens on the left.
            window->setProperty("_q_waylandPopupConstraintAdjustment", 1u | 2u | 4u | 8u);
        }
    }
    // Shown again (a menu reopened): placed afresh.
    if (type == QEvent::Hide) {
        setDialog(watched, false);
        if (auto *window = qobject_cast<QWindow *>(watched); window && (window->flags() & Qt::Popup) == Qt::Popup) {
            window->setProperty("_q_waylandPopupAnchorRect", QVariant());
        }
    }
    return QObject::eventFilter(watched, event);
}
