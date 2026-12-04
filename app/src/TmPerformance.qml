import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// Performance, as Windows 11 lays it out: each device down the left with a
// small graph of its last minute, and the one picked on the right: its
// graphs, the figures now, and what it is.
Item {
    id: page
    property string selectedId: "cpu"
    // The processor's graph: each logical processor, or all as one.
    property bool perProcessor: true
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

    RowLayout {
        anchors.fill: parent
        spacing: 0

        // The devices
        ListView {
            id: side
            Layout.preferredWidth: Math.min(280, Math.max(200, page.width * 0.28))
            Layout.fillHeight: true
            Layout.leftMargin: 8
            clip: true
            activeFocusOnTab: true
            boundsBehavior: Flickable.StopAtBounds
            model: page.devices.length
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
            // The processor: one graph, or one for each.
            RowLayout {
                Layout.fillWidth: true
                visible: page.current !== null && page.current.kind === "cpu" && (page.current.cores || []).length > 1
                spacing: 4
                Item { Layout.fillWidth: true }
                Label {
                    text: qsTr("Show:")
                    font.pixelSize: 12
                    opacity: 0.7
                }
                TmCommand {
                    text: qsTr("Overall utilization")
                    implicitHeight: 28
                    font.bold: !page.perProcessor
                    onClicked: page.perProcessor = false
                }
                TmCommand {
                    text: qsTr("Logical processors")
                    implicitHeight: 28
                    font.bold: page.perProcessor
                    onClicked: page.perProcessor = true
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
                Layout.topMargin: 10
                spacing: 24
                Flow {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    spacing: 6
                    Repeater {
                        model: page.current ? page.current.stats : []
                        Column {
                            required property var modelData
                            width: Math.max(138, value.implicitWidth + 16)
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
