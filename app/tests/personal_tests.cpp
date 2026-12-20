// Tests for the Personalization area's file reading and config editing
// (areas/personal/personal.cpp), against a made-up home and Omarchy tree.

#include "areas/personal/personal.h"

#include <QDir>
#include <QFile>
#include <QTemporaryDir>
#include <QTest>

namespace {

void writeFile(const QString &path, const QByteArray &text) {
    QDir().mkpath(QFileInfo(path).absolutePath());
    QFile file(path);
    QVERIFY(file.open(QIODevice::WriteOnly));
    file.write(text);
}

QByteArray readFile(const QString &path) {
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray();
}

}  // namespace

class PersonalTests : public QObject {
    Q_OBJECT

private slots:
    void displayNames() {
        QCOMPARE(Personal::displayName("tokyo-night"), QString("Tokyo Night"));
        QCOMPARE(Personal::displayName("retro-82"), QString("Retro 82"));
        QCOMPARE(Personal::displayName("white"), QString("White"));
    }

    void colorsInOrder() {
        const QVariantList colors = Personal::parseColors("mode = \"light\"\n# a comment\naccent = \"#ff9f0a\"\n\n[section]\nbackground='#1c1c1e'\n");
        QCOMPARE(colors.size(), 3);
        QCOMPARE(colors[0].toMap().value("key").toString(), QString("mode"));
        QCOMPARE(colors[1].toMap().value("color").toString(), QString("#ff9f0a"));
        QCOMPARE(colors[2].toMap().value("key").toString(), QString("background"));
    }

    void blockAddedAtTheEnd() {
        const QString before = "-- mine\nhl.config({})";
        const QString after = Personal::withBlock(before, "Settings: pointer", "a\nb");
        QCOMPARE(after, QString("-- mine\nhl.config({})\n\n-- BEGIN Settings: pointer\na\nb\n-- END Settings: pointer\n"));
        QCOMPARE(Personal::blockBody(after, "Settings: pointer"), QString("a\nb"));
    }

    void blockReplacedInPlace() {
        const QString before = "top\n-- BEGIN X\nold\n-- END X\nbottom\n";
        QCOMPARE(Personal::withBlock(before, "X", "new"), QString("top\n-- BEGIN X\nnew\n-- END X\nbottom\n"));
        // Taken out, the rest stays as it was.
        QCOMPARE(Personal::withBlock(before, "X", ""), QString("top\nbottom\n"));
        // Nothing to take out: unchanged.
        QCOMPARE(Personal::withBlock("a\n", "X", ""), QString("a\n"));
    }

    void pointerSavedAndRead() {
        QTemporaryDir home;
        const QString looknfeel = home.path() + "/.config/hypr/looknfeel.lua";
        writeFile(looknfeel, "-- Change the default Omarchy look'n'feel.\n");
        Personal personal(home.path(), home.path() + "/omarchy");
        QVERIFY(personal.savePointer(48, "Adwaita"));
        const QString text = QString::fromUtf8(readFile(looknfeel));
        QVERIFY(text.startsWith("-- Change the default Omarchy look'n'feel.\n"));
        QVERIFY(text.contains("hl.env(\"XCURSOR_SIZE\", \"48\")"));
        QVERIFY(text.contains("hl.env(\"HYPRCURSOR_SIZE\", \"48\")"));
        QVERIFY(text.contains("hl.env(\"XCURSOR_THEME\", \"Adwaita\")"));
        const QVariantMap pointer = personal.pointer();
        QCOMPARE(pointer.value("size").toInt(), 48);
        QCOMPARE(pointer.value("theme").toString(), QString("Adwaita"));
        QVERIFY(pointer.value("saved").toBool());
        // A backup of the file as it was.
        const QStringList backups = QDir(home.path() + "/.config/hypr").entryList({"looknfeel.lua.bak.*"});
        QCOMPARE(backups.size(), 1);
        QCOMPARE(readFile(home.path() + "/.config/hypr/" + backups[0]), QByteArray("-- Change the default Omarchy look'n'feel.\n"));

        // Saved again: one block, the new size.
        QVERIFY(personal.savePointer(32, ""));
        const QString again = QString::fromUtf8(readFile(looknfeel));
        QCOMPARE(again.count("-- BEGIN Settings: pointer"), 1);
        QVERIFY(again.contains("\"32\""));
        QVERIFY(!again.contains("XCURSOR_THEME"));

        QVERIFY(personal.clearPointer());
        QCOMPARE(QString::fromUtf8(readFile(looknfeel)), QString("-- Change the default Omarchy look'n'feel.\n"));
        QVERIFY(!personal.pointer().value("saved").toBool());
    }

