#include "desktopentry.h"

#include <QDir>
#include <QFile>
#include <QLocale>
#include <QStandardPaths>
#include <QUrl>

namespace {

// \s, \n, \t, \r and \\ of a value, as the desktop entry spec has them.
QString unescape(const QString &value) {
    QString out;
    for (qsizetype i = 0; i < value.size(); ++i) {
        if (value[i] != '\\' || i + 1 == value.size()) {
            out += value[i];
            continue;
        }
        const QChar next = value[++i];
        if (next == 's')
            out += ' ';
        else if (next == 'n')
            out += '\n';
        else if (next == 't')
            out += '\t';
        else if (next == 'r')
            out += '\r';
        else if (next == '\\')
            out += '\\';
        else
            out += QString('\\') + next;
    }
    return out;
}

// Characters that aren't seen but change what is.
bool unseen(QChar c) {
    const ushort u = c.unicode();
    return c.category() == QChar::Other_Control || u == 0x2028 || u == 0x2029 || (u >= 0x200b && u <= 0x200f)
           || (u >= 0x202a && u <= 0x202e) || (u >= 0x2060 && u <= 0x2069) || u == 0xfeff;
}

} // namespace

DesktopEntry DesktopEntry::read(const QString &path) {
    DesktopEntry e;
    QFile file(path);
    // (Never a pipe, which would be waited on, nor anything far too big.)
    if (!QFileInfo(path).isFile() || QFileInfo(path).size() > 512 * 1024 || !file.open(QIODevice::ReadOnly))
        return e;
    const QString locale = QLocale().name();
    const QStringList names{"Name", "Name[" + locale.section('_', 0, 0) + "]", "Name[" + locale + "]"};
    int nameFrom = -1;
    bool inEntry = false;
    while (!file.atEnd()) {
        const QString line = QString::fromUtf8(file.readLine()).trimmed();
        if (line.startsWith('[')) {
            inEntry = line == "[Desktop Entry]";
            e.valid = e.valid || inEntry;
            continue;
        }
        const qsizetype eq = line.indexOf('=');
        if (!inEntry || eq < 0 || line.startsWith('#'))
            continue;
        const QString key = line.left(eq).trimmed(), value = unescape(line.mid(eq + 1).trimmed());
        if (const int from = int(names.indexOf(key)); from >= 0 && from >= nameFrom) {
            e.name = value;
            nameFrom = from;
        } else if (key == "Type") {
            e.type = value;
        } else if (key == "Icon") {
            e.icon = value;
        } else if (key == "Exec") {
            e.exec = value;
        } else if (key == "URL") {
            e.url = value;
        } else if (key == "Terminal") {
            e.terminal = value == "true";
        } else if (key == "NoDisplay" || key == "Hidden") {
            e.hidden = e.hidden || value == "true";
        }
    }
    // One that says what to run but not what it is, is run by some all the same.
    if (e.type.isEmpty() && !e.exec.isEmpty())
        e.type = "Application";
    return e;
}

QString DesktopEntry::target() const {
    QString out = type == "Link" ? url : exec;
    for (QChar &c : out)
        if (unseen(c))
            c = QChar(QChar::ReplacementCharacter);
    return out;
}

QStringList DesktopEntry::words() const {
    QStringList out;
    for (const QString &word : split(exec))
        if (!(word.size() == 2 && word[0] == '%' && word[1] != '%'))
            out << QString(word).replace("%%", "%");
    return out;
}

bool DesktopEntry::isEntry(const QFileInfo &info) {
    return info.fileName().endsWith(".desktop") && info.isFile();
}

bool DesktopEntry::isInstalled(const QFileInfo &info) {
    const QStringList places{info.absolutePath(), QFileInfo(info.canonicalFilePath()).absolutePath()};
    for (const QString &dir : QStandardPaths::standardLocations(QStandardPaths::ApplicationsLocation))
        for (const QString &place : places)
            if (place == QDir::cleanPath(dir) || place.startsWith(QDir::cleanPath(dir) + "/"))
                return true;
    return false;
}

bool DesktopEntry::isTrusted(const QFileInfo &info) {
    return info.isExecutable() || isInstalled(info);
}

DesktopEntry::Shown DesktopEntry::shown(const QFileInfo &info) {
    if (!isEntry(info))
        return {};
    const DesktopEntry e = read(info.absoluteFilePath());
    const bool web = e.isWeb();
    if (!web && !(e.isApplication() && isTrusted(info)))
        return {};
    // A link is called what it is called: renaming it doesn't rename the app.
    const QString label = info.isSymLink() ? info.completeBaseName() : clean(e.name).left(200);
    if (label.isEmpty())
        return {};
    return {label, !e.icon.isEmpty() ? e.icon : web ? QString("text-html") : QString("application-x-executable")};
}

QString DesktopEntry::line(const QString &key, const QString &value) {
    QString one = clean(value);
    one.replace("\\", "\\\\");
    if (one.startsWith(' '))
        one.replace(0, 1, "\\s");
    return key + "=" + one + "\n";
}

QString DesktopEntry::clean(const QString &text) {
    QString out;
    for (const QChar c : text)
        if (!unseen(c))
            out += c;
    return out;
}

QStringList DesktopEntry::split(const QString &command, bool *ok) {
    QStringList out;
    QString word;
    bool inWord = false;
    QChar quote;
    for (qsizetype i = 0; i < command.size(); ++i) {
        const QChar c = command[i];
        if (c == '\\' && quote != '\'' && i + 1 < command.size()
            && (quote.isNull() || QStringLiteral("\"\\$\x60").contains(command[i + 1]))) {
            word += command[++i];
            inWord = true;
        } else if (!quote.isNull()) {
            if (c == quote)
                quote = QChar();
            else
                word += c;
        } else if (c == '"' || c == '\'') {
            quote = c;
            inWord = true;
        } else if (c.isSpace()) {
            if (inWord)
                out << word;
            word.clear();
            inWord = false;
        } else {
            word += c;
            inWord = true;
        }
    }
    if (inWord)
        out << word;
    if (ok)
        *ok = quote.isNull();
    return out;
}

QString DesktopEntry::webAddress(const QString &typed) {
    QString text = typed.trimmed();
    for (const QChar c : text)
        if (unseen(c) || c.isSpace())
            return {};
    if (text.startsWith("www.", Qt::CaseInsensitive) && text.indexOf('.', 4) > 4)
        text.prepend("https://");
    const QUrl url(text, QUrl::TolerantMode);
    const QString scheme = url.scheme().toLower();
    if (!url.isValid() || (scheme != "http" && scheme != "https") || url.host().isEmpty())
        return {};
    return QString::fromLatin1(url.toEncoded());
}
