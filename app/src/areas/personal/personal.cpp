#include "personal.h"
#include "../../areas.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSettings>
#include <QStandardPaths>

namespace {

const QStringList ImageExtensions = {"jpg", "jpeg", "png", "gif", "bmp", "webp"};
const QStringList VideoExtensions = {"mp4", "m4v", "mov", "webm", "mkv", "avi"};
const QString PointerBlock = QStringLiteral("Settings: pointer");

QString readText(const QString &path) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return {};
    return QString::fromUtf8(file.readAll());
}

bool isDirectory(const QString &path) {
    return QFileInfo(path).isDir();
}

// A theme folder that came from `omarchy theme install`: a real folder with
// a .git folder in it (omarchy-theme-extras' test).
bool cameFromGit(const QString &dir) {
    const QFileInfo info(dir);
    return info.exists() && !info.isSymLink() && QFileInfo(dir + "/.git").isDir();
}

QString colorValue(const QVariantList &colors, const QString &key) {
    for (const QVariant &entry : colors) {
        const QVariantMap pair = entry.toMap();
        if (pair.value("key").toString() == key)
            return pair.value("color").toString();
    }
    return {};
}

QString colorsMode(const QString &colorsPath) {
    return colorValue(Personal::parseColors(readText(colorsPath)), "mode");
}

// The first preview.* or the user's drawn sheet for an icon set.
QString iconPreview(const QString &dir) {
    for (const char *name : {"preview.png", "preview.jpg", "preview.jpeg", "preview.webp"}) {
        const QString path = dir + "/" + QLatin1String(name);
        if (QFileInfo(path).isFile())
            return path;
    }
    return {};
}

// hl.env("NAME", "value") in a block of Lua.
QString envValue(const QString &lua, const QString &name) {
    const QRegularExpression re("hl\\.env\\(\\s*\"" + QRegularExpression::escape(name) + "\"\\s*,\\s*\"([^\"]*)\"\\s*\\)");
    const auto match = re.match(lua);
    return match.hasMatch() ? match.captured(1) : QString();
}

}  // namespace

Personal::Personal(const QString &home, const QString &omarchyPath, QObject *parent)
    : QObject(parent),
      m_home(home.isEmpty() ? QDir::homePath() : home),
      m_omarchy(omarchyPath) {
    if (m_omarchy.isEmpty())
        m_omarchy = qEnvironmentVariable("OMARCHY_PATH", "/usr/share/omarchy");
}

QString Personal::state(const QString &relative) const {
    return m_home + "/.local/state/omarchy/" + relative;
}

QString Personal::displayName(const QString &slug) {
    QString out;
    bool start = true;
    for (const QChar c : slug) {
        if (c == '-') {
            out += ' ';
            start = true;
        } else {
            out += start && c >= 'a' && c <= 'z' ? c.toUpper() : c;
            start = false;
        }
    }
    return out;
}

QVariantList Personal::parseColors(const QString &toml) {
    static const QRegularExpression line(R"(^\s*([A-Za-z0-9_.-]+)\s*=\s*["']([^"']*)["'])");
    QVariantList out;
    for (const QString &raw : toml.split('\n')) {
        const auto match = line.match(raw);
        if (match.hasMatch())
            out.append(QVariantMap{{"key", match.captured(1)}, {"color", match.captured(2)}});
    }
    return out;
}

QString Personal::findPreview(const QString &themeDir) {
    if (!isDirectory(themeDir))
        return {};
    const QDir dir(themeDir);
    const QStringList entries = dir.entryList(QDir::Files);
    for (const QString &ext : ImageExtensions + VideoExtensions) {
        for (const QString &name : entries) {
            if (name.compare("preview." + ext, Qt::CaseInsensitive) == 0 && name.startsWith('p'))
                return dir.filePath(name);
        }
    }
    // Else the first background by name, as the switcher picks it.
    QString best;
    const QDir backgrounds(themeDir + "/backgrounds");
    for (const QFileInfo &info : backgrounds.entryInfoList(QDir::Files)) {
        const QString ext = info.suffix().toLower();
        if (!ImageExtensions.contains(ext) && !VideoExtensions.contains(ext))
            continue;
        if (best.isEmpty() || info.filePath() < best)
            best = info.filePath();
    }
    return best;
}

