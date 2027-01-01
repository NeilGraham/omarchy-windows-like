#include "filedrag.h"
#include "remote.h"

#include <QCoreApplication>
#include <QDir>
#include <QDrag>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QMimeData>
#include <QPixmap>
#include <QQuickItem>
#include <QQuickWindow>
#include <QSaveFile>
#include <QSet>
#include <QStandardPaths>
#include <QStorageInfo>
#include <algorithm>
#include <sys/stat.h>

FileDrag::FileDrag(QObject *parent) : QObject(parent) {
    m_keys.setInterval(40);
    connect(&m_keys, &QTimer::timeout, this, &FileDrag::publishKeys);
    m_over.setInterval(500);
    m_over.setSingleShot(true);
    connect(&m_over, &QTimer::timeout, this, [this] {
        if (m_active)
            QDrag::cancel();
    });
}

FileDrag::~FileDrag() {
    if (m_active)
        QFile::remove(keysFile(QString::number(QCoreApplication::applicationPid())));
}

// ---------- Dragging from here ----------

// What Explorer puts on the clipboard for a copy, so whatever takes files
// pasted takes them dropped: the addresses, GNOME's and KDE's formats, and the
// paths as text for what takes only that (a terminal).
QMimeData *FileDrag::mimeFor(const QStringList &paths) {
    auto *data = new QMimeData;
    QList<QUrl> urls;
    QByteArray gnome = "copy";
    for (const QString &path : paths) {
        urls << QUrl::fromLocalFile(path);
        gnome += "\n" + QUrl::fromLocalFile(path).toEncoded();
    }
    data->setUrls(urls);
    data->setText(paths.join('\n'));
    data->setData("x-special/gnome-copied-files", gnome);
    data->setData("application/x-kde-cutselection", "0");
    data->setData(KeysFormat, QByteArray::number(QCoreApplication::applicationPid()));
    return data;
}

void FileDrag::begin(QQuickItem *from, const QStringList &paths, const QVariant &picture, qreal width) {
    if (m_active || paths.isEmpty())
        return;
    m_active = true;
    m_paths = paths;
    m_from = from;
    emit activeChanged();
    // Not from within the item's own handler: the drag runs until it is
    // dropped, and the item may be gone by then.
    const QImage image = picture.value<QImage>();
    QTimer::singleShot(0, this, [this, image, width] { run(image, width); });
}

void FileDrag::run(const QImage &picture, qreal width) {
    // Let go of meanwhile: the compositor starts no drag then, and Qt would
    // wait for its end for good.
    if (QGuiApplication::mouseButtons() & Qt::LeftButton) {
        // The button's release goes to whoever is dropped on, never here.
        if (m_from)
            m_from->ungrabMouse();
        auto *drag = new QDrag(this);
        drag->setMimeData(mimeFor(m_paths));
        if (!picture.isNull() && width > 0) {
            QPixmap pixmap = QPixmap::fromImage(picture);
            pixmap.setDevicePixelRatio(picture.width() / width);
            drag->setPixmap(pixmap);
            // Its corner at the pointer: Hyprland leaves out any other.
            drag->setHotSpot(QPoint(0, 0));
        }
        publishKeys();
        m_keys.start();
        // To other apps, a copy: with a move offered too, Hyprland settles on
        // that first, and an app that only takes copies (GTK's) takes nothing.
        // Our own windows know better (FeDrops), and whoever moves the files
        // does so itself: nothing to delete after.
        qApp->installEventFilter(this);
        drag->exec(Qt::CopyAction, Qt::CopyAction);
        qApp->removeEventFilter(this);
        m_over.stop();
        m_keys.stop();
        m_published.clear();
        QFile::remove(keysFile(QString::number(QCoreApplication::applicationPid())));
    }
    m_active = false;
    m_paths.clear();
    m_from = nullptr;
    emit activeChanged();
}

// While files are dragged the pointer is the compositor's. Back in a window of
// ours, they were dropped, on an app that never said it was done with them
// (Hyprland leaves some waiting for good): the drag is over all the same.
bool FileDrag::eventFilter(QObject *watched, QEvent *event) {
    if ((event->type() == QEvent::MouseMove || event->type() == QEvent::MouseButtonPress) && watched->isWindowType()
        && event->spontaneous() && !m_over.isActive())
        m_over.start();
    return QObject::eventFilter(watched, event);
}

// ---------- The keys held ----------

QString FileDrag::keysFile(const QString &number) {
    const QString runtime = QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation);
    return (runtime.isEmpty() ? QDir::tempPath() : runtime) + "/windows-like-drag-" + number;
}

void FileDrag::publishKeys() {
    // Without the keyboard nothing is known of the keys: "-".
    const QByteArray now = QGuiApplication::focusWindow() ? QByteArray::number(int(QGuiApplication::queryKeyboardModifiers()))
                                                          : QByteArray("-");
    if (now == m_published)
        return;
    QSaveFile file(keysFile(QString::number(QCoreApplication::applicationPid())));
    if (file.open(QIODevice::WriteOnly) && file.write(now) == now.size() && file.commit())
        m_published = now;
}

