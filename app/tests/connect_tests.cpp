#include <QDir>
#include <QFile>
#include <QJSEngine>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QtTest>

#include "connecttools.h"
#include "inputsettings.h"

// Bluetooth & devices' mouse, touchpad and keyboard settings: reading
// Hyprland's answers, and how input.lua's block is written, kept to itself,
// and read back; and a secret handed to a command on its input.
class ConnectTests : public QObject {
    Q_OBJECT

    static QString read(const QString &path) {
        QFile file(path);
        return file.open(QIODevice::ReadOnly) ? QString::fromUtf8(file.readAll()) : QString();
    }
    static void writeFile(const QString &path, const QString &text) {
        QFile file(path);
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write(text.toUtf8());
    }

    // Omarchy's own input.lua, as a user has it: comments and a setting of their own.
    const QString userConfig = QStringLiteral(
        "-- Keep only your personal input overrides here.\n"
        "hl.config({\n"
        "  input = {\n"
        "    kb_layout = \"us,dk\",\n"
        "  },\n"
        "})\n"
        "\n"
        "-- o.window(\"foot\", { scroll_touchpad = 2.0 })\n");

private slots:
    void normalizesValues() {
        QCOMPARE(InputSettings::normalized("sensitivity", 0.35).toDouble(), 0.35);
        QVERIFY(!InputSettings::normalized("sensitivity", 1.5).isValid());
        QVERIFY(!InputSettings::normalized("sensitivity", "fast").isValid());
        QCOMPARE(InputSettings::normalized("repeat_rate", 33.6).toInt(), 34);
        QVERIFY(!InputSettings::normalized("repeat_delay", 10).isValid());
        QCOMPARE(InputSettings::normalized("left_handed", true).toBool(), true);
        QVERIFY(!InputSettings::normalized("left_handed", "yes").isValid());
        QCOMPARE(InputSettings::normalized("accel_profile", "flat").toString(), QString("flat"));
        QVERIFY(!InputSettings::normalized("accel_profile", "custom 1 2").isValid());
        QVERIFY(!InputSettings::normalized("kb_layout", "us").isValid()); // Not ours to set.
        QVERIFY(!InputSettings::normalized("touchpad.scroll_factor", 0).isValid());
    }

    void writesLua() {
        QVariantMap values{{"touchpad.natural_scroll", true}, {"sensitivity", -0.25}, {"accel_profile", "flat"}};
        QCOMPARE(InputSettings::luaTable(values),
                 QString("{ input = { sensitivity = -0.25, accel_profile = \"flat\", touchpad = { natural_scroll = true } } }"));
        QCOMPARE(InputSettings::luaTable({{"scroll_factor", 1.0}}), QString("{ input = { scroll_factor = 1 } }"));
        QCOMPARE(InputSettings::optionName("touchpad.tap_to_click"), QString("input:touchpad:tap_to_click"));
    }

    void addsBlockAndKeepsTheRest() {
        const QVariantMap values{{"sensitivity", 0.5}, {"touchpad.tap_to_click", false}, {"repeat_rate", 30}};
        const QString after = InputSettings::withBlock(userConfig, values);
        QVERIFY(after.startsWith(userConfig));
        QVERIFY(after.contains("-- BEGIN Windows-like Settings"));
        QVERIFY(after.endsWith("-- END Windows-like Settings\n"));
        QCOMPARE(InputSettings::parseBlock(after), values);
        // The user's own settings aren't read as ours.
        QVERIFY(!InputSettings::parseBlock(after).contains("kb_layout"));

        // Changing it rewrites the block in place, and only the block.
        QVariantMap more = values;
        more.insert("sensitivity", -1.0);
        more.insert("touchpad.natural_scroll", true);
        const QString again = InputSettings::withBlock(after + "-- a line after\n", more);
        QVERIFY(again.startsWith(userConfig));
        QVERIFY(again.endsWith("-- END Windows-like Settings\n-- a line after\n"));
        QCOMPARE(again.count("-- BEGIN Windows-like Settings"), 1);
        QCOMPARE(InputSettings::parseBlock(again), more);

        // Taken out, the file is as it was.
        QCOMPARE(InputSettings::withBlock(after, {}), userConfig);
        QCOMPARE(InputSettings::withBlock(userConfig, {}), userConfig);
        // A new file holds the block alone.
        QVERIFY(InputSettings::withBlock(QString(), values).startsWith("-- BEGIN"));
    }

    void ignoresWhatItDoesNotKnow() {
        const QString text = userConfig + "\n-- BEGIN Windows-like Settings\nhl.config({\n  input = {\n"
                             "    sensitivity = 7,\n    left_handed = maybe,\n    follow_mouse = 2,\n"
                             "    accel_profile = \"flat\",\n    touchpad = {\n      natural_scroll = true,\n    },\n"
                             "    natural_scroll = false,\n  },\n})\n-- END Windows-like Settings\n";
        const QVariantMap parsed = InputSettings::parseBlock(text);
        QCOMPARE(parsed.value("accel_profile").toString(), QString("flat"));
        QCOMPARE(parsed.value("touchpad.natural_scroll").toBool(), true);
        // After the touchpad table closes, a key is the mouse's again.
        QCOMPARE(parsed.value("natural_scroll").toBool(), false);
        QVERIFY(!parsed.contains("sensitivity")); // Out of range.
        QVERIFY(!parsed.contains("left_handed"));
        QVERIFY(!parsed.contains("follow_mouse"));
    }

