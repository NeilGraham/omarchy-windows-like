#include <QDir>
#include <QFile>
#include <QTemporaryDir>
#include <QtTest>

#include <QJSEngine>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQmlExpression>
#include <QQuickStyle>
#include <QSignalSpy>
#include <QtQml>

#include "areas.h"
#include "backend.h"
#include "compat.h"
#include "drives.h"
#include "filemanager.h"
#include "monitors.h"
#include "setup.h"
#include "systools.h"
#include "theme.h"
#include "translator.h"

// `lsblk -J -b -o …` for a made-up PC (data/lsblk.json): LUKS btrfs root with
// subvolumes, an EFI /boot, Windows partitions, LVM, a two-disk btrfs, zram, a
// loop device, a USB stick, a locked USB drive, an SD card and an empty card
// reader.
static QByteArray cannedLsblk()
{
    QFile file(QStringLiteral(SRCDIR "/data/lsblk.json"));
    return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray();
}

class WindowsLikeSettingsTests : public QObject {
    Q_OBJECT

private slots:
    // The windows below are Material, like the app; this must come first.
    void initTestCase() { QQuickStyle::setStyle("Material"); }

    void themeFallsBack()
    {
        QTemporaryDir dir;
        Theme theme(dir.path());
        QCOMPARE(theme.accent(), QString("#FFD60A"));
        QCOMPARE(theme.accentForeground(), QString("black"));
        QVERIFY(theme.dark());
        QCOMPARE(theme.window(), QString("#151517"));
        QCOMPARE(theme.card(), QString("#1c1c1f"));
    }

    void themeReadsThePalette()
    {
        QTemporaryDir dir;
        QDir(dir.path()).mkpath("theme");
        write(dir.path() + "/theme/colors.toml", "mode = \"light\"\naccent = \"#1e66f5\"\n"
                                                 "background = \"#eff1f5\"\ndark_background = \"#e3e4e8\"\n"
                                                 "foreground = \"#4c4f69\"\nred = 'nope'\n");
        Theme theme(dir.path());
        QVERIFY(!theme.dark());
        QCOMPARE(theme.card(), QString("#eff1f5"));
        QCOMPARE(theme.window(), QString("#e3e4e8"));
        QCOMPARE(theme.foreground(), QString("#4c4f69"));
        // Not a color: the fallback.
        QCOMPARE(theme.danger(), QString("#ff6b6b"));
    }

    void themeReadsAccent()
    {
        QTemporaryDir dir;
        QDir(dir.path()).mkpath("theme");
        QFile colors(dir.path() + "/theme/colors.toml");
        QVERIFY(colors.open(QIODevice::WriteOnly));
        colors.write("accent = \"#112233\"\n");
        colors.close();

        Theme theme(dir.path());
        QCOMPARE(theme.accent(), QString("#112233"));
        QCOMPARE(theme.accentForeground(), QString("white"));
    }

    void themeFollowsHyprlandRounding()
    {
        QTemporaryDir dir;
        const QString response = dir.filePath("response.json"), command = dir.filePath("hyprctl");
        auto write = [](const QString &path, const QByteArray &data) {
            QFile file(path);
            return file.open(QIODevice::WriteOnly) && file.write(data) == data.size();
        };
        QVERIFY(write(command, "#!/bin/sh\ncat '" + response.toUtf8() + "'\n"));
        QVERIFY(QFile::setPermissions(command, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner));
        QVERIFY(write(response, "{\"int\":0}"));

        Theme theme(dir.path(), nullptr, command);
        QCOMPARE(theme.radius(), 0);
        QVERIFY(write(response, "{\"int\":6}"));
        QTRY_COMPARE(theme.radius(), 6);
    }

    void translatorFallsBackToEnglish()
    {
        QTemporaryDir dir;
        Translator translator(dir.path() + "/language", dir.path());
        QCOMPARE(translator.language(), QString("en"));
        QVERIFY(translator.translate("Main", "Save").isNull());
    }

    void translatorFollowsTheLanguageFile()
    {
        QTemporaryDir dir;
        write(dir.path() + "/language", "pt-BR\n");
        write(dir.path() + "/pt.json", R"({"Save": "Guardar", "Open": "Abrir"})");
        write(dir.path() + "/pt-BR.json", R"({"Save": "Salvar"})");

        Translator translator(dir.path() + "/language", dir.path());
        QCOMPARE(translator.language(), QString("pt-BR"));
        QCOMPARE(translator.translate("Main", "Save"), QString("Salvar"));
        QCOMPARE(translator.translate("Main", "Open"), QString("Abrir"));
        QVERIFY(translator.translate("Main", "Quit").isNull());
    }

    void translatorPicksPluralForms()
    {
        QTemporaryDir dir;
        write(dir.path() + "/language", "ru\n");
        write(dir.path() + "/en.json", R"({"%n clips": {"one": "%n clip", "other": "%n clips"}})");
        write(dir.path() + "/ru.json", R"({"%n clips": {"one": "%n клип", "few": "%n клипа", "many": "%n клипов", "other": "%n клипа"}})");

        Translator translator(dir.path() + "/language", dir.path());
        QCOMPARE(translator.translate("Main", "%n clips", nullptr, 21), QString("%n клип"));
        QCOMPARE(translator.translate("Main", "%n clips", nullptr, 22), QString("%n клипа"));
        QCOMPARE(translator.translate("Main", "%n clips", nullptr, 25), QString("%n клипов"));
        QCOMPARE(Translator::pluralCategory("ar", 11), QString("many"));
        QCOMPARE(Translator::pluralCategory("ja", 1), QString("other"));
    }

    // ---------- Backend ----------

    void settingsMergeOverDefaults()
    {
        QTemporaryDir dir;
        write(dir.path() + "/defaults.json", R"({"snapping": {"edges": true, "corners": true}, "taskbar": {"style": "windows11"}})");
        write(dir.path() + "/settings.json", R"({"snapping": {"edges": false}})");
        Backend backend(dir.path() + "/settings.json", dir.path() + "/defaults.json", fakeApply(dir));
        QCOMPARE(backend.value("snapping.edges"), QVariant(false));
        QCOMPARE(backend.value("snapping.corners"), QVariant(true));
        QCOMPARE(backend.value("taskbar.style"), QVariant("windows11"));
        QVERIFY(!backend.value("nothing.here").isValid());
    }

    void changesWriteOnlyTheUsersChoicesAndApply()
    {
        QTemporaryDir dir;
        write(dir.path() + "/defaults.json", R"({"snapping": {"edges": true, "corners": true}})");
        Backend backend(dir.path() + "/settings.json", dir.path() + "/defaults.json", fakeApply(dir));
        backend.setValue("snapping.corners", false);
        QCOMPARE(backend.value("snapping.corners"), QVariant(false));
        QCOMPARE(read(dir.path() + "/settings.json"), QJsonObject({{"snapping", QJsonObject({{"corners", false}})}}));
        // The change settles, then `omarchy-windows-like apply` runs.
        QTRY_COMPARE(read(dir.path() + "/applied.txt", true).value("args").toString(), QString("apply"));
        QTRY_COMPARE(backend.status(), QString("Saved and applied"));
        QVERIFY(backend.error().isEmpty());
    }

    void aFailedApplyIsReported()
    {
        QTemporaryDir dir;
        write(dir.path() + "/defaults.json", R"({"a": {"b": true}})");
        const QString failing = dir.filePath("failing");
        write(failing, "#!/bin/sh\necho 'jq is required' >&2\nexit 1\n");
        QFile::setPermissions(failing, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
        Backend backend(dir.path() + "/settings.json", dir.path() + "/defaults.json", failing);
        backend.setValue("a.b", false);
        QTRY_COMPARE(backend.error(), QString("jq is required"));
    }

    void outsideChangesAreFollowed()
    {
        QTemporaryDir dir;
        write(dir.path() + "/defaults.json", R"({"start": {"pinned": []}})");
        Backend backend(dir.path() + "/settings.json", dir.path() + "/defaults.json", fakeApply(dir));
        QSignalSpy spy(&backend, &Backend::settingsChanged);
        // The Start menu pins an app by writing the file itself.
        write(dir.path() + "/settings.json", R"({"start": {"pinned": ["firefox"]}})");
        QTRY_VERIFY(spy.count() > 0);
        QCOMPARE(backend.value("start.pinned").toStringList(), QStringList{"firefox"});
    }

    void unpinAndResetKeepPins()
    {
        QTemporaryDir dir;
        write(dir.path() + "/defaults.json", R"({"taskbar": {"pinned": [], "style": "windows11"}, "snapping": {"edges": true}})");
        write(dir.path() + "/settings.json", R"({"taskbar": {"pinned": ["a", "b"], "style": "classic"}, "snapping": {"edges": false}})");
        Backend backend(dir.path() + "/settings.json", dir.path() + "/defaults.json", fakeApply(dir));
        backend.removeFromList("taskbar.pinned", "a");
        QCOMPARE(backend.value("taskbar.pinned").toStringList(), QStringList{"b"});
        backend.resetToDefaults();
        QCOMPARE(backend.value("taskbar.style"), QVariant("windows11"));
        QCOMPARE(backend.value("snapping.edges"), QVariant(true));
        QCOMPARE(backend.value("taskbar.pinned").toStringList(), QStringList{"b"});
    }

    void missingInstallIsSaid()
    {
        QTemporaryDir dir;
        Backend backend(dir.path() + "/settings.json", dir.path() + "/nowhere.json", fakeApply(dir));
        QVERIFY(!backend.installed());
        QVERIFY(!backend.error().isEmpty());
    }

    void theRealDefaultsAreValid()
    {
        // config/defaults.json in this repository: every switch the app shows exists.
        const QJsonObject defaults = read(QStringLiteral(SRCDIR "/../../config/defaults.json"));
        for (const QString path : {"taskbar.enabled", "taskbar.style", "taskbar.position", "taskbar.height",
                                   "taskbar.showWorkspaces", "taskbar.showDesktops", "taskbar.showLabels", "start.superOpens", "start.showRecent",
                                   "start.showRecentlyInstalled", "snapping.edges", "snapping.corners", "snapping.fillSpace", "snapping.topMaximizes",
                                   "snapping.picker", "snapping.assist", "snapping.stretch", "snapping.restoreSize", "snapping.gaps",
                                   "resizing.sides", "resizing.joint", "tabs.enabled", "tabs.terminalShortcuts", "tabs.terminalNames",
                                   "general.defaultLayout", "general.superZ", "animations.enabled", "files.fileManager",
                                   // Compatibility: the settings its page changes, and the ones a reset keeps.
                                   "compatibility.layer", "compatibility.version", "compatibility.customPath",
                                   "compatibility.prefix", "compatibility.folders.programs", "compatibility.folders.data",
                                   "compatibility.folders.saves", "compatibility.folders.temp", "compatibility.handleFiles",
                                   "compatibility.confirm", "compatibility.snapshots", "compatibility.scale",
                                   "compatibility.shaderCompiler", "compatibility.directxVulkan", "compatibility.gameFixes",
                                   "compatibility.theme", "compatibility.log", "compatibility.env",
                                   "compatibility.openFolders", "compatibility.console", "compatibility.steamGames",
                                   "compatibility.showFolders", "games.vrr", "games.tearing"})
            QVERIFY2(!Backend::valueAt(defaults, path).isUndefined(), qPrintable(path));
    }

    // ---------- Monitors ----------

    void monitorsAreSummedUp()
    {
        const QVariantList list = Monitors::parse(R"([
            {"id": 0, "name": "DP-2", "description": "Samsung Electric Company Odyssey G95NC HNTWB00286",
             "make": "Samsung Electric Company", "model": "Odyssey G95NC", "width": 7680, "height": 2160,
             "refreshRate": 239.99001, "x": 0, "y": 0, "scale": 1.5, "transform": 0, "focused": true,
             "disabled": false, "mirrorOf": "none"},
            {"name": "eDP-1", "description": "BOE 0x0BCA", "make": "BOE", "model": "0x0BCA", "width": 2880,
             "height": 1800, "refreshRate": 120.0, "x": 5120, "y": 0, "scale": 2, "transform": 1,
             "disabled": false, "mirrorOf": "0"},
            {"name": "HEADLESS-1", "description": "", "width": 1920, "height": 1080, "refreshRate": 60,
             "scale": 0, "disabled": true},
            {"description": "no name, so not a monitor"}
        ])");
        QCOMPARE(list.size(), 3);
        const QVariantMap big = list[0].toMap(), laptop = list[1].toMap(), headless = list[2].toMap();
        QCOMPARE(big.value("label").toString(), QString("Odyssey G95NC"));
        QCOMPARE(big.value("refreshRate").toDouble(), 239.99);
        QCOMPARE(big.value("scalePercent").toInt(), 150);
        QCOMPARE(big.value("logicalWidth").toInt(), 5120);
        QCOMPARE(big.value("mirrorOf").toString(), QString());
        QVERIFY(big.value("focused").toBool());
        // Built in, turned a quarter, and mirroring the other one (which
        // Hyprland names by its id).
        QCOMPARE(laptop.value("label").toString(), QString("Built-in display"));
        QVERIFY(laptop.value("builtIn").toBool());
        QCOMPARE(laptop.value("logicalWidth").toInt(), 900);
        QCOMPARE(laptop.value("logicalHeight").toInt(), 1440);
        QCOMPARE(laptop.value("mirrorOf").toString(), QString("DP-2"));
        // No model or description: its connector, and no scale is 100 %.
        QCOMPARE(headless.value("label").toString(), QString("HEADLESS-1"));
        QCOMPARE(headless.value("scalePercent").toInt(), 100);
        QVERIFY(headless.value("disabled").toBool());
        // Rules are for the description, which follows a display between ports.
        QCOMPARE(big.value("output").toString(), QString("desc:Samsung Electric Company Odyssey G95NC HNTWB00286"));
        QCOMPARE(headless.value("output").toString(), QString("HEADLESS-1"));

        QVERIFY(Monitors::parse("not json").isEmpty());
        QVERIFY(Monitors::parse("{\"name\": \"DP-1\"}").isEmpty());
    }