int FileDrag::modifiers(const QString &keys) const {
    if (m_active || keys.isEmpty()) {
        // Without the keyboard, what Qt remembers may be long let go of.
        return QGuiApplication::focusWindow() ? int(QGuiApplication::queryKeyboardModifiers()) : 0;
    }
    // From another window of ours: its keys, unless the keyboard moved here
    // (Hyprland's focus that follows the pointer).
    bool number = false;
    const qulonglong id = keys.toULongLong(&number);
    if (number) {
        QFile file(keysFile(QString::number(id)));
        bool known = false;
        const int held = file.open(QIODevice::ReadOnly) ? file.read(32).toInt(&known) : 0;
        if (known)
            return held;
    }
    return QGuiApplication::focusWindow() ? int(QGuiApplication::queryKeyboardModifiers()) : 0;
}

// ---------- Dropping here ----------

QStringList FileDrag::localPaths(const QList<QUrl> &urls) const {
    QStringList out;
    for (const QUrl &url : urls) {
        if (!url.isLocalFile() || !(url.host().isEmpty() || url.host() == "localhost"))
            continue;
        const QString path = QDir::cleanPath(url.path(QUrl::FullyDecoded));
        // Not the whole filesystem, which has no name to go by.
        if (path.startsWith('/') && path != "/" && !out.contains(path))
            out << path;
    }
    return out;
}

// The same drive as Windows has it: the filesystem, or another part of the
// same one (Omarchy's btrfs keeps home as a subvolume, a device number of its
// own; a move there is still a move to whoever does it).
bool FileDrag::sameDrive(const QString &path, const QString &folder) const {
    if (Remote::is(path) || Remote::is(folder))
        return Remote::mountOf(path) == Remote::mountOf(folder);
    const QString from = QFileInfo(path).absolutePath();
    const QString key = from + '\n' + folder;
    const auto known = m_sameDrive.constFind(key);
    if (known != m_sameDrive.constEnd())
        return *known;
    struct stat a{}, b{};
    bool same = ::stat(QFile::encodeName(from).constData(), &a) == 0 && ::stat(QFile::encodeName(folder).constData(), &b) == 0
                && a.st_dev == b.st_dev;
    if (!same) {
        const QByteArray device = QStorageInfo(from).device();
        same = device.startsWith('/') && device == QStorageInfo(folder).device();
    }
    if (m_sameDrive.size() > 200)
        m_sameDrive.clear();
    m_sameDrive.insert(key, same);
    return same;
}

QVariantMap FileDrag::judge(const QStringList &paths, const QString &folder, int supported, int modifiers) const {
    const auto answer = [](const QString &action, const QString &caption = {}) {
        return QVariantMap{{"action", action}, {"caption", caption}};
    };
    // (Asked at every move of the pointer: a server isn't asked anything for it.
    // What is dropped on there is a folder, as it is shown as one; whether it
    // may be written to turns out.)
    const auto real = [](const QString &path) { return Remote::is(path) ? QDir::cleanPath(path) : QFileInfo(path).canonicalFilePath(); };
    const QFileInfo target(folder);
    if (paths.isEmpty() || folder.isEmpty() || (!Remote::is(folder) && (!target.isDir() || !target.isWritable())))
        return answer("");
    const QString dir = real(folder);
    const QString name = QFileInfo(QDir::cleanPath(folder)).fileName();
    const QString where = name.isEmpty() ? QDir::cleanPath(folder) : name;

    const bool ctrl = modifiers & Qt::ControlModifier, shift = modifiers & Qt::ShiftModifier, alt = modifiers & Qt::AltModifier;
    if (alt || (ctrl && shift))
        return answer("link", tr("Create shortcut in %1").arg(where));

    const bool there = std::all_of(paths.begin(), paths.end(), [&](const QString &path) {
        return real(QFileInfo(path).absolutePath()) == dir;
    });
    if (there && !ctrl)
        return answer("stay");
    // A folder never goes into itself, by whatever name (a link to inside it).
    for (const QString &path : paths) {
        const QFileInfo info(path);
        const QString own = Remote::is(path) ? real(path) : info.isDir() && !info.isSymLink() ? info.canonicalFilePath() : QString();
        if (!own.isEmpty() && (dir == own || dir.startsWith(own + '/')))
            return answer("");
    }
    const bool canMove = supported & Qt::MoveAction;
    const bool move = canMove && !ctrl
                      && (shift || std::all_of(paths.begin(), paths.end(), [&](const QString &path) { return sameDrive(path, folder); }));
    return move ? answer("move", tr("Move to %1").arg(where)) : answer("copy", tr("Copy to %1").arg(where));
}

QStringList FileDrag::conflicts(const QStringList &paths, const QString &folder) const {
    QStringList out;
    const QString dir = QDir::cleanPath(folder);
    QSet<QString> names;
    if (Remote::is(dir)) {
        const Remote::Hurry hurry;
        QList<Remote::Item> items;
        QString error;
        Remote::list(dir, &items, &error);
        for (const Remote::Item &item : std::as_const(items))
            names << item.name;
    }
    for (const QString &path : paths) {
        const QFileInfo info(path), there(dir + "/" + info.fileName());
        if (info.absolutePath() != dir && (Remote::is(dir) ? names.contains(info.fileName()) : there.exists() || there.isSymLink()))
            out << info.fileName();
    }
    return out;
}
