#include "compat.h"

#include "backend.h"
#include "drives.h"

#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonObject>
#include <QStandardPaths>
#include <QTimer>
#include <QUrl>

namespace {

// The end of what a command wrote, which is where it says what went wrong.
QString lastLines(const QByteArray &output, int count = 3) {
    const QStringList lines = QString::fromUtf8(output).trimmed().split('\n', Qt::SkipEmptyParts);
    return lines.mid(qMax(0, lines.size() - count)).join('\n');
}

} // namespace

QString Compat::findCommand() {
    const QString root = qEnvironmentVariable("OMARCHY_WINDOWS_LIKE_ROOT");
    if (!root.isEmpty() && QFileInfo(root + "/bin/omarchy-windows-like").isExecutable())
        return root + "/bin/omarchy-windows-like";
    return Backend::findApplyCommand();
}

Compat::Tools Compat::defaultTools() {
    Tools tools;
    tools.command = findCommand();
    tools.opener = Drives::defaultTools().opener;
    // Omarchy's own floating terminal, which says Done or Failed at the end;
    // else any terminal, kept open so the outcome can be read.
    if (!QStandardPaths::findExecutable("omarchy-launch-floating-terminal-with-presentation").isEmpty())
        tools.terminal = {"omarchy-launch-floating-terminal-with-presentation", "{}"};
    else if (!QStandardPaths::findExecutable("xdg-terminal-exec").isEmpty())
        tools.terminal = {"xdg-terminal-exec", "sh", "-c", "{}; printf '\\nPress Enter to close. '; read _"};
    // Where the runner keeps its state (OWL_STATE_DIR moves it, for its tests).
    QString state = qEnvironmentVariable("OWL_STATE_DIR");
    if (state.isEmpty())
        state = QDir::homePath() + "/.local/state/omarchy-windows-like";
    tools.logs = state + "/compat";
    return tools;
}

Compat::Compat(const Tools &tools, QObject *parent) : QObject(parent), m_tools(tools) {
    if (!available())
        m_problem = tr("omarchy-windows-like isn't installed: run its setup first.");
}

Compat::~Compat() {
    // Questions can be dropped. Something being done gets a moment to end.
    for (QProcess *process : std::as_const(m_questions)) {
        process->disconnect(this);
        process->kill();
        process->waitForFinished(500);
    }
    if (m_action) {
        m_action->disconnect(this);
        m_action->waitForFinished(2000);
    }
}

QVariant Compat::withSizes(const QVariant &value) {
    if (value.typeId() == QMetaType::QVariantList) {
        QVariantList list = value.toList();
        for (auto &item : list)
            item = withSizes(item);
        return list;
    }
    if (value.typeId() == QMetaType::QVariantMap) {
        QVariantMap map = value.toMap();
        for (auto it = map.begin(); it != map.end(); ++it)
            it.value() = withSizes(it.value());
        const QVariant size = map.value("size");
        if (size.typeId() == QMetaType::Double || size.typeId() == QMetaType::LongLong || size.typeId() == QMetaType::Int)
            map.insert("sizeText", Drives::formatSize(qint64(size.toDouble())));
        return map;
    }
    return value;
}

QString Compat::localPath(const QString &fileOrUrl) {
    return fileOrUrl.startsWith("file:") ? QUrl(fileOrUrl).toLocalFile() : fileOrUrl;
}

QString Compat::shellQuoted(const QStringList &arguments) {
    QStringList out;
    for (QString argument : arguments)
        out << "'" + argument.replace("'", "'\\''") + "'";
    return out.join(' ');
}

QString Compat::formatSize(double bytes) const {
    return Drives::formatSize(qint64(bytes));
}

QString Compat::programName(const QString &program) const {
    for (const auto &item : m_programs)
        if (item.toMap().value("id").toString() == program)
            return item.toMap().value("name").toString();
    return {};
}

template <typename T> void Compat::set(T &member, const T &value) {
    // The same answer again doesn't rebuild the page's lists.
    if (member == value)
        return;
    member = value;
    emit changed();
}

void Compat::setError(const QString &error) {
    if (m_error == error)
        return;
    m_error = error;
    emit statusChanged();
}

// ---------- Questions ----------

void Compat::ask(const QString &key, const QStringList &arguments, std::function<void(const QJsonDocument &)> done,
                 std::function<void(const QString &)> failed) {
    if (!available() || m_asking.contains(key))
        return;
    auto *process = new QProcess(this);
    m_asking << key;
    m_questions << process;
    auto end = [this, process, key] {
        m_asking.remove(key);
        m_questions.removeAll(process);
        process->deleteLater();
    };
    connect(process, &QProcess::finished, this, [=](int code, QProcess::ExitStatus status) {
        end();
        QJsonParseError parse;
        const QJsonDocument document = QJsonDocument::fromJson(process->readAllStandardOutput(), &parse);
        if (status == QProcess::NormalExit && code == 0 && parse.error == QJsonParseError::NoError)
            done(document);
        else if (failed)
            failed(lastLines(process->readAllStandardError()));
    });
    connect(process, &QProcess::errorOccurred, this, [=](QProcess::ProcessError error) {
        // Only a program that never started doesn't also finish.
        if (error != QProcess::FailedToStart)
            return;
        end();
        if (failed)
            failed(tr("Couldn't run %1.").arg(m_tools.command));
    });
    // A question that hangs (a folder on a share that's gone) is given up on.
    QTimer::singleShot(30000, process, &QProcess::kill);
    process->start(m_tools.command, arguments);
}

