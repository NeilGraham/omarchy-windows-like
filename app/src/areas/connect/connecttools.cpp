#include "connecttools.h"

#include <QProcess>
#include <QTimer>

ConnectTools::ConnectTools(bool dryRun, QObject *parent) : QObject(parent), m_dryRun(dryRun) {}

void ConnectTools::runWithInput(const QStringList &command, const QString &input, const QJSValue &callback, int timeoutMs) {
    if (m_dryRun || command.isEmpty())
        return;
    auto *process = new QProcess(this);
    auto *timer = new QTimer(process);
    timer->setSingleShot(true);
    QJSValue cb = callback;
    auto done = [process, cb](int code) mutable {
        const QString out = QString::fromUtf8(process->readAllStandardOutput());
        const QString err = QString::fromUtf8(process->readAllStandardError());
        process->deleteLater();
        if (cb.isCallable())
            cb.call({code, out, err});
    };
    connect(timer, &QTimer::timeout, process, [process] { process->kill(); });
    connect(process, &QProcess::finished, this, [done, timer](int code, QProcess::ExitStatus status) mutable {
        const bool timedOut = !timer->isActive();
        timer->stop();
        done(status == QProcess::NormalExit && !timedOut ? code : -1);
    });
    connect(process, &QProcess::errorOccurred, this, [process, done](QProcess::ProcessError error) mutable {
        if (error == QProcess::FailedToStart)
            done(-1);
        Q_UNUSED(process)
    });
    process->start(command.first(), command.mid(1));
    timer->start(timeoutMs);
    process->write(input.toUtf8() + "\n");
    process->closeWriteChannel();
}