QVariantList Personal::describeThemes(const QStringList &slugs) const {
    QVariantList out;
    for (const QString &slug : slugs) {
        const QString id = slug.trimmed();
        if (id.isEmpty())
            continue;
        const QString userDir = m_home + "/.config/omarchy/themes/" + id;
        const QString stockDir = m_omarchy + "/themes/" + id;
        QString preview = findPreview(userDir);
        if (preview.isEmpty())
            preview = findPreview(stockDir);
        const QString colors = QFileInfo::exists(userDir + "/colors.toml") ? userDir + "/colors.toml" : stockDir + "/colors.toml";
        const QString previewExt = QFileInfo(preview).suffix().toLower();
        const QVariantList palette = parseColors(readText(colors));
        out.append(QVariantMap{
            {"id", id},
            {"name", displayName(id)},
            // A clip can't be shown as a still here.
            {"preview", VideoExtensions.contains(previewExt) ? QString() : preview},
            {"user", isDirectory(userDir)},
            {"git", cameFromGit(userDir)},
            {"light", colorValue(palette, "mode") == "light"},
            {"background", colorValue(palette, "background")},
            {"accent", colorValue(palette, "accent")},
        });
    }
    return out;
}

QStringList Personal::favoriteThemes(const QStringList &ids) const {
    static const QStringList recommended = {"tokyo-night", "catppuccin", "everforest", "gruvbox", "rose-pine", "nord", "kanagawa"};
    const QJsonObject usage = QJsonDocument::fromJson(
        readText(m_home + "/.local/state/omarchy-windows-like/theme-usage.json").toUtf8()).object();
    const auto rank = [&](const QString &id) {
        if (QFileInfo::exists(state("theme-backgrounds/" + id)))
            return -1;
        const qsizetype at = recommended.indexOf(id);
        return int(at < 0 ? recommended.size() : at);
    };
    QStringList out = ids;
    std::stable_sort(out.begin(), out.end(), [&](const QString &a, const QString &b) {
        const double ua = usage.value(a).toDouble(), ub = usage.value(b).toDouble();
        return ua != ub ? ua > ub : rank(a) < rank(b);
    });
    return out;
}

QString Personal::currentTheme() const {
    return readText(state("current/theme.name")).trimmed();
}

QVariantList Personal::userThemes() const {
    QVariantList out;
    const QDir dir(m_home + "/.config/omarchy/themes");
    for (const QFileInfo &info : dir.entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name)) {
        // A link is someone's working copy: omarchy-theme-remove leaves those out too.
        if (info.isSymLink())
            continue;
        const QString id = info.fileName();
        out.append(QVariantMap{
            {"id", id},
            {"name", displayName(id)},
            {"git", cameFromGit(info.filePath())},
            {"overlay", isDirectory(m_omarchy + "/themes/" + id)},
        });
    }
    return out;
}

QVariantList Personal::palette() const {
    return parseColors(readText(state("current/theme/colors.toml")));
}

bool Personal::currentThemeLight() const {
    return colorsMode(state("current/theme/colors.toml")) == "light";
}

QVariantList Personal::backgrounds() const {
    const QString theme = currentTheme();
    struct Entry { QString path; bool user; };
    QList<Entry> found;
    const QStringList dirs = {userBackgroundsFolder(), state("current/theme/backgrounds")};
    for (int i = 0; i < dirs.size(); ++i) {
        if (dirs[i].isEmpty() || (i == 0 && theme.isEmpty()))
            continue;
        const QDir dir(dirs[i]);
        for (const QFileInfo &info : dir.entryInfoList(QDir::Files)) {
            const QString ext = info.suffix().toLower();
            if (ImageExtensions.contains(ext) || VideoExtensions.contains(ext))
                found.append({dir.path() + "/" + info.fileName(), i == 0});
        }
    }
    // `find ... | sort -z`: one list, by path.
    std::sort(found.begin(), found.end(), [](const Entry &a, const Entry &b) { return a.path < b.path; });
    QVariantList out;
    for (const Entry &entry : found) {
        const QFileInfo info(entry.path);
        // "1-winding-road.webp" -> "Winding Road", as omarchy-theme-bg-current names it.
        QString name = info.completeBaseName();
        name.remove(QRegularExpression("^\\d+-"));
        name = displayName(name);
        out.append(QVariantMap{
            {"path", entry.path},
            {"canonical", info.canonicalFilePath()},
            {"name", name},
            {"video", VideoExtensions.contains(info.suffix().toLower())},
            {"user", entry.user},
        });
    }
    return out;
}

