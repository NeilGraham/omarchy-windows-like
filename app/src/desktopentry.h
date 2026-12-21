#pragma once

#include <QFileInfo>
#include <QString>
#include <QStringList>

// A .desktop file, which is what a shortcut to a program or a web address is
// here (a shortcut to a file or a folder is a link): read, told whether it may
// start its program without asking, and written so that nothing typed can add
// a line of its own to it.
struct DesktopEntry {
    bool valid = false;
    QString type, name, icon, url;
    // As it stands in the file, its escapes undone: words quoted, %U and all.
    QString exec;
    bool terminal = false;
    bool hidden = false;

    static DesktopEntry read(const QString &path);

    bool isApplication() const { return valid && type == "Application" && !exec.isEmpty(); }
    // A web address only: what else a link may name isn't opened.
    bool isWeb() const { return valid && type == "Link" && !webAddress(url).isEmpty(); }
    // What it starts or opens, to show. What would be drawn as nothing, or turn
    // the text around, shows as a replacement character.
    QString target() const;
    // The command's words, without what stands for the files it is given (%U).
    QStringList words() const;

    // Whether a file is one, by its name: a real file, or a link to one.
    static bool isEntry(const QFileInfo &info);
    // Whether it starts without asking: made executable, or installed. One that
    // was downloaded is neither.
    static bool isTrusted(const QFileInfo &info);
    static bool isInstalled(const QFileInfo &info);

    // How a folder shows one that may be started: its Name and its own icon, or
    // a link to one by the link's name. Empty for the rest, which show as the
    // files they are: a name and an icon of their choosing could pass a
    // program off as a document.
    struct Shown {
        QString label, icon;
    };
    static Shown shown(const QFileInfo &info);

    // "Key=value\n": one line, whatever the value holds.
    static QString line(const QString &key, const QString &value);
    // Without line breaks, other control characters, and those that turn text around.
    static QString clean(const QString &text);
    // "firefox --new-window 'a b'" as its words; ok is false for a quote left open.
    static QStringList split(const QString &command, bool *ok = nullptr);
    // An http or https address as it goes in the file, or "" ("www.…" is https).
    static QString webAddress(const QString &typed);
};