    void monitorsAskHyprland()
    {
        QTemporaryDir dir;
        const QString hyprctl = script(dir, "hyprctl", "echo \"$*\" > '" + dir.filePath("args.txt") + "'\n"
                                       "echo '[{\"name\": \"DP-1\", \"model\": \"U2720Q\", \"width\": 3840, "
                                       "\"height\": 2160, \"refreshRate\": 59.997, \"scale\": 1.5}]'\n");
        Monitors monitors(hyprctl, dir.filePath("monitors.lua"));
        QTRY_VERIFY(monitors.available());
        QCOMPARE(monitors.monitors().size(), 1);
        QCOMPARE(monitors.monitors()[0].toMap().value("label").toString(), QString("U2720Q"));
        QCOMPARE(monitors.monitors()[0].toMap().value("refreshRate").toDouble(), 60.0);
        QVERIFY(monitors.error().isEmpty());
        QFile args(dir.filePath("args.txt"));
        QVERIFY(args.open(QIODevice::ReadOnly));
        QCOMPARE(args.readAll().trimmed(), QByteArray("monitors all -j"));
    }

    void monitorsSayWhenHyprlandDoesntAnswer()
    {
        QTemporaryDir dir;
        Monitors monitors(script(dir, "hyprctl", "echo 'HYPRLAND_INSTANCE_SIGNATURE not set' >&2\nexit 1\n"),
                          dir.filePath("monitors.lua"));
        QTRY_VERIFY(!monitors.error().isEmpty());
        QVERIFY(!monitors.available());
        QVERIFY(monitors.monitors().isEmpty());
    }

