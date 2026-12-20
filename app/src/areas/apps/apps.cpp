#include "../../areas.h"
#include "../../iconprovider.h"
#include "appsmodels.h"

#include <QQmlApplicationEngine>
#include <QQmlContext>

// What the Apps, Accounts, Privacy & security, Updates pages need from C++:
// the launcher's apps (launchers), what starts at login (startupApps), the
// rest parsed (appsData), and apps' icons by name (image://appicon/<name>).
void registerAppsArea(QQmlApplicationEngine &engine, bool dryRun) {
    auto *launchers = new Launchers(dryRun, &engine);
    auto *startup = new StartupApps(dryRun, &engine);
    auto *data = new AppsData(dryRun, &engine);
    engine.rootContext()->setContextProperty("launchers", launchers);
    engine.rootContext()->setContextProperty("startupApps", startup);
    engine.rootContext()->setContextProperty("appsData", data);
    engine.addImageProvider("appicon", new IconProvider);
}
