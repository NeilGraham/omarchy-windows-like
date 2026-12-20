#include "appsmodels.h"
#include "appsparse.h"

#include <QDir>
#include <QFile>
#include <QTemporaryDir>
#include <QTest>

// The parsers and file edits behind the Apps, Accounts, Privacy & security
// and Updates pages, against text and temporary files.
class AppsTests : public QObject {
    Q_OBJECT

    static void put(const QString &path, const QString &text) {
        QDir().mkpath(QFileInfo(path).absolutePath());
        QFile file(path);
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write(text.toUtf8());
    }
    static QString get(const QString &path) {
        QFile file(path);
        return file.open(QIODevice::ReadOnly) ? QString::fromUtf8(file.readAll()) : QString();
    }

private slots:
    void desktopEntry() {
        const auto e = AppsParse::desktopEntry("[Desktop Entry]\nName=Files\nName[de]=Dateien\nExec=folio %U\n"
                                               "Comment=Browse\\sit\n[Desktop Action new]\nName=New window\n", "de_DE");
        QCOMPARE(e["Name"].toString(), QString("Dateien"));
        QCOMPARE(e["Exec"].toString(), QString("folio %U"));
        QCOMPARE(e["Comment"].toString(), QString("Browse it"));
    }

    void launcherKind() {
        QCOMPARE(AppsParse::launcherKind("omarchy-launch-webapp \"https://hey.com\""), QString("webapp"));
        QCOMPARE(AppsParse::webappUrl("omarchy-launch-webapp \"https://hey.com\""), QString("https://hey.com"));
        QCOMPARE(AppsParse::launcherKind("xdg-terminal-exec --app-id=TUI.float -e btop"), QString("tui"));
        QCOMPARE(AppsParse::launcherKind("/x/omarchy-windows-like run a.lnk"), QString("windows"));
        QCOMPARE(AppsParse::launcherKind("foot"), QString("app"));
    }

    void desktopHidden() {
        const QString text = "[Desktop Entry]\nName=A\nHidden=false\nExec=a\n[Other]\nHidden=x\n";
        const QString hidden = AppsParse::setDesktopHidden(text, true);
        QCOMPARE(hidden, QString("[Desktop Entry]\nHidden=true\nName=A\nExec=a\n[Other]\nHidden=x\n"));
        QCOMPARE(AppsParse::setDesktopHidden(hidden, false), QString("[Desktop Entry]\nName=A\nExec=a\n[Other]\nHidden=x\n"));
    }

    void launchOnStart() {
        const QString text = "-- Extra autostart processes.\n-- o.launch_on_start(\"my-service\")\no.launch_on_start(\"/bin/tokins\")\n  o.launch_on_start(\"x --y\")\n";
        const auto items = AppsParse::launchOnStart(text);
        QCOMPARE(items.size(), 2);
        QCOMPARE(items[0].toMap()["command"].toString(), QString("/bin/tokins"));
        QCOMPARE(items[0].toMap()["line"].toInt(), 2);
        const QString off = AppsParse::setLaunchOnStart(text, 3, false);
        QVERIFY(off.contains("  -- Turned off in Settings: o.launch_on_start(\"x --y\")\n"));
        QCOMPARE(AppsParse::launchOnStart(off)[1].toMap()["enabled"].toBool(), false);
        QCOMPARE(AppsParse::setLaunchOnStart(off, 3, true), text);
        QVERIFY(AppsParse::setLaunchOnStart(text, 1, false).isEmpty()); // the template comment isn't one
    }

    void pacmanLog() {
        const QString log =
            "[2026-12-10T10:00:00-0700] [PACMAN] Running 'pacman -Syu'\n"
            "[2026-12-10T10:00:01-0700] [ALPM] transaction started\n"
            "[2026-12-10T10:00:02-0700] [ALPM] upgraded foot (1.27-1 -> 1.28-2)\n"
            "[2026-12-10T10:00:02-0700] [ALPM] installed jq (1.8-1)\n"
            "[2026-12-10T10:00:03-0700] [ALPM] transaction completed\n"
            "[2026-12-11T10:00:00-0700] [ALPM] running 'x.hook'...\n"
            "[2026-12-11T10:20:47-0700] [ALPM] transaction started\n"
            "[2026-12-11T10:20:47-0700] [ALPM] removed vim (9.1-1)\n"
            "[2026-12-11T10:20:48-0700] [ALPM] transaction completed\n";
        const auto t = AppsParse::pacmanLog(log, 10);
        QCOMPARE(t.size(), 2);
        QCOMPARE(t[0].toMap()["packages"].toList()[0].toMap()["action"].toString(), QString("removed"));
        const auto first = t[1].toMap();
        QCOMPARE(first["command"].toString(), QString("pacman -Syu"));
        const auto foot = first["packages"].toList()[0].toMap();
        QCOMPARE(foot["from"].toString(), QString("1.27-1"));
        QCOMPARE(foot["to"].toString(), QString("1.28-2"));
        QCOMPARE(first["time"].toLongLong(), QDateTime::fromString("2026-12-10T10:00:01-07:00", Qt::ISODate).toSecsSinceEpoch());
        QCOMPARE(AppsParse::pacmanLog(log, 1).size(), 1);
    }

