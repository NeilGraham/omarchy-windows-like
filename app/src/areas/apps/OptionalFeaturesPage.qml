import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// Optional features: what Omarchy's menu offers under Install (and takes
// away under Remove), read from Omarchy's own menu definition so it is
// always the current list. Each installer sets its app up the Omarchy way;
// it runs as the menu runs it, in a floating terminal. Whether each is
// installed is the menu's own test.
SettingsPage {
    id: page
    pageId: "apps/optional"
    parentId: "apps"
    title: qsTr("Optional features")
    description: qsTr("Apps, tools and services Omarchy installs and sets up for you")
    keywords: "optional features install remove steam docker editor browser ai dev environment"

    property var items: []
    // key -> { available, installed (true, false or null when unknown) }
    property var status: ({})
    property bool checking: false
    property string query: ""

    readonly property var groupOrder: ["browser", "terminal", "editor", "ai.desktop", "ai.cli", "cli", "service", "gaming", "development"]

    function refresh() {
        if (page.items.length === 0)
            page.items = appsData.installers()
        const tests = page.items.map((item, i) =>
            "if " + (item.when !== "" ? "{ " + item.when + "; }" : "true") + " >/dev/null 2>&1; then w=1; else w=0; fi; "
            + (item.installed !== "" ? "if { " + item.installed + "; } >/dev/null 2>&1; then n=1; else n=0; fi; " : "n=-1; ")
            + "echo " + i + " $w $n")
        if (tests.length === 0)
            return
        page.checking = true
        // The menu's own tests (package present, a folder there), all in one shell.
        sys.run(["bash", "-c", tests.join("\n")], (code, out) => {
            const next = {}
            for (const line of out.split("\n")) {
                const parts = line.trim().split(" ")
                if (parts.length !== 3)
                    continue
                const item = page.items[Number(parts[0])]
                if (item)
                    next[item.key] = { available: parts[1] === "1", installed: parts[2] === "1" ? true : parts[2] === "0" ? false : null }
            }
            page.status = next
            page.checking = false
        }, 60000)
    }
    onShownChanged: if (shown) refresh()

    readonly property var groups: {
        const q = query.trim().toLowerCase()
        const byGroup = {}
        for (const item of items) {
            const s = status[item.key]
            if (s && !s.available)
                continue
            if (q !== "" && !item.label.toLowerCase().includes(q) && !item.groupLabel.toLowerCase().includes(q))
                continue
            const g = byGroup[item.group] || (byGroup[item.group] = { key: item.group, label: item.groupLabel, items: [] })
            g.items.push(item)
        }
        const place = key => { const i = groupOrder.indexOf(key); return i < 0 ? groupOrder.length : i }
        const list = Object.values(byGroup).sort((a, b) => place(a.key) - place(b.key) || a.label.localeCompare(b.label))
        for (const g of list)
            g.items.sort((a, b) => a.label.localeCompare(b.label))
        return list
    }

    function groupIcon(group) {
        return group === "browser" ? AppIcons.browser : group === "terminal" || group === "cli" || group === "ai.cli" ? AppIcons.tui
             : group === "editor" ? AppIcons.editor : group.startsWith("ai") ? AppIcons.ai
             : group === "gaming" ? "M6 9h12a4 4 0 0 1 3.9 4.9l-.9 3.6a2 2 0 0 1-3.4.9L15.5 16h-7l-2.1 2.4a2 2 0 0 1-3.4-.9l-.9-3.6A4 4 0 0 1 6 9z M7.5 11.5v3 M6 13h3 M15.5 12.5h.01 M17.5 14h.01"
             : group === "development" ? "M8 7l-5 5 5 5 M16 7l5 5-5 5 M13.5 5l-3 14" : AppIcons.package_
    }

    function run(action) {
        sys.launch(["bash", "-c", action])
    }

    ConfirmDialog { id: confirm }

    RowLayout {
        Layout.fillWidth: true
        spacing: 12
        TextField {
            Layout.fillWidth: true
            Layout.maximumWidth: 360
            placeholderText: qsTr("Search optional features")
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
        BusyIndicator { visible: page.checking; running: visible; implicitWidth: 22; implicitHeight: 22 }
        Button {
            text: qsTr("Install a package…")
            flat: true
            onClicked: sys.launch(["xdg-terminal-exec", "--app-id=org.omarchy.terminal", "omarchy-pkg-install"])
        }
    }
    Label {
        Layout.fillWidth: true
        text: qsTr("Each one installs in a terminal, where you see what happens and confirm with your password. Come back here to see it installed.")
        wrapMode: Text.WordWrap
        opacity: 0.65
    }

    Repeater {
        model: page.groups
        delegate: ColumnLayout {
            id: group
            required property var modelData
            Layout.fillWidth: true
            spacing: 4
            SectionHeader { text: group.modelData.label }
            Repeater {
                model: group.modelData.items
                delegate: SettingsCard {
                    id: card
                    required property var modelData
                    readonly property var info: page.status[modelData.key] || ({})
                    searchable: false
                    iconPath: page.groupIcon(group.modelData.key)
                    title: modelData.label.replace(/\s*\([^)]*\)$/, "")
                    description: modelData.description
                    Label {
                        visible: card.info.installed === true
                        text: qsTr("Installed")
                        color: theme.color("green") || "#3fb950"
                    }
                    Button {
                        visible: card.info.installed === true && card.modelData.remove !== ""
                        text: qsTr("Uninstall")
                        flat: true
                        onClicked: confirm.ask({
                            title: qsTr("Uninstall %1?").arg(card.title),
                            text: qsTr("Omarchy removes it along with what it set up (its settings and data, for some). It runs in a terminal, where you can still say no."),
                            confirmText: qsTr("Uninstall"),
                            accepted: () => page.run(card.modelData.remove)
                        })
                    }
                    Button {
                        visible: card.info.installed !== true
                        text: qsTr("Install")
                        highlighted: card.info.installed === false
                        onClicked: page.run(card.modelData.action)
                    }
                }
            }
        }
    }
}
