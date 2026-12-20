// The System area's parsers and config editing: shell.json's idle values
// changed with the rest kept, the night light block in hyprsunset.conf and
// autostart.lua, and pactl's devices.

#include "areas/system/audio.h"
#include "areas/system/systemconfig.h"

#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QTemporaryDir>
#include <QtTest>

class SystemTests : public QObject {
    Q_OBJECT

private slots:
    void idleValueChangesInPlace() {
        const QString text = "{\n  \"bar\": {\n    \"position\": \"bottom\",\n    \"note\": \"a } and a \\\" in here\"\n  },\n"
                             "  \"idle\": {\n    \"lock\": 300,\n    \"screensaver\": 150\n  },\n  \"version\": 1\n}\n";
        const QString out = SystemConfig::setJsonMember(text, "idle", "lock", "600");
        QCOMPARE(out, QString(text).replace("\"lock\": 300", "\"lock\": 600"));
    }

    void idleKeyIsAddedWhereItBelongs() {
        const QString text = "{\n  \"idle\": {\n    \"screensaver\": 150\n  },\n  \"version\": 1\n}\n";
        const QString out = SystemConfig::setJsonMember(text, "idle", "lock", "0");
        QCOMPARE(out, QString("{\n  \"idle\": {\n    \"screensaver\": 150,\n    \"lock\": 0\n  },\n  \"version\": 1\n}\n"));
    }

    void idleObjectIsAddedWhenMissing() {
        const QString text = "{\n  \"bar\": {\n    \"position\": \"top\"\n  },\n  \"version\": 1\n}\n";
        const QString out = SystemConfig::setJsonMember(text, "idle", "lock", "900");
        QCOMPARE(out, QString("{\n  \"bar\": {\n    \"position\": \"top\"\n  },\n  \"version\": 1,\n  \"idle\": {\n    \"lock\": 900\n  }\n}\n"));
        const QJsonObject parsed = QJsonDocument::fromJson(out.toUtf8()).object();
        QCOMPARE(parsed.value("idle").toObject().value("lock").toInt(), 900);
        QCOMPARE(parsed.value("bar").toObject().value("position").toString(), QString("top"));
    }

    void emptyObjectsAndBrokenFiles() {
        QCOMPARE(SystemConfig::setJsonMember("{}", "idle", "lock", "60"), QString("{\n  \"idle\": {\n    \"lock\": 60\n  }\n}"));
        QCOMPARE(SystemConfig::setJsonMember("{\"idle\": {}}", "idle", "lock", "60"), QString("{\"idle\": {\n  \"lock\": 60\n}}"));
        QString error;
        QVERIFY(SystemConfig::setJsonMember("{\"idle\": ", "idle", "lock", "60", &error).isEmpty());
        QVERIFY(!error.isEmpty());
        QVERIFY(SystemConfig::setJsonMember("{\"idle\": 5}", "idle", "lock", "60").isEmpty());
    }

    void idleReadsUserThenOmarchy() {
        QTemporaryDir dir;
        SystemConfig::Paths paths{dir.filePath("shell.json"), dir.filePath("default.json"), dir.filePath("sun.conf"), dir.filePath("auto.lua")};
        write(paths.defaultShellJson, "{\"idle\": {\"screensaver\": 150, \"lock\": 300}}");
        write(paths.shellJson, "{\"idle\": {\"lock\": 0}}");
        SystemConfig config(false, paths);
        QCOMPARE(config.idle().value("screensaver").toInt(), 150);
        QCOMPARE(config.idle().value("lock").toInt(), 0);
        QCOMPARE(config.setIdle("screensaver", 600), QString());
        QCOMPARE(config.idle().value("screensaver").toInt(), 600);
        // A copy was kept before the first change.
        QCOMPARE(QDir(dir.path()).entryList({"shell.json.bak.*"}).size(), 1);
        QVERIFY(!config.setIdle("sleep", 5).isEmpty());
    }