    void pacmanInfo() {
        const QString info = "Name            : foot\nVersion         : 1.28.0-2\nDescription     : Fast\n"
                             "Optional Deps   : a: b\n                  c: d\nInstalled Size  : 812.19 KiB\n"
                             "Install Date    : Tue Oct 27 13:16:12 2026\nInstall Reason  : Explicitly installed\n\n"
                             "Name            : jq\nVersion         : 1.8-1\nInstalled Size  : 2.00 MiB\n";
        const auto p = AppsParse::pacmanInfo(info);
        QCOMPARE(p.size(), 2);
        QCOMPARE(qRound(p["foot"].toMap()["size"].toDouble()), qRound(812.19 * 1024));
        QCOMPARE(p["jq"].toMap()["size"].toDouble(), 2.0 * 1024 * 1024);
        QVERIFY(p["foot"].toMap()["installed"].toLongLong() > 0);
        QVERIFY(p["foot"].toMap()["explicit"].toBool());
        QCOMPARE(AppsParse::pacmanOwners("/usr/share/applications/foot.desktop is owned by foot 1.28.0-2\n")
                     .value("/usr/share/applications/foot.desktop").toString(), QString("foot"));
        QCOMPARE(AppsParse::checkupdates("foot 1.27-1 -> 1.28-2\n").size(), 1);
    }

    void sockets() {
        const QString ss =
            "udp UNCONN 0 0 127.0.0.53%lo:53 0.0.0.0:*\n"
            "udp UNCONN 0 0 0.0.0.0:5353 0.0.0.0:* users:((\"retro-client\",pid=11,fd=17))\n"
            "udp UNCONN 0 0 0.0.0.0:5353 0.0.0.0:* users:((\"retro-client\",pid=11,fd=16))\n"
            "tcp LISTEN 0 128 [::]:22 [::]:*\n"
            "tcp LISTEN 0 128 100.97.81.81:8443 0.0.0.0:*\n"
            "tcp ESTAB 0 0 10.0.0.2:5000 10.0.0.3:6000\n";
        const auto s = AppsParse::sockets(ss);
        QCOMPARE(s.size(), 4);
        QCOMPARE(s[0].toMap()["scope"].toString(), QString("local"));
        QCOMPARE(s[1].toMap()["process"].toString(), QString("retro-client"));
        QCOMPARE(s[1].toMap()["pid"].toInt(), 11);
        QCOMPARE(s[2].toMap()["address"].toString(), QString("::"));
        QCOMPARE(s[2].toMap()["scope"].toString(), QString("all"));
        QCOMPARE(s[3].toMap()["scope"].toString(), QString("some"));
    }

    void ufw() {
        const QString rules = "### tuple ### limit tcp 22 0.0.0.0/0 any 0.0.0.0/0 in comment=6f6d61726368792d73736864\n"
                              "### tuple ### allow tcp 8443 0.0.0.0/0 any 192.168.50.0/24 in_tailscale0\n"
                              "### tuple ### allow any 22 0.0.0.0/0 any 0.0.0.0/0 OpenSSH - in\n";
        const auto r = AppsParse::ufwRules(rules, false);
        QCOMPARE(r.size(), 3);
        QCOMPARE(r[0].toMap()["action"].toString(), QString("limit"));
        QCOMPARE(r[0].toMap()["comment"].toString(), QString("omarchy-sshd"));
        QCOMPARE(r[0].toMap()["from"].toString(), QString());
        QCOMPARE(r[1].toMap()["interface"].toString(), QString("tailscale0"));
        QCOMPARE(r[1].toMap()["from"].toString(), QString("192.168.50.0/24"));
        QCOMPARE(r[2].toMap()["app"].toString(), QString("OpenSSH"));
        QCOMPARE(r[2].toMap()["direction"].toString(), QString("in"));
    }

    void menu() {
        const QString jsonc = "{\n  // comment, with \"quotes\"\n"
                              "  \"install.service\": {\"label\":\"Service\"},\n"
                              "  \"install.service.x\": {\"label\":\"X // not a comment\",\"disabled\":\"omarchy-pkg-present x\",\"action\":\"install-x\"},\n"
                              "  \"install.ai\": {\"label\":\"AI\"},\n  \"install.ai.cli\": {\"label\":\"CLI\"},\n"
                              "  \"install.ai.cli.y\": {\"label\":\"Y\",\"action\":\"install-y\"},\n"
                              "  \"remove.ai.cli.y\": {\"label\":\"Y\",\"when\":\"has-y\",\"action\":\"remove-y\"},\n"
                              "  \"install.style.font\": {\"label\":\"F\",\"action\":\"f\"},\n}\n";
        const auto items = AppsParse::menuInstallers(jsonc);
        QCOMPARE(items.size(), 2);
        const auto y = items[0].toMap();
        QCOMPARE(y["groupLabel"].toString(), QString("AI · CLI"));
        QCOMPARE(y["installed"].toString(), QString("has-y"));
        QCOMPARE(y["remove"].toString(), QString("remove-y"));
        QCOMPARE(items[1].toMap()["label"].toString(), QString("X // not a comment"));
    }

