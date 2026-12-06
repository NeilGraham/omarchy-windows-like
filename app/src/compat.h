#pragma once

#include <QJsonDocument>
#include <QObject>
#include <QProcess>
#include <QSet>
#include <QVariant>
#include <functional>

// Running Windows programs, for the Compatibility page: what
// `omarchy-windows-like compat …` reports (whether it's ready, the layers and
// their versions, the programs installed, the Windows system and its
// snapshots) and the things it can be asked to do.
//
// Questions (`compat status --json` and the rest) run side by side and never
// hold the window up. Things that change something (a download, an uninstall,
// a reset) run one after another, and the page shows which one is running.
// Programs, tools and the terminal that installs packages are started and
// left to themselves. The choices themselves (which layer, which folders) are
// settings like any other and go through Backend.
class Compat : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool available READ available CONSTANT)
    Q_PROPERTY(bool loaded READ loaded NOTIFY changed)
    Q_PROPERTY(QString problem READ problem NOTIFY changed)
    Q_PROPERTY(QVariantMap status READ status NOTIFY changed)
    Q_PROPERTY(QVariantList layers READ layers NOTIFY changed)
    Q_PROPERTY(QVariantList versions READ versions NOTIFY changed)
    Q_PROPERTY(QVariantList programs READ programs NOTIFY changed)
    Q_PROPERTY(QVariantList snapshots READ snapshots NOTIFY changed)
    Q_PROPERTY(QVariantList environments READ environments NOTIFY changed)
    Q_PROPERTY(QString leftoversProgram READ leftoversProgram NOTIFY leftoversChanged)
    Q_PROPERTY(QVariantMap leftovers READ leftovers NOTIFY leftoversChanged)
    Q_PROPERTY(bool leftoversLoading READ leftoversLoading NOTIFY leftoversChanged)
    Q_PROPERTY(QString filesProgram READ filesProgram NOTIFY filesChanged)
    Q_PROPERTY(QVariantMap files READ files NOTIFY filesChanged)
    Q_PROPERTY(bool filesLoading READ filesLoading NOTIFY filesChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY statusChanged)
    Q_PROPERTY(QString doing READ doing NOTIFY statusChanged)
    Q_PROPERTY(QString error READ error NOTIFY statusChanged)

