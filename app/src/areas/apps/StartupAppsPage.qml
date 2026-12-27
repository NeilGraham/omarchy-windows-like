import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// Startup apps, as on Windows 11: what starts when you sign in, each with
// its switch. Three places start things: Hyprland's autostart.lua (each
// o.launch_on_start line; off keeps the line, as a marked comment), XDG
// autostart entries (off is Hidden=true in ~/.config/autostart, as Omarchy
// hides the ones it doesn't want), and the user's systemd services (shown,
// not changed here: Omarchy's own desktop needs most of them).
SettingsPage {
    id: page
    pageId: "apps/startup"
    parentId: "apps"
    title: qsTr("Startup")
    description: qsTr("Apps that start automatically when you sign in")
    keywords: "startup apps autostart login boot launch on start"

    property string sortBy: "name"
    property string failed: ""

    onShownChanged: if (shown) { startupApps.refresh(); if (launchers.apps.length === 0) launchers.refresh() }

    function sorted(list) {
        const copy = list.slice()
        const byName = (a, b) => String(a.name).localeCompare(String(b.name), Qt.locale().name, { sensitivity: "base" })
        if (sortBy === "status")
            copy.sort((a, b) => (b.enabled - a.enabled) || byName(a, b))
        else
            copy.sort(byName)
        return copy
    }
    readonly property var apps: sorted(startupApps.items.filter(i => i.source !== "systemd"))
    readonly property var services: sorted(startupApps.items.filter(i => i.source === "systemd"))

    // The launcher's icon for a startup command, when one runs the same program.
    function iconFor(item) {
        if (item.icon && item.source !== "hyprland")
            return item.icon
        const program = String(item.command).replace(/^"([^"]*)".*/, "$1").split(" ")[0].split("/").pop()
        const app = launchers.apps.find(a => String(a.exec).split(" ")[0].replace(/"/g, "").split("/").pop() === program)
        return app ? app.icon : program
    }
    function nameFor(item) {
        if (item.source !== "hyprland")
            return item.name
        const program = item.name
        const app = launchers.apps.find(a => String(a.exec).split(" ")[0].replace(/"/g, "").split("/").pop() === program)
        return app ? app.name : program
    }
    function sourceText(item) {
        return item.source === "hyprland" ? qsTr("Hyprland autostart")
             : item.source === "user" ? qsTr("Your autostart entry") : qsTr("Installed with an app")
    }

    Label {
        Layout.fillWidth: true
        text: qsTr("Apps can be set to start when you sign in. Most start in the background or in the tray. A change takes effect the next time you sign in.")
        wrapMode: Text.WordWrap
        opacity: 0.8
    }

    RowLayout {
        Layout.topMargin: 8
        Label { text: qsTr("Sort by:"); opacity: 0.7 }
        AppComboBox {
            Layout.preferredWidth: 150
            model: [{ value: "name", label: qsTr("Name") }, { value: "status", label: qsTr("Status") }]
            textRole: "label"
            valueRole: "value"
            currentIndex: model.findIndex(o => o.value === page.sortBy)
            onActivated: page.sortBy = currentValue
        }
    }

    InfoBar {
        visible: page.failed !== ""
        severity: "error"
        text: page.failed
        closable: true
        onClosed: page.failed = ""
    }

    Repeater {
        model: page.apps
        delegate: AppEntryCard {
            id: row
            required property var modelData
            appIcon: page.iconFor(modelData)
            title: page.nameFor(modelData)
            description: page.sourceText(modelData) + "  ·  " + String(modelData.command)
            clickable: true
            onClicked: toggle.toggled()

            Label {
                text: row.modelData.enabled ? qsTr("On") : qsTr("Off")
                opacity: 0.8
            }
            Switch {
                id: toggle
                checked: row.modelData.enabled
                focusPolicy: Qt.NoFocus
                onToggled: {
                    const want = !row.modelData.enabled
                    checked = Qt.binding(() => row.modelData.enabled)
                    if (!startupApps.setEnabled(row.modelData.key, want))
                        page.failed = qsTr("%1 couldn't be changed: its file changed or can't be written.").arg(row.title)
                }
            }
        }
    }
    Label {
        visible: page.apps.length === 0
        Layout.topMargin: 8
        text: qsTr("No apps start when you sign in.")
        opacity: 0.6
    }
    LinkCard {
        Layout.topMargin: 8
        iconPath: AppIcons.editor
        title: qsTr("Edit Hyprland's autostart")
        description: qsTr("~/.config/hypr/autostart.lua: add o.launch_on_start(\"app\") lines for more")
        keywords: "autostart.lua launch_on_start hyprland exec-once"
        external: true
        onClicked: sys.launch(["omarchy-launch-editor", sys.home + "/.config/hypr/autostart.lua"])
    }

    SectionHeader { text: qsTr("Background services") }
    Label {
        Layout.fillWidth: true
        Layout.bottomMargin: 4
        text: qsTr("Your user's systemd services that start with the session. Omarchy's desktop depends on many of them, so they are shown here and managed in Task Manager or with systemctl --user.")
        wrapMode: Text.WordWrap
        opacity: 0.65
    }
    Repeater {
        model: page.services
        delegate: AppEntryCard {
            required property var modelData
            appIcon: ""
            kind: "tui"
            title: modelData.name
            description: modelData.command
            Label {
                text: modelData.running ? qsTr("Running") : qsTr("Not running")
                opacity: 0.7
            }
        }
    }
}
