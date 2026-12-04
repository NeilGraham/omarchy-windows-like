#include "iconprovider.h"

#include <QFileInfo>
#include <QIcon>

QPixmap IconProvider::requestPixmap(const QString &id, QSize *size, const QSize &requestedSize) {
    const QSize wanted = requestedSize.isValid() ? requestedSize : QSize(32, 32);
    QIcon icon;
    if (id.startsWith('/')) {
        icon = QIcon(id);
    } else if (!id.isEmpty()) {
        icon = QIcon::fromTheme(id);
        // Where apps outside any theme leave theirs.
        for (const char *extension : {"svg", "png"}) {
            const QString file = QString("/usr/share/pixmaps/%1.%2").arg(id, extension);
            if (icon.isNull() && QFileInfo::exists(file))
                icon = QIcon(file);
        }
    }
    const QPixmap pixmap = icon.isNull() ? QPixmap() : icon.pixmap(wanted);
    if (size)
        *size = pixmap.size();
    return pixmap;
}
