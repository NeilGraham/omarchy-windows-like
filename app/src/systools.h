#pragma once

#include <QHash>
#include <QJSValue>

class QJSEngine;
#include <QObject>
#include <QPointer>
#include <QProcess>
#include <QStringList>
#include <QVariant>
#include <functional>

// What the Settings pages ask of the system, for QML (`sys`): commands run
// without a shell, their output handed to a callback; small files read and
// written; commands that need a password run in Omarchy's floating terminal.
//
//   sys.run(["omarchy", "network", "wifi", "status", "--json"], (code, out, err) => ...)
//   sys.runJson(["omarchy", "bluetooth", "status", "--json"], (ok, value) => ...)
//
// A command that outlives its timeout is killed and calls back with code -1.
// In a dry run (the search index is being written, a screenshot of a page
// is taken with --dry-run) nothing is run or written: run() calls back never,
// and writeFile() says it worked.
class SystemTools : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool dryRun READ dryRun CONSTANT)
    Q_PROPERTY(QString home READ home CONSTANT)
    Q_PROPERTY(QString userName READ userName CONSTANT)
    Q_PROPERTY(QString fullName READ fullName NOTIFY userChanged)
    Q_PROPERTY(QString avatar READ avatar NOTIFY userChanged)
    Q_PROPERTY(QString hostName READ hostName NOTIFY hostNameChanged)
    Q_PROPERTY(bool laptop READ laptop CONSTANT)
    Q_PROPERTY(int running READ running NOTIFY runningChanged)

public:
    explicit SystemTools(bool dryRun = false, QObject *parent = nullptr);
    // The engine the callbacks belong to (for JSON values): sys is a context
    // property, which the engine doesn't own, so it can't be found from it.
    void setEngine(QJSEngine *engine) { m_engine = engine; }
    ~SystemTools() override;

    bool dryRun() const { return m_dryRun; }
    QString home() const;
    QString userName() const;
    QString fullName() const;
    // ~/.face (or AccountsService's picture of the user); "" when there is none.
    QString avatar() const;
    QString hostName() const;
    bool laptop() const;
    int running() const { return m_running.size(); }

    // callback(exitCode, stdout, stderr); exitCode -1 when it didn't start or timed out.
    Q_INVOKABLE void run(const QStringList &command, const QJSValue &callback = QJSValue(), int timeoutMs = 20000);
    // callback(ok, value): stdout parsed as JSON (ok false when it isn't, or the command failed).
    Q_INVOKABLE void runJson(const QStringList &command, const QJSValue &callback, int timeoutMs = 20000);
    // Started and left to run (an app, a switcher): through uwsm-app when there is one.
    Q_INVOKABLE bool launch(const QStringList &command);
    // In Omarchy's floating terminal (which says Done or Failed at the end),
    // for anything that asks for a password or takes a while to watch.
    // callback(exitCode) when the terminal closes.
    Q_INVOKABLE bool terminal(const QStringList &command, const QJSValue &callback = QJSValue());
    Q_INVOKABLE bool openUrl(const QString &url);
    // A folder, or a file shown in its folder: in File Explorer while it is
    // picked to open folders (files.fileManager), else with the desktop's
    // own (Files). create: make the folder first when it isn't there.
    Q_INVOKABLE bool openFolder(const QString &pathOrFile, bool create = false);
    // Choosing a file or a folder: File Explorer's Open / Save As dialog,
    // in this app, whatever the portal is set to. options: { title,
    // acceptLabel, folder, filters: [{ name, patterns }], multiple,
    // directory, save, currentName }. callback(paths), or callback(null)
    // when cancelled. In a dry run nothing opens and it never calls back.
    Q_INVOKABLE void chooseFile(const QVariantMap &options, const QJSValue &callback);
    // The dialog's options (FileChooserService's form) for chooseFile's.
    static QVariantMap chooserOptions(const QVariantMap &options);
    // How the dialog is shown: set by main (filechooser.h), so this stays
    // free of the window's parts. done(paths, chosen).
    using Chooser = std::function<void(const QVariantMap &options, std::function<void(const QStringList &, bool)> done)>;
    void setChooser(Chooser chooser) { m_chooser = std::move(chooser); }

    Q_INVOKABLE QString readFile(const QString &path) const;
    // Written whole and atomically, its folder made first; ~ is the home.
    Q_INVOKABLE bool writeFile(const QString &path, const QString &text);
    Q_INVOKABLE bool exists(const QString &path) const;
    Q_INVOKABLE QStringList list(const QString &directory, const QStringList &nameFilters = {}) const;
    Q_INVOKABLE QString which(const QString &program) const;
    Q_INVOKABLE QString env(const QString &name) const;
    // A copy beside the file, as Omarchy keeps them: <file>.bak.<seconds>.
    Q_INVOKABLE bool backup(const QString &path) const;
    Q_INVOKABLE QString expand(const QString &path) const;
    // 1536 -> "1.5 KB", as Windows writes sizes.
    Q_INVOKABLE QString formatBytes(double bytes) const;
    Q_INVOKABLE void refreshUser();

    // Shell-quotes one argument, for a command that has to go through sh.
    static QString quote(const QString &argument);

signals:
    void userChanged();
    void hostNameChanged();
    void runningChanged();

private:
    void start(const QStringList &command, const QJSValue &callback, int timeoutMs, bool json);
    void finish(QProcess *process, int exitCode);

    bool m_dryRun;
    QJSEngine *m_engine = nullptr;
    Chooser m_chooser;
    QString m_fullName;
    QString m_avatar;
    QString m_hostName;
    struct Pending {
        QJSValue callback;
        bool json = false;
    };
    QHash<QProcess *, Pending> m_running;
};
