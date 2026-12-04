#include "setup.h"

#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>

SetupProgress::SetupProgress(const QString &file, const QStringList &opener, QObject *parent)
    : QObject(parent), m_file(file), m_opener(opener) {
    // The file is replaced whole each time it changes, which a watch on it
    // loses; it is small, so it is simply read again.
    m_poll.setInterval(250);
    connect(&m_poll, &QTimer::timeout, this, &SetupProgress::read);
    m_poll.start();
    read();
}

void SetupProgress::read() {
    if (m_finished)
        return;
    QFile file(m_file);
    const QJsonDocument document = file.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(file.readAll()) : QJsonDocument();
    if (document.isObject()) {
        const QJsonObject progress = document.object();
        const QString stage = progress.value("stage").toString(), text = progress.value("text").toString();
        const QString detail = progress.value("detail").toString(), log = progress.value("log").toString();
        m_pid = qint64(progress.value("pid").toDouble());
        if (stage != m_stage || text != m_text || detail != m_detail || log != m_log) {
            m_stage = stage;
            m_text = text;
            m_detail = detail;
            m_log = log;
            emit changed();
        }
    }
    if (m_stage == "failed") {
        // Stays until it's closed: there is something to read.
        m_poll.stop();
        return;
    }
    if (m_stage == "done") {
        finish();
        return;
    }
    // The runner gone without a word (killed, crashed) is the end too. One
    // that never wrote the file, or never said who it is, is waited for a while.
    if (m_pid > 0) {
        if (!QFileInfo::exists(QString("/proc/%1").arg(m_pid)))
            finish();
        return;
    }
    m_waited += m_poll.interval();
    if (m_waited >= patience)
        finish();
}

void SetupProgress::finish() {
    if (m_finished)
        return;
    m_finished = true;
    m_poll.stop();
    emit finishedChanged();
}

void SetupProgress::openLog() {
    if (!m_log.isEmpty() && !m_opener.isEmpty())
        QProcess::startDetached(m_opener.first(), m_opener.mid(1) << m_log);
}
