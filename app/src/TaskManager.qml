import QtCore
import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "TmIcons.js" as TmIcons

// Task Manager, like Windows 11's and built as Settings is: the pages down
// the left (Processes, Performance, Users, Details, Services, Startup apps,
// and Settings at the bottom), its name and search across the top, and the
// page on a card beside them, with its commands along the card's top. In a
// narrow window the pages are icons alone; ≡ opens them over the page.
ApplicationWindow {
    id: win
    width: 1120
    height: 740
    // Narrow enough for half of a small screen, as Settings.
    minimumWidth: 480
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
    // The names beside the icons: there while the window is wide and ≡ hasn't
    // put them away; in a narrow window ≡ opens them over the page.
    property bool navOpen: true
    readonly property bool navRoomy: width >= 900
    readonly property bool navWide: navOpen && navRoomy
    property bool navOver: false
    onNavRoomyChanged: navOver = false
    readonly property color tint: Material.foreground
    readonly property bool summary: performancePage.summary && pageId === "performance"
    property string errorText: ""

    readonly property var pageList: [
        { id: "processes", title: qsTr("Processes"), icon: TmIcons.processes },
        { id: "performance", title: qsTr("Performance"), icon: TmIcons.performance },
        { id: "startup", title: qsTr("Startup apps"), icon: TmIcons.startup },
        { id: "users", title: qsTr("Users"), icon: TmIcons.users },
        { id: "details", title: qsTr("Details"), icon: TmIcons.details },
        { id: "services", title: qsTr("Services"), icon: TmIcons.services },
        { id: "settings", title: qsTr("Settings"), icon: TmIcons.settings }
    ]
    readonly property int pageIndex: Math.max(0, pageList.findIndex(p => p.id === pageId))
    readonly property bool searchable: pageId !== "performance" && pageId !== "settings"
    readonly property string searchHint: ({
        processes: qsTr("Type a name, publisher, or PID to search"),
        users: qsTr("Type a name or PID to search"),
        details: qsTr("Type a name, publisher, or PID to search"),
        services: qsTr("Type a name or description to search"),
        startup: qsTr("Type a name or publisher to search")
    })[pageId] || ""

    // Task Manager's own settings, kept with its columns (none in tests).
    property string startPage: "processes"
    property int speed: 1000
    property bool askEfficiency: true
    property var store: null
    onStartPageChanged: if (store) store.startPage = startPage
    onSpeedChanged: {
        processes.interval = speed
        perf.interval = speed
        if (store)
            store.speed = speed
    }
    onAskEfficiencyChanged: if (store) store.askEfficiency = askEfficiency
    Connections {
        target: processes
        function onViewChanged() {
            if (win.store) {
                win.store.groupByType = processes.groupByType
                win.store.percents = processes.percents.join(",")
            }
        }
    }
    Component.onCompleted: {
        if (typeof columnsFile === "string" && columnsFile !== "") {
            const kept = storeComponent.createObject(win, { location: "file://" + columnsFile })
            if (pageList.some(p => p.id === kept.startPage))
                startPage = kept.startPage
            if ([0, 500, 1000, 4000].includes(kept.speed))
                speed = kept.speed
            askEfficiency = kept.askEfficiency
            processes.groupByType = kept.groupByType
            processes.percents = kept.percents.split(",").filter(k => ["memory", "disk", "network"].includes(k))
            store = kept
        }
        const asked = typeof startPageId === "string" ? startPageId : ""
        pageId = pageList.some(p => p.id === asked) ? asked : startPage
    }
    property Component storeComponent: Component {
        Settings {
            category: "general"
            property string startPage: "processes"
            property int speed: 1000
            property bool askEfficiency: true
            property bool groupByType: true
            property string percents: ""
        }
    }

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
        navOver = false
    }

    function stepPage(by) {
        go(pageList[(pageIndex + by + pageList.length) % pageList.length].id)
    }

    function showError(text) {
        errorText = text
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

    // End process tree: it and everything it started, after asking, as Windows asks.
    function endTree(row) {
        if (!row || !row.pid)
            return
        const pids = processes.tree(row.pid)
        confirm.ask({
            title: qsTr("Do you want to end the process tree of %1?").arg(row.name),
            text: qsTr("This ends %1 and the %n process(es) it started. Anything that hasn't been saved will be lost.", "", pids.length - 1).arg(row.name),
            confirmText: qsTr("End process tree"),
            accepted: () => processes.endTask(pids, false)
        })
    }

    function toggleEfficiency(row) {
        if (!row || !row.pids)
            return
        if (row.efficient) {
            processes.setEfficiency(row.pids, false)
            return
        }
        if (!askEfficiency) {
            processes.setEfficiency(row.pids, true)
            return
        }
        confirm.ask({
            title: qsTr("Turn on Efficiency mode for %1?").arg(row.name),
            text: qsTr("It will only get the processor when nothing else wants it, so it may run slowly or stop responding while other things are busy."),
            optionText: qsTr("Don't ask me again"),
            confirmText: qsTr("Turn on Efficiency mode"),
            accepted: dontAsk => {
                if (dontAsk)
                    win.askEfficiency = false
                processes.setEfficiency(row.pids, true)
            }
        })
    }

    function setPriority(row, nice) {
        if (row && row.pids)
            processes.setPriority(row.pids, nice)
    }

    function showDetails(pid) {
        searchField.text = ""
        go("details")
        Qt.callLater(() => detailsPage.reveal(pid))
    }

    function runNewTask() {
        runField.text = ""
        runAdmin.checked = false
        runDialog.open()
    }

    function searchOnline(name) {
        if (name)
            Qt.openUrlExternally("https://duckduckgo.com/?q=" + encodeURIComponent(name))
    }

    function openSettings(page) {
        processes.run("windows-like-settings --page " + page)
    }

    function signOut() {
        confirm.ask({
            title: qsTr("Do you want to sign out?"),
            text: qsTr("Every app you have open closes, and anything that hasn't been saved will be lost."),
            confirmText: qsTr("Sign out"),
            accepted: () => processes.run("omarchy system logout")
        })
    }

    Shortcut { sequence: "?"; context: Qt.ApplicationShortcut; enabled: !searchField.activeFocus; onActivated: win.helpVisible = !win.helpVisible }
    Shortcut { sequences: ["Ctrl+Q", "Ctrl+W"]; context: Qt.ApplicationShortcut; onActivated: Qt.quit() }
    Shortcut { sequence: "Q"; context: Qt.ApplicationShortcut; enabled: !searchField.activeFocus && !runDialog.visible; onActivated: Qt.quit() }
    Shortcut {
        sequence: "Esc"
        context: Qt.ApplicationShortcut
        enabled: win.helpVisible || win.navOver || searchField.activeFocus || searchField.text !== ""
        onActivated: {
            if (win.helpVisible) {
                win.helpVisible = false
            } else if (win.navOver) {
                win.navOver = false
            } else {
                searchField.text = ""
                // The keys go back to the page's list.
                stack.children[stack.currentIndex].takeFocus()
            }
        }
    }
    Shortcut { sequences: ["Ctrl+F", "Ctrl+E"]; context: Qt.ApplicationShortcut; enabled: win.searchable; onActivated: searchField.forceActiveFocus() }
    Shortcut { sequence: "Ctrl+N"; context: Qt.ApplicationShortcut; onActivated: win.runNewTask() }
    Shortcut { sequence: "Ctrl+Tab"; context: Qt.ApplicationShortcut; onActivated: win.stepPage(1) }
    Shortcut { sequences: ["Ctrl+Shift+Tab", "Ctrl+Shift+Backtab"]; context: Qt.ApplicationShortcut; onActivated: win.stepPage(-1) }
    Shortcut { sequences: ["F5", "Ctrl+R"]; context: Qt.ApplicationShortcut; onActivated: { processes.sample(); perf.sample(); services.refresh(); startup.refresh() } }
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

    // A page's name and icon beside the others.
    component Page: NavItem {
        required property var modelData
        label: win.navWide || win.navOver ? modelData.title : ""
        iconPath: modelData.icon
        current: win.pageId === modelData.id
        Accessible.name: modelData.title
        ToolTip.visible: hovered && label === ""
        ToolTip.text: modelData.title
        ToolTip.delay: 400
        onClicked: win.go(modelData.id)
    }
    component NavPane: ColumnLayout {
        spacing: 2
        ToolButton {
            Layout.leftMargin: 2
            implicitWidth: 44
            implicitHeight: 38
            focusPolicy: Qt.NoFocus
            Accessible.name: qsTr("Navigation")
            ToolTip.visible: hovered
            ToolTip.text: win.navWide || win.navOver ? qsTr("Close navigation") : qsTr("Open navigation")
            onClicked: {
                if (win.navRoomy)
                    win.navOpen = !win.navOpen
                else
                    win.navOver = !win.navOver
            }
            contentItem: Item {
                Icon { anchors.centerIn: parent; path: TmIcons.menu; color: Material.foreground; size: 18 }
            }
        }
        Item { Layout.preferredHeight: 4 }
        Repeater {
            model: win.pageList.slice(0, win.pageList.length - 1)
            Page {}
        }
        Item { Layout.fillHeight: true }
        Page { modelData: win.pageList[win.pageList.length - 1] }
    }

    // Right-to-left languages mirror the window; the Translator sets the
    // application's layout direction.
    Item {
        id: shell
        anchors.fill: parent
        LayoutMirroring.enabled: Qt.application.layoutDirection === Qt.RightToLeft
        LayoutMirroring.childrenInherit: true

        // Its name, and search across the top.
        Item {
            id: titleRow
            visible: !win.summary
            anchors.left: parent.left
            anchors.right: parent.right
            height: visible ? 50 : 0

            RowLayout {
                anchors.left: parent.left
                anchors.leftMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                spacing: 12
                Image {
                    id: appIcon
                    Layout.preferredWidth: 18
                    Layout.preferredHeight: 18
                    sourceSize: Qt.size(36, 36)
                    source: "image://icon/windows-like-task-manager"
                    visible: status === Image.Ready
                }
                Icon {
                    visible: !appIcon.visible
                    path: TmIcons.performance
                    color: theme.accent
                    size: 18
                }
                Label {
                    text: qsTr("Task Manager")
                    font.pixelSize: 13
                    visible: win.width - searchField.width > 360 || !win.searchable
                }
            }

            // Search, as Windows 11 has it across the top.
            TextField {
                id: searchField
                anchors.centerIn: parent
                anchors.horizontalCenterOffset: win.width < 760 ? 60 : 0
                width: Math.min(480, win.width - 300, Math.max(220, win.width * 0.42))
                implicitHeight: 34
                visible: win.searchable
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
                    startup.filter = text
                }
                Keys.onDownPressed: stack.children[stack.currentIndex].takeFocus()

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
                    text: win.searchHint
                    font.pixelSize: 13
                    opacity: 0.55
                    elide: Text.ElideRight
                }
            }
        }

        // The pages, beside the page while there is room.
        NavPane {
            id: nav
            visible: !win.summary
            anchors.top: titleRow.bottom
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.leftMargin: 4
            anchors.bottomMargin: 8
            width: win.navWide ? 232 : 48
        }

        // The page, on a card with its top corner rounded, as Windows has it.
        Rectangle {
            id: card
            readonly property real round: Math.max(theme.radius, 0)
            x: win.summary ? 0 : nav.width + 8
            y: titleRow.height
            width: parent.width - x + round
            height: parent.height - y + round
            radius: win.summary ? 0 : round
            color: theme.card
            border.width: win.summary ? 0 : 1
            border.color: Qt.rgba(win.tint.r, win.tint.g, win.tint.b, 0.07)

            ColumnLayout {
                anchors.fill: parent
                anchors.rightMargin: card.round
                anchors.bottomMargin: card.round
                anchors.topMargin: 1
                anchors.leftMargin: 1
                spacing: 0

                // What went wrong ending a process or changing a service.
                InfoBar {
                    readonly property string message: win.errorText !== "" ? win.errorText : processes.error !== "" ? processes.error : services.error
                    Layout.margins: 12
                    Layout.bottomMargin: 4
                    visible: message !== ""
                    severity: "error"
                    text: message
                    closable: true
                    onClosed: {
                        win.errorText = ""
                        processes.clearError()
                        services.clearError()
                    }
                }

                StackLayout {
                    id: stack
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    currentIndex: win.pageIndex
                    TmProcesses {}
                    TmPerformance { id: performancePage; function takeFocus() {} }
                    TmStartup {}
                    TmUsers {}
                    TmDetails { id: detailsPage }
                    TmServices {}
                    TmSettings {}
                }
            }
        }

        // ≡ in a narrow window: the pages over the page, with their names.
        Rectangle {
            anchors.fill: parent
            visible: win.navOver
            color: "#55000000"
            MouseArea { anchors.fill: parent; onClicked: win.navOver = false }
        }
        Rectangle {
            visible: win.navOver
            anchors.top: titleRow.bottom
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            width: 248
            color: theme.window
            radius: Math.min(8, theme.radius)
            border.color: Qt.rgba(win.tint.r, win.tint.g, win.tint.b, 0.1)
            MouseArea { anchors.fill: parent; hoverEnabled: true }
            NavPane {
                anchors.fill: parent
                anchors.margins: 4
                anchors.bottomMargin: 8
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
            title: qsTr("Create new task")
            onOpened: runField.forceActiveFocus()
            onAccepted: processes.run(runAdmin.checked ? "pkexec sh -c " + "'" + runField.text.replace(/'/g, "'\\''") + "'" : runField.text)
            readonly property color ink: theme.foreground
            background: Rectangle {
                radius: Math.max(8, theme.radius)
                color: theme.card
                border.color: Qt.rgba(runDialog.ink.r, runDialog.ink.g, runDialog.ink.b, 0.14)
            }
            header: Label {
                text: runDialog.title
                padding: 24
                bottomPadding: 0
                font.pixelSize: 18
                font.weight: Font.DemiBold
            }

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
                CheckBox {
                    id: runAdmin
                    Layout.fillWidth: true
                    text: qsTr("Create this task with administrative privileges")
                }
            }
            footer: DialogButtonBox {
                background: Item {}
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
                            "Ctrl + 1 – 7", qsTr("Processes, Performance, Startup apps, Users, Details, Services, Settings"),
                            "Ctrl + Tab", qsTr("The next page"),
                            "Ctrl + F", qsTr("Search"),
                            "Ctrl + N", qsTr("Run new task"),
                            qsTr("Arrow keys"), qsTr("Move up and down; open and close a group"),
                            "Delete", qsTr("End task (with Shift: at once)"),
                            "Menu, Shift + F10", qsTr("More: switch to, efficiency mode, go to details, properties"),
                            "Ctrl + C", qsTr("Copy a device's figures, on Performance"),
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
