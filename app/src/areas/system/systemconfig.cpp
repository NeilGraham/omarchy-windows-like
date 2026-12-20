#include "systemconfig.h"

#include "../../drives.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSaveFile>

namespace {

QString readText(const QString &path) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return {};
    return QString::fromUtf8(file.readAll());
}

bool writeText(const QString &path, const QString &text) {
    QDir().mkpath(QFileInfo(path).absolutePath());
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly))
        return false;
    const QByteArray bytes = text.toUtf8();
    if (file.write(bytes) != bytes.size())
        return false;
    return file.commit();
}

// ---------- A small JSON scanner, to change one value and keep the rest ----------

int skipSpace(const QString &t, int i) {
    while (i < t.size() && t.at(i).isSpace())
        ++i;
    return i;
}

// From the opening quote to just past the closing one; -1 when it never closes.
int skipString(const QString &t, int i) {
    for (++i; i < t.size(); ++i) {
        if (t.at(i) == '\\')
            ++i;
        else if (t.at(i) == '"')
            return i + 1;
    }
    return -1;
}

// From the first character of a value to just past it; -1 when it's broken.
int skipValue(const QString &t, int i) {
    if (i >= t.size())
        return -1;
    const QChar c = t.at(i);
    if (c == '"')
        return skipString(t, i);
    if (c == '{' || c == '[') {
        int depth = 0;
        for (; i < t.size(); ++i) {
            const QChar d = t.at(i);
            if (d == '"') {
                i = skipString(t, i);
                if (i < 0)
                    return -1;
                --i;
            } else if (d == '{' || d == '[') {
                ++depth;
            } else if (d == '}' || d == ']') {
                if (--depth == 0)
                    return i + 1;
            }
        }
        return -1;
    }
    while (i < t.size() && !t.at(i).isSpace() && t.at(i) != ',' && t.at(i) != '}' && t.at(i) != ']')
        ++i;
    return i;
}

struct Member {
    QString key;
    int keyStart = 0;
    int valueStart = 0;
    int valueEnd = 0;
};

// The members of the object whose '{' is at open; close is set to its '}'.
bool members(const QString &t, int open, QList<Member> *out, int *close) {
    int i = skipSpace(t, open + 1);
    if (i < t.size() && t.at(i) == '}') {
        *close = i;
        return true;
    }
    while (i < t.size()) {
        if (t.at(i) != '"')
            return false;
        Member m;
        m.keyStart = i;
        const int keyEnd = skipString(t, i);
        if (keyEnd < 0)
            return false;
        m.key = QJsonDocument::fromJson("[" + t.mid(i, keyEnd - i).toUtf8() + "]").array().at(0).toString();
        i = skipSpace(t, keyEnd);
        if (i >= t.size() || t.at(i) != ':')
            return false;
        m.valueStart = skipSpace(t, i + 1);
        m.valueEnd = skipValue(t, m.valueStart);
        if (m.valueEnd < 0)
            return false;
        out->append(m);
        i = skipSpace(t, m.valueEnd);
        if (i < t.size() && t.at(i) == ',') {
            i = skipSpace(t, i + 1);
            continue;
        }
        if (i < t.size() && t.at(i) == '}') {
            *close = i;
            return true;
        }
        return false;
    }
    return false;
}

// The spaces a member's line starts with.
QString indentOf(const QString &t, int at) {
    int start = at;
    while (start > 0 && t.at(start - 1) != '\n')
        --start;
    QString indent;
    for (int i = start; i < at && (t.at(i) == ' ' || t.at(i) == '\t'); ++i)
        indent += t.at(i);
    return indent;
}

// Adds "key": value as the last member of the object at open..close.
QString addMember(const QString &t, int open, int close, const QList<Member> &list, const QString &key,
                  const QString &value) {
    const QString quoted = QString::fromUtf8(QJsonDocument(QJsonArray{key}).toJson(QJsonDocument::Compact)).mid(1).chopped(1);
    if (list.isEmpty()) {
        const QString outer = indentOf(t, open);
        const QString inner = outer + "  ";
        return t.left(open + 1) + "\n" + inner + quoted + ": " + value + "\n" + outer + t.mid(close);
    }
    const Member &last = list.last();
    const QString indent = indentOf(t, last.keyStart);
    const bool multiline = t.mid(open, last.keyStart - open).contains('\n');
    return t.left(last.valueEnd) + "," + (multiline ? "\n" + indent : " ") + quoted + ": " + value + t.mid(last.valueEnd);
}

const QString NightBegin = "# BEGIN Night light";
const QString NightEnd = "# END Night light";
const QString AutostartBegin = "-- BEGIN Night light";
const QString AutostartEnd = "-- END Night light";

