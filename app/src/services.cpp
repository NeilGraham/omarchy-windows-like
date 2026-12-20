#include "services.h"

#include <QCoreApplication>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QStandardPaths>
#include <algorithm>

QString Services::defaultSystemctl() {
    return QStandardPaths::findExecutable("systemctl");
}

Services::Services(const QString &systemctl, QObject *parent) : QObject(parent), m_systemctl(systemctl) {
    for (int i = 0; i < 2; ++i) {
        connect(&m_list[i], &QProcess::finished, this, [this, i](int code, QProcess::ExitStatus status) {
            const QByteArray out = m_list[i].readAllStandardOutput();
            if (code != 0 || status != QProcess::NormalExit)
                return;
            m_units[i] = parseUnits(out, i == 0 ? "system" : "user");
            rebuild();
        });
    }
}

Services::~Services() {
    for (QProcess &list : m_list) {
        if (list.state() != QProcess::NotRunning) {
            list.kill();
            list.waitForFinished(1000);
        }
    }
}

QList<QVariantMap> Services::parseUnits(const QByteArray &json, const QString &scope) {
    QList<QVariantMap> out;
    const QJsonArray units = QJsonDocument::fromJson(json).array();
    for (const auto &value : units) {
        const QJsonObject u = value.toObject();
        QString name = u.value("unit").toString();
        // Listed, but not there to start.
        if (name.isEmpty() || u.value("load").toString() == "not-found")
            continue;
        if (name.endsWith(".service"))
            name.chop(8);
        // systemd's escapes ("gtk\x2dlaunch"), as the characters they stand for.
        static const QRegularExpression escaped("\\\\x([0-9a-fA-F]{2})");
        for (auto m = escaped.globalMatch(QString(name)); m.hasNext();) {
            const auto hit = m.next();
            name.replace(hit.captured(0), QString(QChar(hit.captured(1).toInt(nullptr, 16))));
        }
        const QString active = u.value("active").toString(), sub = u.value("sub").toString();
        const bool running = sub == "running" || active == "activating" || active == "reloading";
        out.append({{"key", scope + ":" + name},
                    {"unit", u.value("unit").toString()},
                    {"scope", scope},
                    {"name", name},
                    {"description", u.value("description").toString()},
                    {"running", running},
                    {"status", active == "failed" ? QCoreApplication::translate("Services", "Failed")
                                  : running ? QCoreApplication::translate("Services", "Running")
                                            : QCoreApplication::translate("Services", "Stopped")},
                    {"group", scope == "system" ? QCoreApplication::translate("Services", "System")
                                                : QCoreApplication::translate("Services", "User")}});
    }
    return out;
}

void Services::refresh() {
    if (m_systemctl.isEmpty())
        return;
    for (int i = 0; i < 2; ++i) {
        if (m_list[i].state() != QProcess::NotRunning)
            continue;
        QStringList arguments{"list-units", "--type=service", "--all", "--no-pager", "--output=json"};
        if (i == 1)
            arguments.prepend("--user");
        m_list[i].start(m_systemctl, arguments);
    }
}

void Services::rebuild() {
    const QString needle = m_filter.trimmed().toLower();
    QList<QVariantMap> rows;
    for (const auto &units : m_units)
        for (const QVariantMap &unit : units)
            if (needle.isEmpty() || unit.value("name").toString().toLower().contains(needle)
                || unit.value("description").toString().toLower().contains(needle))
                rows.append(unit);
    const QString key = m_sortKey;
    const bool descending = m_sortDescending;
    std::stable_sort(rows.begin(), rows.end(), [&](const QVariantMap &a, const QVariantMap &b) {
        const int c = QString::localeAwareCompare(a.value(key).toString().toLower(), b.value(key).toString().toLower());
        if (c != 0)
            return descending ? c > 0 : c < 0;
        return a.value("key").toString() < b.value("key").toString();
    });
    m_model.setRows(rows);
}

void Services::act(const QString &unit, const QString &scope, const QString &verb) {
    static const QStringList verbs{"start", "stop", "restart"};
    if (m_systemctl.isEmpty() || unit.isEmpty() || !verbs.contains(verb))
        return;
    auto *process = new QProcess(this);
    QStringList arguments{verb, "--", unit};
    if (scope == "user")
        arguments.prepend("--user");
    connect(process, &QProcess::finished, this, [this, process](int code, QProcess::ExitStatus) {
        if (code != 0)
            setError(QString::fromUtf8(process->readAllStandardError()).trimmed());
        process->deleteLater();
        refresh();
    });
    connect(process, &QProcess::errorOccurred, this, [process](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart)
            process->deleteLater();
    });
    process->start(m_systemctl, arguments);
}

void Services::setSortKey(const QString &key) {
    if (key == m_sortKey)
        return;
    m_sortKey = key;
    rebuild();
    emit viewChanged();
}

void Services::setSortDescending(bool descending) {
    if (descending == m_sortDescending)
        return;
    m_sortDescending = descending;
    rebuild();
    emit viewChanged();
}

void Services::setFilter(const QString &filter) {
    if (filter == m_filter)
        return;
    m_filter = filter;
    rebuild();
    emit viewChanged();
}

void Services::setError(const QString &error) {
    if (error == m_error)
        return;
    m_error = error;
    emit errorChanged();
}
