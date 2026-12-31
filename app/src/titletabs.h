#pragma once

#include <QByteArray>
#include <QLocalSocket>
#include <QObject>
#include <QPointer>
#include <QTimer>
#include <QVariantList>
#include <QWindow>

// A window's own tabs, shown in its title bar beside foot's and any other
// program's (native/drag-events/apptabs.cpp, which says how the two talk).
// The window stays one, with one set of everything loaded: a tab here costs
// what the program makes it cost, where a tab that is a window of its own costs
// another start of the program.
//
// For any window of the apps here: show() its tabs whenever they or the one in
// front change, and do what the signals ask. Without the title bar's side (not
// Hyprland, the plugin not there, its tabs off) "available" is false, and the
// window shows its tabs itself.
class TitleTabs : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool available READ available NOTIFY availableChanged)

public:
    // The socket's path; by default, that of the Hyprland this runs in.
    explicit TitleTabs(const QString &path = defaultPath(), QObject *parent = nullptr);
    ~TitleTabs() override;

    bool available() const { return m_available; }

    // tabs: { id, label, data }. id is a number that stays the tab's; data is
    // what another window of the program needs to open it (see adopt).
    Q_INVOKABLE void show(QWindow *window, const QVariantList &tabs, int current);

    static QString defaultPath();
    static QByteArray line(const QStringList &fields);
    static QStringList fields(const QByteArray &line);

signals:
    void availableChanged();
    // What was done in the title bar. Each is answered with a show(), at once
    // where it can be; what is shown last is told again otherwise.
    void selectAsked(int id);
    void closeAsked(int id);
    void newAsked();
    void moveAsked(int id, int index);
    // Dragged out: a window of its own with it, please, and not here any more.
    void detachAsked(int id);
    // Dropped here from another window of the program, whose data it is.
    void adoptAsked(int index, const QString &data);
    // All of this window's went to another: it closes.
    void leaveAsked();

private:
    void connectNow();
    void setAvailable(bool available);
    void read();
    void tell();
    quint32 surface() const;

    QString m_path;
    QLocalSocket m_socket;
    QTimer m_again;
    bool m_available = false;
    QPointer<QWindow> m_window;
    QVariantList m_tabs;
    int m_current = 0;
    quint64 m_seen = 0;
    quint32 m_told = 0; // the surface they were told for
    bool m_shown = false;
};