QString Personal::currentBackground() const {
    return QFileInfo(state("current/background")).canonicalFilePath();
}

QString Personal::userBackgroundsFolder() const {
    const QString theme = currentTheme();
    return theme.isEmpty() ? QString() : m_home + "/.config/omarchy/backgrounds/" + theme;
}

bool Personal::hasIntros() const {
    const QDir dir(state("current/theme/backgrounds/intros"));
    return dir.exists() && !dir.entryList(QDir::Files).isEmpty();
}

QVariantList Personal::describeIconSets(const QStringList &ids) const {
    QVariantList out;
    for (const QString &raw : ids) {
        const QString id = raw.trimmed().toLower().replace(' ', '-');
        if (id.isEmpty())
            continue;
        const QString userDir = m_home + "/.config/omarchy/icons/" + id;
        QString preview = iconPreview(userDir);
        if (preview.isEmpty())
            preview = iconPreview(m_omarchy + "/icons/" + id);
        // The sheet the icon switcher drew for a set that came without one.
        const QString drawn = m_home + "/.cache/omarchy/icons-selector/drawn/" + id + ".png";
        if (preview.isEmpty() && QFileInfo(drawn).isFile())
            preview = drawn;
        out.append(QVariantMap{
            {"id", id},
            {"name", displayName(id)},
            {"preview", preview},
            {"user", isDirectory(userDir)},
            {"git", cameFromGit(userDir)},
        });
    }
    return out;
}

QString Personal::currentIconSet() const {
    const QString name = readText(state("current/icons.name")).trimmed();
    return name.isEmpty() ? QStringLiteral("papercraft") : name;
}

QVariantList Personal::cursorThemes() const {
    QStringList roots = {m_home + "/.local/share/icons", m_home + "/.icons"};
    for (const QString &dir : qEnvironmentVariable("XDG_DATA_DIRS", "/usr/local/share:/usr/share").split(':', Qt::SkipEmptyParts))
        roots << dir + "/icons";
    QVariantList out;
    QStringList seen;
    for (const QString &root : roots) {
        const QDir dir(root);
        for (const QFileInfo &info : dir.entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name)) {
            const QString id = info.fileName();
            // "default" only points at another theme.
            if (id == "default" || seen.contains(id))
                continue;
            const bool xcursor = QFileInfo(info.filePath() + "/cursors").isDir();
            const bool hyprcursor = QFileInfo(info.filePath() + "/manifest.hl").isFile() || QFileInfo(info.filePath() + "/hyprcursors").isDir();
            if (!xcursor && !hyprcursor)
                continue;
            seen << id;
            QSettings index(info.filePath() + "/index.theme", QSettings::IniFormat);
            const QString name = index.value("Icon Theme/Name").toString();
            out.append(QVariantMap{{"id", id}, {"name", name.isEmpty() ? id : name}, {"hyprcursor", hyprcursor}});
        }
    }
    return out;
}

QString Personal::looknfeelPath() const {
    return m_home + "/.config/hypr/looknfeel.lua";
}

QVariantMap Personal::pointer() const {
    const QString body = blockBody(readText(looknfeelPath()), PointerBlock);
    QString size = envValue(body, "XCURSOR_SIZE");
    QString theme = envValue(body, "XCURSOR_THEME");
    const bool saved = !size.isEmpty();
    if (size.isEmpty())
        size = qEnvironmentVariable("XCURSOR_SIZE");
    if (theme.isEmpty() && !saved)
        theme = qEnvironmentVariable("XCURSOR_THEME");
    bool ok = false;
    int value = size.toInt(&ok);
    if (!ok || value <= 0)
        value = 24;
    return {{"size", value}, {"theme", theme}, {"saved", saved}};
}

