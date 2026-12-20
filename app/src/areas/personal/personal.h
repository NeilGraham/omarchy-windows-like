#pragma once

#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariant>

// What the Personalization and Accessibility pages read from the files Omarchy
// keeps, rather than a command's output: the themes with their previews and
// palettes, the current theme's backgrounds, the icon sets, the cursor themes,
// and the pointer size Settings writes into Hyprland's config. Everything is
// read the way Omarchy's own scripts read it (omarchy-theme-switcher,
// omarchy-theme-bg-next, omarchy-icons-switcher), so the pages show what those
// would. Changes go through Omarchy's commands, from QML; the one file written
// here is the pointer's block in ~/.config/hypr/looknfeel.lua.
//
// The home and Omarchy's directory are given, so tests can use a made-up one.
class Personal : public QObject {
    Q_OBJECT

public:
    explicit Personal(const QString &home = {}, const QString &omarchyPath = {}, QObject *parent = nullptr);

    // Themes. `slugs` is what `omarchy theme list --folders` printed (it
    // leaves out themes made for other hardware). Each is
    // { id, name, preview, user, git, light, background, accent }.
    Q_INVOKABLE QVariantList describeThemes(const QStringList &slugs) const;
    // The same themes, the ones used most first: by how long each has been on
    // (theme-usage.json, kept by the shell plugin), then the ones used before
    // that was kept (Omarchy remembers a background for each), then a few to
    // recommend, then the rest in their order.
    Q_INVOKABLE QStringList favoriteThemes(const QStringList &ids) const;
    // The theme in use, by its folder name ("tokyo-night"); "" when unknown.
    Q_INVOKABLE QString currentTheme() const;
    // The user's own themes in ~/.config/omarchy/themes: { id, name, git, overlay }
    // (overlay: a stock theme of that name exists, so removing it brings that back).
    Q_INVOKABLE QVariantList userThemes() const;
    // The current theme's colors.toml, in its order: [{ key, color }].
    Q_INVOKABLE QVariantList palette() const;
    Q_INVOKABLE bool currentThemeLight() const;

    // The current theme's backgrounds and the user's for it, in the order
    // `omarchy theme bg next` cycles them: [{ path, name, video, user }].
    Q_INVOKABLE QVariantList backgrounds() const;
    // The file the background link points at, resolved; "" when none.
    Q_INVOKABLE QString currentBackground() const;
    Q_INVOKABLE QString userBackgroundsFolder() const;
    // Whether any of the current theme's backgrounds has an intro clip.
    Q_INVOKABLE bool hasIntros() const;

    // Icon sets, by the ids `omarchy icons list` gives (lowercased, dashed):
    // { id, name, preview, user, git }.
    Q_INVOKABLE QVariantList describeIconSets(const QStringList &ids) const;
    Q_INVOKABLE QString currentIconSet() const;

    // Cursor themes installed where X cursors are looked for: [{ id, name }].
    Q_INVOKABLE QVariantList cursorThemes() const;
    // { size, theme, saved }: what Settings saved in looknfeel.lua, else
    // what the session started with (XCURSOR_SIZE / XCURSOR_THEME, 24 and "").
    Q_INVOKABLE QVariantMap pointer() const;
    // Writes the pointer's size (and theme, unless "") into its marked block
    // in ~/.config/hypr/looknfeel.lua, backing the file up first. Hyprland
    // reads it at its next reload and login; the page sets it live as well.
    Q_INVOKABLE bool savePointer(int size, const QString &theme);
    // Takes the block out again, back to Omarchy's own (24, the default theme).
    Q_INVOKABLE bool clearPointer();
    Q_INVOKABLE QString looknfeelPath() const;

    // Seconds before the screensaver and the lock: shell.json, else Omarchy's default.
    Q_INVOKABLE QVariantMap idle() const;

    // "tokyo-night" -> "Tokyo Night", as omarchy-theme-list prints it.
    static QString displayName(const QString &slug);
    Q_INVOKABLE QString nameOf(const QString &slug) const { return displayName(slug); }
    // colors.toml's key = "value" lines, in order.
    static QVariantList parseColors(const QString &toml);
    // What lies between "-- BEGIN <name>" and "-- END <name>"; "" when there's no block.
    static QString blockBody(const QString &text, const QString &name);
    // The text with the block's body replaced (added at the end when it isn't
    // there; taken out when `body` is empty). Everything else stays byte for byte.
    static QString withBlock(const QString &text, const QString &name, const QString &body);
    // The pointer block's lines for a size and theme.
    static QString pointerBlock(int size, const QString &theme);
    // A theme folder's preview, as omarchy-theme-switcher finds one: preview.*,
    // else the first of its backgrounds.
    static QString findPreview(const QString &themeDir);

private:
    QString state(const QString &relative) const;
    bool writeLooknfeel(const QString &pointerBody);
    QString m_home;
    QString m_omarchy;
};
