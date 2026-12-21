#include "shortcuts.h"

#include "desktopentry.h"
#include "fileactions.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QPointer>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUrl>
#include <QWindow>

namespace {

QString expandHome(const QString &path) {
    return path == "~" || path.startsWith("~/") ? QDir::homePath() + path.mid(1) : path;
}

// Executable, and really a program: on some drives every file is executable.
bool isProgram(const QFileInfo &info) {
    QFile file(info.filePath());
    if (!info.isFile() || !info.isExecutable() || !file.open(QIODevice::ReadOnly))
        return false;
    const QByteArray start = file.read(4);
    return start.startsWith("\x7f" "ELF") || start.startsWith("#!");
}

// A program by its path or its name, as a command names it; "" if there's none.
QString findProgram(const QString &word) {
    const QString path = expandHome(word);
    if (path.contains('/'))
        return path.startsWith('/') && QFileInfo(path).isFile() && QFileInfo(path).isExecutable() ? path : QString();
    return QStandardPaths::findExecutable(path);
}

// A word of Exec=: quoted when it has to be, so the rest can be read.
QString execWord(const QString &word) {
    static const QRegularExpression plain("^[A-Za-z0-9_./:@+,-]+$");
    return plain.match(word).hasMatch() ? word : FileActions::execQuote(word);
}

}  // namespace

Shortcuts::Shortcuts(FileActions *actions) : QObject(actions), m_actions(actions) {}

Shortcuts::Item Shortcuts::parse(const QString &typed) {
    Item item;
    QString text = typed.trimmed();
    if (text.isEmpty())
        return item;
    if (DesktopEntry::clean(text) != text) {
        item.hint = tr("The location can't have line breaks or other hidden characters in it.");
        return item;
    }
    // As Copy as path writes it: "/home/me/a file.txt".
    if (text.size() > 2 && (text[0] == '"' || text[0] == '\'') && text.indexOf(text[0], 1) == text.size() - 1)
        text = text.mid(1, text.size() - 2);
    if (const QString url = DesktopEntry::webAddress(text); !url.isEmpty()) {
        item.kind = "web";
        item.url = url;
        return item;
    }
    if (text.startsWith("file:", Qt::CaseInsensitive))
        text = QUrl(text).toLocalFile();
    else if (static const QRegularExpression address("^[A-Za-z][A-Za-z0-9+.-]*:(//|[^/\\\\ ]*$)"); address.match(text).hasMatch()) {
        item.hint = tr("Only web addresses that start with http:// or https:// can be shortcuts.");
        return item;
    }
    const QString path = expandHome(text);
    if (path.startsWith('/')) {
        const QFileInfo info(path);
        if (info.exists()) {
            item.path = QDir::cleanPath(path);
            item.kind = info.isDir() ? "folder" : isProgram(info) ? "program" : "file";
            if (item.kind == "program")
                item.words = QStringList{item.path};
            return item;
        }
    }
    bool ok = false;
    const QStringList words = DesktopEntry::split(typed.trimmed(), &ok);
    if (!ok) {
        item.hint = tr("A quotation mark is missing.");
        return item;
    }
    const QString program = words.isEmpty() ? QString() : findProgram(words.first());
    if (program.isEmpty()) {
        item.hint = tr("Can't find '%1'. Check the spelling, or use Browse.").arg(words.isEmpty() || path.startsWith('/') ? text : words.first());
        return item;
    }
    item.kind = "program";
    item.words = words;
    // By name as it was typed: an update may move it.
    item.words.first() = expandHome(words.first());
    return item;
}

QVariantMap Shortcuts::check(const QString &typed) const {
    const Item item = parse(typed);
    return {{"kind", item.kind}, {"hint", item.hint}};
}

Shortcuts::Known Shortcuts::known(const QStringList &words) const {
    if (words.isEmpty())
        return {};
    const QString program = QFileInfo(findProgram(words.first())).canonicalFilePath();
    const QString name = QFileInfo(words.first()).fileName();
    Known best;
    int bestRank = 0, others = 0, matches = 0, terminals = 0;
    QStringList seen;
    for (const QString &dir : m_actions->m_tools.applicationDirs) {
        for (const QFileInfo &info : QDir(dir).entryInfoList({"*.desktop"}, QDir::Files, QDir::Name)) {
            if (seen.contains(info.fileName()) || info.fileName().startsWith("windows-like-pin-"))
                continue;
            seen << info.fileName();
            const DesktopEntry e = DesktopEntry::read(info.filePath());
            QStringList run = e.words();
            // env NAME=value program …
            if (!run.isEmpty() && QFileInfo(run.first()).fileName() == "env") {
                run.removeFirst();
                while (!run.isEmpty() && run.first().contains('='))
                    run.removeFirst();
            }
            if (!e.isApplication() || run.isEmpty())
                continue;
            if (QFileInfo(run.first()).fileName() != name
                && (program.isEmpty() || QFileInfo(findProgram(run.first())).canonicalFilePath() != program))
                continue;
            // The very command, then the program alone, then the only one that
            // runs it at all (a launcher of web apps runs many).
            ++matches;
            terminals += e.terminal ? 1 : 0;
            const int rank = (run.mid(1) == words.mid(1) ? 6 : run.size() == 1 ? 4 : 2) - (e.hidden ? 1 : 0);
            if (rank <= 2)
                ++others;
            if (rank > bestRank) {
                bestRank = rank;
                best = {DesktopEntry::clean(e.name), e.icon, e.terminal};
            }
        }
    }
    if (bestRank <= 2 && others != 1)
        best = Known{{}, {}, matches > 0 && terminals == matches};
    best.entries = matches;
    return best;
}

