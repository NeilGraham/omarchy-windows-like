#pragma once

#include <QObject>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

class QProcess;

// Every app the launcher shows (the desktop entries in the XDG data
// folders, the first of each id winning, as the launcher reads them), with
// the package each comes from, its size and when it was installed, from
// pacman. For Installed apps.
class Launchers : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList apps READ apps NOTIFY changed)
    Q_PROPERTY(bool loading READ loading NOTIFY changed)

public:
    explicit Launchers(bool dryRun, QObject *parent = nullptr);
    QVariantList apps() const { return m_apps; }
    bool loading() const { return m_loading; }

    Q_INVOKABLE void refresh();

    // The folders searched, most important first (for tests: set them).
    QStringList directories() const;
    void setDirectories(const QStringList &directories) { m_directories = directories; }
    // The entries in them, without pacman's part.
    QVariantList scan() const;

signals:
    void changed();

private:
    void askPacman();
    bool m_dryRun;
    bool m_loading = false;
    QStringList m_directories;
    QVariantList m_apps;
    QProcess *m_process = nullptr;
};

// What starts at login: o.launch_on_start lines in Hyprland's autostart.lua,
// XDG autostart entries (~/.config/autostart over /etc/xdg/autostart), and
// the user's systemd services that are enabled. The first two can be turned
// off and on again: the line is kept as a marked comment, and an entry gets
// Hidden=true (a copy of its own in ~/.config/autostart, as Omarchy does).
class StartupApps : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList items READ items NOTIFY changed)

public:
    explicit StartupApps(bool dryRun, QObject *parent = nullptr);
    QVariantList items() const { return m_items; }

    Q_INVOKABLE void refresh();
    // key is an item's key: "lua:<line>" or "xdg:<file name>". False when it
    // couldn't be changed (the file changed under it, can't be written).
    Q_INVOKABLE bool setEnabled(const QString &key, bool enabled);

    // For tests: where the files are.
    void setPaths(const QString &autostartLua, const QString &userAutostart, const QStringList &systemAutostart);
    QVariantList fileItems() const;

signals:
    void changed();

private:
    bool m_dryRun;
    QString m_lua;
    QString m_userDir;
    QStringList m_systemDirs;
    QVariantList m_items;
    QVariantList m_services;
};

// The rest of what the pages read, parsed: pacman's log, ufw's rules,
// Omarchy's installers, ss's sockets.
class AppsData : public QObject {
    Q_OBJECT

public:
    explicit AppsData(bool dryRun, QObject *parent = nullptr);

    // The last `limit` package transactions, newest first.
    Q_INVOKABLE QVariantList updateHistory(int limit = 60) const;
    Q_INVOKABLE QVariantList sockets(const QString &ssOutput) const;
    Q_INVOKABLE QVariantList checkupdates(const QString &output) const;
    Q_INVOKABLE QVariantMap pacmanInfo(const QString &output) const;
    // ufw: { installed, enabled, incoming, outgoing, rules: [...] } from its
    // files, which anyone can read (ufw status needs root).
    Q_INVOKABLE QVariantMap firewall() const;
    Q_INVOKABLE QVariantList installers() const;
    // Copies a picture to ~/.face (the old one kept as ~/.face.bak.<seconds>).
    Q_INVOKABLE bool setPicture(const QString &source);
    // The PAM files that say whether sudo takes a fingerprint or a key.
    Q_INVOKABLE QVariantMap pam() const;
    // The programs of yours that have a camera (/dev/video*) open now: their names.
    Q_INVOKABLE QStringList cameraUsers() const;
    // Whether image://appicon/<name> has a picture for it.
    Q_INVOKABLE bool iconExists(const QString &name) const;

private:
    bool m_dryRun;
};
