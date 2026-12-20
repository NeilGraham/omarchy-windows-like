import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// Update history: what pacman did, newest first, from /var/log/pacman.log:
// each time packages were installed, updated or removed, with the versions.
SettingsPage {
    id: page
    pageId: "updates/history"
    parentId: "updates"
    title: qsTr("Update history")
    description: qsTr("What was installed, updated and removed, and when")
    keywords: "update history log pacman installed removed upgraded versions"

    property var history: []
    property string query: ""
    property int limit: 60

    function refresh() { page.history = appsData.updateHistory(page.limit) }
    onShownChanged: if (shown) refresh()

    readonly property var shownHistory: {
        const q = query.trim().toLowerCase()
        if (q === "")
            return history
        return history.filter(t => t.packages.some(p => p.name.toLowerCase().includes(q)))
    }

    readonly property var actionNames: ({
        upgraded: qsTr("Updated"), installed: qsTr("Installed"), removed: qsTr("Removed"),
        downgraded: qsTr("Downgraded"), reinstalled: qsTr("Reinstalled")
    })

    function heading(t) {
        const counts = {}
        for (const p of t.packages)
            counts[p.action] = (counts[p.action] || 0) + 1
        const system = /-S[a-z]*u|omarchy-update|--sysupgrade/.test(t.command)
        if (system)
            return qsTr("System update")
        if (t.packages.length === 1)
            return (actionNames[t.packages[0].action] || t.packages[0].action) + " " + t.packages[0].name
        const kinds = Object.keys(counts)
        if (kinds.length === 1)
            return qsTr("%1 %2 packages").arg(actionNames[kinds[0]] || kinds[0]).arg(t.packages.length)
        return qsTr("%1 package changes").arg(t.packages.length)
    }
    function summary(t) {
        const parts = []
        for (const action of ["upgraded", "installed", "removed", "downgraded", "reinstalled"]) {
            const n = t.packages.filter(p => p.action === action).length
            if (n > 0)
                parts.push((actionNames[action] || action).toLowerCase() + ": " + n)
        }
        const date = new Date(t.time * 1000).toLocaleString(Qt.locale(), Locale.ShortFormat)
        return date + "  ·  " + parts.join(", ") + (t.completed ? "" : "  ·  " + qsTr("didn't finish"))
    }

    RowLayout {
        Layout.fillWidth: true
        TextField {
            Layout.fillWidth: true
            Layout.maximumWidth: 360
            placeholderText: qsTr("Find a package")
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
        Button {
            text: qsTr("Open the log")
            flat: true
            onClicked: sys.launch(["omarchy-launch-editor", "/var/log/pacman.log"])
        }
    }

    Repeater {
        model: page.shownHistory
        delegate: ExpanderCard {
            id: entry
            required property var modelData
            searchable: false
            iconPath: /-S[a-z]*u|omarchy-update/.test(modelData.command) ? AppIcons.update : AppIcons.package_
            title: page.heading(modelData)
            description: page.summary(modelData)
            Repeater {
                model: entry.modelData.packages
                delegate: RowLayout {
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: 12
                    Label {
                        Layout.preferredWidth: 100
                        text: page.actionNames[modelData.action] || modelData.action
                        opacity: 0.6
                        font.pixelSize: 12
                    }
                    Label { Layout.fillWidth: true; text: modelData.name; elide: Text.ElideRight }
                    Label {
                        text: modelData.from ? modelData.from + "  →  " + modelData.to : modelData.to
                        opacity: 0.7
                        font.pixelSize: 12
                    }
                }
            }
        }
    }
    Label {
        visible: page.shownHistory.length === 0
        text: page.query !== "" ? qsTr("No recent changes to a package like that.") : qsTr("No updates yet.")
        opacity: 0.6
    }
    Button {
        visible: page.history.length >= page.limit
        Layout.alignment: Qt.AlignHCenter
        text: qsTr("Show more")
        flat: true
        onClicked: { page.limit += 60; page.refresh() }
    }
}
