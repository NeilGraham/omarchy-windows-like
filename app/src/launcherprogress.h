#pragma once

#include <QDBusMessage>
#include <QObject>
#include <QTimer>

class Explorer;

// Tells the taskbar how far a copy, a move or a delete is, as browsers tell
// it of downloads: com.canonical.Unity.LauncherEntry's Update signal, for
// File Explorer's button (Progress.js in the plugin reads it; other docks do
// too). One that went wrong stays red a while; the taskbar takes it off by
// itself when this program goes.
class LauncherProgress : public QObject {
    Q_OBJECT

public:
    explicit LauncherProgress(Explorer *explorer, QObject *parent = nullptr);

    // progress: 0 to 1, or less while there is no telling.
    static QDBusMessage message(bool visible, double progress, bool error, bool paused = false);

private:
    void changed();
    void send(bool visible, double progress, bool error);

    Explorer *m_explorer;
    QTimer m_soon, m_clear;
    bool m_shown = false, m_paused = false;
    double m_sent = -2;
};
