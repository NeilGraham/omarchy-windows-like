import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// Apps for websites: Omarchy's web apps (a site in a window of its own,
// with its own launcher: omarchy webapp install / remove), and its
// terminal apps (a terminal program in a window of its own: omarchy tui
// install / remove). Both write a launcher to ~/.local/share/applications.
SettingsPage {
    id: page
    pageId: "apps/webapps"
    parentId: "apps"
    title: qsTr("Apps for websites")
    description: qsTr("Web apps and terminal apps: add and remove them")
    keywords: "web app webapp website add install remove tui terminal app launcher"

    property string busy: ""
    property string message: ""
    property string messageSeverity: "info"

    onShownChanged: if (shown) launchers.refresh()

    readonly property var webapps: launchers.apps.filter(a => a.kind === "webapp").sort((a, b) => a.name.localeCompare(b.name))
    readonly property var tuis: launchers.apps.filter(a => a.kind === "tui").sort((a, b) => a.name.localeCompare(b.name))

    function done(what, code, out, err) {
        page.busy = ""
        page.messageSeverity = code === 0 ? "success" : "error"
        page.message = code === 0 ? what : ((err || out).trim().split("\n").pop() || qsTr("That didn't work."))
        launchers.refresh()
    }

    function addWebapp() {
        const name = webName.text.trim()
        const url = webUrl.text.trim()
        if (name === "" || url === "")
            return
        page.busy = "webapp"
        // An empty icon: Omarchy fetches the site's own.
        sys.run(["omarchy", "webapp", "install", name, url, webIcon.text.trim()], (code, out, err) => {
            page.done(qsTr("%1 is in your launcher.").arg(name), code, out, err)
            if (code === 0) { webName.clear(); webUrl.clear(); webIcon.clear() }
        }, 60000)
    }

    function addTui() {
        const name = tuiName.text.trim()
        const command = tuiCommand.text.trim()
        if (name === "" || command === "")
            return
        page.busy = "tui"
        sys.run(["omarchy", "tui", "install", name, command, tuiStyle.currentValue, tuiIcon.text.trim() || "utilities-terminal"],
                (code, out, err) => {
            page.done(qsTr("%1 is in your launcher.").arg(name), code, out, err)
            if (code === 0) { tuiName.clear(); tuiCommand.clear(); tuiIcon.clear() }
        }, 60000)
    }

    function remove(app) {
        confirm.ask({
            title: qsTr("Remove %1?").arg(app.name),
            text: app.kind === "webapp" ? qsTr("Its launcher and icon are removed. What you saved on the website stays there.")
                                        : qsTr("Its launcher is removed. The program it runs stays installed."),
            confirmText: qsTr("Remove"),
            accepted: () => sys.run(["omarchy", app.kind === "webapp" ? "webapp" : "tui", "remove", app.id],
                                    (code, out, err) => page.done(qsTr("%1 was removed.").arg(app.name), code, out, err))
        })
    }

    ConfirmDialog { id: confirm }

    InfoBar {
        visible: page.message !== ""
        severity: page.messageSeverity
        text: page.message
        closable: true
        onClosed: page.message = ""
    }

    SectionHeader { text: qsTr("Web apps") }
    ExpanderCard {
        iconPath: AppIcons.plus
        title: qsTr("Add a web app")
        description: qsTr("A website in a window of its own, with its own launcher and icon")
        keywords: "add web app install website pwa"
        GridLayout {
            Layout.fillWidth: true
            columns: 2
            columnSpacing: 12
            Label { text: qsTr("Name") }
            TextField { id: webName; Layout.fillWidth: true; placeholderText: qsTr("YouTube") }
            Label { text: qsTr("Address") }
            TextField { id: webUrl; Layout.fillWidth: true; placeholderText: "https://youtube.com"; inputMethodHints: Qt.ImhUrlCharactersOnly }
            Label { text: qsTr("Icon") }
            TextField { id: webIcon; Layout.fillWidth: true; placeholderText: qsTr("Optional: a picture's address. Empty: the site's own") }
        }
        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            BusyIndicator { visible: page.busy === "webapp"; running: visible; implicitWidth: 24; implicitHeight: 24 }
            Button {
                text: qsTr("Add")
                highlighted: true
                enabled: page.busy === "" && webName.text.trim() !== "" && webUrl.text.trim() !== "" && !webName.text.includes("/")
                onClicked: page.addWebapp()
            }
        }
    }
    Repeater {
        model: page.webapps
        delegate: AppEntryCard {
            id: row
            required property var modelData
            appIcon: modelData.icon
            kind: "webapp"
            title: modelData.name
            description: modelData.url
            Button {
                text: qsTr("Open")
                flat: true
                onClicked: sys.launch([row.modelData.id + ".desktop"])
            }
            Button {
                text: qsTr("Remove")
                flat: true
                onClicked: page.remove(row.modelData)
            }
        }
    }
    Label {
        visible: page.webapps.length === 0 && !launchers.loading
        text: qsTr("No web apps yet.")
        opacity: 0.6
    }

    SectionHeader { text: qsTr("Terminal apps") }
    ExpanderCard {
        iconPath: AppIcons.plus
        title: qsTr("Add a terminal app")
        description: qsTr("A terminal program (btop, lazydocker…) in a window of its own, with a launcher")
        keywords: "add tui terminal app launcher command"
        GridLayout {
            Layout.fillWidth: true
            columns: 2
            columnSpacing: 12
            Label { text: qsTr("Name") }
            TextField { id: tuiName; Layout.fillWidth: true; placeholderText: qsTr("Disk Usage") }
            Label { text: qsTr("Command") }
            TextField { id: tuiCommand; Layout.fillWidth: true; placeholderText: "dust" }
            Label { text: qsTr("Window") }
            AppComboBox {
                id: tuiStyle
                Layout.preferredWidth: 220
                model: [{ value: "float", label: qsTr("Floating") }, { value: "tile", label: qsTr("Tiled") }]
                textRole: "label"
                valueRole: "value"
            }
            Label { text: qsTr("Icon") }
            TextField { id: tuiIcon; Layout.fillWidth: true; placeholderText: qsTr("Optional: an icon name or a picture's address") }
        }
        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            BusyIndicator { visible: page.busy === "tui"; running: visible; implicitWidth: 24; implicitHeight: 24 }
            Button {
                text: qsTr("Add")
                highlighted: true
                enabled: page.busy === "" && tuiName.text.trim() !== "" && tuiCommand.text.trim() !== "" && !tuiName.text.includes("/")
                onClicked: page.addTui()
            }
        }
    }
    Repeater {
        model: page.tuis
        delegate: AppEntryCard {
            id: tuiRow
            required property var modelData
            appIcon: modelData.icon
            kind: "tui"
            title: modelData.name
            description: String(modelData.exec).replace(/^.*\s-e\s+/, "")
            Button {
                text: qsTr("Open")
                flat: true
                onClicked: sys.launch([tuiRow.modelData.id + ".desktop"])
            }
            Button {
                text: qsTr("Remove")
                flat: true
                onClicked: page.remove(tuiRow.modelData)
            }
        }
    }
}