    void startupToggles() {
        QTemporaryDir dir;
        const QString lua = dir.path() + "/hypr/autostart.lua";
        const QString user = dir.path() + "/autostart";
        const QString system = dir.path() + "/xdg/autostart";
        put(lua, "-- Extra\no.launch_on_start(\"tokins\")\n");
        put(system + "/fcitx.desktop", "[Desktop Entry]\nName=Fcitx\nExec=fcitx5\n");
        put(system + "/gnome-only.desktop", "[Desktop Entry]\nName=G\nExec=g\nOnlyShowIn=GNOME;\n");
        put(user + "/mine.desktop", "[Desktop Entry]\nName=Mine\nExec=mine --tray\nX-GNOME-Autostart-enabled=true\n");
        qputenv("XDG_CURRENT_DESKTOP", "Hyprland");

        StartupApps startup(false);
        startup.setPaths(lua, user, {system});
        auto find = [&](const QString &key) {
            for (const QVariant &item : startup.fileItems())
                if (item.toMap()["key"].toString() == key)
                    return item.toMap();
            return QVariantMap();
        };
        QCOMPARE(startup.fileItems().size(), 3); // GNOME's isn't for here
        QVERIFY(find("xdg:fcitx.desktop")["enabled"].toBool());

        // A system entry is hidden by a copy of its own, which turning it on removes.
        QVERIFY(startup.setEnabled("xdg:fcitx.desktop", false));
        QCOMPARE(get(user + "/fcitx.desktop"), QString("[Desktop Entry]\nHidden=true\n"));
        QVERIFY(!find("xdg:fcitx.desktop")["enabled"].toBool());
        QCOMPARE(find("xdg:fcitx.desktop")["name"].toString(), QString("Fcitx"));
        QVERIFY(startup.setEnabled("xdg:fcitx.desktop", true));
        QVERIFY(!QFile::exists(user + "/fcitx.desktop"));
        QVERIFY(find("xdg:fcitx.desktop")["enabled"].toBool());

        // The user's own gets Hidden=true and loses it again, the rest kept.
        const QString mine = get(user + "/mine.desktop");
        QVERIFY(startup.setEnabled("xdg:mine.desktop", false));
        QVERIFY(get(user + "/mine.desktop").contains("Hidden=true"));
        QVERIFY(get(user + "/mine.desktop").contains("Exec=mine --tray"));
        QVERIFY(startup.setEnabled("xdg:mine.desktop", true));
        QCOMPARE(get(user + "/mine.desktop"), mine);

        // autostart.lua: the line becomes a marked comment, with a backup.
        QVERIFY(startup.setEnabled("lua:1", false));
        QCOMPARE(get(lua), QString("-- Extra\n-- Turned off in Settings: o.launch_on_start(\"tokins\")\n"));
        QVERIFY(!QDir(dir.path() + "/hypr").entryList({"autostart.lua.bak.*"}).isEmpty());
        QVERIFY(startup.setEnabled("lua:1", true));
        QCOMPARE(get(lua), QString("-- Extra\no.launch_on_start(\"tokins\")\n"));
        QVERIFY(!startup.setEnabled("lua:0", false)); // a comment line
        QVERIFY(!startup.setEnabled("xdg:../x.desktop", false));
    }

    void launchers() {
        QTemporaryDir dir;
        put(dir.path() + "/user/HEY.desktop", "[Desktop Entry]\nType=Application\nName=HEY\nExec=omarchy-launch-webapp \"https://app.hey.com\"\n");
        put(dir.path() + "/user/foot.desktop", "[Desktop Entry]\nType=Application\nName=Foot (mine)\nExec=foot\n");
        put(dir.path() + "/sys/foot.desktop", "[Desktop Entry]\nType=Application\nName=Foot\nExec=foot\n");
        put(dir.path() + "/sys/hidden.desktop", "[Desktop Entry]\nType=Application\nName=H\nExec=h\nNoDisplay=true\n");
        put(dir.path() + "/sys/kde/thing.desktop", "[Desktop Entry]\nType=Application\nName=Thing\nExec=thing\n");
        Launchers launchers(false);
        launchers.setDirectories({dir.path() + "/user", dir.path() + "/sys"});
        const auto apps = launchers.scan();
        QCOMPARE(apps.size(), 3);
        QStringList names;
        for (const QVariant &a : apps)
            names.append(a.toMap()["name"].toString() + "|" + a.toMap()["id"].toString() + "|" + a.toMap()["kind"].toString());
        QVERIFY(names.contains("HEY|HEY|webapp"));
        QVERIFY(names.contains("Foot (mine)|foot|app"));
        QVERIFY(names.contains("Thing|kde-thing|app"));
    }
};

QTEST_GUILESS_MAIN(AppsTests)
#include "apps_tests.moc"
