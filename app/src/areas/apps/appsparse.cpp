#include "appsparse.h"

#include <QDateTime>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocale>
#include <QRegularExpression>
#include <QTimeZone>

namespace AppsParse {

const char *const offMarker = "-- Turned off in Settings: ";

namespace {

// The escapes a desktop entry's string values may hold.
QString unescape(const QString &value) {
    QString out;
    out.reserve(value.size());
    for (qsizetype i = 0; i < value.size(); ++i) {
        const QChar c = value.at(i);
        if (c == '\\' && i + 1 < value.size()) {
            const QChar next = value.at(++i);
            out += next == 's' ? QChar(' ') : next == 'n' ? QChar('\n') : next == 't' ? QChar('\t')
                 : next == 'r' ? QChar('\r') : next;
        } else {
            out += c;
        }
    }
    return out;
}

// "812.19 KiB" -> bytes.
double sizeInBytes(const QString &text) {
    const QStringList parts = text.simplified().split(' ');
    if (parts.isEmpty())
        return 0;
    bool ok = false;
    const double number = QLocale::c().toDouble(parts.first(), &ok);
    if (!ok)
        return 0;
    const QString unit = parts.value(1);
    const QStringList units = {"B", "KiB", "MiB", "GiB", "TiB"};
    const qsizetype power = units.indexOf(unit);
    double bytes = number;
    for (qsizetype i = 0; i < power; ++i)
        bytes *= 1024;
    return bytes;
}

// pacman's "[2026-12-11T10:16:54-0700]" (older logs: "[2019-03-02 10:11]").
QDateTime logTime(const QString &stamp) {
    QString s = stamp;
    static const QRegularExpression offset("([+-]\\d\\d)(\\d\\d)$");
    s.replace(offset, "\\1:\\2");
    QDateTime when = QDateTime::fromString(s, Qt::ISODate);
    if (!when.isValid())
        when = QDateTime::fromString(stamp, "yyyy-MM-dd HH:mm");
    return when;
}

QString unquote(const QString &argument) {
    const QString a = argument.trimmed();
    if (a.size() >= 2 && (a.front() == '"' || a.front() == '\'') && a.back() == a.front())
        return a.mid(1, a.size() - 2);
    if (a.size() >= 4 && a.startsWith("[[") && a.endsWith("]]"))
        return a.mid(2, a.size() - 4);
    return a;
}

QString hexDecode(const QString &hex) {
    return QString::fromUtf8(QByteArray::fromHex(hex.toLatin1()));
}

}

QVariantMap desktopEntry(const QString &text, const QString &locale) {
    QVariantMap entry;
    QVariantMap localized;
    const QString language = locale.section('_', 0, 0);
    bool inEntry = false;
    for (const QString &raw : text.split('\n')) {
        const QString line = raw.trimmed();
        if (line.isEmpty() || line.startsWith('#'))
            continue;
        if (line.startsWith('[')) {
            inEntry = line == "[Desktop Entry]";
            continue;
        }
        if (!inEntry)
            continue;
        const qsizetype equals = line.indexOf('=');
        if (equals <= 0)
            continue;
        const QString key = line.left(equals).trimmed();
        const QString value = unescape(line.mid(equals + 1).trimmed());
        const qsizetype bracket = key.indexOf('[');
        if (bracket > 0) {
            const QString base = key.left(bracket);
            const QString tag = key.mid(bracket + 1).chopped(1);
            if (!locale.isEmpty() && tag == locale)
                localized[base] = value;
            else if (!language.isEmpty() && tag == language && !localized.contains(base + "@lang"))
                localized[base + "@lang"] = value;
            continue;
        }
        if (!entry.contains(key))
            entry[key] = value;
    }
    for (const QString &base : {QStringLiteral("Name"), QStringLiteral("GenericName"), QStringLiteral("Comment")}) {
        if (localized.contains(base))
            entry[base] = localized[base];
        else if (localized.contains(base + "@lang"))
            entry[base] = localized[base + "@lang"];
    }
    return entry;
}

QString launcherKind(const QString &exec) {
    static const QRegularExpression webapp("omarchy-launch-webapp|omarchy-webapp-handler");
    static const QRegularExpression tui("(^|\\s)(\\$TERMINAL|xdg-terminal-exec)\\s.*-e(\\s|$)");
    if (webapp.match(exec).hasMatch())
        return "webapp";
    if (tui.match(exec).hasMatch())
        return "tui";
    if (exec.contains("omarchy-windows-like"))
        return "windows";
    return "app";
}

QString webappUrl(const QString &exec) {
    static const QRegularExpression url("omarchy-launch-webapp\\s+(\"[^\"]*\"|'[^']*'|\\S+)");
    const auto match = url.match(exec);
    return match.hasMatch() ? unquote(match.captured(1)) : QString();
}

QString setDesktopHidden(const QString &text, bool hidden) {
    QStringList lines = text.split('\n');
    const bool endsWithNewline = text.endsWith('\n');
    if (endsWithNewline)
        lines.removeLast();
    qsizetype header = -1;
    for (qsizetype i = 0; i < lines.size(); ++i) {
        if (lines[i].trimmed() == "[Desktop Entry]") {
            header = i;
            break;
        }
    }
    if (header < 0) {
        if (!hidden)
            return text;
        lines.prepend("Hidden=true");
        lines.prepend("[Desktop Entry]");
    } else {
        // The group runs to the next [group].
        qsizetype end = header + 1;
        while (end < lines.size() && !lines[end].trimmed().startsWith('['))
            ++end;
        for (qsizetype i = end - 1; i > header; --i) {
            if (lines[i].trimmed().startsWith("Hidden=") || lines[i].trimmed().startsWith("Hidden ="))
                lines.removeAt(i);
        }
        if (hidden)
            lines.insert(header + 1, "Hidden=true");
    }
    return lines.join('\n') + "\n";
}

QVariantList launchOnStart(const QString &text) {
    static const QRegularExpression on("^\\s*o\\.launch_on_start\\((.+)\\)\\s*$");
    static const QRegularExpression off("^\\s*" + QRegularExpression::escape(offMarker) + "o\\.launch_on_start\\((.+)\\)\\s*$");
    QVariantList out;
    const QStringList lines = text.split('\n');
    for (qsizetype i = 0; i < lines.size(); ++i) {
        auto match = on.match(lines[i]);
        bool enabled = true;
        if (!match.hasMatch()) {
            match = off.match(lines[i]);
            enabled = false;
        }
        if (!match.hasMatch())
            continue;
        out.append(QVariantMap{{"line", int(i)}, {"command", unquote(match.captured(1))}, {"enabled", enabled}});
    }
    return out;
}

QString setLaunchOnStart(const QString &text, int line, bool enabled) {
    QStringList lines = text.split('\n');
    if (line < 0 || line >= lines.size())
        return QString();
    bool listed = false;
    bool wasEnabled = false;
    for (const QVariant &item : launchOnStart(text)) {
        const QVariantMap entry = item.toMap();
        if (entry["line"].toInt() == line) {
            listed = true;
            wasEnabled = entry["enabled"].toBool();
        }
    }
    if (!listed)
        return QString();
    if (wasEnabled == enabled)
        return text;
    const QString current = lines[line];
    const qsizetype start = current.indexOf(QRegularExpression("\\S"));
    const QString indent = current.left(start);
    QString statement = current.mid(start).trimmed();
    if (enabled)
        statement = statement.mid(QString(offMarker).size());
    else
        statement = offMarker + statement;
    lines[line] = indent + statement;
    return lines.join('\n');
}

QVariantList pacmanLog(const QString &text, int limit) {
    static const QRegularExpression entry("^\\[([^\\]]+)\\] \\[([A-Z-]+)\\] (.*)$");
    static const QRegularExpression change("^(installed|upgraded|downgraded|removed|reinstalled) (\\S+) \\((.*)\\)$");
    QVariantList transactions;
    QString command;
    QString started;
    QVariantList packages;
    bool open = false;
    for (const QString &line : text.split('\n')) {
        const auto match = entry.match(line);
        if (!match.hasMatch())
            continue;
        const QString source = match.captured(2);
        const QString message = match.captured(3);
        if (source == "PACMAN" && message.startsWith("Running '")) {
            command = message.mid(9).chopped(message.endsWith('\'') ? 1 : 0);
            continue;
        }
        if (source != "ALPM")
            continue;
        if (message == "transaction started") {
            open = true;
            started = match.captured(1);
            packages.clear();
            continue;
        }
        if (message == "transaction completed" || message == "transaction failed" || message == "transaction interrupted") {
            if (open && !packages.isEmpty()) {
                const QDateTime when = logTime(started);
                transactions.append(QVariantMap{
                    {"time", when.isValid() ? when.toSecsSinceEpoch() : 0},
                    {"stamp", started},
                    {"command", command},
                    {"completed", message == "transaction completed"},
                    {"packages", packages}});
            }
            open = false;
            packages.clear();
            continue;
        }
        const auto what = change.match(message);
        if (what.hasMatch()) {
            const QString versions = what.captured(3);
            const qsizetype arrow = versions.indexOf(" -> ");
            QVariantMap package{{"name", what.captured(2)}, {"action", what.captured(1)}};
            if (arrow >= 0) {
                package["from"] = versions.left(arrow);
                package["to"] = versions.mid(arrow + 4);
            } else {
                package["to"] = versions;
            }
            if (!open) {
                // Very old logs have no transaction lines: each change is its own.
                const QDateTime when = logTime(match.captured(1));
                transactions.append(QVariantMap{{"time", when.isValid() ? when.toSecsSinceEpoch() : 0},
                                                {"stamp", match.captured(1)}, {"command", QString()},
                                                {"completed", true}, {"packages", QVariantList{package}}});
            } else {
                packages.append(package);
            }
        }
    }
    QVariantList newest;
    for (qsizetype i = transactions.size() - 1; i >= 0 && (limit <= 0 || newest.size() < limit); --i)
        newest.append(transactions[i]);
    return newest;
}

QVariantMap pacmanOwners(const QString &text) {
    static const QRegularExpression owned("^(.*) is owned by (\\S+) (\\S+)$");
    QVariantMap out;
    for (const QString &line : text.split('\n')) {
        const auto match = owned.match(line.trimmed());
        if (match.hasMatch() && !out.contains(match.captured(1)))
            out[match.captured(1)] = match.captured(2);
    }
    return out;
}

QVariantMap pacmanInfo(const QString &text) {
    QVariantMap out;
    QVariantMap current;
    QString lastKey;
    auto flush = [&] {
        const QString name = current.value("Name").toString();
        if (!name.isEmpty()) {
            const QDateTime installed = QDateTime::fromString(current.value("Install Date").toString().simplified(),
                                                              "ddd MMM d HH:mm:ss yyyy");
            out[name] = QVariantMap{
                {"version", current.value("Version")},
                {"description", current.value("Description")},
                {"url", current.value("URL").toString() == "None" ? QString() : current.value("URL")},
                {"size", sizeInBytes(current.value("Installed Size").toString())},
                {"installed", installed.isValid() ? installed.toSecsSinceEpoch() : 0},
                {"explicit", current.value("Install Reason").toString().startsWith("Explicitly")}};
        }
        current.clear();
        lastKey.clear();
    };
    for (const QString &line : text.split('\n')) {
        if (line.trimmed().isEmpty()) {
            flush();
            continue;
        }
        const qsizetype colon = line.indexOf(" : ");
        if (colon > 0 && !line.at(0).isSpace()) {
            lastKey = line.left(colon).trimmed();
            current[lastKey] = line.mid(colon + 3).trimmed();
        } else if (!lastKey.isEmpty()) {
            current[lastKey] = current[lastKey].toString() + " " + line.trimmed();
        }
    }
    flush();
    return out;
}

QVariantList checkupdates(const QString &text) {
    static const QRegularExpression update("^(\\S+) (\\S+) -> (\\S+)");
    QVariantList out;
    for (const QString &line : text.split('\n')) {
        const auto match = update.match(line.trimmed());
        if (match.hasMatch())
            out.append(QVariantMap{{"name", match.captured(1)}, {"from", match.captured(2)}, {"to", match.captured(3)}});
    }
    return out;
}

QVariantList sockets(const QString &text) {
    static const QRegularExpression process("\\(\\(\"([^\"]*)\",pid=(\\d+)");
    QVariantList out;
    QStringList seen;
    for (const QString &line : text.split('\n')) {
        const QStringList fields = line.simplified().split(' ');
        if (fields.size() < 6)
            continue;
        const QString protocol = fields[0];
        if (protocol != "tcp" && protocol != "udp")
            continue;
        if (protocol == "tcp" && fields[1] != "LISTEN")
            continue;
        const QString local = fields[4];
        const qsizetype colon = local.lastIndexOf(':');
        if (colon < 0)
            continue;
        QString address = local.left(colon);
        const int port = local.mid(colon + 1).toInt();
        if (address.startsWith('[') && address.endsWith(']'))
            address = address.mid(1, address.size() - 2);
        const qsizetype percent = address.indexOf('%');
        if (percent >= 0)
            address = address.left(percent);
        const auto who = process.match(line);
        const QString name = who.hasMatch() ? who.captured(1) : QString();
        const int pid = who.hasMatch() ? who.captured(2).toInt() : 0;
        QString scope = "some";
        if (address.startsWith("127.") || address == "::1")
            scope = "local";
        else if (address == "0.0.0.0" || address == "::" || address == "*" || address.startsWith("224.")
                 || address.startsWith("ff0", Qt::CaseInsensitive))
            scope = "all";
        const QString key = protocol + "|" + address + "|" + QString::number(port) + "|" + name;
        if (seen.contains(key))
            continue;
        seen.append(key);
        out.append(QVariantMap{{"protocol", protocol}, {"address", address}, {"port", port},
                               {"process", name}, {"pid", pid}, {"scope", scope}});
    }
    return out;
}

QVariantList ufwRules(const QString &text, bool v6) {
    QVariantList out;
    for (const QString &line : text.split('\n')) {
        if (!line.startsWith("### tuple ### "))
            continue;
        QString body = line.mid(14).trimmed();
        QString comment;
        const qsizetype at = body.indexOf(" comment=");
        if (at >= 0) {
            comment = hexDecode(body.mid(at + 9).trimmed());
            body = body.left(at);
        }
        const QStringList f = body.split(' ', Qt::SkipEmptyParts);
        if (f.size() < 7)
            continue;
        // action proto dport dst sport src [dapp sapp] direction[_interface]
        const QString direction = f.last();
        const qsizetype underscore = direction.indexOf('_');
        QString app;
        if (f.size() >= 9 && f[6] != "-")
            app = QString(f[6]).replace("%20", " ");
        const QString any = v6 ? "::/0" : "0.0.0.0/0";
        out.append(QVariantMap{
            {"action", f[0]}, {"protocol", f[1] == "any" ? QString() : f[1]},
            {"port", f[2] == "any" ? QString() : f[2]}, {"to", f[3] == any ? QString() : f[3]},
            {"from", f[5] == any ? QString() : f[5]}, {"app", app},
            {"direction", underscore >= 0 ? direction.left(underscore) : direction},
            {"interface", underscore >= 0 ? direction.mid(underscore + 1) : QString()},
            {"comment", comment}, {"v6", v6}});
    }
    return out;
}

QString stripJsonComments(const QString &jsonc) {
    QString out;
    out.reserve(jsonc.size());
    bool inString = false;
    for (qsizetype i = 0; i < jsonc.size(); ++i) {
        const QChar c = jsonc.at(i);
        if (inString) {
            out += c;
            if (c == '\\' && i + 1 < jsonc.size())
                out += jsonc.at(++i);
            else if (c == '"')
                inString = false;
            continue;
        }
        if (c == '"') {
            inString = true;
            out += c;
        } else if (c == '/' && i + 1 < jsonc.size() && jsonc.at(i + 1) == '/') {
            while (i < jsonc.size() && jsonc.at(i) != '\n')
                ++i;
            out += '\n';
        } else if (c == '/' && i + 1 < jsonc.size() && jsonc.at(i + 1) == '*') {
            i += 2;
            while (i + 1 < jsonc.size() && !(jsonc.at(i) == '*' && jsonc.at(i + 1) == '/'))
                ++i;
            ++i;
        } else if (c == ',') {
            // A trailing comma before } or ] goes.
            qsizetype j = i + 1;
            while (j < jsonc.size() && jsonc.at(j).isSpace())
                ++j;
            bool comment = j + 1 < jsonc.size() && jsonc.at(j) == '/' && jsonc.at(j + 1) == '/';
            while (comment) {
                while (j < jsonc.size() && jsonc.at(j) != '\n')
                    ++j;
                while (j < jsonc.size() && jsonc.at(j).isSpace())
                    ++j;
                comment = j + 1 < jsonc.size() && jsonc.at(j) == '/' && jsonc.at(j + 1) == '/';
            }
            if (j < jsonc.size() && (jsonc.at(j) == '}' || jsonc.at(j) == ']'))
                continue;
            out += c;
        } else {
            out += c;
        }
    }
    return out;
}

QVariantList menuInstallers(const QString &jsonc) {
    const QJsonObject menu = QJsonDocument::fromJson(stripJsonComments(jsonc).toUtf8()).object();
    // Software only: themes, fonts and the package picker are elsewhere.
    const QStringList groups = {"install.ai", "install.cli", "install.service", "install.editor", "install.browser",
                                "install.terminal", "install.gaming", "install.development"};
    QVariantList out;
    for (auto it = menu.begin(); it != menu.end(); ++it) {
        const QString key = it.key();
        const QJsonObject item = it.value().toObject();
        if (!item.contains("action"))
            continue;
        const qsizetype dot = key.lastIndexOf('.');
        const QString group = key.left(dot);
        if (!std::any_of(groups.begin(), groups.end(), [&](const QString &g) { return group == g || group.startsWith(g + "."); }))
            continue;
        // The group's name, and its parent's when it is nested (AI, then Desktop).
        QStringList path;
        for (QString g = group; g.count('.') >= 1; g = g.left(g.lastIndexOf('.')))
            path.prepend(menu.value(g).toObject().value("label").toString());
        const QJsonObject remover = menu.value("remove." + key.mid(8)).toObject();
        out.append(QVariantMap{
            {"key", key.mid(8)}, {"group", group.mid(8)}, {"groupLabel", path.join(" · ")},
            {"label", item.value("label").toString()}, {"description", item.value("description").toString()},
            {"action", item.value("action").toString()},
            {"installed", item.value("disabled").toString().isEmpty() ? remover.value("when").toString()
                                                                       : item.value("disabled").toString()},
            {"when", item.value("when").toString()},
            {"remove", remover.value("action").toString()}});
    }
    return out;
}

}
