#pragma once

#include <QObject>
#include <QProcess>
#include <QStringList>
#include <QVariantMap>

// Hyprland's mouse, touchpad and keyboard settings, for Bluetooth & devices.
//
// What each is now comes from Hyprland itself (hyprctl getoption), so it is
// right whatever set it: Omarchy's defaults, the user's own input.lua, or us.
// A change is made twice: at once, with `hyprctl eval 'hl.config({...})'`,
// and for good, in a block of its own at the end of ~/.config/hypr/input.lua
// (loaded after Omarchy's defaults, so it wins over them):
//
//   -- BEGIN Windows-like Settings
//   hl.config({
//     input = {
//       sensitivity = 0.35,
//       touchpad = {
//         natural_scroll = true,
//       },
//     },
//   })
//   -- END Windows-like Settings
//
// Only that block is ever rewritten: the rest of the file stays as it was,
// byte for byte, and a copy of the file is kept before the first change.
//
// Keys are Hyprland's, under input: "sensitivity", "touchpad.tap_to_click".
class InputSettings : public QObject {
    Q_OBJECT
    // Every known key, with its value now (once `ready`).
    Q_PROPERTY(QVariantMap values READ values NOTIFY valuesChanged)
    // What the block in input.lua sets.
    Q_PROPERTY(QVariantMap saved READ saved NOTIFY valuesChanged)
    Q_PROPERTY(bool ready READ ready NOTIFY valuesChanged)
    Q_PROPERTY(QString error READ error NOTIFY errorChanged)
    Q_PROPERTY(QString configPath READ configPath CONSTANT)

public:
    // hyprctl empty: Hyprland isn't asked (tests, or no Hyprland running).
    InputSettings(const QString &hyprctl, const QString &configPath, bool dryRun, QObject *parent = nullptr);
    ~InputSettings() override;

    QVariantMap values() const { return m_values; }
    QVariantMap saved() const;
    bool ready() const { return m_ready; }
    QString error() const { return m_error; }
    QString configPath() const { return m_configPath; }

    Q_INVOKABLE void refresh();
    // Applies one setting and saves it; false (and `error`) when it can't.
    Q_INVOKABLE bool set(const QString &key, const QVariant &value);

    static const QStringList &keys();
    // "bool", "int", "float" or "string".
    static QString kind(const QString &key);
    // The value in the type the key takes, or an invalid QVariant when it
    // isn't one the key can have.
    static QVariant normalized(const QString &key, const QVariant &value);
    // The settings in the block of input.lua's text (empty when there's none).
    static QVariantMap parseBlock(const QString &text);
    // The text with its block setting `values` (put at the end when there
    // was none; taken out when `values` is empty).
    static QString withBlock(const QString &text, const QVariantMap &values);
    // { input = { sensitivity = 0.35, touchpad = { natural_scroll = true } } }
    static QString luaTable(const QVariantMap &values, bool multiline = false);
    // hyprctl -j --batch "getoption input:…; …" -> { key: value }.
    static QVariantMap parseOptions(const QByteArray &output);
    // input:touchpad:tap_to_click for touchpad.tap_to_click.
    static QString optionName(const QString &key);

signals:
    void valuesChanged();
    void errorChanged();

private:
    QString readConfig() const;
    bool writeConfig(const QString &text);
    bool eval(const QString &lua);
    void setError(const QString &error);

    QString m_hyprctl;
    QString m_configPath;
    bool m_dryRun;
    bool m_ready = false;
    bool m_backedUp = false;
    QVariantMap m_values;
    QString m_error;
    QProcess m_process;
};