    void modesAndColorAreRead()
    {
        const QVariantList list = Monitors::parse(R"([
            {"name": "DP-1", "description": "Dell U2720Q", "width": 3840, "height": 2160, "refreshRate": 59.997,
             "scale": 1.5, "vrr": false, "currentFormat": "XRGB2101010", "colorManagementPreset": "hdr",
             "sdrBrightness": 1.2, "sdrSaturation": 1.05, "physicalWidth": 600, "physicalHeight": 340,
             "availableModes": ["1920x1080@60.00Hz", "3840x2160@60.00Hz", "3840x2160@30.00Hz", "1920x1080@60.00Hz"]},
            {"name": "DP-2", "description": "LG 27GP850", "disabled": true, "width": 0, "height": 0,
             "availableModes": ["2560x1440@165.00Hz", "2560x1440@60.00Hz"]}
        ])", Monitors::savedRules(R"(
-- BEGIN Displays
hl.monitor({ output = "desc:Dell U2720Q", mode = "3840x2160@60.00", position = "0x0", scale = 1.5, vrr = 2, bitdepth = 10, cm = "hdredid", sdrbrightness = 1.2, sdrsaturation = 1.05 })
hl.monitor({ output = "desc:LG 27GP850", mode = "2560x1440@60.00", position = "2560x0", scale = 1, transform = 1 })
-- END Displays
)"));
        QCOMPARE(list.size(), 2);
        const QVariantMap dell = list[0].toMap(), lg = list[1].toMap();
        // Each mode once, biggest and fastest first.
        QCOMPARE(dell.value("modes").toList().size(), 3);
        QCOMPARE(dell.value("modes").toList()[0].toMap().value("width").toInt(), 3840);
        QCOMPARE(dell.value("modes").toList()[0].toMap().value("refresh").toDouble(), 60.0);
        QCOMPARE(dell.value("modes").toList()[1].toMap().value("refresh").toDouble(), 30.0);
        QCOMPARE(dell.value("bitdepth").toInt(), 10);
        // What Hyprland doesn't say comes from the saved rule: VRR for
        // fullscreen only, and HDR from the display's own data.
        const QVariantMap c = dell.value("config").toMap();
        QCOMPARE(c.value("vrr").toInt(), 2);
        QCOMPARE(c.value("cm").toString(), QString("hdredid"));
        QCOMPARE(c.value("sdrBrightness").toDouble(), 1.2);
        // Off, it remembers how it was last set up.
        const QVariantMap off = lg.value("config").toMap();
        QVERIFY(!off.value("enabled").toBool());
        QCOMPARE(off.value("width").toInt(), 2560);
        QCOMPARE(off.value("refresh").toDouble(), 60.0);
        QCOMPARE(off.value("x").toInt(), 2560);
        QCOMPARE(off.value("transform").toInt(), 1);
    }

    void rulesSayWhatIsSet()
    {
        QVariantMap c{{"output", "desc:Dell U2720Q"}, {"name", "DP-1"}, {"enabled", true}, {"width", 3840},
                      {"height", 2160}, {"refresh", 59.997}, {"x", -1920}, {"y", 0}, {"scale", 1.5},
                      {"transform", 1}, {"mirror", ""}, {"vrr", 2}, {"bitdepth", 10}, {"cm", "hdr"},
                      {"sdrBrightness", 1.25}, {"sdrSaturation", 1.0}};
        QCOMPARE(Monitors::rule(c), QString("hl.monitor({ output = \"desc:Dell U2720Q\", disabled = false, "
                                            "mode = \"3840x2160@60.00\", position = \"-1920x0\", scale = 1.5, transform = 1, "
                                            "mirror = \"\", vrr = 2, bitdepth = 10, cm = \"hdr\", sdrbrightness = 1.25, "
                                            "sdrsaturation = 1 })"));
        // Every field is said, as Hyprland keeps any left out from the rule before.
        c["cm"] = "";
        c["bitdepth"] = 8;
        c["transform"] = 0;
        c["mirror"] = "DP-2";
        QCOMPARE(Monitors::rule(c), QString("hl.monitor({ output = \"desc:Dell U2720Q\", disabled = false, "
                                            "mode = \"3840x2160@60.00\", position = \"-1920x0\", scale = 1.5, transform = 0, "
                                            "mirror = \"DP-2\", vrr = 2, bitdepth = 8, cm = \"auto\", sdrbrightness = 1.25, "
                                            "sdrsaturation = 1 })"));
        c["enabled"] = false;
        QCOMPARE(Monitors::rule(c), QString("hl.monitor({ output = \"desc:Dell U2720Q\", disabled = true })"));
        // Quotes in a description can't end the string.
        c["output"] = "desc:Odd \"name\"";
        QVERIFY(Monitors::rule(c).contains("output = \"desc:Odd \\\"name\\\"\""));
    }

    void theDisplaysBlockKeepsTheRest()
    {
        const QString file = "local scale = 1.5\n"
                             "hl.monitor({ output = \"\", mode = \"preferred\", position = \"auto\", scale = scale })\n"
                             "-- BEGIN Displays (written by the Displays app: Setup > Display in the Omarchy menu)\n"
                             "-- Changes here are overwritten the next time Displays saves.\n"
                             "hl.monitor({ output = \"desc:A\", mode = \"1920x1080@60.00\", position = \"0x0\", scale = 1 })\n"
                             "hl.monitor({ output = \"desc:B\", mode = \"2560x1440@60.00\", position = \"1920x0\", scale = 1 })\n"
                             "-- END Displays\n"
                             "hl.env(\"GDK_SCALE\", \"2\")\n";
        const QString after = Monitors::withRules(file, {{"desc:B", "hl.monitor({ output = \"desc:B\", disabled = true })"},
                                                         {"C-1", "hl.monitor({ output = \"C-1\", mode = \"preferred\" })"}});
        // B is replaced where it was, C is added, and A and everything around stay.
        QCOMPARE(after, QString("local scale = 1.5\n"
                                "hl.monitor({ output = \"\", mode = \"preferred\", position = \"auto\", scale = scale })\n"
                                "-- BEGIN Displays (written by the Displays app: Setup > Display in the Omarchy menu)\n"
                                "-- Changes here are overwritten the next time Displays saves.\n"
                                "hl.monitor({ output = \"desc:A\", mode = \"1920x1080@60.00\", position = \"0x0\", scale = 1 })\n"
                                "hl.monitor({ output = \"desc:B\", disabled = true })\n"
                                "hl.monitor({ output = \"C-1\", mode = \"preferred\" })\n"
                                "-- END Displays\n"
                                "hl.env(\"GDK_SCALE\", \"2\")\n"));
        QCOMPARE(Monitors::savedRules(after).value("desc:B").value("disabled").toString(), QString("true"));
        // Rules outside the block aren't the block's.
        QVERIFY(!Monitors::savedRules(after).contains(""));

        // A file without the block gets one at the end.
        const QString fresh = Monitors::withRules("hl.monitor({ output = \"\", mode = \"preferred\" })", {{"DP-1", "hl.monitor({ output = \"DP-1\", disabled = true })"}});
        QVERIFY(fresh.startsWith("hl.monitor({ output = \"\", mode = \"preferred\" })\n\n-- BEGIN Displays"));
        QVERIFY(fresh.endsWith("hl.monitor({ output = \"DP-1\", disabled = true })\n-- END Displays\n"));
        QCOMPARE(Monitors::savedRules(fresh).size(), 1);
    }

    void changesAreTriedThenKeptOrPutBack()
    {
        QTemporaryDir dir;
        const QString log = dir.filePath("log.txt");
        // hyprctl: every call logged; the monitors as they were.
        const QString hyprctl = script(dir, "hyprctl",
            "printf '%s\\n' \"$*\" >> '" + log + "'\n"
            "case \"$1\" in\n"
            "  monitors) echo '[{\"name\": \"DP-1\", \"description\": \"Dell\", \"width\": 1920, \"height\": 1080, "
            "\"refreshRate\": 60, \"scale\": 1, \"availableModes\": [\"1920x1080@60.00Hz\", \"1280x720@60.00Hz\"]}]' ;;\n"
            "  eval) echo ok ;;\n"
            "  reload) echo ok ;;\n"
            "esac\n");
        const QString lua = dir.filePath("monitors.lua");
        write(lua, "hl.monitor({ output = \"\", mode = \"preferred\" })\n");
        Monitors monitors(hyprctl, lua);
        QTRY_VERIFY(monitors.available());
        auto lines = [&] { return QString::fromUtf8(readBytes(log)).trimmed().split('\n'); };
        // The rules run, without the asking for monitors in between.
        auto evals = [&] { return lines().filter(QRegularExpression("^eval ")); };
        QVariantMap c = monitors.monitors()[0].toMap().value("config").toMap();
        const QString before = Monitors::rule(c);
        c["width"] = 1280;
        c["height"] = 720;

        // Tried, and waiting: nothing saved yet.
        QVERIFY(monitors.apply({c}, true));
        QVERIFY(monitors.confirming());
        QCOMPARE(monitors.secondsLeft(), 15);
        QVERIFY(lines().contains("eval " + Monitors::rule(c)));
        QVERIFY(!QString::fromUtf8(readBytes(lua)).contains("1280x720"));
        // Put back: the rule from before runs, still nothing saved.
        monitors.revert();
        QVERIFY(!monitors.confirming());
        QCOMPARE(evals().last(), "eval " + before);
        QVERIFY(!QString::fromUtf8(readBytes(lua)).contains("1280x720"));

        // Kept: saved in the block, with a copy of the file first. Hyprland
        // isn't made to reload, which would undo other live changes.
        QVERIFY(monitors.apply({c}, true));
        monitors.keep();
        QVERIFY(!monitors.confirming());
        QVERIFY(QString::fromUtf8(readBytes(lua)).contains("-- BEGIN Displays"));
        QVERIFY(QString::fromUtf8(readBytes(lua)).contains(Monitors::rule(c)));
        QVERIFY(QString::fromUtf8(readBytes(lua)).startsWith("hl.monitor({ output = \"\", mode = \"preferred\" })\n"));
        QCOMPARE(QDir(dir.path()).entryList({"monitors.lua.bak.*"}).size(), 1);
        QVERIFY(!lines().contains("reload"));

        // Not answered in time, it goes back by itself (to what the fake
        // Hyprland still says it has).
        monitors.confirmSeconds = 1;
        c["refresh"] = 75;
        QVERIFY(monitors.apply({c}, true));
        QCOMPARE(evals().last(), "eval " + Monitors::rule(c));
        QTRY_VERIFY_WITH_TIMEOUT(!monitors.confirming(), 3000);
        QCOMPARE(evals().last(), "eval " + before);

        // Hyprland refusing: said, and put back.
        const QString refusing = script(dir, "hyprctl-refusing",
            "case \"$1\" in monitors) echo '[{\"name\": \"DP-1\", \"width\": 1920, \"height\": 1080}]' ;; "
            "eval) echo 'error: bad mode' ;; esac\n");
        Monitors stubborn(refusing, lua);
        QTRY_VERIFY(stubborn.available());
        QVERIFY(!stubborn.apply({c}, true));
        QVERIFY(!stubborn.confirming());
        QVERIFY(stubborn.applyError().contains("bad mode"));
    }

    void displaysLineUpLikeWindows()
    {
        // DisplayLayout.js, as the page runs it.
        QString code = QString::fromUtf8(readBytes(QStringLiteral(SRCDIR "/../src/DisplayLayout.js")));
        code.remove(".pragma library");
        QJSEngine js;
        const QJSValue loaded = js.evaluate(code);
        QVERIFY2(!loaded.isError(), qPrintable(loaded.toString()));
        auto run = [&](const QString &expr) {
            const QJSValue v = js.evaluate(expr);
            if (v.isError())
                qWarning() << v.toString();
            return v;
        };
        run(R"(
            var mk = (name, x, w, h, extra) => ({ name: name, config: Object.assign({ output: name, name: name,
                enabled: true, width: w, height: h, refresh: 60, x: x, y: 0, scale: 1, transform: 0, mirror: "",
                vrr: 0, bitdepth: 8, cm: "auto" }, extra || {}) });
            var three = [mk("A", 0, 1920, 1080), mk("B", 1920, 2560, 1440), mk("C", 4480, 1920, 1080, { enabled: false })];
        )");
        // A display that gets bigger pushes the one to its right along.
        QCOMPARE(run("JSON.stringify(change(three, 'A', { width: 2560, height: 1440 }).map(c => [c.name, c.x]))").toString(),
                 QString("[[\"A\",0],[\"B\",2560]]"));
        // Turned a quarter, it stands upright and B moves in.
        QCOMPARE(run("change(three, 'A', { transform: 1 }).find(c => c.name === 'B').x").toInt(), 1080);
        // Dropped over B's right half, A lands against its right side, lined
        // up with its top; dropped high on the left, above it.
        QCOMPARE(run("JSON.stringify(snap(configsOf(three), 'A', 4000, 40))").toString(), QString("{\"x\":4480,\"y\":0}"));
        QCOMPARE(run("JSON.stringify(snap(configsOf(three), 'A', 2200, -700))").toString(), QString("{\"x\":2200,\"y\":-1080}"));
        // Low on its left, A lines up with B's bottom edge.
        QCOMPARE(run("JSON.stringify(snap(configsOf(three), 'A', -1500, 300))").toString(), QString("{\"x\":0,\"y\":360}"));
        // Moved to the right of B, everything shifts so the left edge is 0 again.
        QCOMPARE(run("JSON.stringify(move(three, 'A', 4000, 0).map(c => [c.name, c.x]))").toString(),
                 QString("[[\"A\",2560],[\"B\",0]]"));
        // Dropped where it already was, nothing changes.
        QCOMPARE(run("move(three, 'A', -300, 0).length").toInt(), 0);
        // Turning C on puts it to the right of the rest.
        QCOMPARE(run("JSON.stringify(extend(three, 'C').map(c => [c.name, c.enabled, c.x]))").toString(),
                 QString("[[\"C\",true,4480]]"));
        // Duplicating: B shows A's picture; turning A off: B moves into its
        // place. Either way no gap is left.
        QCOMPARE(run("duplicate(three, 'B', 'A')[0].mirror").toString(), QString("A"));
        run("var four = three.concat([mk('D', 4480, 1920, 1080)])");
        QCOMPARE(run("JSON.stringify(duplicate(four, 'B', 'A').map(c => [c.name, c.x]))").toString(),
                 QString("[[\"B\",1920],[\"D\",1920]]"));
        QCOMPARE(run("JSON.stringify(disconnect(four, 'A').map(c => [c.name, c.enabled, c.x]))").toString(),
                 QString("[[\"A\",false,0],[\"B\",true,0],[\"D\",true,2560]]"));
        // Only one on.
        QCOMPARE(run("JSON.stringify(showOnly(three, 'B').map(c => [c.name, c.enabled, c.x]))").toString(),
                 QString("[[\"A\",false,0],[\"B\",true,0]]"));
        // Never the last one off.
        QCOMPARE(run("disconnect([three[0]], 'A').length").toInt(), 0);
        QCOMPARE(run("disconnect(three, 'A')[0].enabled").toBool(), false);
        // What it offers, and what Windows would suggest.
        QCOMPARE(run("closestRate([{width: 2560, height: 1440, refresh: 165}, {width: 2560, height: 1440, refresh: 60}], 2560, 1440, 144)").toNumber(), 165.0);
        QCOMPARE(run("recommendedScale({ physicalWidth: 600, width: 3840, transform: 0, modes: [{ width: 3840, height: 2160 }] })").toNumber(), 1.75);
        QVERIFY(run("recommendedScale({ physicalWidth: 0, width: 1920 })").isNull());
    }

    // ---------- sys: what pages ask of the system ----------

    void systemToolsRunsCommandsAndCallsBack()
    {
        QJSEngine js;
        SystemTools tools;
        QJSEngine::setObjectOwnership(&tools, QJSEngine::CppOwnership);
        js.globalObject().setProperty("sys", js.newQObject(&tools));
        js.evaluate("var got = null; sys.run(['sh', '-c', 'printf out; printf err >&2; exit 3'], (c, o, e) => got = [c, o, e])");
        QTRY_VERIFY(js.evaluate("got !== null").toBool());
        QCOMPARE(js.evaluate("got.join('|')").toString(), QString("3|out|err"));
        // JSON, parsed; a failure or something that isn't JSON is not ok.
        js.evaluate("var json = null; sys.runJson(['sh', '-c', 'echo \\'{\"on\": true, \"list\": [1, 2]}\\''], (ok, v) => json = [ok, v])");
        QTRY_VERIFY(js.evaluate("json !== null").toBool());
        QCOMPARE(js.evaluate("json[0] && json[1].on && json[1].list.length").toInt(), 2);
        QVERIFY(js.evaluate("Array.isArray(json[1].list)").toBool());
        // As in the app, where sys is a context property the engine doesn't own.
        SystemTools contextTools;
        contextTools.setEngine(&js);
        QJSEngine::setObjectOwnership(&contextTools, QJSEngine::CppOwnership);
        js.globalObject().setProperty("ctx", js.newQObject(&contextTools));
        js.evaluate("var viaContext = null; ctx.runJson(['echo', '[1, 2, 3]'], (ok, v) => viaContext = ok && Array.isArray(v) && v.length)");
        QTRY_COMPARE(js.evaluate("viaContext").toInt(), 3);
        js.evaluate("var bad = null; sys.runJson(['sh', '-c', 'echo nope'], (ok, v) => bad = ok)");
        QTRY_VERIFY(!js.evaluate("bad === null").toBool());
        QCOMPARE(js.evaluate("bad").toBool(), false);
        // A program that isn't there, and one that runs too long, call back with -1.
        js.evaluate("var missing = null; sys.run(['no-such-program-owl'], c => missing = c)");
        QTRY_COMPARE(js.evaluate("missing").toInt(), -1);
        js.evaluate("var slow = null; sys.run(['sleep', '5'], c => slow = c, 200)");
        QTRY_COMPARE(js.evaluate("slow").toInt(), -1);
        QTRY_COMPARE(tools.running(), 0);
    }

    void systemToolsInADryRunChangesNothing()
    {
        QTemporaryDir dir;
        QJSEngine js;
        SystemTools tools(true);
        QJSEngine::setObjectOwnership(&tools, QJSEngine::CppOwnership);
        js.globalObject().setProperty("sys", js.newQObject(&tools));
        js.evaluate("var called = false; sys.run(['touch', '" + dir.filePath("ran") + "'], () => called = true)");
        QTest::qWait(200);
        QVERIFY(!QFile::exists(dir.filePath("ran")));
        QCOMPARE(js.evaluate("called").toBool(), false);
        QVERIFY(tools.writeFile(dir.filePath("file"), "x"));
        QVERIFY(!QFile::exists(dir.filePath("file")));
        QVERIFY(!tools.launch({"true"}));
        QVERIFY(!tools.terminal({"true"}));
    }

    void systemToolsFilesAndWords()
    {
        QTemporaryDir dir;
        SystemTools tools;
        // Written whole, its folder made first; read back; a backup beside it.
        QVERIFY(tools.writeFile(dir.filePath("a/b/c.txt"), "one\ntwo"));
        QCOMPARE(tools.readFile(dir.filePath("a/b/c.txt")), QString("one\ntwo"));
        QVERIFY(tools.backup(dir.filePath("a/b/c.txt")));
        QCOMPARE(QDir(dir.filePath("a/b")).entryList({"c.txt.bak.*"}).size(), 1);
        QVERIFY(tools.exists(dir.filePath("a/b/c.txt")));
        QCOMPARE(tools.readFile(dir.filePath("nothing")), QString());
        QCOMPARE(tools.expand("~/x"), QDir::homePath() + "/x");
        QCOMPARE(tools.formatBytes(512), QString("512 bytes"));
        QCOMPARE(tools.formatBytes(1536), QString("1.5 KB"));
        QCOMPARE(tools.formatBytes(250.0 * 1024 * 1024 * 1024), QString("250 GB"));
        // Quoting for the floating terminal's command line.
        QCOMPARE(SystemTools::quote("omarchy"), QString("omarchy"));
        QCOMPARE(SystemTools::quote("it's here"), QString("'it'\\''s here'"));
        QVERIFY(!tools.userName().isEmpty());
        QVERIFY(!tools.fullName().isEmpty());
    }

    // ---------- The window ----------

    void theWindowLoadsAndFindsSettings()
    {
        QTemporaryDir dir;
        write(dir.path() + "/defaults.json", readBytes(QStringLiteral(SRCDIR "/../../config/defaults.json")));
        Translator translator(dir.path() + "/language", ":/i18n");
        Theme theme(dir.path());
        Backend backend(dir.path() + "/settings.json", dir.path() + "/defaults.json", fakeApply(dir));
        Monitors monitors(script(dir, "hyprctl", "echo '[{\"name\": \"DP-1\", \"width\": 1920, \"height\": 1080}]'\n"),
                          dir.filePath("monitors.lua"));
        // No omarchy-windows-like to ask: Compatibility says so and the rest works.
        Compat compat{Compat::Tools{}};
        QQmlApplicationEngine engine;
        engine.rootContext()->setContextProperty("translator", &translator);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("backend", &backend);
        engine.rootContext()->setContextProperty("monitors", &monitors);
        engine.rootContext()->setContextProperty("compat", &compat);
        settingsContext(engine);
        engine.rootContext()->setContextProperty("startPage", QString());
        engine.load(QUrl("qrc:/Main.qml"));
        QCOMPARE(engine.rootObjects().size(), 1);
        QObject *window = engine.rootObjects().first();
        auto eval = [&](const QString &js) { return QQmlExpression(qmlContext(window), window, js).evaluate(); };

        QCOMPARE(window->property("title").toString(), QString("Settings"));
        QCOMPARE(window->property("categoryId").toString(), QString("home"));
        // The navigation by the window's width: whole, slimmer, then behind
        // its button, which a page opened puts away again.
        window->setProperty("width", 1100);
        QTRY_VERIFY(!eval("navSlim || navHidden").toBool());
        window->setProperty("width", 756);
        QTRY_VERIFY(eval("navSlim && !navHidden").toBool());
        window->setProperty("width", 500);
        QTRY_VERIFY(eval("navHidden && !navOpen").toBool());
        eval("focusSearch()");
        QVERIFY(eval("navOpen").toBool());
        eval("go('system')");
        QVERIFY(!eval("navOpen").toBool());
        window->setProperty("width", 1100);
        eval("go('home')");
        // Each category, and each page under Package, opens.
        for (const QString page : {"package", "package/windows", "personalization/taskbar", "personalization/start", "system/multitasking", "display"}) {
            eval("go('" + page + "')");
            QCOMPARE(window->property("pageId").toString(), page);
        }
        QVERIFY(eval("canGoBack").toBool());
        eval("back()");
        QCOMPARE(window->property("pageId").toString(), QString("system/multitasking"));
        QCOMPARE(window->property("categoryId").toString(), QString("system"));
        eval("go('package/windows')");
        QCOMPARE(window->property("categoryId").toString(), QString("plugin"));
        QVERIFY(eval("under('package')").toBool());
        // The pages that moved still open by their old ids.
        QVERIFY(eval("open('package/taskbar')").toBool());
        QCOMPARE(window->property("pageId").toString(), QString("personalization/taskbar"));
        QVERIFY(eval("open('package/snapping')").toBool());
        QCOMPARE(window->property("pageId").toString(), QString("system/multitasking"));

        // Search finds cards on pages that aren't showing, display settings too.
        QCOMPARE(eval("search('snap to a quarter', 200).map(r => r.page).filter((p, i, all) => all.indexOf(p) === i).join()").toString(), QString("system/multitasking"));
        const QString animationCard = "(function() { const r = search('animation', 200).find(r => r.page === 'accessibility/visual' && r.setting === 'Animation effects'); return r ? findCard(findPage(r.page), r.setting) : undefined })()";
        QCOMPARE(eval(animationCard + ".path").toString(), QString("animations.enabled"));
        QCOMPARE(eval("search('Default workspace layout', 200)[0].page").toString(), QString("package/windows"));
        // Like every switch, it comes from the defaults and is saved by path.
        QCOMPARE(backend.value("animations.enabled"), QVariant(true));
        eval(animationCard + ".clicked()");
        QCOMPARE(backend.value("animations.enabled"), QVariant(false));
        QCOMPARE(read(dir.path() + "/settings.json"), QJsonObject({{"animations", QJsonObject({{"enabled", false}})}}));
        QCOMPARE(eval("search('Taskbar')[0].page").toString(), QString("personalization/taskbar"));
        QTRY_COMPARE(eval("findPage('display').list.length").toInt(), 1);
        QCOMPARE(eval("search('display resolution')[0].page").toString(), QString("display"));
        QCOMPARE(eval("(function() { const r = search('refresh rate', 200).find(r => r.page.startsWith('display')); return r ? (r.setting === '' ? null : findCard(findPage(r.page), r.setting)) : undefined })().title").toString(), QString("Choose a refresh rate"));
        // Every page is in the index, made or not; opening a result makes it.
        QVERIFY(eval("search('Compatibility layer').length").toInt() > 0);
        eval("openResult(search('Compatibility layer')[0])");
        QCOMPARE(window->property("pageId").toString(), QString("compatibility"));
        QCOMPARE(window->property("categoryId").toString(), QString("plugin"));
    }

