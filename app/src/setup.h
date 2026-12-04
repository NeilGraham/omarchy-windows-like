#pragma once

#include <QObject>
#include <QStringList>
#include <QTimer>

// The window that shows while Windows is being set up for a first run:
// `windows-like-settings --setup-progress <file>`. The runner starts it when
// a run has to download the runtime or Proton, or make or update the Windows
// system, and keeps <file> current:
//
//   {"stage": "downloading"|"creating"|"updating"|"done"|"failed",
//    "text": "<one line>", "detail": "<a smaller line>", "pid": <the runner's>, "log": "<path>"}
//
// This follows the file. It is over when the stage is "done" or the runner
// is gone; a failure stays to be read, with the log to open. The window only
// watches: closing it stops nothing.
class SetupProgress : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString stage READ stage NOTIFY changed)
    Q_PROPERTY(QString text READ text NOTIFY changed)
    Q_PROPERTY(QString detail READ detail NOTIFY changed)
    Q_PROPERTY(QString log READ log NOTIFY changed)
    Q_PROPERTY(bool failed READ failed NOTIFY changed)
    Q_PROPERTY(bool finished READ finished NOTIFY finishedChanged)

public:
    // Tests pass their own opener (run with the log's path after it).
    explicit SetupProgress(const QString &file, const QStringList &opener = {"xdg-open"}, QObject *parent = nullptr);

    QString stage() const { return m_stage; }
    QString text() const { return m_text; }
    QString detail() const { return m_detail; }
    QString log() const { return m_log; }
    bool failed() const { return m_stage == "failed"; }
    // Nothing more to show: the window closes itself.
    bool finished() const { return m_finished; }

    Q_INVOKABLE void openLog();
    // Reads the file now; it is also read a few times a second.
    Q_INVOKABLE void read();

    // How long a file that never appears, or a runner that never says who it
    // is, is waited for (ms).
    int patience = 15000;

signals:
    void changed();
    void finishedChanged();

private:
    void finish();

    QString m_file;
    QStringList m_opener;
    QString m_stage, m_text, m_detail, m_log;
    qint64 m_pid = 0;
    bool m_finished = false;
    int m_waited = 0;
    QTimer m_poll;
};
