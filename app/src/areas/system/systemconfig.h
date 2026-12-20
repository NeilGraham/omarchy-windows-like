#pragma once

#include <QObject>
#include <QStringList>
#include <QVariant>

// The System pages' settings that live in files (`systemConfig`): the idle
// timeouts in the Omarchy shell's ~/.config/omarchy/shell.json, and the night
// light schedule in ~/.config/hypr/hyprsunset.conf (with hyprsunset started
// at login from ~/.config/hypr/autostart.lua), as Omarchy's guide says to set
// them. Each file is changed in place: one value in shell.json with the rest
// kept byte for byte, a marked block of our own in the others. A copy of each
// file is kept beside it before the first change (<file>.bak.<seconds>).
class SystemConfig : public QObject {
    Q_OBJECT

public:
    struct Paths {
        QString shellJson;        // ~/.config/omarchy/shell.json
        QString defaultShellJson; // $OMARCHY_PATH/config/omarchy/shell.json
        QString hyprsunset;       // ~/.config/hypr/hyprsunset.conf
        QString autostart;        // ~/.config/hypr/autostart.lua
    };
    explicit SystemConfig(bool dryRun = false, const Paths &paths = defaultPaths(), QObject *parent = nullptr);
    static Paths defaultPaths();

    // { screensaver, lock }: seconds after the user goes idle, 0 for never;
    // the user's value, else Omarchy's default.
    Q_INVOKABLE QVariantMap idle() const;
    // key is "screensaver" or "lock". "" when it worked, else what went wrong.
    Q_INVOKABLE QString setIdle(const QString &key, int seconds);

    // { schedule, from, to, temperature, ours, adoptable }: whether the night
    // light comes on by itself, between which times ("20:00"), how warm (K);
    // adoptable false when hyprsunset.conf has a schedule of its own we leave be.
    Q_INVOKABLE QVariantMap nightLight() const;
    Q_INVOKABLE QString setNightLight(bool schedule, const QString &from, const QString &to, int temperature);

    // Storage: the drives `lsblk -J -b -o <columns>` lists, as This PC shows them.
    Q_INVOKABLE QStringList lsblkColumns() const;
    Q_INVOKABLE QVariantList parseDrives(const QString &lsblkJson) const;

    // JSON text with object.key set to value (raw JSON), everything else
    // kept as it was; "" and an error when the text isn't a JSON object.
    static QString setJsonMember(const QString &text, const QString &object, const QString &key,
                                 const QString &value, QString *error = nullptr);
    static QVariantMap parseNightLight(const QString &conf);
    static QString writeNightLight(const QString &conf, bool schedule, const QString &from, const QString &to,
                                   int temperature, QString *error = nullptr);
    // autostart.lua with hyprsunset started at login (on) or our line gone.
    static QString setAutostart(const QString &lua, bool on);

private:
    bool backupOnce(const QString &path);
    bool m_dryRun;
    Paths m_paths;
    QStringList m_backedUp;
};