void Compat::poll() {
    ask("status", {"compat", "status", "--json"}, [this](const QJsonDocument &document) {
        const QVariantMap status = withSizes(document.object().toVariantMap()).toMap();
        // Programs opening and closing is when programs get installed and
        // removed, and snapshots taken.
        const bool wasRunning = !m_status.value("running").toList().isEmpty();
        const bool running = !status.value("running").toList().isEmpty();
        const bool first = !m_loaded;
        m_loaded = true;
        if (first || !m_problem.isEmpty() || status != m_status) {
            m_problem.clear();
            m_status = status;
            emit changed();
        }
        if (wasRunning != running)
            refresh();
    }, [this](const QString &message) {
        m_loaded = true;
        m_problem = message.isEmpty() ? tr("omarchy-windows-like didn't say whether Windows programs can run.") : message;
        emit changed();
    });
}

void Compat::refreshVersions() {
    ask("versions", {"compat", "versions", "--json"},
        [this](const QJsonDocument &document) { set(m_versions, withSizes(document.array().toVariantList()).toList()); });
}

void Compat::checkForUpdates() {
    ask("versions", {"compat", "versions", "--json", "--refresh"},
        [this](const QJsonDocument &document) { set(m_versions, withSizes(document.array().toVariantList()).toList()); });
}

void Compat::refresh() {
    poll();
    ask("layers", {"compat", "layers", "--json"},
        [this](const QJsonDocument &document) { set(m_layers, document.array().toVariantList()); });
    refreshVersions();
    ask("programs", {"compat", "programs", "--json"},
        [this](const QJsonDocument &document) { set(m_programs, withSizes(document.array().toVariantList()).toList()); });
    ask("snapshots", {"compat", "snapshots", "--json"},
        [this](const QJsonDocument &document) { set(m_snapshots, withSizes(document.array().toVariantList()).toList()); });
    ask("environments", {"compat", "environments", "--json"},
        [this](const QJsonDocument &document) { set(m_environments, withSizes(document.array().toVariantList()).toList()); });
    if (!m_filesProgram.isEmpty())
        loadFiles(m_filesProgram);
}

void Compat::loadLeftovers(const QString &program) {
    if (program.isEmpty() || m_asking.contains("leftovers"))
        return;
    m_leftoversProgram = program;
    m_leftovers.clear();
    auto answered = [this, program](const QVariantMap &leftovers) {
        m_leftovers = leftovers;
        emit leftoversChanged();
        emit leftoversLoaded(program);
    };
    ask("leftovers", {"compat", "leftovers", program, "--json"},
        [answered](const QJsonDocument &document) { answered(withSizes(document.object().toVariantMap()).toMap()); },
        [answered](const QString &) { answered({}); });
    emit leftoversChanged();
}

void Compat::loadFiles(const QString &program) {
    if (program != m_filesProgram) {
        m_filesProgram = program;
        m_files.clear();
        emit filesChanged();
    }
    if (program.isEmpty() || m_asking.contains("files"))
        return;
    auto answered = [this, program](const QVariantMap &files) {
        // Another program was asked for meanwhile: ask about that one.
        if (program != m_filesProgram) {
            QTimer::singleShot(0, this, [this] { loadFiles(m_filesProgram); });
            return;
        }
        m_files = files;
        emit filesChanged();
    };
    ask("files", {"compat", "files", program, "--json"},
        [answered](const QJsonDocument &document) { answered(withSizes(document.object().toVariantMap()).toMap()); },
        [answered](const QString &) { answered({}); });
    emit filesChanged();
}

// ---------- Things to do ----------

void Compat::act(const QStringList &arguments, const QString &doing) {
    if (!available()) {
        setError(m_problem);
        return;
    }
    m_queue << Action{arguments, doing};
    if (!m_action)
        next();
}

void Compat::next() {
    if (m_action || m_queue.isEmpty())
        return;
    const Action action = m_queue.takeFirst();
    auto *process = m_action = new QProcess(this);
    m_doing = action.doing;
    m_error.clear();
    emit statusChanged();
    auto end = [this, process, action](bool ok, const QString &message) {
        m_action = nullptr;
        m_doing.clear();
        process->deleteLater();
        if (!ok) {
            // What was to follow counted on this one (a snapshot after closing
            // the programs), so it isn't done either.
            m_queue.clear();
            m_error = message;
        }
        emit statusChanged();
        emit finished(action.arguments, ok);
        if (m_queue.isEmpty())
            refresh();
        next();
    };
    connect(process, &QProcess::finished, this, [=](int code, QProcess::ExitStatus status) {
        QString message = lastLines(process->readAllStandardError());
        if (message.isEmpty())
            message = lastLines(process->readAllStandardOutput());
        if (message.isEmpty())
            message = tr("That didn't work (%1).").arg(action.arguments.join(' '));
        end(status == QProcess::NormalExit && code == 0, message);
    });
    connect(process, &QProcess::errorOccurred, this, [=](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart)
            end(false, tr("Couldn't run %1.").arg(m_tools.command));
    });
    process->start(m_tools.command, action.arguments);
}

