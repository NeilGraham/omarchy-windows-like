#pragma once

#include <QQuickImageProvider>

// "image://icon/firefox": an app's icon by the name its desktop entry gives
// (or the file it names), from the icon theme. Nothing for a name the theme
// doesn't have, so the page can draw its own instead.
class IconProvider : public QQuickImageProvider {
public:
    IconProvider() : QQuickImageProvider(QQuickImageProvider::Pixmap) {}
    QPixmap requestPixmap(const QString &id, QSize *size, const QSize &requestedSize) override;
};
