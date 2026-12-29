#pragma once

#include <QHash>
#include <QObject>
#include <QStringList>
#include <QVariantMap>
#include <functional>

typedef struct _GMountOperation GMountOperation;
typedef struct _GCancellable GCancellable;

// The network drives kept in This PC: SFTP (an SSH host from ~/.ssh/config, or
// a server with a user name) and FTP, plain or with TLS. gvfs connects them,
// as Files does, and shows each as a folder, so everything that works on files
// works there.
//
// Kept in ~/.config/omarchy-windows-like/network-drives.json, never with a
// password: one that is to be remembered goes to the login keyring (gvfs puts
// it there and finds it again), any other is asked for on connecting.
class NetworkDrives : public QObject {
    Q_OBJECT
    // Each: {id, name, protocol: sftp|ftp|ftps|ftpis, sshHost, host, port,
    // user, folder, remember, connected}.
    Q_PROPERTY(QVariantList places READ places NOTIFY changed)
    // The one being connected, or "".
    Q_PROPERTY(QString connecting READ connecting NOTIFY connectingChanged)
    // gvfs can't do it here: what is missing.
    Q_PROPERTY(QString missing READ missing CONSTANT)

public:
    explicit NetworkDrives(const QString &file = defaultFile(), QObject *parent = nullptr);
    ~NetworkDrives() override;
    static QString defaultFile();

    QVariantList places() const;
    QString connecting() const { return m_connecting; }
    QString missing() const;
    Q_INVOKABLE QVariantMap place(const QString &id) const;

    // Adds one, or changes the one with its id; returns the id, or "" with
    // what is wrong in problem().
    Q_INVOKABLE QString save(const QVariantMap &place);
    Q_INVOKABLE QString problem() const { return m_problem; }
    // Off the list, disconnected, and its password forgotten.
    Q_INVOKABLE void remove(const QString &id);
    Q_INVOKABLE void forgetPassword(const QString &id);

    // Connects, asking what it needs (passwordWanted, questionAsked), then
    // says connected or failed. A password given here is tried first.
    Q_INVOKABLE void connectPlace(const QString &id, const QString &password = {});
    Q_INVOKABLE void cancel();
    Q_INVOKABLE void disconnectPlace(const QString &id);
    Q_INVOKABLE void answerPassword(const QString &user, const QString &password, bool remember);
    Q_INVOKABLE void answerQuestion(int choice);

    // The hosts in ~/.ssh/config (and what it includes): {name, detail}.
    Q_INVOKABLE QVariantList sshHosts() const;
    static QVariantList parseSshConfig(const QString &file, int depth = 0);

    // sftp://home/, ftp://bob@example.com:2121/
    static QString uriOf(const QVariantMap &place);
    // Drives' network locations with these among them: a connected one in
    // place of gvfs's own entry, the others as not connected.
    QVariantList merge(const QVariantList &network) const;

signals:
    void changed();
    void connectingChanged();
    void connected(const QString &id, const QString &path);
    void disconnected(const QString &id, const QString &root);
    // "" when it was given up rather than went wrong.
    void failed(const QString &id, const QString &message);
    // again: what was given wasn't right.
    void passwordWanted(const QString &id, const QString &message, const QString &user, bool askUser, bool again);
    void questionAsked(const QString &id, const QString &message, const QStringList &choices);

private:
    void load();
    void store();
    void done(const QString &id, const QString &error, bool quiet);
    int indexOf(const QString &id) const;
    // The entry in gvfs's folder that is this place's, "" when not connected.
    QString entryOf(const QVariantMap &place, const QStringList &entries) const;

    QString m_file, m_problem, m_connecting, m_password;
    QList<QVariantMap> m_places;
    bool m_given = false; // the password was tried already
    GMountOperation *m_operation = nullptr;
    GCancellable *m_cancel = nullptr;
};
