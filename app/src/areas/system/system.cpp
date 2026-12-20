#include "../../areas.h"
#include "audio.h"
#include "systemconfig.h"

#include <QQmlApplicationEngine>
#include <QQmlContext>

// What the System pages need from C++: `audio` (Sound) and `systemConfig`
// (idle timeouts, the night light schedule, drives for Storage).
void registerSystemArea(QQmlApplicationEngine &engine, bool dryRun) {
    auto *audio = new Audio(dryRun, &engine);
    auto *config = new SystemConfig(dryRun, SystemConfig::defaultPaths(), &engine);
    engine.rootContext()->setContextProperty("audio", audio);
    engine.rootContext()->setContextProperty("systemConfig", config);
}