QString Shortcuts::suggest(const QString &typed) const {
    const Item item = parse(typed);
    QString name;
    if (item.kind == "web") {
        name = QUrl(item.url).host();
        if (name.startsWith("www."))
            name = name.mid(4);
    } else if (item.kind == "program") {
        name = known(item.words).name;
        if (name.isEmpty())
            name = QFileInfo(item.words.first()).fileName();
    } else if (!item.kind.isEmpty()) {
        // The Name of an app's own entry, not its file's.
        const DesktopEntry::Shown shown = DesktopEntry::shown(QFileInfo(item.path));
        name = shown.label.isEmpty() ? QFileInfo(item.path).fileName() : shown.label;
    }
    name = cleanName(name);
    return name.isEmpty() ? tr("New Shortcut") : name;
}

QString Shortcuts::cleanName(const QString &name) const {
    QString out = DesktopEntry::clean(QString(name).replace(QRegularExpression("[\\r\\n\\t]+"), " ")).replace('/', '-').trimmed();
    // A dot at the start would hide it.
    while (out.startsWith('.'))
        out = out.mid(1).trimmed();
    // Room for " (12).desktop" within the 255 bytes a file's name can have.
    while (out.toUtf8().size() > 200) {
        out.chop(1);
        if (!out.isEmpty() && out.back().isHighSurrogate())
            out.chop(1);
    }
    return out.trimmed();
}

QString Shortcuts::create(const QString &folder, const QString &typed, const QString &name) {
    m_lastError.clear();
    const Item item = parse(typed);
    QString stem = cleanName(name);
    if (item.kind.isEmpty() || stem.isEmpty()) {
        m_lastError = item.kind.isEmpty() && !item.hint.isEmpty() ? item.hint : tr("A shortcut needs a location and a name.");
        return {};
    }
    const QString failed = tr("The shortcut couldn't be made here.")
                           + (QFileInfo(folder).isWritable() ? QString() : " " + tr("You don't have permission to change this folder."));

    if (item.kind == "file" || item.kind == "folder") {
        // The link keeps the file's extension, which says what opens it.
        const QFileInfo info(item.path);
        const QString suffix = item.kind == "folder" || info.suffix().isEmpty() || info.completeBaseName().isEmpty() ? QString() : "." + info.suffix();
        if (!suffix.isEmpty() && stem.endsWith(suffix, Qt::CaseInsensitive) && stem.size() > suffix.size())
            stem.chop(suffix.size());
        // (Again, should the name be taken in between: a link never replaces.)
        for (int tries = 0; tries < 5; ++tries) {
            const QString link = m_actions->uniquePath(folder, stem, suffix);
            if (QFile::link(item.path, link))
                return link;
        }
        m_lastError = failed;
        return {};
    }

    QString what;
    if (item.kind == "web") {
        what = "Type=Link\n" + DesktopEntry::line("URL", item.url) + DesktopEntry::line("Icon", "text-html");
    } else {
        const Known app = known(item.words);
        QStringList exec;
        for (const QString &word : item.words)
            exec << execWord(word);
        what = "Type=Application\n" + DesktopEntry::line("Exec", exec.join(' '))
               + DesktopEntry::line("Icon", app.icon.isEmpty() ? QString("application-x-executable") : app.icon)
               + (app.terminal ? "Terminal=true\n" : "");
    }
    for (int tries = 0; tries < 5; ++tries) {
        const QString path = m_actions->uniquePath(folder, stem, ".desktop");
        QFile file(path);
        if (!file.open(QIODevice::WriteOnly | QIODevice::NewOnly))
            continue;
        const QByteArray text = ("[Desktop Entry]\nVersion=1.0\n" + DesktopEntry::line("Name", QFileInfo(path).completeBaseName()) + what).toUtf8();
        const bool ok = file.write(text) == text.size() && file.flush()
                        && file.setPermissions(file.permissions() | QFile::ExeOwner | QFile::ExeUser);
        file.close();
        if (ok)
            return path;
        file.remove();
        break;
    }
    m_lastError = failed;
    return {};
}

// ---------- Opening ----------

QString Shortcuts::start(const QString &path) {
    const QString gio = m_actions->m_tools.dryRun ? QString("gio") : QStandardPaths::findExecutable("gio");
    return m_actions->launch(gio, {"launch", path}) ? QString() : tr("Couldn't open %1.").arg(QFileInfo(path).fileName());
}

