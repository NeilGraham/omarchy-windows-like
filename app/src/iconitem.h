#pragma once

#include <QColor>
#include <QPainterPath>
#include <QQuickItem>

// A line icon (Icon.qml): an SVG path on a 24 × 24 square, drawn once into a
// small picture. One object, where Qt Quick Shapes needs eight for each, and
// a window has some hundred of them. Icons that look the same share the
// picture.
class IconItem : public QQuickItem {
    Q_OBJECT
    Q_PROPERTY(QString path MEMBER m_path NOTIFY changed)
    // A second path, filled under the lines: two-tone icons.
    Q_PROPERTY(QString duo MEMBER m_duo NOTIFY changed)
    Q_PROPERTY(QColor color MEMBER m_color NOTIFY changed)
    // The color at 30% unless it is given.
    Q_PROPERTY(QColor duoColor READ duoColor WRITE setDuoColor NOTIFY changed)
    Q_PROPERTY(QColor fill MEMBER m_fill NOTIFY changed)
    Q_PROPERTY(qreal size READ size WRITE setSize_ NOTIFY changed)
    Q_PROPERTY(qreal lineWidth MEMBER m_lineWidth NOTIFY changed)
    // Arrows point the other way right to left.
    Q_PROPERTY(bool mirrorable MEMBER m_mirrorable NOTIFY changed)

public:
    explicit IconItem(QQuickItem *parent = nullptr);

    QColor duoColor() const;
    void setDuoColor(const QColor &color);
    qreal size() const { return m_size; }
    void setSize_(qreal size);

    // What an SVG path's "d" says; what it doesn't understand ends it.
    static QPainterPath parse(const QString &d);
    QImage picture(qreal ratio) const;

signals:
    void changed();

protected:
    QSGNode *updatePaintNode(QSGNode *old, UpdatePaintNodeData *) override;
    void itemChange(ItemChange change, const ItemChangeData &value) override;

private:
    QString m_path, m_duo;
    QColor m_color = Qt::white, m_duoColor, m_fill = Qt::transparent;
    qreal m_size = 20, m_lineWidth = 1.6;
    bool m_mirrorable = false, m_stale = true;
};