// ---------- Compatibility ----------

    void keepingWhereWindowsProgramsLiveOnReset()
    {
        QTemporaryDir dir;
        write(dir.path() + "/defaults.json", R"({"compatibility": {"layer": "proton", "version": "latest", "customPath": "",
            "prefix": "", "folders": {"programs": "~/Programs", "saves": "~/Games/Saves"}, "handleFiles": true, "log": false}})");
        write(dir.path() + "/settings.json", R"({"compatibility": {"layer": "wine", "version": "GE-Proton11-16",
            "customPath": "/opt/proton", "prefix": "/data/windows", "folders": {"programs": "/data/Programs"},
            "handleFiles": false, "log": true}})");
        Backend backend(dir.path() + "/settings.json", dir.path() + "/defaults.json", fakeApply(dir));
        backend.resetToDefaults();
        // The switches go back.
        QCOMPARE(backend.value("compatibility.handleFiles"), QVariant(true));
        QCOMPARE(backend.value("compatibility.log"), QVariant(false));
        // What's installed stays where it is, under the layer that runs it.
        QCOMPARE(backend.value("compatibility.layer"), QVariant("wine"));
        QCOMPARE(backend.value("compatibility.version"), QVariant("GE-Proton11-16"));
        QCOMPARE(backend.value("compatibility.customPath"), QVariant("/opt/proton"));
        QCOMPARE(backend.value("compatibility.prefix"), QVariant("/data/windows"));
        QCOMPARE(backend.value("compatibility.folders.programs"), QVariant("/data/Programs"));
        QCOMPARE(backend.value("compatibility.folders.saves"), QVariant("~/Games/Saves"));
        const QJsonObject saved = read(dir.path() + "/settings.json").value("compatibility").toObject();
        QCOMPARE(saved.keys(), QStringList({"customPath", "folders", "layer", "prefix", "version"}));
    }

    void compatReadsWhatTheCommandSays()
    {
        QTemporaryDir dir;
        Compat compat(fakeCompat(dir));
        QVERIFY(compat.available());
        QVERIFY(!compat.loaded());
        QSignalSpy changed(&compat, &Compat::changed);
        compat.refresh();
        QTRY_VERIFY(compat.loaded());
        QTRY_COMPARE(compat.snapshots().size(), 2);
        QTRY_COMPARE(compat.programs().size(), 3);
        QTRY_COMPARE(compat.versions().size(), 3);
        QTRY_COMPARE(compat.layers().size(), 3);
        QVERIFY(compat.problem().isEmpty());

        // status: {ready, layer, version, resolved, missing, prefix, folders, running, handlesFiles}
        const QVariantMap status = compat.status();
        QCOMPARE(status.value("ready").toBool(), true);
        QCOMPARE(status.value("layer").toString(), QString("proton"));
        QCOMPARE(status.value("resolved").toMap().value("name").toString(), QString("UMU-Proton-11.0-2e"));
        QVERIFY(status.value("missing").toList().isEmpty());
        QCOMPARE(status.value("prefix").toMap().value("path").toString(), dir.filePath("windows"));
        QCOMPARE(status.value("prefix").toMap().value("sizeText").toString(), QString("257 MB"));
        QCOMPARE(status.value("folders").toMap().value("programs").toMap().value("sizeText").toString(), QString("1.5 KB"));
        QCOMPARE(status.value("running").toList().size(), 1);
        QCOMPARE(status.value("handlesFiles").toBool(), true);
        // layers: [{id, label, kind, available, reason}]
        QCOMPARE(compat.layers()[2].toMap().value("id").toString(), QString("wine"));
        QCOMPARE(compat.layers()[2].toMap().value("available").toBool(), false);
        QCOMPARE(compat.layers()[2].toMap().value("reason").toString(), QString("wine isn't installed"));
        // versions: [{name, layer, kind, path, size, source, installed, current}]
        QCOMPARE(compat.versions()[0].toMap().value("sizeText").toString(), QString("1.4 GB"));
        QCOMPARE(compat.versions()[1].toMap().value("installed").toBool(), false);
        // programs: [{id, name, publisher, version, installDir, size, installed, entries, canUninstall, files}]
        QCOMPARE(compat.programs()[0].toMap().value("name").toString(), QString("7-Zip"));
        QCOMPARE(compat.programs()[0].toMap().value("sizeText").toString(), QString("5 MB"));
        QCOMPARE(compat.programs()[0].toMap().value("entries").toStringList(), QStringList{"windows-like-app-7-zip"});
        QCOMPARE(compat.programName("7zip"), QString("7-Zip"));
        QCOMPARE(compat.programName("unheard-of"), QString());
        QCOMPARE(compat.snapshots()[0].toMap().value("id").toString(), QString("20261204-070000"));

        // files: {groups: [{key, label, path, count, size, files: [{path, size}]}], registry: [key…]}
        QSignalSpy filesChanged(&compat, &Compat::filesChanged);
        compat.loadFiles("7zip");
        QCOMPARE(compat.filesProgram(), QString("7zip"));
        QVERIFY(compat.filesLoading());
        QTRY_VERIFY(!compat.filesLoading());
        const QVariantList groups = compat.files().value("groups").toList();
        QCOMPARE(groups.size(), 2);
        QCOMPARE(groups[0].toMap().value("count").toInt(), 2);
        QCOMPARE(groups[0].toMap().value("files").toList()[0].toMap().value("sizeText").toString(), QString("1.5 KB"));
        QCOMPARE(compat.files().value("registry").toStringList().size(), 1);
        // Another program: the first one's files aren't shown as its own meanwhile.
        compat.loadFiles("notepad");
        QVERIFY(compat.files().isEmpty());
        QTRY_VERIFY(!compat.filesLoading());
        QVERIFY(compat.files().value("groups").toList().isEmpty());

        // Checking for updates asks the releases, not what was last heard.
        compat.checkForUpdates();
        QTRY_VERIFY(lines(dir.filePath("compat.log")).contains("compat versions --json --refresh"));

        // The same answers again change nothing on the page.
        QTRY_VERIFY(lines(dir.filePath("compat.log")).contains("compat snapshots --json"));
        changed.clear();
        const int asked = lines(dir.filePath("compat.log")).count("compat status --json");
        compat.poll();
        QTRY_COMPARE(lines(dir.filePath("compat.log")).count("compat status --json"), asked + 1);
        QTest::qWait(50);
        QCOMPARE(changed.count(), 0);
        QVERIFY(lines(dir.filePath("compat.log")).contains("compat layers --json"));
        QVERIFY(lines(dir.filePath("compat.log")).contains("compat versions --json"));
        QVERIFY(lines(dir.filePath("compat.log")).contains("compat programs --json"));
        QVERIFY(lines(dir.filePath("compat.log")).contains("compat files 7zip --json"));
    }

    void compatToleratesOddAnswers()
    {
        // Fields missing, more than were agreed, and a list where an object belongs.
        QTemporaryDir dir;
        Compat::Tools tools;
        tools.command = script(dir, "omarchy-windows-like",
                               "case \"$*\" in\n"
                               "  'compat status --json') echo '{\"ready\": false, \"extra\": {\"size\": \"big\"}}' ;;\n"
                               "  'compat layers --json') echo '{\"not\": \"a list\"}' ;;\n"
                               "  'compat programs --json') echo '[{\"id\": \"x\"}, 7]' ;;\n"
                               "  *) echo 'null' ;;\n"
                               "esac\n");
        Compat compat(tools);
        compat.refresh();
        QTRY_VERIFY(compat.loaded());
        QTRY_COMPARE(compat.programs().size(), 2);
        QVERIFY(compat.problem().isEmpty());
        QCOMPARE(compat.status().value("ready").toBool(), false);
        QVERIFY(compat.status().value("missing").toList().isEmpty());
        // A size that isn't a number gets no text made up for it.
        QVERIFY(!compat.status().value("extra").toMap().contains("sizeText"));
        QVERIFY(compat.layers().isEmpty());
        QVERIFY(compat.snapshots().isEmpty());
        QVERIFY(!compat.programs()[0].toMap().contains("sizeText"));
    }

    void compatSaysWhenItCantAsk()
    {
        QTemporaryDir dir;
        // Not installed at all.
        Compat missing{Compat::Tools{}};
        QVERIFY(!missing.available());
        QVERIFY(!missing.problem().isEmpty());
        missing.refresh();
        missing.kill();
        QVERIFY(!missing.busy());
        QCOMPARE(missing.error(), missing.problem());
        missing.install();
        missing.run("/tmp/setup.exe");
        missing.tool("winecfg");

        // An older omarchy-windows-like that has no compat command.
        Compat::Tools tools;
        tools.command = script(dir, "old", "echo 'Usage: omarchy-windows-like <command>' >&2\necho 'Unknown command: compat' >&2\nexit 2\n");
        Compat old(tools);
        old.poll();
        QTRY_VERIFY(old.loaded());
        QCOMPARE(old.problem(), QString("Usage: omarchy-windows-like <command>\nUnknown command: compat"));
        QVERIFY(old.status().isEmpty());

        // Something that isn't JSON, and a command that can't be run.
        tools.command = script(dir, "noise", "echo 'Traceback (most recent call last)'\n");
        Compat noise(tools);
        noise.poll();
        QTRY_VERIFY(noise.loaded());
        QVERIFY(!noise.problem().isEmpty());
        tools.command = dir.filePath("gone");
        Compat gone(tools);
        gone.poll();
        QTRY_VERIFY(gone.loaded());
        QCOMPARE(gone.problem(), QString("Couldn't run %1.").arg(dir.filePath("gone")));
        gone.sync();
        QTRY_COMPARE(gone.error(), QString("Couldn't run %1.").arg(dir.filePath("gone")));
        QVERIFY(!gone.busy());
    }

    void compatDoesThingsOneAfterAnother()
    {
        QTemporaryDir dir;
        const QString log = dir.filePath("compat.log");
        Compat compat(fakeCompat(dir));
        QSignalSpy finished(&compat, &Compat::finished);
        compat.refresh();
        QTRY_COMPARE(compat.programs().size(), 3);
        auto done = [&](const QStringList &arguments) {
            QFile::remove(log);
            finished.clear();
            return arguments;
        };
        // What was asked of the command since the log was cleared, without the questions.
        auto asked = [&] {
            QStringList out;
            for (const auto &line : lines(log))
                if (!line.endsWith("--json"))
                    out << line;
            return out;
        };

        // A download takes a while: busy, and saying what it's doing.
        done({});
        compat.downloadVersion("GE-Proton11-16");
        QVERIFY(compat.busy());
        QCOMPARE(compat.doing(), QString("Downloading GE-Proton11-16…"));
        // Asked for meanwhile, it waits its turn.
        compat.removeVersion("GE-Proton11-15");
        QTRY_COMPARE(finished.count(), 2);
        QVERIFY(!compat.busy());
        QVERIFY(compat.doing().isEmpty());
        QVERIFY(compat.error().isEmpty());
        QCOMPARE(asked(), QStringList({"compat versions download GE-Proton11-16", "compat versions remove GE-Proton11-15"}));
        QCOMPARE(finished[0][0].toStringList(), QStringList({"compat", "versions", "download", "GE-Proton11-16"}));
        QCOMPARE(finished[0][1].toBool(), true);
        // And the page is brought up to date afterwards.
        QTRY_VERIFY(lines(log).contains("compat versions --json"));
        QTRY_VERIFY(lines(log).contains("compat snapshots --json"));

        const QList<QPair<std::function<void()>, QString>> actions{
            {[&] { compat.kill(); }, "compat kill"},
            {[&] { compat.sync(); }, "compat sync"},
            {[&] { compat.uninstall("7zip", false); }, "compat uninstall 7zip"},
            {[&] { compat.uninstall("7zip", true); }, "compat uninstall 7zip --leftovers"},
            {[&] { compat.undo("notepad"); }, "compat undo notepad"},
            {[&] { compat.snapshot(); }, "compat snapshot"},
            {[&] { compat.snapshot("Before changing to Wine"); }, "compat snapshot Before changing to Wine"},
            {[&] { compat.restore("20261204-070000"); }, "compat restore 20261204-070000"},
            {[&] { compat.reset(); }, "compat reset --yes"},
            {[&] { compat.moveFolder("programs", "/data/Programs"); }, "compat folders move programs /data/Programs"},
            {[&] { compat.moveFolder("saves", "file:///data/My%20Saves"); }, "compat folders move saves /data/My Saves"},
            {[&] { compat.associate(true); }, "compat associate on"},
            {[&] { compat.associate(false); }, "compat associate off"}};
        for (const auto &[action, expected] : actions) {
            done({});
            action();
            QTRY_COMPARE(finished.count(), 1);
            QCOMPARE(asked(), QStringList{expected});
            QVERIFY2(finished[0][1].toBool(), qPrintable(expected));
        }
        // The label is one argument, however many words.
        QCOMPARE(compat.doing(), QString());
        done({});
        compat.snapshot("two words");
        QTRY_COMPARE(finished.count(), 1);
        QCOMPARE(finished[0][0].toStringList(), QStringList({"compat", "snapshot", "two words"}));

        // One that fails says why, and what was to follow it isn't done.
        done({});
        compat.removeVersion("in-use");
        compat.reset();
        QTRY_COMPARE(finished.count(), 1);
        QCOMPARE(finished[0][1].toBool(), false);
        // The end of what it wrote, which is where it says why.
        QCOMPARE(compat.error(), QString("Checking…\nin-use is the version in use."));
        QVERIFY(!compat.busy());
        QCOMPARE(asked(), QStringList{"compat versions remove in-use"});
        compat.clearError();
        QVERIFY(compat.error().isEmpty());

        // Programs and tools are started and left to themselves.
        done({});
        compat.run("file:///home/me/Downloads/7z%20setup.exe");
        compat.run("/home/me/Downloads/app.msi");
        compat.tool("winecfg");
        compat.tool("regedit");
        QTRY_COMPARE(asked().size(), 4);
        QStringList started = asked();
        started.sort();
        QCOMPARE(started, QStringList({"run --tool regedit", "run --tool winecfg", "run /home/me/Downloads/7z setup.exe",
                                       "run /home/me/Downloads/app.msi"}));
        QVERIFY(!compat.busy());

        // Install: a terminal running the command, with the layer asked for.
        compat.install();
        QTRY_COMPARE(lines(dir.filePath("terminal.log")).size(), 1);
        QCOMPARE(lines(dir.filePath("terminal.log"))[0], "'" + dir.filePath("omarchy-windows-like") + "' 'compat' 'install'");
        compat.install("wine-staging");
        QTRY_COMPARE(lines(dir.filePath("terminal.log")).size(), 2);
        QVERIFY(lines(dir.filePath("terminal.log"))[1].endsWith("'compat' 'install' '--layer' 'wine-staging'"));

        // Folders open in Files; one that isn't there says so instead.
        compat.open(dir.path());
        QTRY_COMPARE(lines(dir.filePath("opened.log")), QStringList{dir.path()});
        compat.open(dir.filePath("nowhere"));
        QCOMPARE(compat.error(), QString("%1 isn't there yet.").arg(dir.filePath("nowhere")));
        QDir().mkpath(dir.filePath("logs"));
        compat.openLogs();
        QTRY_COMPARE(lines(dir.filePath("opened.log")).size(), 2);
        QCOMPARE(lines(dir.filePath("opened.log"))[1], dir.filePath("logs"));
        QVERIFY(compat.error().isEmpty());
    }

    void compatNeedsATerminalToInstall()
    {
        QTemporaryDir dir;
        Compat::Tools tools = fakeCompat(dir);
        tools.terminal.clear();
        Compat compat(tools);
        compat.install("wine");
        // Nothing to open it in: the command to run by hand.
        QVERIFY(compat.error().contains("'compat' 'install' '--layer' 'wine'"));
        QCOMPARE(Compat::shellQuoted({"it's", "a b"}), QString("'it'\\''s' 'a b'"));
        QCOMPARE(Compat::localPath("file:///a/b%20c.exe"), QString("/a/b c.exe"));
        QCOMPARE(Compat::localPath("/a/b c.exe"), QString("/a/b c.exe"));
    }

    void compatFindsACheckoutFirst()
    {
        QTemporaryDir dir;
        QDir(dir.path()).mkpath("bin");
        script(dir, "bin/omarchy-windows-like", "exit 0\n");
        const QByteArray root = qgetenv("OMARCHY_WINDOWS_LIKE_ROOT");
        qputenv("OMARCHY_WINDOWS_LIKE_ROOT", dir.path().toUtf8());
        const QString found = Compat::findCommand();
        root.isNull() ? qunsetenv("OMARCHY_WINDOWS_LIKE_ROOT") : qputenv("OMARCHY_WINDOWS_LIKE_ROOT", root);
        QCOMPARE(found, dir.filePath("bin/omarchy-windows-like"));
    }

    void theCompatibilityPagesLoad()
    {
        QTemporaryDir dir;
        write(dir.path() + "/defaults.json", readBytes(QStringLiteral(SRCDIR "/../../config/defaults.json")));
        Translator translator(dir.path() + "/language", ":/i18n");
        Theme theme(dir.path());
        Backend backend(dir.path() + "/settings.json", dir.path() + "/defaults.json", fakeApply(dir));
        Monitors monitors(script(dir, "hyprctl", "echo '[{\"name\": \"DP-1\", \"width\": 1920, \"height\": 1080}]'\n"),
                          dir.filePath("monitors.lua"));
        Compat compat(fakeCompat(dir));
        const QString log = dir.filePath("compat.log");

        // Nothing the pages say as they load and fill may be a warning.
        warnings.clear();
        const QtMessageHandler before = qInstallMessageHandler(collectWarnings);
        QQmlApplicationEngine engine;
        engine.rootContext()->setContextProperty("translator", &translator);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("backend", &backend);
        engine.rootContext()->setContextProperty("monitors", &monitors);
        engine.rootContext()->setContextProperty("compat", &compat);
        settingsContext(engine);
        // As Files' right-click menu opens it: on what 7-Zip created.
        engine.rootContext()->setContextProperty("startPage", "compatibility/files/7zip");
        engine.load(QUrl("qrc:/Main.qml"));
        QCOMPARE(engine.rootObjects().size(), 1);
        QObject *window = engine.rootObjects().first();
        auto eval = [&](const QString &js) { return QQmlExpression(qmlContext(window), window, js).evaluate(); };

        QCOMPARE(window->property("pageId").toString(), QString("compatibility/files"));
        QCOMPARE(window->property("categoryId").toString(), QString("plugin"));
        QCOMPARE(eval("currentPage.program").toString(), QString("7zip"));
        compat.refresh();
        QTRY_COMPARE(eval("currentPage.groups.length").toInt(), 2);
        QTRY_COMPARE(eval("currentPage.title").toString(), QString("7-Zip"));
        QCOMPARE(eval("currentPage.registry.length").toInt(), 1);
        // Back goes up: Installed programs, then Compatibility.
        eval("back()");
        QCOMPARE(window->property("pageId").toString(), QString("compatibility/programs"));
        eval("back()");
        QCOMPARE(window->property("pageId").toString(), QString("compatibility"));
        for (const QString page : {"compatibility/versions", "compatibility/programs", "compatibility"}) {
            eval("go('" + page + "')");
            QCOMPARE(window->property("pageId").toString(), page);
            QCOMPARE(window->property("categoryId").toString(), QString("plugin"));
        }
        // Ctrl + 3 is the third category.
        QCOMPARE(eval("categories[categories.length - 1].id").toString(), QString("plugin"));

        // The page says what the command said.
        QTRY_COMPARE(eval("currentPage.layerOptions.map(o => o.value).join()").toString(), QString("proton,proton-ge,wine"));
        QCOMPARE(eval("currentPage.status.ready").toBool(), true);
        QCOMPARE(eval("currentPage.running.length").toInt(), 1);
        QCOMPARE(eval("currentPage.folderList.map(f => f.key).join()").toString(), QString("programs,data"));
        QCOMPARE(eval("currentPage.folderList[0].sizeText").toString(), QString("1.5 KB"));
        QCOMPARE(eval("findPage('compatibility/versions').list.map(v => v.name).join()").toString(),
                 QString("UMU-Proton-11.0-2e"));
        QCOMPARE(eval("findPage('compatibility/versions').choices.map(c => c.value).join()").toString(),
                 QString("latest,UMU-Proton-11.0-2e"));

        // Search finds its cards, on the page and under it.
        QCOMPARE(eval("search('proton', 200).filter(r => r.page.startsWith('compatibility')).map(r => r.page).join().split(',')[0]").toString(), QString("compatibility"));
        QCOMPARE(eval("(function() { const r = search('registry editor', 200).find(r => r.page.startsWith('compatibility')); return r ? (r.setting === '' ? null : findCard(findPage(r.page), r.setting)) : undefined })().title").toString(), QString("Tools"));
        QCOMPARE(eval("search('snapshot', 200).filter(r => r.page.startsWith('compatibility')).map(r => r.page).join()").toString(), QString("compatibility,compatibility"));
        QCOMPARE(eval("search('uninstall', 200).filter(r => r.page.startsWith('compatibility')).map(r => r.page).join()").toString(),
                 QString("compatibility,compatibility/programs"));
        QCOMPARE(eval("search('Compatibility')[0].setting").toString(), QString(""));

        // A setting the plugin's defaults may not have yet reads as its fallback, and is saved by its path.
        QCOMPARE(eval("currentPage.setting('nothing.like.it', 'fallback')").toString(), QString("fallback"));
        eval("(function() { const r = search('ask before', 200).find(r => r.page.startsWith('compatibility')); return r ? (r.setting === '' ? null : findCard(findPage(r.page), r.setting)) : undefined })().clicked()");
        QVERIFY(backend.value("compatibility.confirm").isValid());
        eval("currentPage.saveEnv('DXVK_HUD=fps\\n\\nbroken line\\n WINEDEBUG = -all ')");
        QCOMPARE(backend.value("compatibility.env").toMap(), QVariantMap({{"DXVK_HUD", "fps"}, {"WINEDEBUG", "-all"}}));
        QCOMPARE(eval("currentPage.envText").toString(), QString("DXVK_HUD=fps\nWINEDEBUG=-all"));

        // Changing the layer while a Windows program runs asks first: nothing changes yet.
        QFile::remove(log);
        eval("currentPage.chooseLayer('wine')");
        QVERIFY(backend.value("compatibility.layer").toString() != "wine");
        QTest::qWait(100);
        QVERIFY(!lines(log).contains("compat kill"));
        // With nothing running it's a snapshot of the Windows system, then the change.
        write(dir.filePath("status.json"), readBytes(dir.filePath("status.json")).replace("{\"pid\": 4242, \"exe\": \"notepad++.exe\"}", ""));
        compat.poll();
        QTRY_COMPARE(eval("currentPage.running.length").toInt(), 0);
        eval("currentPage.chooseLayer('wine')");
        QCOMPARE(backend.value("compatibility.layer"), QVariant("wine"));
        QCOMPARE(backend.value("compatibility.version"), QVariant("latest"));
        QTRY_VERIFY(lines(log).contains("compat snapshot Before changing to Wine"));
        QTRY_VERIFY(!compat.busy());
        // A layer that isn't installed says what it needs.
        QTRY_COMPARE(eval("currentPage.currentLayer.reason").toString(), QString("wine isn't installed"));

        // Let what was asked for settle, so nothing outlives the window.
        QTest::qWait(200);
        qInstallMessageHandler(before);
        QVERIFY2(warnings.isEmpty(), qPrintable(warnings.join("\n")));
    }

    void compatKnowsSeparateWindowsAndLeftovers()
    {
        QTemporaryDir dir;
        const QString log = dir.filePath("compat.log");
        Compat compat(fakeCompat(dir));
        QSignalSpy finished(&compat, &Compat::finished);
        compat.refresh();
        // environments: [{name, path, size, layer, version, programs: [id…], running}]
        QTRY_COMPARE(compat.environments().size(), 2);
        QTRY_COMPARE(compat.programs().size(), 3);
        QVERIFY(lines(log).contains("compat environments --json"));
        const QVariantMap own = compat.environments()[0].toMap();
        QCOMPARE(own.value("name").toString(), QString("old-game"));
        QCOMPARE(own.value("layer").toString(), QString("wine"));
        QCOMPARE(own.value("sizeText").toString(), QString("257 MB"));
        QCOMPARE(own.value("programs").toStringList(), QStringList{"oldgame"});
        QCOMPARE(own.value("running").toBool(), false);
        QCOMPARE(compat.environments()[1].toMap().value("running").toBool(), true);
        // programs rows say which Windows they are in ("" is the shared one).
        QCOMPARE(compat.programs()[0].toMap().value("environment").toString(), QString());
        QCOMPARE(compat.programs()[2].toMap().value("environment").toString(), QString("old-game"));
        QTRY_VERIFY(lines(log).contains("compat snapshots --json"));
        QTest::qWait(100);

        auto asked = [&] {
            QStringList out;
            for (const auto &line : lines(log))
                if (!line.endsWith("--json"))
                    out << line;
            return out;
        };
        const QList<QPair<std::function<void()>, QString>> actions{
            {[&] { compat.setEnvironment("old-game", "layer", "proton-ge"); }, "compat environment set old-game layer proton-ge"},
            {[&] { compat.setEnvironment("old-game", "version", "GE-Proton11-15"); }, "compat environment set old-game version GE-Proton11-15"},
            {[&] { compat.removeEnvironment("old-game"); }, "compat environment remove old-game --yes"},
            {[&] { compat.removeLeftovers("notepad", {"data", "programs"}); }, "compat leftovers notepad remove --groups data,programs"}};
        for (const auto &[action, expected] : actions) {
            QFile::remove(log);
            finished.clear();
            action();
            QTRY_COMPARE(finished.count(), 1);
            QCOMPARE(asked(), QStringList{expected});
        }
        // Nothing ticked is nothing to do.
        QTRY_VERIFY(lines(log).contains("compat snapshots --json"));
        QTest::qWait(100);
        QFile::remove(log);
        compat.removeLeftovers("notepad", {});
        QVERIFY(!compat.busy());

        // An installer into a Windows of its own, and tools inside one.
        compat.runSeparate("file:///home/me/Downloads/old%20game.exe");
        compat.runSeparate("/home/me/Downloads/setup.exe", "Old Game");
        compat.tool("winecfg", "old-game");
        compat.tool("regedit");
        QTRY_COMPARE(asked().size(), 4);
        QStringList started = asked();
        started.sort();
        QCOMPARE(started, QStringList({"run --environment old-game --tool winecfg", "run --separate /home/me/Downloads/old game.exe",
                                       "run --separate=Old Game /home/me/Downloads/setup.exe", "run --tool regedit"}));

        // leftovers: {groups: [{key, label, path, count, size, removable, files: [{path, size}]}]}
        QSignalSpy loaded(&compat, &Compat::leftoversLoaded);
        compat.loadLeftovers("notepad");
        QVERIFY(compat.leftoversLoading());
        QCOMPARE(compat.leftoversProgram(), QString("notepad"));
        QTRY_COMPARE(loaded.count(), 1);
        QCOMPARE(loaded[0][0].toString(), QString("notepad"));
        QVERIFY(!compat.leftoversLoading());
        const QVariantList groups = compat.leftovers().value("groups").toList();
        QCOMPARE(groups.size(), 5);
        QCOMPARE(groups[0].toMap().value("removable").toBool(), true);
        QCOMPARE(groups[0].toMap().value("sizeText").toString(), QString("2 KB"));
        QCOMPARE(groups[3].toMap().value("key").toString(), QString("saves"));
        QCOMPARE(groups[3].toMap().value("removable").toBool(), false);
        QVERIFY(lines(log).contains("compat leftovers notepad --json"));
        // Nothing left: said too, with nothing in it.
        compat.loadLeftovers("oldgame");
        QTRY_COMPARE(loaded.count(), 2);
        QVERIFY(compat.leftovers().value("groups").toList().isEmpty());
    }

    void programsHaveOptionsAndLeftoversAreTicked()
    {
        QTemporaryDir dir;
        write(dir.path() + "/defaults.json", readBytes(QStringLiteral(SRCDIR "/../../config/defaults.json")));
        Translator translator(dir.path() + "/language", ":/i18n");
        Theme theme(dir.path());
        Backend backend(dir.path() + "/settings.json", dir.path() + "/defaults.json", fakeApply(dir));
        Monitors monitors(script(dir, "hyprctl", "echo '[{\"name\": \"DP-1\", \"width\": 1920, \"height\": 1080}]'\n"),
                          dir.filePath("monitors.lua"));
        Compat compat(fakeCompat(dir));
        const QString log = dir.filePath("compat.log");
        warnings.clear();
        const QtMessageHandler before = qInstallMessageHandler(collectWarnings);
        QQmlApplicationEngine engine;
        engine.rootContext()->setContextProperty("translator", &translator);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("backend", &backend);
        engine.rootContext()->setContextProperty("monitors", &monitors);
        engine.rootContext()->setContextProperty("compat", &compat);
        settingsContext(engine);
        engine.rootContext()->setContextProperty("startPage", "compatibility/programs");
        engine.load(QUrl("qrc:/Main.qml"));
        QCOMPARE(engine.rootObjects().size(), 1);
        QObject *window = engine.rootObjects().first();
        auto eval = [&](const QString &js) { return QQmlExpression(qmlContext(window), window, js).evaluate(); };
        compat.refresh();
        QTRY_COMPARE(compat.programs().size(), 3);
        QTRY_COMPARE(compat.environments().size(), 2);

        // Uninstall: the uninstaller runs (no --leftovers), then what it left is listed, ticked where it may go.
        QSignalSpy finished(&compat, &Compat::finished);
        compat.uninstall("7zip", false);
        QTRY_COMPARE(finished.count(), 1);
        QVERIFY(lines(log).contains("compat uninstall 7zip"));
        QTRY_VERIFY(eval("currentPage.leftoversDialog.opened").toBool());
        QVERIFY(lines(log).contains("compat leftovers 7zip --json"));
        QCOMPARE(eval("currentPage.leftoversDialog.program").toString(), QString("7zip"));
        QCOMPARE(eval("currentPage.leftoversDialog.name").toString(), QString("7-Zip"));
        QCOMPARE(eval("currentPage.leftoversDialog.groups.length").toInt(), 5);
        // Saves and documents are shown, never ticked; the rest are, by key.
        QCOMPARE(eval("currentPage.leftoversDialog.chosen.join()").toString(), QString("data,programs"));
        QCOMPARE(eval("currentPage.leftoversDialog.chosenSize").toInt(), 2048 + 1024 + 512);
        eval("currentPage.leftoversDialog.tick('saves', true)");
        QCOMPARE(eval("currentPage.leftoversDialog.chosen.join()").toString(), QString("data,programs"));
        eval("currentPage.leftoversDialog.tick('programs', false)");
        QCOMPARE(eval("currentPage.leftoversDialog.chosen.join()").toString(), QString("data"));
        eval("currentPage.leftoversDialog.toggle(0)");
        QCOMPARE(eval("currentPage.leftoversDialog.expanded[0]").toBool(), true);
        finished.clear();
        eval("currentPage.leftoversDialog.accept()");
        QTRY_COMPARE(finished.count(), 1);
        QVERIFY(lines(log).contains("compat leftovers 7zip remove --groups data"));
        QVERIFY(!eval("currentPage.leftoversDialog.opened").toBool());
        // One already uninstalled goes straight to the list; keeping everything removes nothing.
        QTRY_VERIFY(!compat.busy());
        eval("currentPage.showLeftovers(compat.programs[1])");
        QTRY_VERIFY(eval("currentPage.leftoversDialog.opened").toBool());
        QCOMPARE(eval("currentPage.leftoversDialog.name").toString(), QString("Notepad++"));
        eval("currentPage.leftoversDialog.reject()");
        QTest::qWait(100);
        QVERIFY(!lines(log).contains("compat leftovers notepad remove --groups data,programs"));

        // A program's own page: its extras are saved under compatibility.programs.<id>.
        eval("open('compatibility/program/7zip')");
        QCOMPARE(window->property("pageId").toString(), QString("compatibility/program"));
        QCOMPARE(window->property("categoryId").toString(), QString("plugin"));
        QCOMPARE(eval("currentPage.title").toString(), QString("7-Zip"));
        QCOMPARE(eval("currentPage.environmentName").toString(), QString());
        QVERIFY(eval("currentPage.environment === null").toBool());
        eval("currentPage.saveEnv('WINEDLLOVERRIDES=d3d9=n\\nnonsense')");
        eval("currentPage.save({ gameId: 'umu-1234' })");
        QCOMPARE(backend.value("compatibility.programs").toMap().value("7zip").toMap(),
                 QVariantMap({{"env", QVariantMap{{"WINEDLLOVERRIDES", "d3d9=n"}}}, {"gameId", "umu-1234"}}));
        QCOMPARE(eval("currentPage.envText").toString(), QString("WINEDLLOVERRIDES=d3d9=n"));
        QCOMPARE(eval("currentPage.extras.gameId").toString(), QString("umu-1234"));
        // Emptied again, nothing of it stays in the settings.
        eval("currentPage.saveEnv('')");
        eval("currentPage.save({ gameId: '' })");
        QVERIFY(!backend.value("compatibility.programs").toMap().contains("7zip"));
        // One in a Windows of its own shows that Windows instead.
        eval("open('compatibility/program/oldgame')");
        QCOMPARE(eval("currentPage.environmentName").toString(), QString("old-game"));
        QCOMPARE(eval("currentPage.environment.layer").toString(), QString("wine"));

        // Separate Windows, and what the main page says about the new settings.
        eval("go('compatibility/environments')");
        QCOMPARE(window->property("categoryId").toString(), QString("plugin"));
        // Found as a page of its own and from the cards that lead to it.
        const QStringList found = eval("search('separate windows', 200).filter(r => r.page.startsWith('compatibility')).map(r => r.page).join()").toString().split(',');
        QVERIFY(found.contains("compatibility/environments"));
        QVERIFY(found.contains("compatibility"));
        eval("go('compatibility')");
        QCOMPARE(eval("(function() { const r = search('wayland', 200).find(r => r.page.startsWith('compatibility')); return r ? (r.setting === '' ? null : findCard(findPage(r.page), r.setting)) : undefined })().supported").toBool(), false);
        QCOMPARE(eval("(function() { const r = search('wayland', 200).find(r => r.page.startsWith('compatibility')); return r ? (r.setting === '' ? null : findCard(findPage(r.page), r.setting)) : undefined })().description").toString(), QString("Wine's Wayland driver needs Wine 10 or newer."));
        eval("(function() { const r = search('wayland', 200).find(r => r.page.startsWith('compatibility')); return r ? (r.setting === '' ? null : findCard(findPage(r.page), r.setting)) : undefined })().clicked()");
        QVERIFY(backend.value("compatibility.wayland").toBool() == false);
        eval("(function() { const r = search('version reported', 200).find(r => r.page.startsWith('compatibility')); return r ? (r.setting === '' ? null : findCard(findPage(r.page), r.setting)) : undefined })().chosen('win10')");
        QCOMPARE(backend.value("compatibility.windowsVersion"), QVariant("win10"));

        QTRY_VERIFY(!compat.busy());
        QTest::qWait(200);
        qInstallMessageHandler(before);
        QVERIFY2(warnings.isEmpty(), qPrintable(warnings.join("\n")));
    }

    // ---------- Setting up Windows ----------

    void theSetupWindowFollowsTheFile()
    {
        QTemporaryDir dir;
        const QString file = dir.filePath("progress.json"), opened = dir.filePath("opened.log");
        const QStringList opener{script(dir, "open", "echo \"$1\" >> '" + opened + "'\n")};
        const QByteArray me = QByteArray::number(QCoreApplication::applicationPid());
        Theme theme(dir.path());

        // Downloading, creating, done: the window says each, then closes itself.
        {
            write(file, "{\"stage\": \"downloading\", \"text\": \"Downloading Proton (1.4 GB)\", \"detail\": \"UMU-Proton-11.0-2e\", "
                        "\"pid\": " + me + ", \"log\": \"" + dir.filePath("run.log").toUtf8() + "\"}");
            SetupProgress setup(file, opener);
            warnings.clear();
            const QtMessageHandler before = qInstallMessageHandler(collectWarnings);
            QQmlApplicationEngine engine;
            engine.rootContext()->setContextProperty("theme", &theme);
            engine.rootContext()->setContextProperty("setup", &setup);
            engine.load(QUrl("qrc:/SetupProgress.qml"));
            QCOMPARE(engine.rootObjects().size(), 1);
            QObject *window = engine.rootObjects().first();
            QCOMPARE(window->property("title").toString(), QString("Setting up Windows"));
            QVERIFY(window->property("visible").toBool());
            QCOMPARE(setup.stage(), QString("downloading"));
            QCOMPARE(setup.text(), QString("Downloading Proton (1.4 GB)"));
            QCOMPARE(setup.detail(), QString("UMU-Proton-11.0-2e"));
            QVERIFY(!setup.failed());
            QVERIFY(!setup.finished());
            write(file, "{\"stage\": \"creating\", \"text\": \"Making the Windows system\", \"pid\": " + me + "}");
            QTRY_COMPARE(setup.text(), QString("Making the Windows system"));
            QCOMPARE(setup.detail(), QString());
            QVERIFY(window->property("visible").toBool());
            write(file, "{\"stage\": \"done\", \"text\": \"Ready\", \"pid\": " + me + "}");
            QTRY_VERIFY(setup.finished());
            QTRY_VERIFY(!window->property("visible").toBool());
            qInstallMessageHandler(before);
            QVERIFY2(warnings.isEmpty(), qPrintable(warnings.join("\n")));
        }

        // Failed: it stays, says what went wrong, and opens the log.
        {
            write(file, "{\"stage\": \"downloading\", \"text\": \"Downloading the runtime\", \"pid\": " + me + "}");
            SetupProgress setup(file, opener);
            QQmlApplicationEngine engine;
            engine.rootContext()->setContextProperty("theme", &theme);
            engine.rootContext()->setContextProperty("setup", &setup);
            engine.load(QUrl("qrc:/SetupProgress.qml"));
            QCOMPARE(engine.rootObjects().size(), 1);
            QObject *window = engine.rootObjects().first();
            write(file, "{\"stage\": \"failed\", \"text\": \"The download stopped: no connection.\", \"pid\": 1, \"log\": \""
                        + dir.filePath("run.log").toUtf8() + "\"}");
            QTRY_VERIFY(setup.failed());
            QCOMPARE(setup.text(), QString("The download stopped: no connection."));
            QTest::qWait(600);
            QVERIFY(!setup.finished());
            QVERIFY(window->property("visible").toBool());
            setup.openLog();
            QTRY_COMPARE(lines(opened), QStringList{dir.filePath("run.log")});
        }

        // The runner gone without a word is the end too; so is a file that never comes.
        {
            QProcess gone;
            gone.start("true");
            QVERIFY(gone.waitForStarted());
            const QByteArray pid = QByteArray::number(gone.processId());
            QVERIFY(gone.waitForFinished());
            write(file, "{\"stage\": \"updating\", \"text\": \"Updating Windows\", \"pid\": " + pid + "}");
            SetupProgress setup(file, opener);
            QTRY_VERIFY(setup.finished());
            QCOMPARE(setup.text(), QString("Updating Windows"));

            SetupProgress never(dir.filePath("never.json"), opener);
            never.patience = 500;
            QVERIFY(!never.finished());
            QTRY_VERIFY(never.finished());
        }
    }

    void thisPcKnowsWhereWindowsProgramsAre()
    {
        QTemporaryDir dir;
        const QByteArray status = fakeStatus(dir);
        // The folders aren't there yet: nothing to show.
        QVERIFY(Drives::compatFolders(status).isEmpty());
        QVERIFY(Drives::compatDrives(status).isEmpty());
        QDir(dir.path()).mkpath("Programs");
        QDir(dir.path()).mkpath("windows/drive_c");

        const QVariantList folders = Drives::compatFolders(status);
        QCOMPARE(folders.size(), 1);
        QCOMPARE(folders[0].toMap().value("title").toString(), QString("Programs"));
        QCOMPARE(folders[0].toMap().value("kind").toString(), QString("folder"));
        QCOMPARE(folders[0].toMap().value("folder").toString(), QString("programs"));
        QCOMPARE(folders[0].toMap().value("path").toString(), dir.filePath("Programs"));
        const QVariantList windows = Drives::compatDrives(status);
        QCOMPARE(windows.size(), 1);
        QCOMPARE(windows[0].toMap().value("title").toString(), QString("Windows (C:)"));
        QCOMPARE(windows[0].toMap().value("kind").toString(), QString("windows"));
        QCOMPARE(windows[0].toMap().value("path").toString(), dir.filePath("windows/drive_c"));
        QCOMPARE(windows[0].toMap().value("sizeText").toString(), QString("257 MB"));
        QVERIFY(windows[0].toMap().value("mounted").toBool());
        QVERIFY(!windows[0].toMap().value("hasUsage").toBool());

        // No compat, an old one, or nonsense: This PC as it always was.
        for (const QByteArray &answer : {QByteArray(), QByteArray("null"), QByteArray("[]"), QByteArray("{}"),
                                        QByteArray("{\"prefix\": 3, \"folders\": []}"), QByteArray("garbage")}) {
            QVERIFY(Drives::compatFolders(answer).isEmpty());
            QVERIFY(Drives::compatDrives(answer).isEmpty());
        }
    }

    void thisPcShowsProgramsAndWindows()
    {
        QTemporaryDir dir;
        QDir(dir.path()).mkpath("Programs");
        QDir(dir.path()).mkpath("windows/drive_c");
        Drives::Tools tools;
        tools.lsblk = script(dir, "lsblk", "cat '" SRCDIR "/data/lsblk.json'\n");
        tools.compat = fakeCompat(dir).command;
        tools.compatCache = dir.filePath("cache/compat-status.json");
        tools.opener = {script(dir, "open", "echo \"$1\" >> '" + dir.filePath("opened.log") + "'\n")};
        tools.watch = false;
        auto titles = [](const QVariantList &items) {
            QStringList out;
            for (const auto &item : items)
                out << item.toMap().value("title").toString();
            return out;
        };
        {
            Drives drives(tools);
            // The drives come first, as ever; then what compat said.
            QTRY_COMPARE(drives.drives().size(), 9);
            QCOMPARE(titles(drives.drives()).mid(0, 2), QStringList({"System (/)", "Windows (C:)"}));
            QVERIFY(titles(drives.folders()).contains("Programs"));
            QCOMPARE(lines(dir.filePath("compat.log")), QStringList{"compat status --json"});
            // It opens in Files like any folder.
            drives.open(drives.drives()[1].toMap());
            QTRY_COMPARE(lines(dir.filePath("opened.log")), QStringList{dir.filePath("windows/drive_c")});
            // And the answer is kept for next time.
            QCOMPARE(readBytes(tools.compatCache), fakeStatus(dir));
        }
        // Next time it's there from the first moment, before anything answers.
        tools.compat = script(dir, "slow", "sleep 5\n");
        Drives again(tools);
        QTRY_COMPARE(again.drives().size(), 9);
        QCOMPARE(titles(again.drives())[1], QString("Windows (C:)"));
        // Without compat at all, This PC is as it was.
        tools.compat.clear();
        tools.compatCache.clear();
        Drives without(tools);
        QTRY_COMPARE(without.drives().size(), 8);
        QVERIFY(!titles(without.folders()).contains("Programs"));
    }

    // ---------- This PC ----------

    void sizesReadLikeWindows()
    {
        QLocale::setDefault(QLocale(QLocale::English, QLocale::UnitedStates));
        QCOMPARE(Drives::formatSize(0), QString("0 bytes"));
        QCOMPARE(Drives::formatSize(1023), QString("1,023 bytes"));
        QCOMPARE(Drives::formatSize(1536), QString("1.5 KB"));
        QCOMPARE(Drives::formatSize(10LL << 30), QString("10 GB"));
        QCOMPARE(Drives::formatSize(40451080192LL), QString("37.7 GB"));
        QCOMPARE(Drives::formatSize(123LL << 30), QString("123 GB"));
        QCOMPARE(Drives::formatSize(4000785100800LL), QString("3.64 TB"));
        QCOMPARE(Drives::formatSize(1000LL << 20), QString("0.98 GB"));
    }

    void drivesWorthShowing()
    {
        const QVariantList drives = Drives::parseDrives(cannedLsblk());
        QStringList titles;
        for (const auto &d : drives)
            titles << d.toMap().value("title").toString();
        // Not shown: swap on zram, a loop device, an empty card reader, the
        // EFI, Microsoft reserved and recovery partitions, /boot, LVM and
        // LUKS containers, and the second device of a two-disk btrfs.
        QCOMPARE(titles, QStringList({"System (/)", "Data Drive (/mnt/data)", "Local Disk (/srv)", "Pool (/mnt/pool)",
                                      "Local Disk", "USB Drive (/run/media/me/USB)", "USB Drive", "CARD (/run/media/me/CARD)"}));

        const QVariantMap system = drives[0].toMap();
        QCOMPARE(system.value("kind").toString(), QString("system"));
        QCOMPARE(system.value("device").toString(), QString("/dev/mapper/root"));
        QCOMPARE(system.value("cryptDevice").toString(), QString("/dev/nvme1n1p2"));
        QCOMPARE(system.value("mountPoints").toStringList(), QStringList({"/", "/home", "/var/log"}));
        QCOMPARE(system.value("model").toString(), QString("Fast SSD"));
        QCOMPARE(system.value("usedFraction").toDouble(), 0.2);
        QVERIFY(!system.value("nearlyFull").toBool());

        // 91 % full: the bar turns red.
        const QVariantMap data = drives[1].toMap();
        QCOMPARE(data.value("kind").toString(), QString("drive"));
        QVERIFY(data.value("nearlyFull").toBool());
        QCOMPARE(data.value("freeText").toString(), QString("90 GB"));
        QCOMPARE(data.value("sizeText").toString(), QString("0.98 TB"));

        // Not mounted: its size, no bar; Open mounts it.
        const QVariantMap unmounted = drives[4].toMap();
        QVERIFY(!unmounted.value("mounted").toBool());
        QVERIFY(!unmounted.value("hasUsage").toBool());
        QCOMPARE(unmounted.value("device").toString(), QString("/dev/nvme0n1p5"));

        const QVariantMap usb = drives[5].toMap();
        QCOMPARE(usb.value("kind").toString(), QString("usb"));
        QVERIFY(usb.value("removable").toBool());
        QCOMPARE(usb.value("diskDevice").toString(), QString("/dev/sda"));
        // Encrypted and locked.
        const QVariantMap locked = drives[6].toMap();
        QVERIFY(locked.value("locked").toBool());
        QCOMPARE(locked.value("kind").toString(), QString("usb"));
        QCOMPARE(drives[7].toMap().value("kind").toString(), QString("sdcard"));

        QVERIFY(Drives::parseDrives("garbage").isEmpty());
    }

    void networkLocations()
    {
        // Kernel network mounts among others, as `findmnt -J -b` lists them.
        const QVariantList mounts = Drives::parseNetworkMounts(readBytes(QStringLiteral(SRCDIR "/data/findmnt.json")));
        QCOMPARE(mounts.size(), 3);
        QStringList titles;
        for (const auto &m : mounts)
            titles << m.toMap().value("title").toString();
        QCOMPARE(titles, QStringList({"files (/home/me/remote)", "games (/mnt/games)", "media (/mnt/media)"}));
        const QVariantMap games = mounts[1].toMap();
        QCOMPARE(games.value("host").toString(), QString("192.168.1.10"));
        QVERIFY(games.value("nearlyFull").toBool());
        QVERIFY(!mounts[2].toMap().value("hasUsage").toBool());

        const QVariantList gvfs = Drives::parseGvfs({"smb-share:server=nas,share=my%20music", "sftp:host=box,user=me",
                                                     "mtp:host=Google_Pixel_8", "nothing"}, "/run/user/1000/gvfs");
        QCOMPARE(gvfs.size(), 3);
        QVariantMap byKind;
        for (const auto &g : gvfs)
            byKind.insert(g.toMap().value("fstype").toString(), g);
        QCOMPARE(byKind["smb-share"].toMap().value("title").toString(), QString("my music on nas"));
        QCOMPARE(byKind["smb-share"].toMap().value("path").toString(),
                 QString("/run/user/1000/gvfs/smb-share:server=nas,share=my%20music"));
        QCOMPARE(byKind["sftp"].toMap().value("title").toString(), QString("box"));
        QCOMPARE(byKind["mtp"].toMap().value("title").toString(), QString("Google Pixel 8"));
        QCOMPARE(byKind["mtp"].toMap().value("kind").toString(), QString("phone"));
    }

    void userFoldersSkipHome()
    {
        QTemporaryDir dir;
        const QByteArray home = qgetenv("HOME"), config = qgetenv("XDG_CONFIG_HOME");
        qputenv("HOME", dir.path().toUtf8());
        qputenv("XDG_CONFIG_HOME", (dir.path() + "/.config").toUtf8());
        QDir(dir.path()).mkpath(".config");
        QDir(dir.path()).mkpath("Downloads");
        QDir(dir.path()).mkpath("Bilder");
        // Desktop set to home itself (as Omarchy has it): ~/Desktop, which is there.
        QDir(dir.path()).mkpath("Desktop");
        write(dir.path() + "/.config/user-dirs.dirs", "XDG_DESKTOP_DIR=\"$HOME/\"\nXDG_DOWNLOAD_DIR=\"$HOME/Downloads\"\n"
                                                      "XDG_PICTURES_DIR=\"$HOME/Bilder\"\nXDG_MUSIC_DIR=\"$HOME/Missing\"\n");
        const QVariantList folders = Drives::userFolders();
        qputenv("HOME", home);
        config.isNull() ? qunsetenv("XDG_CONFIG_HOME") : qputenv("XDG_CONFIG_HOME", config);
        QStringList names;
        for (const auto &f : folders)
            names << f.toMap().value("folder").toString() + "=" + f.toMap().value("name").toString();
        QCOMPARE(names, QStringList({"desktop=Desktop", "downloads=Downloads", "pictures=Bilder"}));
    }

    void udisksSaysWhereItMounted()
    {
        QCOMPARE(Drives::mountedAt("Mounted /dev/sdc1 at /run/media/me/STICK\n"), QString("/run/media/me/STICK"));
        QCOMPARE(Drives::mountedAt("Mounted /dev/sdc1 at /run/media/me/My Stick.\n"), QString("/run/media/me/My Stick"));
        QVERIFY(Drives::mountedAt("").isEmpty());
    }

    void openingMountsFirstAndEjectingLetsGo()
    {
        QTemporaryDir dir;
        const QString log = dir.filePath("udisks.log"), opened = dir.filePath("opened.log");
        Drives::Tools tools;
        tools.lsblk = script(dir, "lsblk", "cat '" SRCDIR "/data/lsblk.json'\n");
        // A stand-in for udisksctl: never touches a real device.
        tools.udisksctl = script(dir, "udisksctl", "echo \"$*\" >> '" + log + "'\n"
                                 "case \"$1 $3\" in\n"
                                 "  'mount /dev/nvme0n1p5') echo 'Mounted /dev/nvme0n1p5 at " + dir.filePath("mnt") + ".' ;;\n"
                                 "  'mount /dev/sdc1') echo 'Error mounting /dev/sdc1: GDBus.Error:org.freedesktop.UDisks2.Error.Failed: wrong fs type' >&2; exit 1 ;;\n"
                                 "esac\n");
        tools.opener = {script(dir, "open", "echo \"$1\" >> '" + opened + "'\n")};
        tools.watch = false;
        Drives drives(tools);
        QTRY_COMPARE(drives.drives().size(), 8);
        const QVariantList list = drives.drives();
        auto lines = [](const QString &path) { return QString::fromUtf8(readBytes(path)).trimmed().split('\n', Qt::SkipEmptyParts); };

        // A mounted drive opens straight away.
        drives.open(list[1].toMap());
        QTRY_COMPARE(lines(opened), QStringList{"/mnt/data"});
        // An unmounted one is mounted, then opened where udisks put it.
        drives.open(list[4].toMap());
        QTRY_COMPARE(lines(opened).size(), 2);
        QCOMPARE(lines(opened).last(), dir.filePath("mnt"));
        QCOMPARE(lines(log).first(), QString("mount -b /dev/nvme0n1p5"));
        QVERIFY(drives.error().isEmpty());

        // A failure says why, without D-Bus's error names.
        QVariantMap broken = list[4].toMap();
        broken["device"] = "/dev/sdc1";
        drives.open(broken);
        QTRY_COMPARE(drives.error(), QString("Error mounting /dev/sdc1: wrong fs type"));
        QVERIFY(!drives.busy());

        // A locked drive isn't mounted.
        const int before = lines(log).size();
        drives.open(list[6].toMap());
        QVERIFY(drives.error().contains("encrypted"));
        QCOMPARE(lines(log).size(), before);

        // Eject: unmount, lock what was unlocked, power the disk off.
        QFile::remove(log);
        QVariantMap stick = list[5].toMap();
        stick["cryptDevice"] = "/dev/sda1";
        stick["device"] = "/dev/mapper/stick";
        drives.eject(stick);
        QTRY_COMPARE(lines(log).size(), 3);
        QCOMPARE(lines(log), QStringList({"unmount -b /dev/mapper/stick", "lock -b /dev/sda1", "power-off -b /dev/sda"}));
    }

