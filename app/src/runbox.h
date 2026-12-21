#pragma once

#include <QObject>
#include <QStringList>

class FileActions;
class QQuickWindow;

// The Run box (Super + R, windows-like-settings --run), as Windows' Win + R:
// a program or a command, a folder, a document or a web address typed and
// opened, with what was typed before. RunBox.qml is the box itself, at the
// bottom left of the screen in use, over the windows and the taskbar's edge.
class RunBox : public QObject {
    Q_OBJECT
    // What was run before, newest first.
    Q_PROPERTY(QStringList history READ history NOTIFY historyChanged)

public:
    // historyFile: run-history.json in the state folder unless given (tests).
    explicit RunBox(FileActions *actions, const QString &historyFile = QString(), QObject *parent = nullptr);

    static constexpr int HistoryLimit = 26;
    QStringList history() const { return m_history; }

    // Opens it; an error to show, or "" when something was started.
    Q_INVOKABLE QString run(const QString &typed);

    // The box's window: on a layer of the screen in use, in the corner.
    Q_INVOKABLE void attach(QQuickWindow *window);
    // The keyboard for it, as it opens and when it is asked for again.
    Q_INVOKABLE void takeKeyboard(QQuickWindow *window);

signals:
    void historyChanged();
    // Super + R again while it is open.
    void askedAgain();

private:
    // What starts for a name Windows has and Linux doesn't (cmd, control,
    // ms-settings:display): the command, or none.
    QStringList windowsName(const QString &typed) const;
    bool start(const QStringList &command);
    void remember(const QString &typed);

    FileActions *m_actions;
    QString m_file;
    QStringList m_history;
};
