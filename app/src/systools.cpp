#include "systools.h"
#include "filemanager.h"

#include <QDateTime>
#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJSEngine>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <QSysInfo>
#include <QTimer>
#include <QUrl>

#include <pwd.h>
#include <unistd.h>

SystemTools::SystemTools(bool dryRun, QObject *parent) : QObject(parent), m_dryRun(dryRun) {
    refreshUser();
}

SystemTools::~SystemTools() {
    for (auto it = m_running.keyBegin(); it != m_running.keyEnd(); ++it) {
        QProcess *process = *it;
        process->disconnect(this);
        process->kill();
        process->waitForFinished(500);
        delete process;
    }
}

QString SystemTools::home() const { return QDir::homePath(); }

QString SystemTools::userName() const {
    const QString user = qEnvironmentVariable("USER");
    if (!user.isEmpty())
        return user;
    const passwd *pw = getpwuid(getuid());
    return pw ? QString::fromLocal8Bit(pw->pw_name) : QString();
}

QString SystemTools::fullName() const { return m_fullName; }
QString SystemTools::avatar() const { return m_avatar; }
QString SystemTools::hostName() const { return m_hostName; }

bool SystemTools::laptop() const {
    // A lid, or a battery that is the system's: what omarchy hw laptop asks.
    if (!QDir("/proc/acpi/button/lid").entryList(QDir::Dirs | QDir::NoDotAndDotDot).isEmpty())
        return true;
    const QStringList supplies = QDir("/sys/class/power_supply").entryList(QDir::Dirs | QDir::NoDotAndDotDot | QDir::System);
    for (const QString &supply : supplies) {
        QFile type("/sys/class/power_supply/" + supply + "/type");
        QFile scope("/sys/class/power_supply/" + supply + "/scope");
        if (type.open(QIODevice::ReadOnly) && type.readAll().trimmed() == "Battery"
            && !(scope.open(QIODevice::ReadOnly) && scope.readAll().trimmed() == "Device"))
            return true;
    }
    return false;
}

void SystemTools::refreshUser() {
    const passwd *pw = getpwuid(getuid());
    QString gecos = pw && pw->pw_gecos ? QString::fromLocal8Bit(pw->pw_gecos).section(',', 0, 0).trimmed() : QString();
    const QString name = gecos.isEmpty() ? userName() : gecos;
    QString avatar;
    for (const QString &candidate : {QDir::homePath() + "/.face", QDir::homePath() + "/.face.icon",
                                     "/var/lib/AccountsService/icons/" + userName()}) {
        if (QFileInfo(candidate).isReadable() && QFileInfo(candidate).size() > 0) {
            avatar = QUrl::fromLocalFile(candidate).toString();
            break;
        }
    }
    QString host = QSysInfo::machineHostName();
    if (name != m_fullName || avatar != m_avatar) {
        m_fullName = name;
        m_avatar = avatar;
        emit userChanged();
    }
    if (host != m_hostName) {
        m_hostName = host;
        emit hostNameChanged();
    }
}

void SystemTools::run(const QStringList &command, const QJSValue &callback, int timeoutMs) {
    start(command, callback, timeoutMs, false);
}

void SystemTools::runJson(const QStringList &command, const QJSValue &callback, int timeoutMs) {
    start(command, callback, timeoutMs, true);
}

void SystemTools::start(const QStringList &command, const QJSValue &callback, int timeoutMs, bool json) {
    if (m_dryRun || command.isEmpty())
        return;
    auto *process = new QProcess(this);
    m_running.insert(process, {callback, json});
    emit runningChanged();
    process->setProcessChannelMode(QProcess::SeparateChannels);
    connect(process, &QProcess::finished, this, [this, process](int code, QProcess::ExitStatus status) {
        finish(process, status == QProcess::NormalExit ? code : -1);
    });
    connect(process, &QProcess::errorOccurred, this, [this, process](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart)
            finish(process, -1);
    });
    if (timeoutMs > 0) {
        QPointer<QProcess> guard(process);
        QTimer::singleShot(timeoutMs, this, [guard] {
            if (guard && guard->state() != QProcess::NotRunning)
                guard->kill();
        });
    }
    process->start(command.first(), command.mid(1));
}

void SystemTools::finish(QProcess *process, int exitCode) {
    if (!m_running.contains(process))
        return;
    const Pending pending = m_running.take(process);
    emit runningChanged();
    const QString out = QString::fromUtf8(process->readAllStandardOutput());
    const QString err = QString::fromUtf8(process->readAllStandardError());
    process->deleteLater();
    QJSValue callback = pending.callback;
    if (!callback.isCallable())
        return;
    QJSEngine *engine = m_engine ? m_engine : qjsEngine(this);
    if (pending.json) {
        // Parsed by the engine's own JSON.parse, so lists are real arrays
        // (Array.isArray), not a QVariantList dressed as one.
        QJsonParseError error;
        QJsonDocument::fromJson(out.toUtf8(), &error);
        bool ok = exitCode == 0 && error.error == QJsonParseError::NoError && engine;
        QJSValue value;
        if (ok) {
            value = engine->globalObject().property("JSON").property("parse").call({QJSValue(out)});
            ok = !value.isError();
        }
        callback.call({QJSValue(ok), ok ? value : QJSValue()});
    } else {
        callback.call({QJSValue(exitCode), QJSValue(out), QJSValue(err)});
    }
}

bool SystemTools::launch(const QStringList &command) {
    if (m_dryRun || command.isEmpty())
        return false;
    if (!which("uwsm-app").isEmpty())
        return QProcess::startDetached("uwsm-app", QStringList{"--"} + command);
    return QProcess::startDetached(command.first(), command.mid(1));
}

