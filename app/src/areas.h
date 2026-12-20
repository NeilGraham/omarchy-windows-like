#pragma once

class QQmlApplicationEngine;

// Each area of Settings (areas/<name>/) sets up what its pages need from C++
// (context properties, types) here, before Main.qml loads. `dryRun` is true
// while the search index is written: nothing may be run or changed then.
void registerSystemArea(QQmlApplicationEngine &engine, bool dryRun);
void registerConnectArea(QQmlApplicationEngine &engine, bool dryRun);
void registerPersonalArea(QQmlApplicationEngine &engine, bool dryRun);
void registerAppsArea(QQmlApplicationEngine &engine, bool dryRun);
