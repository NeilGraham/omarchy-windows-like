#include "launcherprogress.h"

#include "explorer.h"

#include <QDBusConnection>

LauncherProgress::LauncherProgress(Explorer *explorer, QObject *parent) : QObject(parent), m_explorer(explorer) {
    // Nothing for what is over at once.
    m_soon.setSingleShot(true);
    m_soon.setInterval(400);
    connect(&m_soon, &QTimer::timeout, this, [this] {
        m_shown = m_explorer->busy();
        changed();
    });
    m_clear.setSingleShot(true);
    m_clear.setInterval(9000); // as long as the window says what went wrong
    connect(&m_clear, &QTimer::timeout, this, [this] { send(false, 0, false); });
    connect(explorer, &Explorer::jobChanged, this, &LauncherProgress::changed);
    connect(explorer, &Explorer::jobFinished, this, [this](const QString &error) {
        m_soon.stop();
        if (!m_shown)
            return;
        m_shown = m_paused = false;
        if (error.isEmpty()) {
            send(false, 0, false);
        } else {
            send(true, 1, true);
            m_clear.start();
        }
    });
}

void LauncherProgress::changed() {
    if (!m_explorer->busy())
        return;
    if (!m_shown) {
        if (!m_soon.isActive())
            m_soon.start();
        return;
    }
    m_clear.stop();
    // A step at a time: a hundred for a whole copy.
    const double progress = m_explorer->jobProgress();
    const bool paused = m_explorer->paused();
    if (paused != m_paused || qAbs(progress - m_sent) >= 0.01) {
        m_paused = paused;
        send(true, progress, false);
    }
}

void LauncherProgress::send(bool visible, double progress, bool error) {
    m_sent = visible && !error ? progress : -2;
    QDBusConnection::sessionBus().send(message(visible, progress, error, visible && !error && m_paused));
}

QDBusMessage LauncherProgress::message(bool visible, double progress, bool error, bool paused) {
    QDBusMessage update = QDBusMessage::createSignal("/com/canonical/unity/launcherentry/windowslike",
                                                     "com.canonical.Unity.LauncherEntry", "Update");
    // progress-state is ours alone: others show 0 for what isn't known yet.
    update << QString("application://windows-like-file-explorer.desktop")
           << QVariantMap{{"progress", qBound(0.0, progress, 1.0)}, {"progress-visible", visible}, {"urgent", error},
                          {"progress-state", error ? "error" : paused ? "paused" : visible && progress < 0 ? "indeterminate" : "normal"}};
    return update;
}
