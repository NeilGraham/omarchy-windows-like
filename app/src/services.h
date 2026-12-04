#pragma once

#include <QObject>
#include <QProcess>

#include "rowmodel.h"

// Task Manager's Services page: systemd's services, the system's and your
// own, with whether each is running, and Start, Stop and Restart. They are
// asked of systemctl; changing a system service asks for the password the
// usual way (polkit).
class Services : public QObject {
    Q_OBJECT
    Q_PROPERTY(RowModel *model READ model CONSTANT)
    Q_PROPERTY(QString sortKey READ sortKey WRITE setSortKey NOTIFY viewChanged)
    Q_PROPERTY(bool sortDescending READ sortDescending WRITE setSortDescending NOTIFY viewChanged)
    Q_PROPERTY(QString filter READ filter WRITE setFilter NOTIFY viewChanged)
    Q_PROPERTY(QString error READ error NOTIFY errorChanged)

public:
    explicit Services(const QString &systemctl = defaultSystemctl(), QObject *parent = nullptr);
    ~Services() override;

    RowModel *model() { return &m_model; }
    QString sortKey() const { return m_sortKey; }
    bool sortDescending() const { return m_sortDescending; }
    QString filter() const { return m_filter; }
    QString error() const { return m_error; }
    void setSortKey(const QString &key);
    void setSortDescending(bool descending);
    void setFilter(const QString &filter);

    Q_INVOKABLE void refresh();
    // verb: start, stop or restart; scope: system or user.
    Q_INVOKABLE void act(const QString &unit, const QString &scope, const QString &verb);
    Q_INVOKABLE void clearError() { setError({}); }

    // `systemctl list-units --type=service --all --output=json`, as rows.
    static QList<QVariantMap> parseUnits(const QByteArray &json, const QString &scope);
    static QString defaultSystemctl();

signals:
    void viewChanged();
    void errorChanged();

private:
    void rebuild();
    void setError(const QString &error);

    QString m_systemctl;
    RowModel m_model;
    QProcess m_list[2];  // system, user
    QList<QVariantMap> m_units[2];
    QString m_sortKey = "name", m_filter, m_error;
    bool m_sortDescending = false;
};