struct Profile {
    int first = 0;
    int last = 0;
    QHash<QString, QString> values;
};

// The profile { … } blocks in hyprsunset.conf lines, outside [skipFrom, skipTo].
QList<Profile> profilesIn(const QStringList &lines, int skipFrom, int skipTo) {
    QList<Profile> out;
    static const QRegularExpression start(R"(^\s*profile\s*\{)");
    static const QRegularExpression pair(R"(^\s*([a-z_]+)\s*=\s*([^#]*?)\s*$)");
    for (int i = 0; i < lines.size(); ++i) {
        if (i >= skipFrom && i <= skipTo)
            continue;
        if (!start.match(lines.at(i)).hasMatch())
            continue;
        Profile p;
        p.first = i;
        int j = i;
        // "profile { time = 07:00 }" on one line, or over several.
        QString body = lines.at(i).mid(lines.at(i).indexOf('{') + 1);
        while (!body.contains('}') && j + 1 < lines.size())
            body += "\n" + lines.at(++j);
        body = body.left(body.indexOf('}'));
        for (const QString &line : body.split('\n')) {
            const auto m = pair.match(line);
            if (m.hasMatch())
                p.values.insert(m.captured(1), m.captured(2));
        }
        p.last = j;
        out << p;
        i = j;
    }
    return out;
}

bool identityOnly(const Profile &p) {
    return p.values.value("identity") == "true" && !p.values.contains("temperature") && !p.values.contains("gamma");
}

bool validTime(const QString &time) {
    static const QRegularExpression re(R"(^([01][0-9]|2[0-3]):[0-5][0-9]$)");
    return re.match(time).hasMatch();
}

} // namespace

SystemConfig::SystemConfig(bool dryRun, const Paths &paths, QObject *parent)
    : QObject(parent), m_dryRun(dryRun), m_paths(paths) {}

SystemConfig::Paths SystemConfig::defaultPaths() {
    const QString home = QDir::homePath();
    QString omarchy = qEnvironmentVariable("OMARCHY_PATH");
    if (omarchy.isEmpty())
        omarchy = "/usr/share/omarchy";
    return {home + "/.config/omarchy/shell.json", omarchy + "/config/omarchy/shell.json",
            home + "/.config/hypr/hyprsunset.conf", home + "/.config/hypr/autostart.lua"};
}

bool SystemConfig::backupOnce(const QString &path) {
    if (m_backedUp.contains(path) || !QFileInfo::exists(path))
        return true;
    const QString copy = path + ".bak." + QString::number(QDateTime::currentSecsSinceEpoch());
    if (!QFile::exists(copy) && !QFile::copy(path, copy))
        return false;
    m_backedUp << path;
    return true;
}

// ---------- Idle ----------

QVariantMap SystemConfig::idle() const {
    const QJsonObject user = QJsonDocument::fromJson(readText(m_paths.shellJson).toUtf8()).object().value("idle").toObject();
    const QJsonObject omarchy = QJsonDocument::fromJson(readText(m_paths.defaultShellJson).toUtf8()).object().value("idle").toObject();
    auto seconds = [&](const QString &key, int fallback) {
        const QJsonValue v = user.contains(key) ? user.value(key) : omarchy.value(key);
        return v.isDouble() ? std::max(0, v.toInt()) : fallback;
    };
    return {{"screensaver", seconds("screensaver", 150)}, {"lock", seconds("lock", 300)}};
}

QString SystemConfig::setIdle(const QString &key, int seconds) {
    if (key != "screensaver" && key != "lock")
        return tr("There is no idle setting called %1.").arg(key);
    if (m_dryRun)
        return {};
    QString text = readText(m_paths.shellJson);
    if (text.trimmed().isEmpty())
        text = "{\n  \"version\": 1\n}\n";
    QString error;
    const QString next = setJsonMember(text, "idle", key, QString::number(std::max(0, seconds)), &error);
    if (next.isEmpty())
        return tr("%1 couldn't be read: %2").arg(m_paths.shellJson, error);
    if (next == text)
        return {};
    if (!backupOnce(m_paths.shellJson))
        return tr("A copy of %1 couldn't be made, so it wasn't changed.").arg(m_paths.shellJson);
    if (!writeText(m_paths.shellJson, next))
        return tr("%1 couldn't be saved.").arg(m_paths.shellJson);
    return {};
}

