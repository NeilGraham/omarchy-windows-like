import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "TmIcons.js" as TmIcons

// Task Manager, like Windows 11's: the pages down the left (Processes,
// Performance, Details, Services), search across the top, and the page.
ApplicationWindow {
    id: win
    width: 1120
    height: 740
    minimumWidth: 640
    minimumHeight: 420
    visible: true
    title: qsTr("Task Manager")
    color: theme.window

    Material.theme: theme.dark ? Material.Dark : Material.Light
    Material.accent: theme.accent
    Material.background: theme.card
    Material.foreground: theme.foreground
    Material.roundedScale: theme.radius

    property bool helpVisible: false
    property string pageId: "processes"
    // The names beside the icons: shown while there is room, or hidden with ≡.
    property bool navOpen: true
    readonly property bool navWide: navOpen && width >= 900
    readonly property color tint: Material.foreground

    readonly property var pageList: [
        { id: "processes", title: qsTr("Processes"), icon: TmIcons.processes },
        { id: "performance", title: qsTr("Performance"), icon: TmIcons.performance },
        { id: "details", title: qsTr("Details"), icon: TmIcons.details },
        { id: "services", title: qsTr("Services"), icon: TmIcons.services }
    ]
    readonly property int pageIndex: Math.max(0, pageList.findIndex(p => p.id === pageId))
    readonly property bool searchable: pageId !== "performance"

    // Each kind of device in a color of the theme's own, as Windows gives
    // each its own; the accent where the theme has no such color.
    function tone(kind) {
        const key = { cpu: "blue", memory: "magenta", disk: "green", network: "yellow", gpu: "cyan" }[kind]
        const accent = theme.accent
        const color = key ? theme.color(key) : ""
        return color !== "" ? color : accent
    }

    function go(id) {
        pageId = id
    }

    function stepPage(by) {
        go(pageList[(pageIndex + by + pageList.length) % pageList.length].id)
    }

    // Ends a row's processes; what would take the session or the system with
    // it asks first, as Windows does for its own.
    function endTask(row, force) {
        if (!row || !row.pids)
            return
        if (!row.critical) {
            processes.endTask(row.pids, force)
            return
        }
        confirm.ask({
            title: qsTr("Do you want to end %1?").arg(row.name),
            text: qsTr("Ending this process may close your session or stop the system working, and anything that hasn't been saved will be lost."),
            confirmText: qsTr("End process"),
            accepted: () => processes.endTask(row.pids, force)
        })
    }

    function showDetails(pid) {
        searchField.text = ""
        go("details")
        Qt.callLater(() => detailsPage.reveal(pid))
    }

    function runNewTask() {
        runField.text = ""
        runDialog.open()
    }

    Shortcut { sequence: "?"; context: Qt.ApplicationShortcut; onActivated: win.helpVisible = !win.helpVisible }
    Shortcut { sequence: "Q"; context: Qt.ApplicationShortcut; onActivated: Qt.quit() }
    Shortcut {
        sequence: "Esc"
        context: Qt.ApplicationShortcut
        enabled: win.helpVisible || searchField.activeFocus || searchField.text !== ""
        onActivated: {
            if (win.helpVisible) {
                win.helpVisible = false
            } else {
                searchField.text = ""
                searchField.focus = false
            }
        }
    }
    Shortcut { sequences: ["Ctrl+F", "Ctrl+E"]; context: Qt.ApplicationShortcut; enabled: win.searchable; onActivated: searchField.forceActiveFocus() }
    Shortcut { sequence: "Ctrl+N"; context: Qt.ApplicationShortcut; onActivated: win.runNewTask() }
    Shortcut { sequence: "Ctrl+Tab"; context: Qt.ApplicationShortcut; onActivated: win.stepPage(1) }
    Shortcut { sequences: ["Ctrl+Shift+Tab", "Ctrl+Shift+Backtab"]; context: Qt.ApplicationShortcut; onActivated: win.stepPage(-1) }
    Shortcut { sequences: ["F5", "Ctrl+R"]; context: Qt.ApplicationShortcut; onActivated: { processes.sample(); perf.sample(); services.refresh() } }
    Instantiator {
        model: win.pageList
        delegate: Shortcut {
            required property var modelData
            required property int index
            sequence: "Ctrl+" + (index + 1)
            context: Qt.ApplicationShortcut
            onActivated: win.go(modelData.id)
        }
    }

    // Right-to-left languages mirror the window; the Translator sets the
    // application's layout direction.
    Item {
        anchors.fill: parent
        LayoutMirroring.enabled: Qt.application.layoutDirection === Qt.RightToLeft
        LayoutMirroring.childrenInherit: true

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // The pages
            ColumnLayout {
                Layout.preferredWidth: win.navWide ? 168 : 50
                Layout.maximumWidth: win.navWide ? 168 : 50
                Layout.fillHeight: true
                Layout.margins: 8
                Layout.rightMargin: 4
                spacing: 4

                ToolButton {
                    implicitWidth: 50
                    implicitHeight: 40
                    focusPolicy: Qt.NoFocus
                    Accessible.name: qsTr("Navigation")
                    ToolTip.visible: hovered
                    ToolTip.text: win.navWide ? qsTr("Close navigation") : qsTr("Open navigation")
                    onClicked: win.navOpen = !win.navWide
                    contentItem: Item {
                        Icon {
                            anchors.centerIn: parent
                            path: TmIcons.menu
                            color: Material.foreground
                            size: 18
                        }
                    }
                }
                Repeater {
                    model: win.pageList
                    NavItem {
                        required property var modelData
                        label: win.navWide ? modelData.title : ""
                        iconPath: modelData.icon
                        current: win.pageId === modelData.id
                        Accessible.name: modelData.title
                        ToolTip.visible: hovered && !win.navWide
                        ToolTip.text: modelData.title
                        onClicked: win.go(modelData.id)
                    }
                }
                Item { Layout.fillHeight: true }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.topMargin: 8
                spacing: 8

                // Search, as Windows 11 has it across the top.
                TextField {
                    id: searchField
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredWidth: Math.min(480, win.width * 0.5)
                    implicitHeight: 34
                    // Nothing to search on Performance: gone, its room kept
                    // so the page doesn't jump.
                    enabled: win.searchable
                    opacity: enabled ? 1 : 0
                    leftPadding: 36
                    rightPadding: 12
                    topPadding: 0
                    bottomPadding: 0
                    verticalAlignment: TextInput.AlignVCenter
                    font.pixelSize: 13
                    Accessible.name: qsTr("Search")
                    onTextChanged: {
                        processes.filter = text
                        services.filter = text
                    }
                    Keys.onDownPressed: nextItemInFocusChain().forceActiveFocus()

                    background: Rectangle {
                        radius: Math.min(6, theme.radius)
                        color: theme.card
                        border.width: 1
                        border.color: Qt.rgba(win.tint.r, win.tint.g, win.tint.b, 0.08)
                        Rectangle {
                            visible: searchField.activeFocus
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: 2
                            color: theme.accent
                        }
                    }
                    Icon {
                        x: 12
                        anchors.verticalCenter: parent.verticalCenter
                        path: TmIcons.search
                        color: Material.foreground
                        opacity: 0.7
                        size: 14
                    }
                    Label {
                        anchors.fill: parent
                        anchors.leftMargin: searchField.leftPadding
                        anchors.rightMargin: searchField.rightPadding
                        verticalAlignment: Text.AlignVCenter
                        visible: searchField.text === ""
                        text: win.pageId === "services" ? qsTr("Type a name or description to search") : qsTr("Type a name or PID to search")
                        font.pixelSize: 13
                        opacity: 0.55
                        elide: Text.ElideRight
                    }
                }

                // What went wrong ending a process or changing a service.
                Rectangle {
                    id: banner
                    readonly property string message: processes.error !== "" ? processes.error : services.error
                    Layout.fillWidth: true
                    Layout.leftMargin: 12
                    Layout.rightMargin: 12
                    visible: message !== ""
                    implicitHeight: bannerRow.implicitHeight + 16
                    radius: theme.radius
                    readonly property color danger: theme.danger
                    color: Qt.tint(theme.card, Qt.rgba(danger.r, danger.g, danger.b, 0.18))
                    border.color: danger
                    RowLayout {
                        id: bannerRow
                        anchors.fill: parent
                        anchors.margins: 8
                        anchors.leftMargin: 12
                        spacing: 12
                        Icon {
                            path: TmIcons.info
                            color: theme.danger
                            size: 18
                        }
                        Label {
                            Layout.fillWidth: true
                            text: banner.message
                            wrapMode: Text.WordWrap
                        }
                        ToolButton {
                            focusPolicy: Qt.NoFocus
                            implicitWidth: 30
                            implicitHeight: 30
                            Accessible.name: qsTr("Dismiss")
                            onClicked: {
                                processes.clearError()
                                services.clearError()
                            }
                            contentItem: Item {
                                Icon {
                                    anchors.centerIn: parent
                                    path: TmIcons.close
                                    color: Material.foreground
                                    size: 12
                                }
                            }
                        }
                    }
                }

                StackLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    currentIndex: win.pageIndex
                    TmProcesses {}
                    TmPerformance {}
                    TmDetails { id: detailsPage }
                    TmServices {}
                }
            }
        }

        ConfirmDialog { id: confirm }

        // Run new task, as Windows asks: a command, run as typed.
        Dialog {
            id: runDialog
            parent: Overlay.overlay
            anchors.centerIn: parent
            width: Math.min(460, win.width - 32)
            modal: true
            title: qsTr("Run new task")
            onOpened: runField.forceActiveFocus()
            onAccepted: processes.run(runField.text)

            ColumnLayout {
                width: parent.width
                spacing: 12
                Label {
                    Layout.fillWidth: true
                    text: qsTr("Type the name of a program, or a command, and it will be started for you.")
                    wrapMode: Text.WordWrap
                }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12
                    Label { text: qsTr("Open:") }
                    TextField {
                        id: runField
                        Layout.fillWidth: true
                        Accessible.name: qsTr("Open")
                        onAccepted: if (text.trim() !== "") runDialog.accept()
                    }
                }
            }
            footer: DialogButtonBox {
                Button {
                    text: qsTr("OK")
                    highlighted: true
                    enabled: runField.text.trim() !== ""
                    DialogButtonBox.buttonRole: DialogButtonBox.AcceptRole
                }
                Button {
                    text: qsTr("Cancel")
                    DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
                }
            }
        }

        // Shortcuts
        Rectangle {
            anchors.fill: parent
            visible: win.helpVisible
            color: "#cc000000"
            MouseArea {
                anchors.fill: parent
                onClicked: win.helpVisible = false
            }
            Pane {
                anchors.centerIn: parent
                padding: 24
                Material.roundedScale: theme.radius
                GridLayout {
                    columns: 2
                    columnSpacing: 32
                    rowSpacing: 8
                    Repeater {
                        // Key, then what it does: two cells per row.
                        model: [
                            "Ctrl + 1 – 4", qsTr("Processes, Performance, Details, Services"),
                            "Ctrl + Tab", qsTr("The next page"),
                            "Ctrl + F", qsTr("Search"),
                            "Ctrl + N", qsTr("Run new task"),
                            qsTr("Arrow keys"), qsTr("Move up and down; open and close a group"),
                            "Delete", qsTr("End task (with Shift: at once)"),
                            "Menu, Shift + F10", qsTr("More: switch to, go to details, open file location"),
                            "F5", qsTr("Refresh now"),
                            "?", qsTr("Show or hide these shortcuts"),
                            "Q", qsTr("Quit")
                        ]
                        delegate: Label {
                            required property var modelData
                            required property int index
                            text: modelData
                            font.bold: index % 2 === 0
                        }
                    }
                }
            }
        }
    }
}