    void pointerRefusesWhatCouldBreakTheLua() {
        QTemporaryDir home;
        Personal personal(home.path(), home.path() + "/omarchy");
        QVERIFY(!personal.savePointer(32, "evil\") hl.exec(\"x"));
        QVERIFY(!personal.savePointer(2, ""));
        QVERIFY(!QFile::exists(home.path() + "/.config/hypr/looknfeel.lua"));
    }

    void themesDescribed() {
        QTemporaryDir root;
        const QString home = root.path() + "/home";
        const QString omarchy = root.path() + "/omarchy";
        writeFile(omarchy + "/themes/nord/preview.png", "png");
        writeFile(omarchy + "/themes/nord/colors.toml", "mode = \"dark\"\naccent = \"#88c0d0\"\n");
        writeFile(omarchy + "/themes/white/backgrounds/2-b.jpg", "jpg");
        writeFile(omarchy + "/themes/white/backgrounds/1-a.jpg", "jpg");
        writeFile(omarchy + "/themes/white/colors.toml", "mode = \"light\"\n");
        // The user's overlay brings its own preview and colors.
        writeFile(home + "/.config/omarchy/themes/nord/preview.jpg", "jpg");
        writeFile(home + "/.config/omarchy/themes/nord/colors.toml", "mode = \"light\"\n");
        // One from git.
        writeFile(home + "/.config/omarchy/themes/mine/.git/HEAD", "ref");
        writeFile(home + "/.config/omarchy/themes/mine/colors.toml", "accent = \"#123456\"\n");

        Personal personal(home, omarchy);
        const QVariantList themes = personal.describeThemes({"nord", "white", "mine", ""});
        QCOMPARE(themes.size(), 3);
        const QVariantMap nord = themes[0].toMap();
        QCOMPARE(nord.value("name").toString(), QString("Nord"));
        QCOMPARE(nord.value("preview").toString(), home + "/.config/omarchy/themes/nord/preview.jpg");
        QVERIFY(nord.value("light").toBool());
        QVERIFY(nord.value("user").toBool());
        QVERIFY(!nord.value("git").toBool());
        const QVariantMap white = themes[1].toMap();
        QCOMPARE(white.value("preview").toString(), omarchy + "/themes/white/backgrounds/1-a.jpg");
        QVERIFY(white.value("light").toBool());
        const QVariantMap mine = themes[2].toMap();
        QVERIFY(mine.value("git").toBool());
        QCOMPARE(mine.value("accent").toString(), QString("#123456"));

        const QVariantList user = personal.userThemes();
        QCOMPARE(user.size(), 2);
        QCOMPARE(user[0].toMap().value("id").toString(), QString("mine"));
        QVERIFY(user[1].toMap().value("overlay").toBool());
    }