    void nightLightTakesOverOmarchysDefault() {
        const QString omarchy = "# Makes hyprsunset do nothing to the screen by default\n"
                                "# Without this, the default applies some tint to the monitor\n"
                                "profile {\n    time = 07:00\n    identity = true\n}\n\n"
                                "# To enable auto switch to nightlight, add to your .config/hypr/autostart.lua:\n"
                                "# profile {\n#     time = 20:00\n#     temperature = 4000\n# }\n";
        const QVariantMap before = SystemConfig::parseNightLight(omarchy);
        QCOMPARE(before.value("schedule").toBool(), false);
        QCOMPARE(before.value("adoptable").toBool(), true);
        QCOMPARE(before.value("ours").toBool(), false);

        const QString on = SystemConfig::writeNightLight(omarchy, true, "21:30", "06:45", 3500);
        QVERIFY(on.startsWith("# Makes hyprsunset do nothing to the screen by default\n# Without this"));
        QVERIFY(on.contains("# To enable auto switch to nightlight"));
        QVERIFY(on.contains("profile {\n    time = 06:45\n    identity = true\n}\nprofile {\n    time = 21:30\n    temperature = 3500\n}\n# END Night light"));
        // Omarchy's own profile was folded into ours: just one identity left.
        QCOMPARE(on.count("identity = true"), 1);
        const QVariantMap after = SystemConfig::parseNightLight(on);
        QCOMPARE(after.value("schedule").toBool(), true);
        QCOMPARE(after.value("from").toString(), QString("21:30"));
        QCOMPARE(after.value("to").toString(), QString("06:45"));
        QCOMPARE(after.value("temperature").toInt(), 3500);
        QCOMPARE(after.value("ours").toBool(), true);

        // Off again: no warm profile, Omarchy's "do nothing" at 07:00, the
        // times and warmth remembered.
        const QString off = SystemConfig::writeNightLight(on, false, "21:30", "06:45", 3500);
        QVERIFY(!off.contains("    temperature = 3500\n"));
        QVERIFY(off.contains("time = 07:00\n    identity = true"));
        QCOMPARE(SystemConfig::parseNightLight(off).value("from").toString(), QString("21:30"));
        QCOMPARE(SystemConfig::parseNightLight(off).value("schedule").toBool(), false);
        // Writing the same again changes nothing.
        QCOMPARE(SystemConfig::writeNightLight(off, false, "21:30", "06:45", 3500), off);
    }

    void nightLightLeavesAScheduleOfTheirOwn() {
        const QString theirs = "profile {\n    time = 19:00\n    temperature = 3000\n}\nprofile {\n    time = 08:00\n    identity = true\n}\n";
        const QVariantMap read = SystemConfig::parseNightLight(theirs);
        QCOMPARE(read.value("adoptable").toBool(), false);
        QCOMPARE(read.value("schedule").toBool(), true);
        QCOMPARE(read.value("from").toString(), QString("19:00"));
        QCOMPARE(read.value("to").toString(), QString("08:00"));
        QCOMPARE(read.value("temperature").toInt(), 3000);
        QString error;
        QVERIFY(SystemConfig::writeNightLight(theirs, true, "20:00", "07:00", 4000, &error).isEmpty());
        QVERIFY(!error.isEmpty());
        QVERIFY(SystemConfig::writeNightLight("", true, "20:00", "20:00", 4000).isEmpty());
        QVERIFY(SystemConfig::writeNightLight("", true, "8pm", "07:00", 4000).isEmpty());
        // An empty file gets just our block.
        QVERIFY(SystemConfig::writeNightLight("", true, "20:00", "07:00", 4000).startsWith("# BEGIN Night light"));
    }

    void autostartBlock() {
        const QString lua = "-- Extra autostart processes.\n-- o.launch_on_start(\"my-service\")\no.launch_on_start(\"/home/me/app\")\n";
        const QString on = SystemConfig::setAutostart(lua, true);
        QVERIFY(on.startsWith(lua));
        QVERIFY(on.contains("\no.launch_on_start(\"hyprsunset\")\n-- END Night light\n"));
        QCOMPARE(SystemConfig::setAutostart(on, true), on);
        QCOMPARE(SystemConfig::setAutostart(on, false), lua);
        // One of their own is enough.
        const QString theirs = lua + "o.launch_on_start(\"hyprsunset\")\n";
        QCOMPARE(SystemConfig::setAutostart(theirs, true), theirs);
        // A commented-out one isn't.
        QVERIFY(SystemConfig::setAutostart("-- o.launch_on_start(\"hyprsunset\")\n", true).contains("BEGIN Night light"));
    }

    void nightLightFilesTogether() {
        QTemporaryDir dir;
        SystemConfig::Paths paths{dir.filePath("shell.json"), dir.filePath("default.json"), dir.filePath("hypr/hyprsunset.conf"), dir.filePath("hypr/autostart.lua")};
        SystemConfig config(false, paths);
        QCOMPARE(config.setNightLight(true, "20:00", "07:00", 4200), QString());
        QCOMPARE(config.nightLight().value("temperature").toInt(), 4200);
        QVERIFY(read(paths.autostart).contains("o.launch_on_start(\"hyprsunset\")"));
        QCOMPARE(config.setNightLight(false, "20:00", "07:00", 4200), QString());
        QVERIFY(!read(paths.autostart).contains("hyprsunset"));
        // Nothing is written in a dry run.
        SystemConfig dry(true, {dir.filePath("x.json"), "", dir.filePath("x.conf"), dir.filePath("x.lua")});
        QCOMPARE(dry.setNightLight(true, "20:00", "07:00", 4000), QString());
        QCOMPARE(dry.setIdle("lock", 5), QString());
        QVERIFY(!QFile::exists(dir.filePath("x.conf")) && !QFile::exists(dir.filePath("x.json")));
    }

