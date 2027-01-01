#include "iconitem.h"

#include <QCache>
#include <QCoreApplication>
#include <QGuiApplication>
#include <QMutex>
#include <QPainter>
#include <QQuickWindow>
#include <QSGImageNode>
#include <QtMath>
#include <memory>

static void registerIcon() { qmlRegisterType<IconItem>("WindowsLike", 1, 0, "IconItem"); }
Q_COREAPP_STARTUP_FUNCTION(registerIcon)

// Round every picture, for lines that reach over the square's edge: whole
// pixels, so that it is shown as it was drawn.
static int edge(qreal scale) { return qCeil(2 * scale); }

IconItem::IconItem(QQuickItem *parent) : QQuickItem(parent) {
    setFlag(ItemHasContents);
    setImplicitSize(m_size, m_size);
    connect(this, &IconItem::changed, this, [this] {
        m_stale = true;
        update();
    });
}

QColor IconItem::duoColor() const {
    if (m_duoColor.isValid())
        return m_duoColor;
    QColor lighter = m_color;
    lighter.setAlphaF(0.3f);
    return lighter;
}

void IconItem::setDuoColor(const QColor &color) {
    if (color == m_duoColor)
        return;
    m_duoColor = color;
    emit changed();
}

void IconItem::setSize_(qreal size) {
    if (qFuzzyCompare(size + 1, m_size + 1))
        return;
    m_size = size;
    setImplicitSize(size, size);
    emit changed();
}

// ---------- The path ----------

// An SVG arc as cubic curves (the SVG specification's appendix B.2.4).
static void arcTo(QPainterPath &path, qreal rx, qreal ry, qreal turn, bool large, bool sweep, QPointF to) {
    const QPointF from = path.currentPosition();
    if (from == to)
        return;
    rx = qAbs(rx);
    ry = qAbs(ry);
    if (qFuzzyIsNull(rx) || qFuzzyIsNull(ry)) {
        path.lineTo(to);
        return;
    }
    const qreal c = qCos(qDegreesToRadians(turn)), s = qSin(qDegreesToRadians(turn));
    const QPointF half = (from - to) / 2;
    const qreal x = c * half.x() + s * half.y(), y = -s * half.x() + c * half.y();
    const qreal reach = x * x / (rx * rx) + y * y / (ry * ry);
    if (reach > 1) {
        rx *= qSqrt(reach);
        ry *= qSqrt(reach);
    }
    const qreal below = rx * rx * y * y + ry * ry * x * x;
    const qreal k = (large == sweep ? -1 : 1) * qSqrt(qMax(0.0, (rx * rx * ry * ry - below) / below));
    const qreal cx = k * rx * y / ry, cy = -k * ry * x / rx;
    const QPointF middle((from + to) / 2);
    const QPointF centre(c * cx - s * cy + middle.x(), s * cx + c * cy + middle.y());
    const qreal start = qAtan2((y - cy) / ry, (x - cx) / rx);
    qreal sweepBy = qAtan2((-y - cy) / ry, (-x - cx) / rx) - start;
    if (sweep && sweepBy < 0)
        sweepBy += 2 * M_PI;
    else if (!sweep && sweepBy > 0)
        sweepBy -= 2 * M_PI;
    const int parts = qMax(1, qCeil(qAbs(sweepBy) / (M_PI / 2) - 1e-6));
    const qreal step = sweepBy / parts, pull = 4.0 / 3 * qTan(step / 4);
    const auto at = [&](qreal px, qreal py) {
        return QPointF(centre.x() + c * rx * px - s * ry * py, centre.y() + s * rx * px + c * ry * py);
    };
    for (int i = 0; i < parts; ++i) {
        const qreal a = start + i * step, b = a + step;
        path.cubicTo(at(qCos(a) - pull * qSin(a), qSin(a) + pull * qCos(a)), at(qCos(b) + pull * qSin(b), qSin(b) - pull * qCos(b)),
                     i == parts - 1 ? to : at(qCos(b), qSin(b)));
    }
}