    void readsHyprlandsAnswers() {
        const QByteArray output =
            "{\"option\": \"input:sensitivity\", \"float\": 0.350000, \"set\": true }\n\n\n"
            "{\"option\": \"input:accel_profile\", \"str\": \"[[EMPTY]]\", \"set\": false }\n\n\n"
            "{\"option\": \"input:repeat_rate\", \"int\": 40, \"set\": true }\n\n\n"
            "{\"option\": \"input:touchpad:tap_to_click\", \"bool\": true, \"set\": false }\n\n\n"
            "{\"option\": \"input:touchpad:natural_scroll\", \"int\": 0, \"set\": true }";
        const QVariantMap values = InputSettings::parseOptions(output);
        QCOMPARE(values.value("sensitivity").toDouble(), 0.35);
        QCOMPARE(values.value("accel_profile").toString(), QString());
        QCOMPARE(values.value("repeat_rate").toInt(), 40);
        QCOMPARE(values.value("touchpad.tap_to_click").toBool(), true);
        QCOMPARE(values.value("touchpad.natural_scroll").toBool(), false);
    }

    void setsLiveAndSaves() {
        QTemporaryDir dir;
        const QString config = dir.filePath("hypr/input.lua");
        QDir().mkpath(dir.filePath("hypr"));
        writeFile(config, userConfig);
        // A hyprctl that writes down what it was asked.
        const QString log = dir.filePath("hyprctl.log");
        const QString hyprctl = dir.filePath("hyprctl");
        writeFile(hyprctl, "#!/bin/sh\nprintf '%s\\n' \"$*\" >> '" + log + "'\necho ok\n");
        QFile::setPermissions(hyprctl, QFile::permissions(hyprctl) | QFileDevice::ExeOwner);

        InputSettings settings(hyprctl, config, false);
        QVERIFY(settings.set("touchpad.natural_scroll", true));
        QVERIFY(settings.set("sensitivity", 0.4));
        QVERIFY(!settings.set("sensitivity", 4));
        QVERIFY(!settings.error().isEmpty());

        QCOMPARE(read(log), QString("eval hl.config({ input = { touchpad = { natural_scroll = true } } })\n"
                                    "eval hl.config({ input = { sensitivity = 0.4 } })\n"));
        const QString saved = read(config);
        QVERIFY(saved.startsWith(userConfig));
        QCOMPARE(settings.saved(), QVariantMap({{"touchpad.natural_scroll", true}, {"sensitivity", 0.4}}));
        QCOMPARE(settings.values().value("sensitivity").toDouble(), 0.4);
        // One copy of the file as it was, beside it.
        const QStringList backups = QDir(dir.filePath("hypr")).entryList({"input.lua.bak.*"});
        QCOMPARE(backups.size(), 1);
        QCOMPARE(read(dir.filePath("hypr/" + backups.first())), userConfig);
    }

    void refusedLiveIsNotSaved() {
        QTemporaryDir dir;
        const QString config = dir.filePath("input.lua");
        writeFile(config, userConfig);
        const QString hyprctl = dir.filePath("hyprctl");
        writeFile(hyprctl, "#!/bin/sh\necho 'error: no such field'\n");
        QFile::setPermissions(hyprctl, QFile::permissions(hyprctl) | QFileDevice::ExeOwner);
        InputSettings settings(hyprctl, config, false);
        QVERIFY(!settings.set("left_handed", true));
        QVERIFY(settings.error().contains("no such field"));
        QCOMPARE(read(config), userConfig);
    }

    void dryRunChangesNothing() {
        QTemporaryDir dir;
        const QString config = dir.filePath("input.lua");
        writeFile(config, userConfig);
        InputSettings settings(QString(), config, true);
        QVERIFY(settings.set("left_handed", true));
        QCOMPARE(read(config), userConfig);
    }

    void handsTheSecretOnStdin() {
        QJSEngine js;
        ConnectTools tools(false);
        QJSValue result = js.newArray(3);
        result.setProperty(0, -99);
        QJSValue callback = js.evaluate("(function(r) { return function(code, out, err) { r[0] = code; r[1] = out; r[2] = err } })").call({result});
        tools.runWithInput({"cat"}, "hunter2", callback);
        QTRY_COMPARE(result.property(0).toInt(), 0);
        QCOMPARE(result.property(1).toString(), QString("hunter2\n"));

        QJSValue missing = js.newArray(1);
        missing.setProperty(0, -99);
        QJSValue missingCallback = js.evaluate("(function(r) { return function(code) { r[0] = code } })").call({missing});
        tools.runWithInput({"/nonexistent/command"}, "x", missingCallback);
        QTRY_COMPARE(missing.property(0).toInt(), -1);
    }
};

QTEST_GUILESS_MAIN(ConnectTests)
#include "connect_tests.moc"
