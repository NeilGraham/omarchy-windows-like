#pragma once

#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

// What the Apps, Accounts, Privacy & security and Updates pages read from
// text: desktop entries, Hyprland's autostart.lua, pacman's log and its
// answers, ss, ufw's rules, Omarchy's menu. Plain functions on strings, so
// they can be tested without the files they come from.
namespace AppsParse {

// The [Desktop Entry] group of a .desktop file: key -> value, with the
// localized Name/GenericName/Comment for `locale` ("de_DE") put in place of
// the plain one when there is one.
QVariantMap desktopEntry(const QString &text, const QString &locale = QString());

// What kind of launcher an Exec line makes: "webapp" (omarchy-launch-webapp),
// "tui" (a terminal running a program, as omarchy tui install writes),
// "windows" (a Windows program, through omarchy-windows-like), else "app".
// The same tests omarchy-remove-launcher-entry makes.
QString launcherKind(const QString &exec);

// The URL a web app's Exec opens, "" when there is none.
QString webappUrl(const QString &exec);

// Sets or clears Hidden=true in the [Desktop Entry] group, everything else
// left as it was. A file with no such group gets one.
QString setDesktopHidden(const QString &text, bool hidden);

// What ~/.config/hypr/autostart.lua starts: each o.launch_on_start("…")
// line, on, and each one Settings turned off (kept as a comment with
// offMarker before it), off. [{ line, command, enabled }]; line is 0-based.
// Other lines (comments, other Lua) are left alone and not listed.
extern const char *const offMarker;
QVariantList launchOnStart(const QString &text);
// The file with that line turned on or off; "" when the line isn't one
// launchOnStart lists.
QString setLaunchOnStart(const QString &text, int line, bool enabled);

// pacman.log, newest first: [{ time, command, packages: [{ name, action,
// from, to }] }], one per transaction that changed something, at most
// `limit` of them.
QVariantList pacmanLog(const QString &text, int limit);

// "LC_ALL=C pacman -Qo <files>": file -> package name.
QVariantMap pacmanOwners(const QString &text);
// "LC_ALL=C pacman -Qi <packages>": name -> { version, description, url,
// size (bytes), installed (seconds since 1970), explicit }.
QVariantMap pacmanInfo(const QString &text);
// "checkupdates": [{ name, from, to }].
QVariantList checkupdates(const QString &text);

// "ss -tulpnH": [{ protocol, address, port, process, pid, scope }], one per
// listening socket (a process listening on many is listed once per port).
// scope: "local" (this computer only), "all" (every network), or "some"
// (one address of this computer's).
QVariantList sockets(const QString &text);

// ufw's /etc/ufw/user.rules and user6.rules: [{ action, protocol, port,
// from, to, interface, comment, v6 }].
QVariantList ufwRules(const QString &text, bool v6);

// Omarchy's menu (omarchy-menu.jsonc): what it offers to install, each with
// the remover beside it: [{ key, group, label, description, action,
// installed (shell test), when (shell test), remove (action) }].
QVariantList menuInstallers(const QString &jsonc);
// The menu's JSON with its // comments taken out.
QString stripJsonComments(const QString &jsonc);

}