QVariantMap Shortcuts::open(const QString &path) {
    const QFileInfo info(path);
    if (!DesktopEntry::isEntry(info))
        return {{"handled", false}};
    const DesktopEntry e = DesktopEntry::read(path);
    if (e.valid && e.type == "Link") {
        const QString url = DesktopEntry::webAddress(e.url);
        if (url.isEmpty())
            return {{"handled", true}, {"error", tr("%1 isn't a web address, so this shortcut can't be opened.").arg(e.target())}};
        const QString opener = m_actions->m_tools.dryRun ? QString("xdg-open") : QStandardPaths::findExecutable("xdg-open");
        const bool ok = m_actions->launch(opener, {url});
        return {{"handled", true}, {"error", ok ? QString() : tr("Couldn't open %1.").arg(info.fileName())}};
    }
    if (!e.isApplication())
        return {{"handled", false}};
    if (!DesktopEntry::isTrusted(info))
        return {{"handled", true}, {"ask", true}, {"command", e.target()}};
    return {{"handled", true}, {"error", start(info.absoluteFilePath())}};
}

QString Shortcuts::allow(const QString &path, const QString &command) {
    const DesktopEntry e = DesktopEntry::read(path);
    if (!e.isApplication() || e.target() != command)
        return tr("%1 has changed since. Open it again to see what it starts now.").arg(QFileInfo(path).fileName());
    if (!QFile::setPermissions(path, QFile::permissions(path) | QFile::ExeOwner | QFile::ExeUser))
        return tr("%1 couldn't be allowed to launch: you can't change its permissions.").arg(QFileInfo(path).fileName());
    return start(QFileInfo(path).absoluteFilePath());
}

// ---------- Renaming ----------

QVariantMap Shortcuts::rename(const QString &path, const QString &name) {
    const QFileInfo info(path);
    const QString label = DesktopEntry::shown(info).label;
    if (label.isEmpty() || info.isSymLink())
        return {{"handled", false}};
    const auto result = [](const QString &error, const QString &at) {
        return QVariantMap{{"handled", true}, {"error", error}, {"path", at}};
    };
    const QString wanted = cleanName(name);
    if (wanted.isEmpty())
        return result(tr("A name can't be empty."), path);
    if (wanted == label)
        return result({}, path);
    // Its file goes by the same name, as Windows' do; an installed app's stays,
    // as that is what the app is known by.
    const QString target = DesktopEntry::isInstalled(info) ? path : info.absolutePath() + "/" + wanted + ".desktop";
    if (target != path && (QFileInfo::exists(target) || QFileInfo(target).isSymLink()))
        return result(tr("There is already something called %1 here.").arg(wanted), path);

    QFile in(path);
    QSaveFile out(path);
    if (!in.open(QIODevice::ReadOnly) || !out.open(QIODevice::WriteOnly))
        return result(tr("Couldn't rename %1: %2").arg(label, out.errorString()), path);
    bool inEntry = false, named = false;
    while (!in.atEnd()) {
        const QByteArray line = in.readLine();
        const QByteArray text = line.trimmed();
        if (text.startsWith('['))
            inEntry = text == "[Desktop Entry]";
        // Its names in other languages go too, or one of them would still show.
        const QByteArray key = text.left(text.indexOf('=')).trimmed();
        if (inEntry && text.contains('=') && (key == "Name" || key.startsWith("Name[")))
            continue;
        out.write(line);
        if (inEntry && !named && text.startsWith('[')) {
            if (!line.endsWith('\n'))
                out.write("\n");
            out.write(DesktopEntry::line("Name", wanted).toUtf8());
            named = true;
        }
    }
    in.close();
    if (!out.commit())
        return result(tr("Couldn't rename %1: %2").arg(label, out.errorString()), path);
    if (target != path && !QFile::rename(path, target))
        return result({}, path); // its Name is what shows
    return result({}, target);
}

// ---------- Browse ----------

void Shortcuts::setBrowser(Browser browser) {
    m_browser = std::move(browser);
    emit canBrowseChanged();
}

void Shortcuts::browse(QWindow *over, const QString &folder, const QJSValue &done) {
    if (!m_browser)
        return;
    QPointer<Shortcuts> self(this);
    QJSValue call = done;
    // folders: a folder selected can be chosen itself, not only gone into.
    m_browser(over, {{"mode", "open"}, {"title", tr("Browse for a file, folder or program")}, {"acceptLabel", tr("OK")}, {"folders", true},
                     {"modal", true}, {"multiple", false}, {"directory", false}, {"filters", QVariantList()}, {"currentFilter", -1},
                     {"choices", QVariantList()}, {"currentName", QString()}, {"currentFolder", folder}, {"currentFile", QString()},
                     {"files", QStringList()}},
              [self, call](const QString &path) mutable {
                  if (self && call.isCallable())
                      call.call({path});
              });
}
