#include "runbox.h"

#include "fileactions.h"
#include "shortcuts.h"

#include <LayerShellQt/Window>
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QPointer>
#include <QQuickWindow>
#include <QSaveFile>
#include <QStandardPaths>
#include <QTimer>

namespace {

// Windows' names for its settings, and the page of ours that has them.
QString settingsPage(const QString &name) {
    static const QHash<QString, QString> pages{
        {"control", "home"}, {"ms-settings:", "home"}, {"appwiz.cpl", "apps/installed"}, {"optionalfeatures", "apps/optional"},
        {"ncpa.cpl", "network"}, {"firewall.cpl", "privacy/firewall"}, {"desk.cpl", "display"}, {"mmsys.cpl", "system/sound"},
        {"main.cpl", "devices/mouse"}, {"timedate.cpl", "time/datetime"}, {"intl.cpl", "time/language"}, {"powercfg.cpl", "system/power"},
        {"sysdm.cpl", "system/about"}, {"winver", "system/about"}, {"msinfo32", "system/about"}, {"dxdiag", "system/about"},
        {"devmgmt.msc", "devices"}, {"diskmgmt.msc", "system/storage"}, {"cleanmgr", "system/storage"}, {"msconfig", "apps/startup"},
        {"ms-settings:display", "display"}, {"ms-settings:sound", "system/sound"}, {"ms-settings:notifications", "system/notifications"},
        {"ms-settings:powersleep", "system/power"}, {"ms-settings:storagesense", "system/storage"},
        {"ms-settings:multitasking", "system/multitasking"}, {"ms-settings:clipboard", "system/clipboard"}, {"ms-settings:about", "system/about"},
        {"ms-settings:recovery", "system/recovery"}, {"ms-settings:bluetooth", "devices/bluetooth"}, {"ms-settings:printers", "devices/printers"},
        {"ms-settings:mousetouchpad", "devices/mouse"}, {"ms-settings:typing", "time/typing"}, {"ms-settings:network", "network"},
        {"ms-settings:network-status", "network"}, {"ms-settings:network-wifi", "network/wifi"}, {"ms-settings:network-ethernet", "network/ethernet"},
        {"ms-settings:network-vpn", "network/vpn"}, {"ms-settings:personalization", "personalization"},
        {"ms-settings:personalization-background", "personalization/background"}, {"ms-settings:colors", "personalization/colors"},
        {"ms-settings:themes", "personalization/themes"}, {"ms-settings:lockscreen", "personalization/lockscreen"},
        {"ms-settings:taskbar", "personalization/taskbar"}, {"ms-settings:personalization-start", "personalization/start"},
        {"ms-settings:appsfeatures", "apps/installed"}, {"ms-settings:defaultapps", "apps/defaults"}, {"ms-settings:startupapps", "apps/startup"},
        {"ms-settings:yourinfo", "accounts/info"}, {"ms-settings:signinoptions", "accounts/signin"}, {"ms-settings:dateandtime", "time/datetime"},
        {"ms-settings:regionlanguage", "time/language"}, {"ms-settings:privacy", "privacy"}, {"ms-settings:windowsupdate", "updates"}};
    // A page of Windows' that isn't here opens Settings itself.
    return pages.value(name, name.startsWith("ms-settings:") ? QString("home") : QString());
}

// Whether a program that has no entry of its own opens a window: its file
// names a library that does. One that doesn't is run in a terminal.
bool drawsWindows(const QString &program) {
    QFile file(QStandardPaths::findExecutable(program));
    if (!file.open(QIODevice::ReadOnly) || file.size() > 64 * 1024 * 1024 || file.peek(4) != QByteArray("\x7f" "ELF"))
        return false;
    const QByteArray all = file.readAll();
    for (const char *library : {"libwayland-client.so", "libX11.so", "libxcb.so", "libgtk-", "libQt6Gui.so", "libQt5Gui.so", "libSDL"})
        if (all.contains(library))
            return true;
    return false;
}

}  // namespace

RunBox::RunBox(FileActions *actions, const QString &historyFile, QObject *parent)
    : QObject(parent), m_actions(actions),
      m_file(!historyFile.isEmpty() ? historyFile : QStandardPaths::writableLocation(QStandardPaths::GenericStateLocation) + "/omarchy-windows-like/run-history.json") {
    QFile file(m_file);
    if (file.open(QIODevice::ReadOnly))
        for (const QJsonValue &v : QJsonDocument::fromJson(file.readAll()).array())
            if (const QString line = v.toString(); !line.isEmpty() && m_history.size() < HistoryLimit)
                m_history << line;
}