QString SystemTools::quote(const QString &argument) {
    static const QRegularExpression plain("^[A-Za-z0-9_./:=@%+,-]+$");
    if (plain.match(argument).hasMatch())
        return argument;
    QString quoted = argument;
    quoted.replace("'", "'\\''");
    return "'" + quoted + "'";
}

bool SystemTools::terminal(const QStringList &command, const QJSValue &callback) {
    if (m_dryRun || command.isEmpty())
        return false;
    QStringList quoted;
    for (const QString &argument : command)
        quoted << quote(argument);
    const QString line = quoted.join(' ');
    QStringList full;
    if (!which("omarchy-launch-floating-terminal-with-presentation").isEmpty())
        full = {"omarchy-launch-floating-terminal-with-presentation", line};
    else if (!which("xdg-terminal-exec").isEmpty())
        full = {"xdg-terminal-exec", "sh", "-c", line + "; printf '\\nPress Enter to close. '; read _"};
    else
        return false;
    // Waited on (not detached), so the page can look again when it is done.
    run(full, callback, 0);
    return true;
}

bool SystemTools::openUrl(const QString &url) {
    if (m_dryRun)
        return false;
    return QDesktopServices::openUrl(QUrl::fromUserInput(url));
}

bool SystemTools::openFolder(const QString &pathOrFile, bool create) {
    if (m_dryRun || pathOrFile.isEmpty())
        return false;
    QString path = pathOrFile.startsWith("file:") ? QUrl(pathOrFile).toLocalFile() : expand(pathOrFile);
    if (create)
        QDir().mkpath(path);
    return FileManagerService::openFolder(QDir::cleanPath(path));
}

QVariantMap SystemTools::chooserOptions(const QVariantMap &options) {
    QVariantList filters;
    for (const QVariant &v : options.value("filters").toList()) {
        const QVariantMap f = v.toMap();
        filters << QVariantMap{{"name", f.value("name").toString()}, {"patterns", f.value("patterns").toStringList()},
                               {"mimes", f.value("mimes").toStringList()}};
    }
    QString folder = options.value("folder").toString();
    if (folder.startsWith("file:"))
        folder = QUrl(folder).toLocalFile();
    else if (folder == "~" || folder.startsWith("~/"))
        folder = QDir::homePath() + folder.mid(1);
    const bool save = options.value("save").toBool();
    return {{"mode", save ? "save" : "open"},
            {"title", options.value("title").toString()},
            {"acceptLabel", options.value("acceptLabel").toString()},
            {"modal", true},
            {"multiple", !save && options.value("multiple").toBool()},
            {"directory", !save && options.value("directory").toBool()},
            {"filters", filters},
            {"currentFilter", filters.isEmpty() ? -1 : 0},
            {"choices", QVariantList()},
            {"currentName", options.value("currentName").toString()},
            {"currentFolder", folder},
            {"currentFile", QString()},
            {"files", QStringList()}};
}

void SystemTools::chooseFile(const QVariantMap &options, const QJSValue &callback) {
    if (m_dryRun || !m_chooser)
        return;
    QPointer<SystemTools> self(this);
    QJSValue call = callback;
    m_chooser(chooserOptions(options), [self, call](const QStringList &paths, bool chosen) mutable {
        if (!self || !call.isCallable())
            return;
        QJSEngine *engine = self->m_engine ? self->m_engine : qjsEngine(self);
        call.call({chosen && engine ? engine->toScriptValue(paths) : QJSValue(QJSValue::NullValue)});
    });
}

QString SystemTools::expand(const QString &path) const {
    if (path == "~")
        return QDir::homePath();
    if (path.startsWith("~/"))
        return QDir::homePath() + path.mid(1);
    return path;
}

QString SystemTools::readFile(const QString &path) const {
    QFile file(expand(path));
    if (!file.open(QIODevice::ReadOnly))
        return {};
    return QString::fromUtf8(file.readAll());
}

bool SystemTools::writeFile(const QString &path, const QString &text) {
    if (m_dryRun)
        return true;
    const QString full = expand(path);
    QDir().mkpath(QFileInfo(full).absolutePath());
    QSaveFile file(full);
    if (!file.open(QIODevice::WriteOnly))
        return false;
    file.write(text.toUtf8());
    return file.commit();
}

bool SystemTools::exists(const QString &path) const { return QFileInfo::exists(expand(path)); }

QStringList SystemTools::list(const QString &directory, const QStringList &nameFilters) const {
    return QDir(expand(directory)).entryList(nameFilters, QDir::AllEntries | QDir::NoDotAndDotDot, QDir::Name);
}

QString SystemTools::which(const QString &program) const { return QStandardPaths::findExecutable(program); }

QString SystemTools::env(const QString &name) const { return qEnvironmentVariable(name.toUtf8().constData()); }

bool SystemTools::backup(const QString &path) const {
    if (m_dryRun)
        return true;
    const QString full = expand(path);
    if (!QFileInfo::exists(full))
        return true;
    return QFile::copy(full, full + ".bak." + QString::number(QDateTime::currentSecsSinceEpoch()));
}

QString SystemTools::formatBytes(double bytes) const {
    static const char *units[] = {"bytes", "KB", "MB", "GB", "TB", "PB"};
    int unit = 0;
    while (bytes >= 1024 && unit < 5) {
        bytes /= 1024;
        ++unit;
    }
    if (unit == 0)
        return QString::number(qRound64(bytes)) + " " + units[0];
    return QString::number(bytes, 'f', bytes < 10 ? 1 : 0) + " " + units[unit];
}