// Started and left alone: it outlives this window.
bool Compat::launch(const QString &program, const QStringList &arguments, const QString &what) {
    if (!program.isEmpty() && QProcess::startDetached(program, arguments)) {
        setError({});
        return true;
    }
    setError(tr("Couldn't open %1.").arg(what));
    return false;
}

void Compat::install(const QString &layer) {
    if (!available()) {
        setError(m_problem);
        return;
    }
    QStringList command{m_tools.command, "compat", "install"};
    if (!layer.isEmpty())
        command << "--layer" << layer;
    if (m_tools.terminal.isEmpty()) {
        setError(tr("No terminal was found. Run this in one: %1").arg(shellQuoted(command)));
        return;
    }
    QStringList terminal = m_tools.terminal;
    for (auto &argument : terminal)
        argument.replace("{}", shellQuoted(command));
    launch(terminal.first(), terminal.mid(1), tr("a terminal"));
}

void Compat::downloadVersion(const QString &name) {
    act({"compat", "versions", "download", name}, tr("Downloading %1…").arg(name));
}

void Compat::removeVersion(const QString &name) {
    act({"compat", "versions", "remove", name}, tr("Removing %1…").arg(name));
}

void Compat::run(const QString &file) {
    const QString path = localPath(file);
    if (!path.isEmpty() && available())
        launch(m_tools.command, {"run", path}, QFileInfo(path).fileName());
}

void Compat::runSeparate(const QString &file, const QString &name) {
    const QString path = localPath(file);
    if (!path.isEmpty() && available())
        launch(m_tools.command, {"run", name.isEmpty() ? QString("--separate") : "--separate=" + name, path},
               QFileInfo(path).fileName());
}

void Compat::tool(const QString &name, const QString &environment) {
    if (!available())
        return;
    QStringList arguments{"run"};
    if (!environment.isEmpty())
        arguments << "--environment" << environment;
    launch(m_tools.command, arguments << "--tool" << name, name);
}

void Compat::kill() {
    act({"compat", "kill"}, tr("Closing Windows programs…"));
}

void Compat::sync() {
    act({"compat", "sync"}, tr("Updating shortcuts…"));
}

void Compat::uninstall(const QString &program, bool leftovers) {
    QStringList arguments{"compat", "uninstall", program};
    if (leftovers)
        arguments << "--leftovers";
    const QString name = programName(program);
    act(arguments, tr("Uninstalling %1…").arg(name.isEmpty() ? program : name));
}

void Compat::undo(const QString &program) {
    const QString name = programName(program);
    act({"compat", "undo", program}, tr("Taking back the install of %1…").arg(name.isEmpty() ? program : name));
}

void Compat::removeLeftovers(const QString &program, const QStringList &groups) {
    if (groups.isEmpty())
        return;
    const QString name = programName(program);
    act({"compat", "leftovers", program, "remove", "--groups", groups.join(',')},
        tr("Removing what %1 left behind…").arg(name.isEmpty() ? program : name));
}

void Compat::setEnvironment(const QString &name, const QString &key, const QString &value) {
    act({"compat", "environment", "set", name, key, value}, {});
}

void Compat::removeEnvironment(const QString &name) {
    act({"compat", "environment", "remove", name, "--yes"}, tr("Removing %1…").arg(name));
}

void Compat::setOwnWindows(const QString &program, bool on) {
    act({"compat", "own", program, on ? "on" : "off"}, on ? tr("Making a Windows of its own…") : tr("Going back to the shared Windows…"));
}

void Compat::offerFor(const QString &program, const QString &what) {
    act({"compat", "open-with", program, what}, {});
}

void Compat::snapshot(const QString &label) {
    QStringList arguments{"compat", "snapshot"};
    if (!label.isEmpty())
        arguments << label;
    act(arguments, tr("Taking a snapshot…"));
}

void Compat::restore(const QString &snapshot) {
    act({"compat", "restore", snapshot}, tr("Going back to the snapshot…"));
}

void Compat::reset() {
    act({"compat", "reset", "--yes"}, tr("Resetting Windows…"));
}

void Compat::moveFolder(const QString &key, const QString &path) {
    const QString target = localPath(path);
    if (!target.isEmpty())
        act({"compat", "folders", "move", key, target}, tr("Moving the folder…"));
}

void Compat::associate(bool on) {
    act({"compat", "associate", on ? "on" : "off"}, {});
}

void Compat::open(const QString &path) {
    if (!QFileInfo::exists(path)) {
        setError(tr("%1 isn't there yet.").arg(path));
        return;
    }
    if (m_tools.opener.isEmpty())
        setError(tr("Couldn't open %1.").arg(path));
    else
        launch(m_tools.opener.first(), m_tools.opener.mid(1) << path, path);
}

void Compat::openLogs() {
    open(m_tools.logs);
}