    void pactlDevices() {
        const QByteArray sinks = R"([
          {"index":96,"state":"IDLE","name":"retro_host_sink","description":"Retro-Stream-Host","mute":false,
           "volume":{"front-left":{"value":65536},"front-right":{"value":65536}},
           "properties":{"factory.name":"support.null-audio-sink","object.id":"64"},"ports":[],"active_port":null},
          {"index":120,"state":"SUSPENDED","name":"alsa_output.usb-Generic_USB_Audio-00.HiFi__Headphones__sink",
           "description":"USB Audio Front Headphones","mute":true,
           "volume":{"front-left":{"value":26214},"front-right":{"value":32768}},
           "properties":{"device.bus":"usb","object.id":"79","alsa.card_name":"USB Audio"},
           "ports":[{"name":"[Out] Headphones","description":"Headphones","availability":"available"}],
           "active_port":"[Out] Headphones"},
          {"index":121,"name":"alsa_output.pci-0000_00_1f.3.hdmi-stereo","description":"HDMI","mute":false,
           "volume":{"mono":{"value":65536}},"properties":{"device.bus":"pci","object.id":"80"},"ports":[],"active_port":"hdmi-output-0"},
          {"index":122,"name":"bluez_output.AA_BB.1","description":"Buds","mute":false,
           "volume":{"mono":{"value":0}},"properties":{"device.bus":"bluetooth","object.id":"81"},"ports":[],"active_port":null}
        ])";
        const QVariantList outputs = Audio::parseDevices(sinks, "retro_host_sink", false);
        QCOMPARE(outputs.size(), 4);
        QCOMPARE(outputs.at(0).toMap().value("isDefault").toBool(), true);
        QCOMPARE(outputs.at(0).toMap().value("kind").toString(), QString("virtual"));
        QCOMPARE(outputs.at(0).toMap().value("volume").toInt(), 100);
        QCOMPARE(outputs.at(0).toMap().value("objectId").toString(), QString("64"));
        const QVariantMap phones = outputs.at(1).toMap();
        QCOMPARE(phones.value("kind").toString(), QString("headphones"));
        QCOMPARE(phones.value("volume").toInt(), 50); // the louder channel
        QCOMPARE(phones.value("muted").toBool(), true);
        QCOMPARE(phones.value("isDefault").toBool(), false);
        QCOMPARE(phones.value("ports").toList().size(), 1);
        QCOMPARE(outputs.at(2).toMap().value("kind").toString(), QString("display"));
        QCOMPARE(outputs.at(3).toMap().value("kind").toString(), QString("bluetooth"));

        const QByteArray sources = R"([
          {"index":96,"name":"retro_host_sink.monitor","description":"Monitor of Retro","mute":false,"volume":{},"properties":{"device.class":"monitor"}},
          {"index":116,"name":"alsa_input.usb-Insta360_Link_2-02.mono-fallback","description":"Insta360 Link 2","mute":false,
           "volume":{"mono":{"value":65536}},"properties":{"device.form_factor":"webcam","device.bus":"usb","object.id":"70"}},
          {"index":118,"name":"alsa_input.usb-HyperX-00.analog-stereo","description":"HyperX QuadCast S","mute":false,
           "volume":{"front-left":{"value":49152}},"properties":{"device.bus":"usb","object.id":"71"}}
        ])";
        const QVariantList inputs = Audio::parseDevices(sources, "alsa_input.usb-HyperX-00.analog-stereo", true);
        QCOMPARE(inputs.size(), 2);
        QCOMPARE(inputs.at(0).toMap().value("kind").toString(), QString("camera"));
        QCOMPARE(inputs.at(1).toMap().value("kind").toString(), QString("microphone"));
        QCOMPARE(inputs.at(1).toMap().value("volume").toInt(), 75);
        QCOMPARE(inputs.at(1).toMap().value("isDefault").toBool(), true);
        QVERIFY(Audio::parseDevices("not json", "", false).isEmpty());
    }

    void pactlEvents() {
        QVERIFY(Audio::eventMatters("Event 'change' on sink #117"));
        QVERIFY(Audio::eventMatters("Event 'new' on source #12"));
        QVERIFY(Audio::eventMatters("Event 'change' on server -1"));
        QVERIFY(!Audio::eventMatters("Event 'change' on sink-input #33"));
        QVERIFY(!Audio::eventMatters("Event 'new' on client #5"));
    }

private:
    static void write(const QString &path, const QByteArray &text) {
        QFile file(path);
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write(text);
    }
    static QString read(const QString &path) {
        QFile file(path);
        return file.open(QIODevice::ReadOnly) ? QString::fromUtf8(file.readAll()) : QString();
    }
};

QTEST_GUILESS_MAIN(SystemTests)
#include "system_tests.moc"
