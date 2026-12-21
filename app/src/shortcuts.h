#pragma once

#include <QJSValue>
#include <QObject>
#include <QStringList>
#include <QVariantMap>
#include <functional>

class FileActions;
class QWindow;

// New > Shortcut, as Windows' Create Shortcut wizard makes them, and what
// opening and renaming one does (fileActions.shortcuts in QML; FeShortcuts.qml
// asks and shows).
//
// A shortcut to a file or a folder is a link to it. One to a program, a command
// with its arguments or a web address is a .desktop file (desktopentry.h),
// started through gio launch or opened in the browser. One that isn't
// executable, as a downloaded one isn't, is asked about before it runs anything.
class Shortcuts : public QObject {
    Q_OBJECT
    // Whether there is a picker for Browse.
    Q_PROPERTY(bool canBrowse READ canBrowse NOTIFY canBrowseChanged)

public:
    explicit Shortcuts(FileActions *actions);

    // What was typed for the location: {kind, hint}; kind is file, folder,
    // program or web, or "" for nothing that makes sense, and hint then says why.
    Q_INVOKABLE QVariantMap check(const QString &typed) const;
    // The name the wizard offers for it.
    Q_INVOKABLE QString suggest(const QString &typed) const;
    // As it can be a file's name: no /, no control characters, not hidden.
    Q_INVOKABLE QString cleanName(const QString &name) const;
    // Makes it, numbered when the name is taken: its path, or "" (lastError).
    Q_INVOKABLE QString create(const QString &folder, const QString &typed, const QString &name);
    Q_INVOKABLE QString lastError() const { return m_lastError; }

    // Opens a shortcut that is a .desktop file: {handled, ask, command, error}.
    // handled is false for any other file; ask: nothing was started, the person
    // is to be asked first, about command.
    Q_INVOKABLE QVariantMap open(const QString &path);
    // Allow launching: makes it executable and starts it, if it is still the
    // command that was shown. An error, or "".
    Q_INVOKABLE QString allow(const QString &path, const QString &command);
    // A shortcut shown by its Name is renamed by it, and its file with it:
    // {handled, error, path}.
    Q_INVOKABLE QVariantMap rename(const QString &path, const QString &name);

    // Browse...: the picker, over a window; done gets the path chosen, or "".
    using Browser = std::function<void(QWindow *over, const QVariantMap &options, std::function<void(const QString &)> done)>;
    void setBrowser(Browser browser);
    bool canBrowse() const { return bool(m_browser); }
    Q_INVOKABLE void browse(QWindow *over, const QString &folder, const QJSValue &done);

    // What was typed for a file, a folder, a program or an address (the Run box
    // reads it the same way).
    struct Item {
        QString kind, path, url, hint;
        QStringList words; // a program and its arguments
    };
    static Item parse(const QString &typed);
    // The program's own entry among the installed ones, for its name and icon;
    // terminal: it runs in one; entries: how many start it at all.
    struct Known {
        QString name, icon;
        bool terminal = false;
        int entries = 0;
    };
    Known known(const QStringList &words) const;

signals:
    void canBrowseChanged();

private:
    QString start(const QString &path);

    FileActions *m_actions;
    Browser m_browser;
    QString m_lastError;
};