QStringList RunBox::windowsName(const QString &typed) const {
    const QString self = m_actions->m_tools.dryRun ? QString("windows-like-settings") : QCoreApplication::applicationFilePath();
    const qsizetype space = typed.indexOf(' ');
    QString name = (space < 0 ? typed : typed.left(space)).toLower();
    QString rest = space < 0 ? QString() : typed.mid(space + 1).trimmed();
    if (rest.size() > 2 && rest.startsWith('"') && rest.endsWith('"'))
        rest = rest.mid(1, rest.size() - 2);
    if (rest.startsWith("~"))
        rest = QDir::homePath() + rest.mid(1);
    if (name.endsWith(".exe"))
        name.chop(4);
    if (rest.isEmpty()) {
        if (const QString page = settingsPage(name); !page.isEmpty())
            return {self, "--page", page};
        if (name == "cmd" || name == "wt" || name == "powershell" || name == "pwsh")
            return {"omarchy-launch-terminal", "--dir=" + QDir::homePath()};
        if (name == "taskmgr")
            return {self, "--task-manager"};
        if (name == "services.msc")
            return {self, "--task-manager", "--page", "services"};
        if (name == "calc")
            for (const char *calculator : {"omacalc", "gnome-calculator", "kcalc"})
                if (!QStandardPaths::findExecutable(calculator).isEmpty())
                    return {calculator};
    }
    if (name == "explorer")
        return rest.isEmpty() ? QStringList{self, "--file-explorer"} : QStringList{self, "--file-explorer", rest};
    if (name == "notepad")
        return rest.isEmpty() ? QStringList{"omarchy-launch-editor"} : QStringList{"omarchy-launch-editor", rest};
    return {};
}

bool RunBox::start(const QStringList &command) {
    return m_actions->launch(command.first(), command.mid(1));
}

QString RunBox::run(const QString &typed) {
    const QString text = typed.trimmed();
    if (text.isEmpty())
        return {};
    const QString self = m_actions->m_tools.dryRun ? QString("windows-like-settings") : QCoreApplication::applicationFilePath();
    const QString cannot = tr("Cannot find '%1'. Make sure you typed the name correctly, and then try again.").arg(text);

    QStringList command = windowsName(text);
    if (command.isEmpty()) {
        Shortcuts::Item item = Shortcuts::parse(text);
        // As Windows, from the home folder: "Documents".
        if (item.kind.isEmpty() && QFileInfo::exists(QDir::homePath() + "/" + text))
            item = Shortcuts::parse(QDir::homePath() + "/" + text);
        if (item.kind == "web") {
            command = {"xdg-open", item.url};
        } else if (item.kind == "folder") {
            command = {self, "--file-explorer", item.path};
        } else if (item.kind == "file") {
            // A shortcut starts what it is for. One nobody has allowed yet is
            // shown in its folder, where opening it asks.
            const QVariantMap opened = m_actions->shortcuts()->open(item.path);
            if (!opened.value("error").toString().isEmpty())
                return opened.value("error").toString();
            if (opened.value("handled").toBool() && !opened.value("ask").toBool()) {
                remember(text);
                return {};
            }
            command = opened.value("ask").toBool() ? QStringList{self, "--file-explorer", item.path} : QStringList{"gio", "open", item.path};
        } else if (item.kind == "program") {
            const Shortcuts::Known known = m_actions->shortcuts()->known(item.words);
            const QString name = QFileInfo(item.words.first()).fileName();
            const bool terminal = known.entries > 0 ? known.terminal : !name.startsWith("omarchy") && !drawsWindows(item.words.first());
            // What prints is given somewhere to print, as Windows gives it a console.
            command = terminal ? QStringList{"omarchy-launch-tui"} + item.words : item.words;
        } else {
            return cannot;
        }
    }
    if (!start(command))
        return cannot;
    remember(text);
    return {};
}

void RunBox::remember(const QString &typed) {
    m_history.removeAll(typed);
    m_history.prepend(typed);
    m_history = m_history.mid(0, HistoryLimit);
    emit historyChanged();
    QDir().mkpath(QFileInfo(m_file).absolutePath());
    QSaveFile file(m_file);
    if (!file.open(QIODevice::WriteOnly))
        return;
    // Its owner's alone: a command can have a password in it.
    file.setPermissions(QFile::ReadOwner | QFile::WriteOwner);
    file.write(QJsonDocument(QJsonArray::fromStringList(m_history)).toJson());
    file.commit();
}

void RunBox::attach(QQuickWindow *window) {
    LayerShellQt::Window *layer = window ? LayerShellQt::Window::get(window) : nullptr;
    if (!layer)
        return;
    layer->setScope("windows-like-run");
    layer->setLayer(LayerShellQt::Window::LayerTop);
    layer->setAnchors(LayerShellQt::Window::Anchors(LayerShellQt::Window::AnchorBottom | LayerShellQt::Window::AnchorLeft));
    // Within what the taskbar keeps, a little off the corner.
    layer->setExclusiveZone(0);
    layer->setMargins(QMargins(12, 0, 0, 12));
    layer->setWantsToBeOnActiveScreen(true);
    layer->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityExclusive);
}

void RunBox::takeKeyboard(QQuickWindow *window) {
    LayerShellQt::Window *layer = window ? LayerShellQt::Window::get(window) : nullptr;
    if (!layer)
        return;
    // At once, then only while it is used: a click in a window has it back.
    layer->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityExclusive);
    window->update();
    QPointer<QQuickWindow> box(window);
    QTimer::singleShot(250, this, [box] {
        if (!box)
            return;
        LayerShellQt::Window::get(box)->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityOnDemand);
        box->update();
    });
}
