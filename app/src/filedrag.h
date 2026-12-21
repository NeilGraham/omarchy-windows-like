#pragma once

#include <QHash>
#include <QImage>
#include <QObject>
#include <QPointer>
#include <QStringList>
#include <QTimer>
#include <QUrl>
#include <QVariantMap>

class QMimeData;
class QQuickItem;

// Files dragged between windows (File Explorer's, the desktop, other apps'):
// starting a drag of our own, reading one that comes in, and what dropping it
// would do, by Windows' rules. The copying and moving itself is Explorer's.
// QML reaches it as explorer.drag; FeDragSource starts drags, FeDrops takes
// them in.
//
// A drag is the compositor's: only the window with the keyboard is told which
// keys are down, and that is usually the one dragged from, not the one under
// the pointer. So the one dragged from writes them to a small file in the
// session's runtime folder, whose number the drag carries (KeysFormat).
class FileDrag : public QObject {
    Q_OBJECT
    // A drag from this process is under way, and what it carries.
    Q_PROPERTY(bool active READ active NOTIFY activeChanged)
    Q_PROPERTY(QStringList paths READ paths NOTIFY activeChanged)
    Q_PROPERTY(QString keysFormat READ keysFormat CONSTANT)

public:
    static constexpr auto KeysFormat = "application/x-windows-like-drag-keys";

    explicit FileDrag(QObject *parent = nullptr);
    ~FileDrag() override;

    bool active() const { return m_active; }
    QStringList paths() const { return m_paths; }
    QString keysFormat() const { return KeysFormat; }

    // Drags these, the button being down on the item: what lies under the
    // pointer is the picture, width wide on the screen. Returns at once.
    Q_INVOKABLE void begin(QQuickItem *from, const QStringList &paths, const QVariant &picture = {}, qreal width = 0);

    // The files on this machine among what is dragged. Anything else (a web
    // address, a path on another machine) isn't taken.
    Q_INVOKABLE QStringList localPaths(const QList<QUrl> &urls) const;
    // Which keys are down (Qt.KeyboardModifiers); keys is what the drag
    // carries as keysFormat, "" from another app.
    Q_INVOKABLE int modifiers(const QString &keys) const;
    // What dropping them in the folder does: {action, caption}. action is
    // move, copy or link; "stay" where they are there already; "" where they
    // can't go. supported: what the app they come from allows (Qt.DropActions).
    Q_INVOKABLE QVariantMap judge(const QStringList &paths, const QString &folder, int supported, int modifiers) const;
    // The names among them that the folder has already.
    Q_INVOKABLE QStringList conflicts(const QStringList &paths, const QString &folder) const;

    static QMimeData *mimeFor(const QStringList &paths);

signals:
    void activeChanged();

private:
    void run(const QImage &picture, qreal width);
    bool eventFilter(QObject *watched, QEvent *event) override;
    void publishKeys();
    static QString keysFile(const QString &number);
    bool sameDrive(const QString &path, const QString &folder) const;

    bool m_active = false;
    QStringList m_paths;
    QPointer<QQuickItem> m_from;
    QTimer m_keys, m_over;
    QByteArray m_published;
    // Asked with every move of the pointer, and a slow drive answers slowly.
    mutable QHash<QString, bool> m_sameDrive;
};