QString SystemConfig::setJsonMember(const QString &text, const QString &object, const QString &key,
                                    const QString &value, QString *error) {
    auto fail = [error](const QString &why) {
        if (error)
            *error = why;
        return QString();
    };
    QJsonParseError parse;
    if (!QJsonDocument::fromJson(text.toUtf8(), &parse).isObject())
        return fail(parse.error != QJsonParseError::NoError ? parse.errorString() : QStringLiteral("not an object"));
    const int open = skipSpace(text, 0);
    QList<Member> top;
    int close = 0;
    if (!members(text, open, &top, &close))
        return fail(QStringLiteral("not an object"));
    QString out;
    const auto found = std::find_if(top.begin(), top.end(), [&](const Member &m) { return m.key == object; });
    if (found == top.end()) {
        // The new object's members one step in from where it stands.
        const QString outer = top.isEmpty() ? indentOf(text, open) + "  " : indentOf(text, top.last().keyStart);
        const QString inner = outer + "  ";
        const QString quotedKey = QString::fromUtf8(QJsonDocument(QJsonArray{key}).toJson(QJsonDocument::Compact)).mid(1).chopped(1);
        const QString block = "{\n" + inner + quotedKey + ": " + value + "\n" + outer + "}";
        out = addMember(text, open, close, top, object, block);
    } else if (text.at(found->valueStart) != '{') {
        return fail(QStringLiteral("%1 isn't an object").arg(object));
    } else {
        QList<Member> inner;
        int innerClose = 0;
        if (!members(text, found->valueStart, &inner, &innerClose))
            return fail(QStringLiteral("%1 can't be read").arg(object));
        const auto member = std::find_if(inner.begin(), inner.end(), [&](const Member &m) { return m.key == key; });
        if (member != inner.end())
            out = text.left(member->valueStart) + value + text.mid(member->valueEnd);
        else
            out = addMember(text, found->valueStart, innerClose, inner, key, value);
    }
    if (!QJsonDocument::fromJson(out.toUtf8()).isObject())
        return fail(QStringLiteral("the change wouldn't be valid JSON"));
    return out;
}

// ---------- Night light ----------

QVariantMap SystemConfig::parseNightLight(const QString &conf) {
    const QStringList lines = conf.split('\n');
    int begin = -1, end = -1;
    for (int i = 0; i < lines.size(); ++i) {
        if (begin < 0 && lines.at(i).startsWith(NightBegin))
            begin = i;
        else if (begin >= 0 && lines.at(i).startsWith(NightEnd)) {
            end = i;
            break;
        }
    }
    if (begin >= 0 && end < 0)
        begin = -1;
    QVariantMap out{{"schedule", false}, {"from", "20:00"}, {"to", "07:00"}, {"temperature", 4000},
                    {"ours", begin >= 0}, {"adoptable", true}};
    if (begin >= 0) {
        // "# schedule = on, from = 20:00, to = 07:00, temperature = 4000"
        static const QRegularExpression meta(R"(^#\s*schedule\s*=\s*(on|off)\s*,\s*from\s*=\s*(\d\d:\d\d)\s*,\s*to\s*=\s*(\d\d:\d\d)\s*,\s*temperature\s*=\s*(\d+))");
        for (int i = begin; i <= end; ++i) {
            const auto m = meta.match(lines.at(i).trimmed());
            if (m.hasMatch()) {
                out["schedule"] = m.captured(1) == "on";
                out["from"] = m.captured(2);
                out["to"] = m.captured(3);
                out["temperature"] = m.captured(4).toInt();
            }
        }
    }
    // Profiles of the user's own (more than Omarchy's "do nothing" one).
    const QList<Profile> others = profilesIn(lines, begin, begin >= 0 ? end : -1);
    QList<Profile> foreign;
    for (const Profile &p : others)
        if (!identityOnly(p))
            foreign << p;
    if (!foreign.isEmpty()) {
        out["adoptable"] = false;
        out["schedule"] = true;
        // Read what they say, for showing: the warm one and the one after it.
        const Profile &warm = foreign.first();
        if (validTime(warm.values.value("time")))
            out["from"] = warm.values.value("time");
        if (warm.values.contains("temperature"))
            out["temperature"] = warm.values.value("temperature").toInt();
        for (const Profile &p : others)
            if (identityOnly(p) && validTime(p.values.value("time")))
                out["to"] = p.values.value("time");
    }
    return out;
}

