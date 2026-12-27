import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "TmIcons.js" as TmIcons

// Performance, as Windows 11 lays it out: each device down the left with a
// small graph of its last minute, and the one picked on the right: its
// graphs, the figures now, and what it is.
Item {
    id: page
    property string selectedId: "cpu"
    // The processor's graph: each logical processor, or all as one.
    property bool perProcessor: true
    // Show kernel times: the part in the kernel, shaded darker under the line.
    property bool kernelTimes: false
    // Graph summary view: the graphs alone, the window around them too.
    property bool summary: false
    function setSummary(on) { summary = on }
    readonly property var devices: perf.devices
    readonly property var current: {
        for (const device of devices)
            if (device.id === selectedId)
                return device
        return devices.length > 0 ? devices[0] : null
    }
    readonly property color tint: Material.foreground
    readonly property color tone: current ? win.tone(current.kind) : theme.accent

    // How many graphs across for the processors: cells near square, and a
    // full last row where the count allows (32 as 8 by 4).
    function across(count, w, h) {
        let best = 1, bestScore = Infinity
        for (let a = 1; a <= count; ++a) {
            const rows = Math.ceil(count / a)
            const shape = Math.abs(Math.log((w / a) / Math.max(1, h / rows)))
            const score = shape + (a * rows > count ? 0.5 : 0)
            if (score < bestScore) {
                best = a
                bestScore = score
            }
        }
        return best
    }

    function step(by) {
        const ids = devices.map(d => d.id)
        const at = Math.max(0, ids.indexOf(current ? current.id : ""))
        selectedId = ids[Math.max(0, Math.min(ids.length - 1, at + by))]
    }

    // Everything a device shows, as text: Copy (Ctrl + C), as Windows copies it.
    function copyText() {
        const d = current
        if (!d)
            return ""
        const lines = [d.title, "", "\t" + (d.name || "")]
        for (const f of (d.facts || []))
            lines.push("\t" + f.label + "\t" + f.value)
        lines.push("")
        for (const s of (d.stats || []))
            lines.push("\t" + s.label + "\t" + s.value)
        return lines.join("\n")
    }
    function copy() {
        clipboard.text = copyText()
        clipboard.selectAll()
        clipboard.copy()
    }
    TextEdit { id: clipboard; visible: false }
    Shortcut { sequences: [StandardKey.Copy]; enabled: page.visible; onActivated: page.copy() }
    Shortcut { sequence: "Esc"; enabled: page.visible && page.summary; onActivated: page.summary = false }

    // A right-click on a graph, as Windows has it.
    FeMenu {
        id: graphMenu
        FeSubMenu {
            id: changeGraph
            title: qsTr("Change graph to")
            enabled: page.current !== null && page.current.kind === "cpu" && (page.current.cores || []).length > 1
            FeMenuItem {
                text: qsTr("Overall utilization")
                checkable: true
                checked: !page.perProcessor
                onTriggered: page.perProcessor = false
            }
            FeMenuItem {
                text: qsTr("Logical processors")
                checkable: true
                checked: page.perProcessor
                onTriggered: page.perProcessor = true
            }
        }
        FeMenuItem {
            text: qsTr("Show kernel times")
            checkable: true
            allowed: page.current !== null && page.current.kind === "cpu"
            checked: page.kernelTimes
            onTriggered: page.kernelTimes = !page.kernelTimes
        }
        MenuSeparator {}
        FeMenuItem {
            text: qsTr("Graph summary view")
            checkable: true
            checked: page.summary
            onTriggered: page.summary = !page.summary
        }
        FeSubMenu {
            id: viewMenu
            title: qsTr("View")
            Instantiator {
                model: page.devices
                delegate: FeMenuItem {
                    required property var modelData
                    text: modelData.title
                    checkable: true
                    checked: page.current !== null && page.current.id === modelData.id
                    onTriggered: page.selectedId = modelData.id
                }
                onObjectAdded: (index, object) => viewMenu.insertItem(index, object)
                onObjectRemoved: (index, object) => viewMenu.removeItem(object)
            }
        }
        MenuSeparator {}
        FeMenuItem {
            text: qsTr("Copy")
            onTriggered: page.copy()
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

    TmPageHeader {
        Layout.fillWidth: true
        visible: !page.summary
        title: qsTr("Performance")
        actions: [
            { text: qsTr("Run new task"), icon: TmIcons.run, run: () => win.runNewTask() }
        ]
        more: [
            { text: qsTr("Graph summary view"), checked: page.summary, run: () => page.summary = !page.summary },
            { text: qsTr("Copy"), run: () => page.copy() }
        ]
    }

    RowLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.topMargin: page.summary ? 0 : 8
        spacing: 0

        // The devices
        ListView {
            id: side
            Layout.preferredWidth: Math.min(280, Math.max(200, page.width * 0.28))
            Layout.fillHeight: true
            Layout.leftMargin: 8
            clip: true
            activeFocusOnTab: true
            model: page.devices.length
            visible: !page.summary
            spacing: 2
            ScrollBar.vertical: ScrollBar {}
            Keys.onUpPressed: page.step(-1)
            Keys.onDownPressed: page.step(1)

            delegate: ItemDelegate {
                id: entry
                required property int index
                readonly property var device: page.devices[index] || ({})
                readonly property bool current: page.current !== null && page.current.id === device.id
                readonly property color tone: win.tone(device.kind)
                width: side.width - 8
                height: 68
                padding: 8
                focusPolicy: Qt.NoFocus
                Accessible.name: device.title || ""
                onClicked: {
                    page.selectedId = device.id
                    side.forceActiveFocus()
                }
                background: Rectangle {
                    radius: Math.min(6, theme.radius)
                    color: entry.current ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, side.activeFocus ? 0.24 : 0.16)
                         : entry.hovered ? Qt.rgba(page.tint.r, page.tint.g, page.tint.b, 0.05) : "transparent"
                }
                contentItem: RowLayout {
                    spacing: 12
                    TmGraph {
                        Layout.preferredWidth: 72
                        Layout.fillHeight: true
                        small: true
                        color: entry.tone
                        series: [entry.device.history || []]
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Label {
                            Layout.fillWidth: true
                            text: entry.device.title || ""
                            font.pixelSize: 15
                            elide: Text.ElideRight
                        }
                        Repeater {
                            model: entry.device.summary || []
                            Label {
                                required property string modelData
                                Layout.fillWidth: true
                                text: modelData
                                font.pixelSize: 12
                                opacity: 0.75
                                elide: Text.ElideRight
                            }
                        }
                    }
                }
            }
        }

        // The one picked
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.leftMargin: 16
            Layout.rightMargin: 20
            Layout.bottomMargin: 16
            spacing: 4
            visible: page.current !== null

            RowLayout {
                Layout.fillWidth: true
                spacing: 16
                Label {
                    text: page.current ? page.current.title : ""
                    font.pixelSize: 28
                }
                Label {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignRight
                    text: page.current ? page.current.name : ""
                    font.pixelSize: 16
                    elide: Text.ElideRight
                }
            }
            Repeater {
                model: page.current ? page.current.graphs.length : 0
                ColumnLayout {
                    id: plot
                    required property int index
                    readonly property var spec: (page.current ? page.current.graphs[index] : null) || ({ series: [] })
                    readonly property bool processors: index === 0 && page.perProcessor && page.current !== null
                                                       && page.current.kind === "cpu" && (page.current.cores || []).length > 1
                    readonly property var legend: (page.current && page.current.legend) || []
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.verticalStretchFactor: index === 0 ? 3 : 2
                    Layout.minimumHeight: 70
                    spacing: 2

                    RowLayout {
                        Layout.fillWidth: true
                        Label {
                            text: plot.processors ? qsTr("% Utilization over 60 seconds") : plot.spec.title || ""
                            font.pixelSize: 12
                            opacity: 0.75
                        }
                        // Which line is which, where there are two.
                        Repeater {
                            model: (plot.spec.series || []).length > 1 ? plot.legend : []
                            RowLayout {
                                required property string modelData
                                required property int index
                                Layout.leftMargin: 10
                                spacing: 5
                                Row {
                                    spacing: 3
                                    Repeater {
                                        model: index === 0 ? 1 : 3
                                        Rectangle {
                                            width: index === 0 ? 16 : 4
                                            height: 2
                                            color: page.tone
                                        }
                                    }
                                }
                                Label {
                                    text: modelData
                                    font.pixelSize: 12
                                    opacity: 0.75
                                }
                            }
                        }
                        Item { Layout.fillWidth: true }
                        Label {
                            text: plot.spec.top || ""
                            font.pixelSize: 12
                            opacity: 0.75
                        }
                    }
                    Item {
                        id: area
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        TmGraph {
                            anchors.fill: parent
                            visible: !plot.processors
                            color: page.tone
                            series: plot.spec.series || []
                            shade: page.kernelTimes && plot.index === 0 && page.current && page.current.kind === "cpu" ? page.current.kernel || [] : []
                        }
                        TapHandler {
                            acceptedButtons: Qt.RightButton
                            onTapped: point => graphMenu.openAt(parent, point.position.x, point.position.y)
                        }
                        TapHandler {
                            onDoubleTapped: page.summary = !page.summary
                        }
                        // Each logical processor, in as even a grid as fits.
                        Grid {
                            id: grid
                            anchors.fill: parent
                            visible: plot.processors
                            readonly property int count: plot.processors ? page.current.cores.length : 0
                            readonly property int across: page.across(count, Math.max(1, area.width), Math.max(1, area.height))
                            readonly property int down: Math.max(1, Math.ceil(count / across))
                            columns: across
                            spacing: 4
                            Repeater {
                                model: grid.count
                                TmGraph {
                                    required property int index
                                    width: (area.width - (grid.across - 1) * grid.spacing) / grid.across
                                    height: (area.height - (grid.down - 1) * grid.spacing) / grid.down
                                    small: true
                                    color: page.tone
                                    series: [(page.current && page.current.cores && page.current.cores[index]) || []]
                                    shade: page.kernelTimes ? ((page.current && page.current.coresKernel && page.current.coresKernel[index]) || []) : []
                                }
                            }
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        visible: !plot.processors
                        Label {
                            text: qsTr("60 seconds")
                            font.pixelSize: 12
                            opacity: 0.6
                        }
                        Item { Layout.fillWidth: true }
                        Label {
                            text: "0"
                            font.pixelSize: 12
                            opacity: 0.6
                        }
                    }
                }
            }

            // Memory: what it is taken up by.
            ColumnLayout {
                Layout.fillWidth: true
                visible: page.current !== null && (page.current.composition || []).length > 0
                spacing: 2
                Label {
                    text: qsTr("Memory composition")
                    font.pixelSize: 12
                    opacity: 0.75
                }
                Rectangle {
                    id: bar
                    Layout.fillWidth: true
                    implicitHeight: 44
                    color: "transparent"
                    border.width: 1
                    border.color: page.tone
                    Row {
                        anchors.fill: parent
                        anchors.margins: 1
                        Repeater {
                            model: page.current ? page.current.composition || [] : []
                            Rectangle {
                                required property var modelData
                                width: (bar.width - 2) * Math.max(0, Math.min(1, modelData.fraction))
                                height: bar.height - 2
                                color: Qt.rgba(page.tone.r, page.tone.g, page.tone.b,
                                               ({ full: 0.5, strong: 0.32, light: 0.14, none: 0 })[modelData.tone] || 0)
                                Rectangle {
                                    anchors.right: parent.right
                                    width: 1
                                    height: parent.height
                                    color: page.tone
                                    visible: parent.width > 1
                                }
                                HoverHandler { id: over }
                                ToolTip.visible: over.hovered
                                ToolTip.text: modelData.label + ": " + modelData.value
                            }
                        }
                    }
                }
            }

            // The figures now, and what it is.
            RowLayout {
                Layout.fillWidth: true
                visible: !page.summary
                Layout.topMargin: 10
                spacing: 24
                Flow {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 420
                    Layout.alignment: Qt.AlignTop
                    spacing: 6
                    Repeater {
                        model: page.current ? page.current.stats : []
                        Column {
                            required property var modelData
                            width: Math.max(112, value.implicitWidth + 16)
                            Label {
                                text: modelData.label
                                font.pixelSize: 12
                                opacity: 0.65
                            }
                            Label {
                                id: value
                                text: modelData.value
                                font.pixelSize: 20
                            }
                        }
                    }
                }
                GridLayout {
                    Layout.alignment: Qt.AlignTop
                    Layout.maximumWidth: page.width * 0.36
                    columns: 2
                    columnSpacing: 14
                    rowSpacing: 3
                    Repeater {
                        // Label, then value: two cells for each.
                        model: (page.current ? page.current.facts : []).reduce((cells, f) => cells.concat([f.label, f.value]), [])
                        Label {
                            required property string modelData
                            required property int index
                            Layout.fillWidth: index % 2 === 1
                            text: modelData
                            font.pixelSize: 12
                            opacity: index % 2 === 0 ? 0.65 : 1
                            elide: Text.ElideRight
                        }
                    }
                }
            }
        }
    }
    }
}