private:
    static QString script(const QTemporaryDir &dir, const QString &name, const QString &body)
    {
        const QString path = dir.filePath(name);
        write(path, ("#!/bin/sh\n" + body).toUtf8());
        QFile::setPermissions(path, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
        return path;
    }

    static inline QStringList warnings;
    static void collectWarnings(QtMsgType type, const QMessageLogContext &, const QString &message)
    {
        // The offscreen platform says this of any window with a smallest size; a real one doesn't.
        if (type != QtDebugMsg && type != QtInfoMsg && !message.contains("propagateSizeHints"))
            warnings << message;
    }

    static QStringList lines(const QString &path)
    {
        return QString::fromUtf8(readBytes(path)).trimmed().split('\n', Qt::SkipEmptyParts);
    }

    // What `compat status --json` prints, for folders under dir.
    static QByteArray fakeStatus(const QTemporaryDir &dir)
    {
        return ("{\"ready\": true, \"layer\": \"proton\", \"version\": \"latest\",\n"
                " \"resolved\": {\"kind\": \"proton\", \"name\": \"UMU-Proton-11.0-2e\", \"path\": \"/steam/UMU-Proton-11.0-2e\"},\n"
                " \"missing\": [],\n"
                " \"prefix\": {\"path\": \"" + dir.filePath("windows") + "\", \"exists\": true, \"size\": 269484032, \"layer\": \"proton\"},\n"
                " \"folders\": {\"data\": {\"path\": \"" + dir.filePath("data") + "\", \"size\": 0, \"exists\": false},\n"
                "             \"programs\": {\"path\": \"" + dir.filePath("Programs") + "\", \"size\": 1536, \"exists\": true}},\n"
                " \"running\": [{\"pid\": 4242, \"exe\": \"notepad++.exe\"}],\n"
                " \"wayland\": {\"supported\": false, \"reason\": \"Wine's Wayland driver needs Wine 10 or newer.\"},\n"
                " \"handlesFiles\": true}\n").toUtf8();
    }

    // A stand-in for `omarchy-windows-like`: answers each question with the
    // shape the real one prints, and writes down everything it's asked. No
    // Wine, no downloads, nothing outside dir.
    static Compat::Tools fakeCompat(const QTemporaryDir &dir)
    {
        write(dir.filePath("status.json"), fakeStatus(dir));
        Compat::Tools tools;
        tools.command = script(dir, "omarchy-windows-like", QString::fromUtf8(readBytes(QStringLiteral(SRCDIR "/data/fake-compat.sh"))).replace("@DIR@", dir.path()));
        tools.opener = {script(dir, "open", "echo \"$1\" >> '" + dir.filePath("opened.log") + "'\n")};
        tools.terminal = {script(dir, "terminal", "echo \"$1\" >> '" + dir.filePath("terminal.log") + "'\n"), "{}"};
        tools.logs = dir.filePath("logs");
        return tools;
    }

    static QByteArray readBytes(const QString &path)
    {
        QFile file(path);
        return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray();
    }

    // What main() gives Settings' window besides the objects each test makes:
    // a `sys` that runs nothing, the search index it's built with, and the
    // areas' own objects, made for a dry run.
    static void settingsContext(QQmlApplicationEngine &engine)
    {
        static SystemTools tools(true);
        QFile index(":/settings-index.json");
        QVERIFY(index.open(QIODevice::ReadOnly));
        tools.setEngine(&engine);
        engine.rootContext()->setContextProperty("sys", &tools);
        engine.rootContext()->setContextProperty("searchIndex", QJsonDocument::fromJson(index.readAll()).array().toVariantList());
        engine.rootContext()->setContextProperty("startSetting", QString());
        engine.rootContext()->setContextProperty("screenshotMode", false);
        registerSystemArea(engine, true);
        registerConnectArea(engine, true);
        registerPersonalArea(engine, true);
        registerAppsArea(engine, true);
    }

    // A stand-in for `omarchy-windows-like` that records how it was run.
    static QString fakeApply(const QTemporaryDir &dir)
    {
        const QString path = dir.filePath("apply");
        write(path, ("#!/bin/sh\nprintf '{\"args\": \"%s\"}' \"$*\" > '" + dir.filePath("applied.txt") + "'\n").toUtf8());
        QFile::setPermissions(path, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
        return path;
    }

    static QJsonObject read(const QString &path, bool quiet = false)
    {
        QFile file(path);
        if (!file.open(QIODevice::ReadOnly)) {
            if (!quiet)
                qWarning() << "can't read" << path;
            return {};
        }
        return QJsonDocument::fromJson(file.readAll()).object();
    }
    static void write(const QString &path, const QByteArray &contents)
    {
        QFile file(path);
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write(contents);
    }

    // ---------- Folders and files: File Explorer, not Files ----------

    void folderOpenerFollowsTheSetting() {
        QTemporaryDir dir;
        const QString settings = dir.path() + "/settings.json";
        // Nothing said: File Explorer, as the plugin's default.
        QCOMPARE(FileManagerService::fileManager(settings), QString("explorer"));
        QFile file(settings);
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write(R"({"files": {"fileManager": "files"}})");
        file.close();
        QCOMPARE(FileManagerService::fileManager(settings), QString("files"));
        QCOMPARE(FileManagerService::folderOpener("explorer", "/usr/bin/windows-like-settings", true),
                 (QStringList{"uwsm-app", "--", "/usr/bin/windows-like-settings", "--file-explorer"}));
        QCOMPARE(FileManagerService::folderOpener("explorer", "/usr/bin/windows-like-settings", false),
                 (QStringList{"/usr/bin/windows-like-settings", "--file-explorer"}));
        QCOMPARE(FileManagerService::folderOpener("files", "/usr/bin/windows-like-settings", true), (QStringList{"uwsm-app", "--", "xdg-open"}));
        QCOMPARE(FileManagerService::folderOpener("files", "/usr/bin/windows-like-settings", false), QStringList{"xdg-open"});
    }

    void chooseFileOptions() {
        const QVariantMap options = SystemTools::chooserOptions(
            {{"title", "Choose a picture"}, {"folder", "~/Pictures"}, {"multiple", true},
             {"filters", QVariantList{QVariantMap{{"name", "Pictures"}, {"patterns", QStringList{"*.png", "*.jpg"}}}}}});
        QCOMPARE(options["mode"].toString(), QString("open"));
        QCOMPARE(options["currentFolder"].toString(), QDir::homePath() + "/Pictures");
        QVERIFY(options["multiple"].toBool());
        QCOMPARE(options["currentFilter"].toInt(), 0);
        QCOMPARE(options["filters"].toList()[0].toMap()["patterns"].toStringList(), (QStringList{"*.png", "*.jpg"}));
        const QVariantMap save = SystemTools::chooserOptions({{"save", true}, {"multiple", true}, {"currentName", "a.txt"}, {"folder", "file:///tmp"}});
        QCOMPARE(save["mode"].toString(), QString("save"));
        QVERIFY(!save["multiple"].toBool());
        QCOMPARE(save["currentName"].toString(), QString("a.txt"));
        QCOMPARE(save["currentFolder"].toString(), QString("/tmp"));
        QCOMPARE(SystemTools::chooserOptions({{"directory", true}})["directory"].toBool(), true);
        QCOMPARE(SystemTools::chooserOptions({})["currentFilter"].toInt(), -1);
    }

    void chooseFileCallsBack() {
        QJSEngine engine;
        // A dry run (the index, screenshots): nothing opens, nothing is called.
        SystemTools dry(true);
        bool asked = false;
        dry.setChooser([&](const QVariantMap &, std::function<void(const QStringList &, bool)>) { asked = true; });
        dry.setEngine(&engine);
        QJSValue never = engine.evaluate("(function (paths) { globalThis.called = true })");
        dry.chooseFile({}, never);
        QVERIFY(!asked);
        QVERIFY(!engine.globalObject().property("called").toBool());
        QVERIFY(!dry.openFolder(QDir::tempPath()));

        // Chosen: the paths, as an array; cancelled: null.
        SystemTools tools(false);
        tools.setEngine(&engine);
        QVariantMap seen;
        bool choose = true;
        tools.setChooser([&](const QVariantMap &options, std::function<void(const QStringList &, bool)> done) {
            seen = options;
            done(choose ? QStringList{"/tmp/a.png", "/tmp/b.png"} : QStringList{}, choose);
        });
        QJSValue record = engine.evaluate("(function (paths) { globalThis.got = paths === null ? 'null' : (Array.isArray(paths) ? paths.join('|') : 'not an array') })");
        tools.chooseFile({{"title", "Pick"}, {"multiple", true}}, record);
        QCOMPARE(seen["title"].toString(), QString("Pick"));
        QCOMPARE(engine.globalObject().property("got").toString(), QString("/tmp/a.png|/tmp/b.png"));
        choose = false;
        tools.chooseFile({}, record);
        QCOMPARE(engine.globalObject().property("got").toString(), QString("null"));
    }
};

QTEST_MAIN(WindowsLikeSettingsTests)
#include "windows-like-settings_tests.moc"