QString Personal::pointerBlock(int size, const QString &theme) {
    QStringList lines;
    lines << "-- The mouse pointer, as Settings > Accessibility > Mouse pointer sets it."
          << QString("hl.env(\"XCURSOR_SIZE\", \"%1\")").arg(size)
          << QString("hl.env(\"HYPRCURSOR_SIZE\", \"%1\")").arg(size);
    if (!theme.isEmpty())
        lines << QString("hl.env(\"XCURSOR_THEME\", \"%1\")").arg(theme);
    return lines.join('\n');
}

bool Personal::savePointer(int size, const QString &theme) {
    // The theme goes into a Lua string: only what a theme's folder name has.
    static const QRegularExpression safe("^[A-Za-z0-9._+ -]*$");
    if (size < 8 || size > 256 || !safe.match(theme).hasMatch())
        return false;
    return writeLooknfeel(pointerBlock(size, theme));
}

bool Personal::clearPointer() {
    return writeLooknfeel({});
}

bool Personal::writeLooknfeel(const QString &pointerBody) {
    QString path = looknfeelPath();
    const QFileInfo info(path);
    if (info.isSymLink())
        path = info.canonicalFilePath().isEmpty() ? path : info.canonicalFilePath();
    const QString before = readText(path);
    const QString after = withBlock(before, PointerBlock, pointerBody);
    if (after == before)
        return true;
    QDir().mkpath(QFileInfo(path).absolutePath());
    if (QFileInfo::exists(path)) {
        const QString backup = path + ".bak." + QDateTime::currentDateTime().toString("yyyyMMdd-HHmmss");
        if (!QFileInfo::exists(backup) && !QFile::copy(path, backup))
            return false;
    }
    QSaveFile file(path);
    return file.open(QIODevice::WriteOnly) && file.write(after.toUtf8()) >= 0 && file.commit();
}

QString Personal::blockBody(const QString &text, const QString &name) {
    const QStringList lines = text.split('\n');
    const int begin = lines.indexOf("-- BEGIN " + name);
    if (begin < 0)
        return {};
    const int end = lines.indexOf("-- END " + name, begin + 1);
    if (end < 0)
        return {};
    return lines.mid(begin + 1, end - begin - 1).join('\n');
}

QString Personal::withBlock(const QString &text, const QString &name, const QString &body) {
    const QString beginLine = "-- BEGIN " + name;
    const QString endLine = "-- END " + name;
    QStringList lines = text.split('\n');
    const int begin = lines.indexOf(beginLine);
    const int end = begin < 0 ? -1 : lines.indexOf(endLine, begin + 1);
    if (begin >= 0 && end >= 0) {
        // Taken out, the blank line that was put before it goes too.
        const int keep = body.isEmpty() && begin > 0 && lines[begin - 1].isEmpty() ? begin - 1 : begin;
        QStringList replaced = lines.mid(0, keep);
        if (!body.isEmpty())
            replaced << beginLine << body.split('\n') << endLine;
        replaced << lines.mid(end + 1);
        return replaced.join('\n');
    }
    if (body.isEmpty())
        return text;
    QString out = text;
    if (!out.isEmpty() && !out.endsWith('\n'))
        out += '\n';
    if (!out.isEmpty())
        out += '\n';
    return out + beginLine + '\n' + body + '\n' + endLine + '\n';
}

QVariantMap Personal::idle() const {
    auto read = [](const QString &path) {
        return QJsonDocument::fromJson(readText(path).toUtf8()).object().value("idle").toObject();
    };
    const QJsonObject user = read(m_home + "/.config/omarchy/shell.json");
    const QJsonObject stock = read(m_omarchy + "/config/omarchy/shell.json");
    auto pick = [&](const QString &key, int fallback) {
        if (user.contains(key))
            return user.value(key).toInt(fallback);
        return stock.value(key).toInt(fallback);
    };
    return {{"screensaver", pick("screensaver", 150)}, {"lock", pick("lock", 300)}};
}

// What the Personalization, Accessibility, Gaming pages need from C++.
void registerPersonalArea(QQmlApplicationEngine &engine, bool dryRun) {
    Q_UNUSED(dryRun)
    // Only reads files, so the same object serves a dry run.
    engine.rootContext()->setContextProperty("personal", new Personal({}, {}, &engine));
}
