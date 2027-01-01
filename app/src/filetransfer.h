#pragma once

#include "explorer.h"
#include "fileactions.h"

#include <QElapsedTimer>
#include <QPointer>
#include <QVariantList>

class QQmlEngine;
class QQuickWindow;
class QWindow;

// Windows' window for a copy, a move or a delete under way (FeTransfer.qml):
// how much of it is done, how fast it goes and what is left, with Pause and
// Cancel. One for each File Explorer and for the desktop, shown once a job has
// taken half a second, in the middle of the window it was asked from. That one
// can be closed meanwhile: the job, and this, go on.
class FileTransfer : public QObject {
    Q_OBJECT
    // 0 to 1; percent is that as the window says it.
    Q_PROPERTY(double progress READ progress NOTIFY changed)
    Q_PROPERTY(int percent READ percent NOTIFY changed)
    Q_PROPERTY(bool counting READ counting NOTIFY changed)
    Q_PROPERTY(bool paused READ paused NOTIFY changed)
    Q_PROPERTY(QString name READ name NOTIFY changed)
    Q_PROPERTY(QString speedText READ speedText NOTIFY changed)
    Q_PROPERTY(QString timeText READ timeText NOTIFY changed)
    Q_PROPERTY(QString itemsText READ itemsText NOTIFY changed)
    // The graph: how fast it went at each point of the way, {x: 0 to 1, y: 0
    // to 1 of the graph's height}, and how fast it goes now.
    Q_PROPERTY(QVariantList graph READ graph NOTIFY changed)
    Q_PROPERTY(double level READ level NOTIFY changed)
    // More details, kept for the next one.
    Q_PROPERTY(bool details READ details WRITE setDetails NOTIFY detailsChanged)

public:
    // actions: the archives' side, if there is one.
    FileTransfer(Explorer *explorer, FileActions *actions, QQmlEngine *engine, QObject *parent = nullptr);
    ~FileTransfer() override;

    // The window jobs are asked from; none for the desktop, a layer.
    void setOver(QWindow *window);
    // That one is closed, and this goes on.
    bool alone() const { return m_alone; }

    double progress() const;
    int percent() const;
    bool counting() const;
    bool paused() const;
    QString name() const;
    QString speedText() const;
    QString timeText() const;
    QString itemsText() const;
    QVariantList graph() const;
    double level() const;
    bool details() const { return m_details; }
    void setDetails(bool details);

    // "Copying 9 items from Documents to Desktop", the folders as links.
    Q_INVOKABLE QString heading(const QString &linkColor) const;
    Q_INVOKABLE void openFolder(const QString &path) { m_explorer->openWindow(path); }
    Q_INVOKABLE void togglePause();
    Q_INVOKABLE void cancel();
    // The window's own X: what waits for this one too.
    Q_INVOKABLE void cancelAll();

    // "About 2 minutes and 10 seconds", for the seconds left.
    static QString about(double seconds);

    bool eventFilter(QObject *watched, QEvent *event) override;

signals:
    void changed();
    void detailsChanged();
    // Through, with the window it was asked from closed.
    void finishedAlone();

private:
    std::shared_ptr<Explorer::Job> job() const;
    // 0 to 1, or -1 while it is being counted.
    double part() const;
    void sample();
    void show();
    void hide();

    struct Point { double at, speed; };
    Explorer *m_explorer;
    FileActions *m_actions;
    QQmlEngine *m_engine;
    QPointer<QQuickWindow> m_window;
    QPointer<QWindow> m_over;
    std::weak_ptr<Explorer::Job> m_job;
    QTimer m_soon;
    QElapsedTimer m_clock;
    qint64 m_last = 0, m_running = 0; // done at the last sample; ms not paused
    double m_speed = -1, m_peak = 0;
    QList<Point> m_points;
    bool m_details = false;
    bool m_alone = false; // its File Explorer window is closed
};