QPainterPath IconItem::parse(const QString &d) {
    QPainterPath path;
    qsizetype i = 0;
    const auto skip = [&] {
        while (i < d.size() && (d[i].isSpace() || d[i] == ','))
            ++i;
    };
    bool good = true;
    const auto number = [&]() -> qreal {
        skip();
        const qsizetype from = i;
        if (i < d.size() && (d[i] == '-' || d[i] == '+'))
            ++i;
        bool dot = false;
        while (i < d.size() && (d[i].isDigit() || (d[i] == '.' && !dot))) {
            dot = dot || d[i] == '.';
            ++i;
        }
        if (i < d.size() && (d[i] == 'e' || d[i] == 'E')) {
            ++i;
            if (i < d.size() && (d[i] == '-' || d[i] == '+'))
                ++i;
            while (i < d.size() && d[i].isDigit())
                ++i;
        }
        bool ok = false;
        const qreal value = QStringView(d).mid(from, i - from).toDouble(&ok);
        good = good && ok;
        return value;
    };
    // An arc's are one digit, and may have nothing between them.
    const auto flag = [&] {
        skip();
        const bool is = i < d.size() && d[i] == '1';
        good = good && i < d.size() && (is || d[i] == '0');
        ++i;
        return is;
    };
    char command = 0, before = 0;
    QPointF start, pull; // where the part began; the last curve's second handle
    while (true) {
        skip();
        if (i >= d.size())
            break;
        if (d[i].isLetter()) {
            command = d[i].toLatin1();
            ++i;
        } else if (command == 'M' || command == 'm') {
            command = command == 'M' ? 'L' : 'l'; // more points are lines
        } else if (!command || command == 'Z' || command == 'z') {
            break;
        }
        const QPointF now = path.currentPosition();
        const bool relative = command >= 'a';
        const QPointF base = relative ? now : QPointF();
        const auto point = [&] {
            const qreal x = number();
            return base + QPointF(x, number());
        };
        const char kind = relative ? char(command - 'a' + 'A') : command;
        // Read whole before it is drawn: half a command draws nothing.
        if (kind == 'M') {
            const QPointF to = point();
            if (good)
                path.moveTo(start = to);
        } else if (kind == 'L') {
            const QPointF to = point();
            if (good)
                path.lineTo(to);
        } else if (kind == 'H') {
            const qreal x = base.x() + number();
            if (good)
                path.lineTo(x, now.y());
        } else if (kind == 'V') {
            const qreal y = base.y() + number();
            if (good)
                path.lineTo(now.x(), y);
        } else if (kind == 'C' || kind == 'S') {
            const QPointF one = kind == 'C' ? point() : before == 'C' ? 2 * now - pull : now;
            const QPointF two = point(), to = point();
            if (good)
                path.cubicTo(one, pull = two, to);
        } else if (kind == 'Q' || kind == 'T') {
            const QPointF one = kind == 'Q' ? point() : before == 'Q' ? 2 * now - pull : now;
            const QPointF to = point();
            if (good)
                path.quadTo(pull = one, to);
        } else if (kind == 'A') {
            const qreal rx = number(), ry = number(), turn = number();
            const bool large = flag(), sweep = flag();
            const QPointF to = point();
            if (good)
                arcTo(path, rx, ry, turn, large, sweep, to);
        } else if (kind == 'Z') {
            path.closeSubpath();
            path.moveTo(start);
        } else {
            break;
        }
        if (!good)
            break;
        before = kind == 'S' ? 'C' : kind == 'T' ? 'Q' : kind;
    }
    return path;
}

// ---------- The picture ----------

QImage IconItem::picture(qreal ratio) const {
    const bool mirrored = m_mirrorable && QGuiApplication::layoutDirection() == Qt::RightToLeft;
    const QString key = QString("%1|%2|%3|%4|%5|%6|%7|%8|%9").arg(m_path, m_duo).arg(quint64(m_color.rgba64())).arg(quint64(duoColor().rgba64()))
                            .arg(quint64(m_fill.rgba64())).arg(m_size).arg(m_lineWidth).arg(ratio).arg(mirrored);
    // Each window draws on a thread of its own. In kilobytes.
    static QMutex mutex;
    static QCache<QString, QImage> made(512);
    QMutexLocker lock(&mutex);
    if (const QImage *there = made.object(key))
        return *there;
    const qreal scale = m_size / 24 * ratio;
    const int side = qCeil(24 * scale) + 2 * edge(scale);
    QImage image(side, side, QImage::Format_ARGB32_Premultiplied);
    image.fill(Qt::transparent);
    QPainter painter(&image);
    painter.setRenderHint(QPainter::Antialiasing);
    painter.translate(edge(scale), edge(scale));
    painter.scale(scale, scale);
    if (mirrored) {
        painter.translate(24, 0);
        painter.scale(-1, 1);
    }
    if (!m_duo.isEmpty())
        painter.fillPath(parse(m_duo), duoColor());
    const QPainterPath lines = parse(m_path);
    if (m_fill.alpha() > 0)
        painter.fillPath(lines, m_fill);
    painter.strokePath(lines, QPen(m_color, m_lineWidth, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
    painter.end();
    made.insert(key, new QImage(image), qMax<qsizetype>(1, image.sizeInBytes() / 1024));
    return image;
}

QSGNode *IconItem::updatePaintNode(QSGNode *old, UpdatePaintNodeData *) {
    auto *node = static_cast<QSGImageNode *>(old);
    if (m_path.isEmpty() && m_duo.isEmpty()) {
        delete node;
        m_stale = true;
        return nullptr;
    }
    const qreal ratio = window()->effectiveDevicePixelRatio();
    if (!node) {
        node = window()->createImageNode();
        node->setOwnsTexture(true);
        node->setFiltering(QSGTexture::Linear);
        m_stale = true;
    }
    if (m_stale) {
        const QImage image = picture(ratio);
        node->setTexture(window()->createTextureFromImage(image));
        // (Not in the window's atlas, which is made megabytes at a time.)
        const qreal out = edge(m_size / 24 * ratio) / ratio;
        node->setRect(-out, -out, image.width() / ratio, image.height() / ratio);
        m_stale = false;
    }
    return node;
}

void IconItem::itemChange(ItemChange change, const ItemChangeData &value) {
    if (change == ItemDevicePixelRatioHasChanged || change == ItemSceneChange) {
        m_stale = true;
        update();
    }
    QQuickItem::itemChange(change, value);
}
