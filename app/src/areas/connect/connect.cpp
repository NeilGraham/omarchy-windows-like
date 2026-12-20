#include "../../areas.h"
#include "connecttools.h"
#include "inputsettings.h"

#include <QDir>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QStandardPaths>

// What the Bluetooth & devices, Network & internet, Time & language pages need from C++:
// `hyprInput` (Hyprland's mouse, touchpad and keyboard settings, kept in
// ~/.config/hypr/input.lua) and `connectTools` (commands given a secret).
void registerConnectArea(QQmlApplicationEngine &engine, bool dryRun) {
    // Like the theme's rounding: only ask hyprctl inside a Hyprland session.
    const QString hyprctl = !qEnvironmentVariableIsEmpty("HYPRLAND_INSTANCE_SIGNATURE")
                                ? QStandardPaths::findExecutable("hyprctl") : QString();
    const QString config = QDir::homePath() + "/.config/hypr/input.lua";
    engine.rootContext()->setContextProperty("hyprInput", new InputSettings(hyprctl, config, dryRun, &engine));
    engine.rootContext()->setContextProperty("connectTools", new ConnectTools(dryRun, &engine));
}