public:
    struct Tools {
        QString command;       // omarchy-windows-like
        QStringList opener;    // run with the folder to open after it
        // A terminal for `compat install`; "{}" in it becomes the command line.
        QStringList terminal;
        QString logs;          // the folder the runner writes its logs to
    };
    // Tests pass a fake command; the defaults are the real ones.
    explicit Compat(const Tools &tools = defaultTools(), QObject *parent = nullptr);
    ~Compat() override;

    // The command was found; without it there is nothing to ask.
    bool available() const { return !m_tools.command.isEmpty(); }
    // `compat status` has answered (or failed) at least once.
    bool loaded() const { return m_loaded; }
    // Why status couldn't be read, when it couldn't.
    QString problem() const { return m_problem; }
    QVariantMap status() const { return m_status; }
    QVariantList layers() const { return m_layers; }
    QVariantList versions() const { return m_versions; }
    QVariantList programs() const { return m_programs; }
    QVariantList snapshots() const { return m_snapshots; }
    // Separate Windows: prefixes of their own, for programs that don't get
    // on with the shared one (`compat environments`).
    QVariantList environments() const { return m_environments; }
    // What is still recorded for a program once its uninstaller has run
    // (`compat leftovers <id>`), for the list to tick from.
    QString leftoversProgram() const { return m_leftoversProgram; }
    QVariantMap leftovers() const { return m_leftovers; }
    bool leftoversLoading() const { return m_asking.contains("leftovers"); }
    // What one program created, by folder (`compat files <id>`).
    QString filesProgram() const { return m_filesProgram; }
    QVariantMap files() const { return m_files; }
    bool filesLoading() const { return m_asking.contains("files"); }
    bool busy() const { return m_action != nullptr; }
    // What is being done, for the page to say ("Downloading GE-Proton11-16…").
    QString doing() const { return m_doing; }
    QString error() const { return m_error; }

    // Asks about everything again; the page calls it when it's shown.
    Q_INVOKABLE void refresh();
    // Asks only whether it's ready and what is running: while the page is in front.
    Q_INVOKABLE void poll();
    Q_INVOKABLE void refreshVersions();
    // The same, asking the releases pages what's new rather than what was last heard.
    Q_INVOKABLE void checkForUpdates();
    Q_INVOKABLE void loadFiles(const QString &program);
    // Asks what a program left behind; leftoversLoaded says when it's known.
    Q_INVOKABLE void loadLeftovers(const QString &program);

    // Opens a terminal that installs what the layer needs, so the password
    // prompt is the usual one.
    Q_INVOKABLE void install(const QString &layer = {});
    Q_INVOKABLE void downloadVersion(const QString &name);
    Q_INVOKABLE void removeVersion(const QString &name);
    // Runs a Windows program (a path, or the file: URL a file dialog gives).
    Q_INVOKABLE void run(const QString &file);
    // Runs an installer into a Windows of its own, named after the installer
    // unless a name is given.
    Q_INVOKABLE void runSeparate(const QString &file, const QString &name = {});
    // winecfg, regedit, control, uninstaller, taskmgr, explorer, winetricks,
    // cmd; in the shared Windows, or in a separate one by its name.
    Q_INVOKABLE void tool(const QString &name, const QString &environment = {});
    Q_INVOKABLE void kill();
    Q_INVOKABLE void sync();
    Q_INVOKABLE void uninstall(const QString &program, bool leftovers);
    Q_INVOKABLE void undo(const QString &program);
    // Removes exactly these groups of what a program left behind.
    Q_INVOKABLE void removeLeftovers(const QString &program, const QStringList &groups);
    // A separate Windows' own layer ("layer") or version ("version").
    Q_INVOKABLE void setEnvironment(const QString &name, const QString &key, const QString &value);
    Q_INVOKABLE void removeEnvironment(const QString &name);
    // Gives a program a Windows of its own (a copy of the shared one with the
    // same files, settings and saves), or takes it back.
    Q_INVOKABLE void setOwnWindows(const QString &program, bool on);
    // Offers a program under Open with: "on", "links" (its links too) or "off".
    Q_INVOKABLE void offerFor(const QString &program, const QString &what);
    Q_INVOKABLE void snapshot(const QString &label = {});
    Q_INVOKABLE void restore(const QString &snapshot);
    Q_INVOKABLE void reset();
    Q_INVOKABLE void moveFolder(const QString &key, const QString &path);
    Q_INVOKABLE void associate(bool on);
    // Opens a folder in Files.
    Q_INVOKABLE void open(const QString &path);
    Q_INVOKABLE void openLogs();
    Q_INVOKABLE void clearError() { setError({}); }

    // The path in the file: URL a file dialog gives.
    Q_INVOKABLE QString pathOf(const QString &fileOrUrl) const { return localPath(fileOrUrl); }
    // A program's name from its id, for titles.
    Q_INVOKABLE QString programName(const QString &program) const;
    Q_INVOKABLE QString formatSize(double bytes) const;

    // Adds "sizeText" ("257 MB") beside every "size" in what a command printed.
    static QVariant withSizes(const QVariant &value);
    // A path from a file dialog's URL; anything else as it is.
    static QString localPath(const QString &fileOrUrl);
    static QString shellQuoted(const QStringList &arguments);
    // A checkout named by OMARCHY_WINDOWS_LIKE_ROOT, else where Backend finds it.
    static QString findCommand();
    static Tools defaultTools();

signals:
    void changed();
    void filesChanged();
    void leftoversChanged();
    void leftoversLoaded(const QString &program);
    void statusChanged();
    // Each thing done, with how it was asked for and whether it worked.
    void finished(const QStringList &arguments, bool ok);

private:
    struct Action {
        QStringList arguments;
        QString doing;
    };
    // Runs a question; `done` gets what it printed. One of each at a time.
    void ask(const QString &key, const QStringList &arguments, std::function<void(const QJsonDocument &)> done,
             std::function<void(const QString &)> failed = {});
    void act(const QStringList &arguments, const QString &doing);
    void next();
    bool launch(const QString &program, const QStringList &arguments, const QString &what);
    void setError(const QString &error);
    template <typename T> void set(T &member, const T &value);

    Tools m_tools;
    bool m_loaded = false;
    QString m_problem;
    QVariantMap m_status, m_files;
    QVariantList m_layers, m_versions, m_programs, m_snapshots, m_environments;
    QVariantMap m_leftovers;
    QString m_filesProgram, m_leftoversProgram;
    QSet<QString> m_asking;
    QList<QProcess *> m_questions;
    QList<Action> m_queue;
    QProcess *m_action = nullptr;
    QString m_doing, m_error;
};
