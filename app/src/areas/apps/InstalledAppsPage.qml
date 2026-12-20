import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// Installed apps, as Windows 11 lists them: every app in the launcher (its
// desktop entry), with the package it came from, its size and the day it was
// installed, to search, sort and filter. Uninstall does what the launcher's
// own does (omarchy remove launcher entry): a web app or terminal app loses
// its launcher, a package is removed with pacman in a terminal.
SettingsPage {
    id: page
    pageId: "apps/installed"
    parentId: "apps"
    title: qsTr("Installed apps")
    description: qsTr("Search, sort and uninstall the apps in your launcher")
    keywords: "uninstall remove programs applications size installed"

    property string query: ""
    property string sortBy: "name"
    property string filterBy: "all"
    // Bumped after an uninstall, so the list is read again.
    property int removing: 0

    onShownChanged: if (shown) launchers.refresh()

    readonly property var kinds: ({
        app: qsTr("App"), webapp: qsTr("Web app"), tui: qsTr("Terminal app"), windows: qsTr("Windows program")
    })

    readonly property var shownApps: {
        const q = query.trim().toLowerCase()
        let list = launchers.apps.filter(a => (filterBy === "all" || a.kind === filterBy)
            && (q === "" || a.name.toLowerCase().includes(q) || (a.package || "").toLowerCase().includes(q)
                || (a.comment || "").toLowerCase().includes(q)))
        const byName = (a, b) => a.name.localeCompare(b.name, Qt.locale().name, { sensitivity: "base" })
        if (sortBy === "size")
            list.sort((a, b) => (b.size || 0) - (a.size || 0) || byName(a, b))
        else if (sortBy === "date")
            list.sort((a, b) => (b.installed || 0) - (a.installed || 0) || byName(a, b))
        else
            list.sort(byName)
        return list
    }

    function day(seconds) {
        return seconds > 0 ? new Date(seconds * 1000).toLocaleDateString(Qt.locale(), Locale.ShortFormat) : ""
    }

    function detail(app) {
        const parts = []
        if (app.kind !== "app")
            parts.push(kinds[app.kind])
        if (app.version)
            parts.push(app.version)
        if (app.package && app.package.toLowerCase() !== app.name.toLowerCase())
            parts.push(app.package)
        else if (app.kind === "webapp" && app.url)
            parts.push(app.url.replace(/^https?:\/\//, "").replace(/\/$/, ""))
        parts.push(day(app.installed))
        return parts.filter(p => p).join("  ·  ")
    }

    function uninstall(app) {
        const packaged = app.package !== ""
        confirm.ask({
            title: qsTr("Uninstall %1?").arg(app.name),
            text: app.kind === "webapp" ? qsTr("The web app's launcher and icon are removed. The website itself, and what you saved there, stay.")
                : app.kind === "tui" ? qsTr("The launcher is removed. The program it opens stays installed.")
                : packaged ? qsTr("The package %1 and what only it needed are removed with pacman, in a terminal where you confirm it with your password.").arg(app.package)
                : qsTr("Its launcher (%1) is removed.").arg(app.file),
            confirmText: qsTr("Uninstall"),
            accepted: () => sys.run(["omarchy", "remove", "launcher", "entry", app.id, app.name], (code, out, err) => {
                if (code !== 0)
                    failure.text = (err || out).trim() || qsTr("It couldn't be uninstalled.")
                // A package is removed in its own terminal: look again when the page is next shown.
                launchers.refresh()
            })
        })
    }

    ConfirmDialog { id: confirm }

    // Search, sort and filter, as Windows has them over the list.
    RowLayout {
        Layout.fillWidth: true
        Layout.bottomMargin: 4
        spacing: 12
        TextField {
            Layout.fillWidth: true
            Layout.maximumWidth: 360
            placeholderText: qsTr("Search apps")
            text: page.query
            onTextChanged: page.query = text
            leftPadding: 36
            Icon {
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                path: AppIcons.search
                color: Material.foreground
                opacity: 0.6
                size: 16
            }
        }
        Item { Layout.fillWidth: true }
        Label { text: qsTr("Sort by:"); opacity: 0.7 }
        ComboBox {
            Layout.preferredWidth: 170
            model: [{ value: "name", label: qsTr("Name") }, { value: "date", label: qsTr("Install date") },
                    { value: "size", label: qsTr("Size") }]
            textRole: "label"
            valueRole: "value"
            currentIndex: model.findIndex(o => o.value === page.sortBy)
            onActivated: page.sortBy = currentValue
        }
        Label { text: qsTr("Filter by:"); opacity: 0.7 }
        ComboBox {
            Layout.preferredWidth: 190
            model: [{ value: "all", label: qsTr("All apps") }, { value: "app", label: qsTr("Apps") },
                    { value: "webapp", label: qsTr("Web apps") }, { value: "tui", label: qsTr("Terminal apps") },
                    { value: "windows", label: qsTr("Windows programs") }]
            textRole: "label"
            valueRole: "value"
            currentIndex: model.findIndex(o => o.value === page.filterBy)
            onActivated: page.filterBy = currentValue
        }
    }

    RowLayout {
        Layout.fillWidth: true
        Label {
            Layout.fillWidth: true
            text: page.shownApps.length === 1 ? qsTr("1 app found") : qsTr("%1 apps found").arg(page.shownApps.length)
            opacity: 0.7
        }
        BusyIndicator {
            visible: launchers.loading
            running: visible
            implicitWidth: 20
            implicitHeight: 20
        }
    }

    InfoBar {
        id: failure
        visible: text !== ""
        severity: "error"
        closable: true
        onClosed: text = ""
    }

    Repeater {
        model: page.shownApps
        delegate: AppEntryCard {
            id: row
            required property var modelData
            appIcon: modelData.icon
            kind: modelData.kind
            title: modelData.name
            description: page.detail(modelData)

            Label {
                visible: row.modelData.size > 0
                text: sys.formatBytes(row.modelData.size)
                opacity: 0.7
            }
            ToolButton {
                id: moreButton
                implicitWidth: 36
                implicitHeight: 36
                Accessible.name: qsTr("More options for %1").arg(row.modelData.name)
                contentItem: Item {
                    Icon { anchors.centerIn: parent; path: AppIcons.more; color: Material.foreground; size: 18; lineWidth: 2.6 }
                }
                onClicked: menu.open()
                Menu {
                    id: menu
                    y: moreButton.height
                    MenuItem {
                        text: qsTr("Open")
                        onTriggered: sys.launch([row.modelData.id + ".desktop"])
                    }
                    MenuItem {
                        visible: row.modelData.kind === "windows"
                        height: visible ? implicitHeight : 0
                        text: qsTr("Program settings")
                        onTriggered: page.navigate(row.modelData.program !== "" ? "compatibility/program/" + row.modelData.program : "compatibility/programs")
                    }
                    MenuItem {
                        visible: row.modelData.kind === "webapp" && row.modelData.url !== ""
                        height: visible ? implicitHeight : 0
                        text: qsTr("Open in the browser")
                        onTriggered: sys.openUrl(row.modelData.url)
                    }
                    MenuItem {
                        text: qsTr("Open file location")
                        onTriggered: sys.openUrl("file://" + row.modelData.folder)
                    }
                    MenuSeparator {}
                    MenuItem {
                        text: row.modelData.kind === "windows" ? qsTr("Uninstall…") : qsTr("Uninstall")
                        onTriggered: row.modelData.kind === "windows" ? page.navigate("compatibility/programs") : page.uninstall(row.modelData)
                    }
                }
            }
        }
    }

    Label {
        visible: !launchers.loading && page.shownApps.length === 0
        Layout.fillWidth: true
        Layout.topMargin: 12
        horizontalAlignment: Text.AlignHCenter
        text: page.query !== "" ? qsTr("No apps match \"%1\".").arg(page.query) : qsTr("No apps here.")
        opacity: 0.6
    }
}