QString SystemConfig::writeNightLight(const QString &conf, bool schedule, const QString &from, const QString &to,
                                      int temperature, QString *error) {
    auto fail = [error](const QString &why) {
        if (error)
            *error = why;
        return QString();
    };
    if (!validTime(from) || !validTime(to))
        return fail(QStringLiteral("times are written as 20:00"));
    if (from == to)
        return fail(QStringLiteral("the night light has to start and end at different times"));
    temperature = std::clamp(temperature, 1000, 6500);
    const QVariantMap now = parseNightLight(conf);
    if (!now.value("adoptable").toBool())
        return fail(QStringLiteral("hyprsunset.conf has a schedule of its own"));

    QStringList lines = conf.isEmpty() ? QStringList() : conf.split('\n');
    // Our block out, and Omarchy's "do nothing" profile (ours has one).
    int at = -1;
    for (int i = 0; i < lines.size(); ++i) {
        if (lines.at(i).startsWith(NightBegin)) {
            int j = i;
            while (j < lines.size() && !lines.at(j).startsWith(NightEnd))
                ++j;
            if (j >= lines.size())
                break;
            lines.erase(lines.begin() + i, lines.begin() + j + 1);
            at = i;
            break;
        }
    }
    const QList<Profile> defaults = profilesIn(lines, -1, -1);
    for (int k = defaults.size() - 1; k >= 0; --k) {
        lines.erase(lines.begin() + defaults.at(k).first, lines.begin() + defaults.at(k).last + 1);
        at = defaults.at(k).first;
    }
    const QStringList block{
        NightBegin + " (written by Settings: System > Display > Night light)",
        QStringLiteral("# schedule = %1, from = %2, to = %3, temperature = %4").arg(schedule ? "on" : "off", from, to).arg(temperature),
        "profile {",
        "    time = " + (schedule ? to : QStringLiteral("07:00")),
        "    identity = true",
        "}",
    };
    QStringList warm;
    if (schedule)
        warm = QStringList{"profile {", "    time = " + from, "    temperature = " + QString::number(temperature), "}"};
    QStringList all = block + warm;
    all << NightEnd;
    if (at < 0 || at > lines.size()) {
        while (!lines.isEmpty() && lines.last().trimmed().isEmpty())
            lines.removeLast();
        if (!lines.isEmpty())
            lines << "";
        at = lines.size();
        lines += all;
        lines << "";
    } else {
        for (int k = 0; k < all.size(); ++k)
            lines.insert(at + k, all.at(k));
    }
    return lines.join('\n');
}

QString SystemConfig::setAutostart(const QString &lua, bool on) {
    QStringList lines = lua.isEmpty() ? QStringList() : lua.split('\n');
    for (int i = 0; i < lines.size(); ++i) {
        if (!lines.at(i).startsWith(AutostartBegin))
            continue;
        int j = i;
        while (j < lines.size() && !lines.at(j).startsWith(AutostartEnd))
            ++j;
        if (j < lines.size())
            lines.erase(lines.begin() + i, lines.begin() + j + 1);
        break;
    }
    if (on) {
        static const QRegularExpression launched(R"(^\s*o\.launch_on_start\(\s*["']hyprsunset["']\s*\))");
        const bool already = std::any_of(lines.begin(), lines.end(), [](const QString &l) { return launched.match(l).hasMatch(); });
        if (!already) {
            while (!lines.isEmpty() && lines.last().trimmed().isEmpty())
                lines.removeLast();
            lines << AutostartBegin + " (written by Settings: hyprsunset runs the night light schedule)"
                  << "o.launch_on_start(\"hyprsunset\")" << AutostartEnd << "";
        }
    }
    return lines.join('\n');
}

QVariantMap SystemConfig::nightLight() const {
    return parseNightLight(readText(m_paths.hyprsunset));
}

QString SystemConfig::setNightLight(bool schedule, const QString &from, const QString &to, int temperature) {
    if (m_dryRun)
        return {};
    const QString conf = readText(m_paths.hyprsunset);
    QString error;
    const QString next = writeNightLight(conf, schedule, from, to, temperature, &error);
    if (next.isEmpty())
        return error;
    if (next != conf) {
        if (!backupOnce(m_paths.hyprsunset))
            return tr("A copy of %1 couldn't be made, so it wasn't changed.").arg(m_paths.hyprsunset);
        if (!writeText(m_paths.hyprsunset, next))
            return tr("%1 couldn't be saved.").arg(m_paths.hyprsunset);
    }
    const QString lua = readText(m_paths.autostart);
    const QString nextLua = setAutostart(lua, schedule);
    if (nextLua != lua) {
        if (!backupOnce(m_paths.autostart))
            return tr("A copy of %1 couldn't be made, so it wasn't changed.").arg(m_paths.autostart);
        if (!writeText(m_paths.autostart, nextLua))
            return tr("%1 couldn't be saved.").arg(m_paths.autostart);
    }
    return {};
}

// ---------- Storage ----------

QStringList SystemConfig::lsblkColumns() const {
    return Drives::LsblkColumns;
}

QVariantList SystemConfig::parseDrives(const QString &lsblkJson) const {
    return Drives::parseDrives(lsblkJson.toUtf8());
}
