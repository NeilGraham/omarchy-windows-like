#pragma once

#include <QJSValue>
#include <QObject>
#include <QStringList>

// What the connect pages need beyond `sys`: a command given a secret on its
// standard input (a Wi-Fi password, for `omarchy network wifi connect <ssid>
// --password-stdin`), so it never shows up in the list of running processes.
class ConnectTools : public QObject {
    Q_OBJECT

public:
    explicit ConnectTools(bool dryRun, QObject *parent = nullptr);

    // callback(exitCode, stdout, stderr); exitCode -1 when it didn't start or
    // outlived the timeout. Nothing runs (and nothing is called back) in a dry run.
    Q_INVOKABLE void runWithInput(const QStringList &command, const QString &input,
                                  const QJSValue &callback = QJSValue(), int timeoutMs = 60000);

private:
    bool m_dryRun;
};
