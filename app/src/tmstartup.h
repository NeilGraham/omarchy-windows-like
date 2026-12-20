#pragma once

#include <QObject>
#include <QProcess>

#include "rowmodel.h"

class Processes;
class StartupApps;

// Task Manager's Startup apps: what starts when you sign in, from the same
// places Settings' Startup apps page reads (Hyprland's autostart, XDG
// autostart, your systemd services), as Windows' table: its publisher,
// whether it is enabled, how it starts, whether it is running now, and the
// command it runs. The firmware's part of the last start (Last BIOS time) is
// systemd's FirmwareTimestamp less its LoaderTimestamp.
//
// Windows' Startup impact is left out: it is measured at sign-in, and
// nothing here measures that.
class TmStartup : public QObject {
    Q_OBJECT
    Q_PROPERTY(RowModel *model READ model CONSTANT)
    Q_PROPERTY(QString sortKey READ sortKey WRITE setSortKey NOTIFY viewChanged)
    Q_PROPERTY(bool sortDescending READ sortDescending WRITE setSortDescending NOTIFY viewChanged)
    Q_PROPERTY(QString filter READ filter WRITE setFilter NOTIFY viewChanged)
    Q_PROPERTY(double biosSeconds READ biosSeconds NOTIFY biosChanged)

public:
    TmStartup(StartupApps *apps, Processes *processes, QObject *parent = nullptr);
    ~TmStartup() override;

    RowModel *model() { return &m_model; }
    QString sortKey() const { return m_sortKey; }
    bool sortDescending() const { return m_sortDescending; }
    QString filter() const { return m_filter; }
    double biosSeconds() const { return m_biosSeconds; }
    void setSortKey(const QString &key);
    void setSortDescending(bool descending);
    void setFilter(const QString &filter);

    Q_INVOKABLE void refresh();
    Q_INVOKABLE bool setEnabled(const QString &key, bool enabled);
    // The file it is written in, with Get Info (Properties), or the folder it is in.
    Q_INVOKABLE void properties(const QString &key);
    Q_INVOKABLE void openLocation(const QString &key);
    Q_INVOKABLE QString fileOf(const QString &key) const;

    // FirmwareTimestampMonotonic and LoaderTimestampMonotonic, as systemctl
    // show prints them: seconds the firmware took, or -1.
    static double parseBios(const QByteArray &output);

signals:
    void viewChanged();
    void biosChanged();

private:
    void rebuild();

    StartupApps *m_apps;
    Processes *m_processes;
    RowModel m_model;
    QString m_sortKey = "name", m_filter;
    bool m_sortDescending = false;
    double m_biosSeconds = -1;
    QProcess m_bios;
};
