#pragma once

#include <QDBusArgument>
#include <QDBusContext>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QObject>
#include <QStringList>
#include <QTimer>
#include <QVariantMap>
#include <functional>

class QQmlEngine;
class QWindow;

// The xdg-desktop-portal FileChooser backend for File Explorer: what a
// browser's "Save as", an editor's "Open" and every other app's file dialog
// ask for when the portal picks this backend (windowslike.portal: its name is what portals.conf names, and
// org.freedesktop.impl.portal.FileChooser=windowslike in
// ~/.config/xdg-desktop-portal/hyprland-portals.conf). D-Bus starts it
// (windows-like-settings --file-chooser-service); each request is a File
// Explorer window laid out as Windows' Open or Save As dialog, and the
// call's reply waits until it is closed. It goes after a minute with none
// open.

// The portal's own types: a filter (sa(us)), its rules, the choices (combo
// boxes and tick boxes) an app adds to the dialog (a(ssa(ss)s)), and what
// was chosen in them (a(ss)).
struct PortalFilterRule {
    uint type = 0; // 0: a glob pattern, 1: a MIME type
    QString pattern;
};
struct PortalFilter {
    QString name;
    QList<PortalFilterRule> rules;
};
struct PortalPair {
    QString id, value;
};
struct PortalChoice {
    QString id, label;
    QList<PortalPair> options;
    QString selected;
};
using PortalFilters = QList<PortalFilter>;
using PortalPairs = QList<PortalPair>;
using PortalChoices = QList<PortalChoice>;
Q_DECLARE_METATYPE(PortalFilterRule)
Q_DECLARE_METATYPE(PortalFilter)
Q_DECLARE_METATYPE(PortalPair)
Q_DECLARE_METATYPE(PortalChoice)
Q_DECLARE_METATYPE(PortalFilters)
Q_DECLARE_METATYPE(PortalPairs)
Q_DECLARE_METATYPE(PortalChoices)

QDBusArgument &operator<<(QDBusArgument &argument, const PortalFilterRule &rule);
const QDBusArgument &operator>>(const QDBusArgument &argument, PortalFilterRule &rule);
QDBusArgument &operator<<(QDBusArgument &argument, const PortalFilter &filter);
const QDBusArgument &operator>>(const QDBusArgument &argument, PortalFilter &filter);
QDBusArgument &operator<<(QDBusArgument &argument, const PortalPair &pair);
const QDBusArgument &operator>>(const QDBusArgument &argument, PortalPair &pair);
QDBusArgument &operator<<(QDBusArgument &argument, const PortalChoice &choice);
const QDBusArgument &operator>>(const QDBusArgument &argument, PortalChoice &choice);

// One dialog's request, for its window (`chooser` in FileExplorer.qml):
// what the app asked for, where to start, and accept() or cancel() to answer.
class ChooserRequest : public QObject {
    Q_OBJECT
    // mode ("open", "save", "saveFiles"), title, acceptLabel, multiple,
    // directory, modal, filters [{ name, patterns, mimes }], currentFilter
    // (an index, -1 for none), choices [{ id, label, options [{ id, label }],
    // selected }], currentName, currentFolder, currentFile, files.
    Q_PROPERTY(QVariantMap options READ options CONSTANT)
    Q_PROPERTY(QString startFolder READ startFolder CONSTANT)
    Q_PROPERTY(QString appId READ appId CONSTANT)

public:
    ChooserRequest(const QString &appId, const QVariantMap &options, QObject *parent = nullptr);

    QVariantMap options() const { return m_options; }
    QString startFolder() const { return m_startFolder; }
    QString appId() const { return m_appId; }
    bool done() const { return m_done; }
    // What was chosen, once accepted.
    QStringList chosenPaths() const { return m_paths; }

    // The dialog's window: File Explorer's QML in a context of its own (its
    // folder, this request). ownTools: an Explorer and Drives of its own too,
    // where the app has none (Settings). Over parent, when there is one.
    QObject *openWindow(QQmlEngine *engine, bool ownTools, QWindow *parent = nullptr);

    // paths: what was chosen; filter: the index of the type picked (-1 for
    // none); choices: id -> the value picked, for the app's own choices.
    Q_INVOKABLE void accept(const QStringList &paths, int filter, const QVariantMap &choices);
    Q_INVOKABLE void cancel();
    // Closed by the app (Request.Close).
    void close();

    // Where a dialog starts: the folder the app named, the folder of the file
    // it named, the one this app chose last, else Downloads to save and home
    // to open.
    static QString startFolderFor(const QString &appId, const QVariantMap &options);
    // The folder this app chose from last (kept in file-chooser.ini).
    static QString rememberedFolder(const QString &appId);
    static void rememberFolder(const QString &appId, const QString &folder);
    static QString settingsFile();

signals:
    // response: 0 chosen, 1 cancelled, 2 closed otherwise.
    void finished(uint response, const QVariantMap &results);

private:
    QString m_appId;
    QVariantMap m_options;
    QString m_startFolder;
    QStringList m_paths;
    bool m_done = false;
};

// The Request object at the call's handle: the app (through the portal) can
// close the dialog it asked for.
class PortalRequestObject : public QObject {
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.freedesktop.impl.portal.Request")
public:
    explicit PortalRequestObject(ChooserRequest *request) : QObject(request), m_request(request) {}
public slots:
    void Close() { m_request->close(); }
private:
    ChooserRequest *m_request;
};

class FileChooserService : public QObject, protected QDBusContext {
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.freedesktop.impl.portal.FileChooser")

public:
    // open: shows a request's dialog (the window); it answers through the request.
    explicit FileChooserService(std::function<void(ChooserRequest *)> open, QObject *parent = nullptr);

    static void registerTypes();
    // The portal's a{sv} options as the dialog reads them (see ChooserRequest::options).
    static QVariantMap parseOptions(const QString &method, const QString &title, const QVariantMap &options);
    // What goes back: { uris, current_filter, choices }, with the portal's types.
    static QVariantMap results(const QStringList &paths, const QVariantMap &options, int filter, const QVariantMap &choices);
    // A NUL-terminated path, as the portal sends them in ay.
    static QString pathFromBytes(const QByteArray &bytes);

    // Dialogs open now.
    int openCount() const { return m_count; }

public slots:
    uint OpenFile(const QDBusObjectPath &handle, const QString &appId, const QString &parentWindow, const QString &title,
                  const QVariantMap &options, QVariantMap &results);
    uint SaveFile(const QDBusObjectPath &handle, const QString &appId, const QString &parentWindow, const QString &title,
                  const QVariantMap &options, QVariantMap &results);
    uint SaveFiles(const QDBusObjectPath &handle, const QString &appId, const QString &parentWindow, const QString &title,
                   const QVariantMap &options, QVariantMap &results);

signals:
    void idle();

private:
    uint start(const QString &method, const QDBusObjectPath &handle, const QString &appId, const QString &title,
               const QVariantMap &options);

    std::function<void(ChooserRequest *)> m_opener;
    QTimer m_idle;
    int m_count = 0;
};