    void mostUsedThemesFirst() {
        QTemporaryDir home;
        const auto put = [&](const QString &path, const QByteArray &text) {
            QDir().mkpath(QFileInfo(home.filePath(path)).path());
            QFile file(home.filePath(path));
            QVERIFY(file.open(QIODevice::WriteOnly));
            file.write(text);
        };
        const Personal personal(home.path(), home.path());
        const QStringList ids{"aether", "nord", "starship", "tokyo-night", "white"};
        // Nothing kept yet: recommended ones, then the rest in order.
        QCOMPARE(personal.favoriteThemes(ids), QStringList({"tokyo-night", "nord", "aether", "starship", "white"}));
        // Used before it was kept: Omarchy remembers a background for it.
        put(".local/state/omarchy/theme-backgrounds/starship", "x");
        QCOMPARE(personal.favoriteThemes(ids).first(), QString("starship"));
        // Then by how long each was on.
        put(".local/state/omarchy-windows-like/theme-usage.json", "{\"white\": 12, \"aether\": 40, \"gone\": 99}");
        QCOMPARE(personal.favoriteThemes(ids), QStringList({"aether", "white", "starship", "tokyo-night", "nord"}));
    }

    void backgroundsInCycleOrder() {
        QTemporaryDir root;
        const QString home = root.path();
        const QString current = home + "/.local/state/omarchy/current";
        writeFile(current + "/theme.name", "starship\n");
        writeFile(current + "/theme/backgrounds/2-flight.webp", "x");
        writeFile(current + "/theme/backgrounds/1-starbase.webp", "x");
        writeFile(current + "/theme/backgrounds/3-clip.mp4", "x");
        writeFile(current + "/theme/backgrounds/notes.txt", "x");
        writeFile(home + "/.config/omarchy/backgrounds/starship/mine.png", "x");
        QVERIFY(QFile::link(current + "/theme/backgrounds/2-flight.webp", current + "/background"));

        Personal personal(home, home + "/omarchy");
        QCOMPARE(personal.currentTheme(), QString("starship"));
        const QVariantList list = personal.backgrounds();
        QCOMPARE(list.size(), 4);
        // By path, as `find | sort` lists them: the user's folder sorts first.
        QCOMPARE(list[0].toMap().value("path").toString(), home + "/.config/omarchy/backgrounds/starship/mine.png");
        QVERIFY(list[0].toMap().value("user").toBool());
        QCOMPARE(list[1].toMap().value("name").toString(), QString("Starbase"));
        QVERIFY(list[3].toMap().value("video").toBool());
        QCOMPARE(personal.currentBackground(), QFileInfo(current + "/theme/backgrounds/2-flight.webp").canonicalFilePath());
        QCOMPARE(list[2].toMap().value("canonical").toString(), personal.currentBackground());
    }

    void idleFromShellJson() {
        QTemporaryDir root;
        writeFile(root.path() + "/omarchy/config/omarchy/shell.json", R"({"idle": {"screensaver": 150, "lock": 300}})");
        Personal personal(root.path(), root.path() + "/omarchy");
        QCOMPARE(personal.idle().value("lock").toInt(), 300);
        writeFile(root.path() + "/.config/omarchy/shell.json", R"({"idle": {"lock": 600}})");
        QCOMPARE(personal.idle().value("lock").toInt(), 600);
        QCOMPARE(personal.idle().value("screensaver").toInt(), 150);
    }

    void iconSets() {
        QTemporaryDir root;
        writeFile(root.path() + "/omarchy/icons/papercraft/preview.png", "x");
        writeFile(root.path() + "/.config/omarchy/icons/mine/.git/HEAD", "x");
        Personal personal(root.path(), root.path() + "/omarchy");
        QCOMPARE(personal.currentIconSet(), QString("papercraft"));
        const QVariantList sets = personal.describeIconSets({"Papercraft", "Mine"});
        QCOMPARE(sets[0].toMap().value("preview").toString(), root.path() + "/omarchy/icons/papercraft/preview.png");
        QVERIFY(sets[1].toMap().value("git").toBool());
        QCOMPARE(sets[1].toMap().value("preview").toString(), QString());
    }
};

QTEST_GUILESS_MAIN(PersonalTests)
#include "personal_tests.moc"
