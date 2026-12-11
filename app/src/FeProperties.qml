import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import QtQuick.Shapes
import "FeIcons.js" as FeIcons

// Properties, all on one page rather than Windows' tabs: for a file or a
// folder, what it is and what opens it, where it is, its size (a folder's
// counted as you watch) and size on disk, its dates, its owner and
// permissions, what is inside a picture, a song or a video, the drive it is
// on, and its SHA-256 on request. For a drive, its space used and free with
// Windows' ring; for several items, their total.
Dialog {
    id: props
    property var paths: []
    property var drive: null
    property var info: ({})
    property var measured: null
    property var inspected: null
    property string sha: ""
    property bool hashing: false
    readonly property string key: paths.join("\n")
    readonly property bool single: paths.length === 1 && drive === null
    readonly property color tint: Material.foreground
    readonly property color accent: theme.accent

    signal openLocation(string path)

    parent: Overlay.overlay
    anchors.centerIn: parent
    modal: true
    width: Math.min(580, parent ? parent.width - 32 : 580)
    height: Math.min(implicitHeight, parent ? parent.height - 32 : 700)
    padding: 0
    topPadding: 0
    standardButtons: Dialog.Close
    title: drive ? drive.title : single ? (info.name || "") : qsTr("%n item(s)", "", paths.length)

    // show({paths: [...]}) or show({drive: item})
    function show(what) {
        drive = what.drive || null
        paths = drive ? (drive.mounted ? [drive.path] : []) : what.paths
        info = single ? explorer.info(paths[0]) : ({})
        measured = null
        inspected = null
        sha = ""
        hashing = false
        if (!drive && paths.length > 0 && (paths.length > 1 || info.isDir))
            explorer.measure(paths)
        if (single)
            explorer.inspect(paths[0])
        open()
        flick.contentY = 0
    }

    Connections {
        target: explorer
        function onMeasured(key, result) { if (key === props.key) props.measured = result }
        function onInspected(path, result) { if (props.single && path === props.paths[0]) props.inspected = result }
        function onChecksummed(path, value) {
            if (props.single && path === props.paths[0]) {
                props.sha = value || qsTr("Couldn't read the file.")
                props.hashing = false
            }
        }
    }

    function kindName(d) {
        return ({ system: qsTr("System drive"), drive: qsTr("Local Disk"), usb: qsTr("USB Drive"), sdcard: qsTr("SD Card"),
                  optical: qsTr("CD/DVD Drive"), phone: qsTr("Portable device"), network: qsTr("Network location"),
                  windows: qsTr("Windows programs' drive") })[d.kind] || qsTr("Drive")
    }

    function contains(m) {
        return qsTr("%1, %2").arg(qsTr("%n file(s)", "", m.files)).arg(qsTr("%n folder(s)", "", m.folders))
    }

    function sizeRow(m, allocated) {
        if (!m)
            return qsTr("Counting…")
        const text = allocated ? m.allocatedText + " (" + m.allocatedExact + ")" : m.bytesText + " (" + m.bytesExact + ")"
        return m.done ? text : qsTr("%1 so far…").arg(text)
    }

    // The page, as rows: {section} or {label, value}.
    readonly property var rows: {
        const out = []
        const add = (label, value) => { if (value !== undefined && value !== null && String(value) !== "") out.push({ label: label, value: String(value) }) }
        const section = title => out.push({ section: title })
        if (drive) {
            const d = drive
            add(qsTr("Type"), kindName(d))
            add(qsTr("File system"), (d.fstype || "").toUpperCase())
            add(qsTr("Location"), d.mounted ? d.path : qsTr("Not mounted"))
            add(qsTr("Device"), d.device)
            add(qsTr("Disk"), d.model)
            add(qsTr("Connection"), ({ nvme: "NVMe", sata: "SATA", usb: "USB", ata: "ATA", mmc: "SD/MMC", scsi: "SCSI" })[d.connection]
                                    || (d.connection || "").toUpperCase())
            add(qsTr("Server"), d.host)
            return out
        }
        if (!single) {
            const items = paths.map(p => explorer.info(p))
            const types = Array.from(new Set(items.map(i => i.typeText)))
            const folders = Array.from(new Set(items.map(i => i.folder)))
            add(qsTr("Type"), types.length === 1 ? qsTr("All of type %1").arg(types[0]) : qsTr("Multiple types"))
            add(qsTr("Location"), folders.length === 1 ? qsTr("All in %1").arg(folders[0]) : qsTr("Multiple folders"))
            add(qsTr("Size"), sizeRow(measured, false))
            add(qsTr("Size on disk"), sizeRow(measured, true))
            if (measured)
                add(qsTr("Contains"), contains(measured))
            return out
        }
        const i = info
        if (!i.exists) {
            add(qsTr("Location"), i.folder)
            add(qsTr("Status"), qsTr("Not there any more"))
            return out
        }
        section(qsTr("General"))
        add(qsTr("Type"), i.isDir ? i.typeText : i.typeText + " (" + i.mime + ")")
        if (!i.isDir)
            add(qsTr("Opens with"), inspected ? (inspected.opensWith || qsTr("Nothing set")) : "…")
        add(qsTr("Location"), i.folder)
        if (i.isLink)
            add(qsTr("Link to"), i.linkTarget)
        if (i.isDir) {
            add(qsTr("Size"), sizeRow(measured, false))
            add(qsTr("Size on disk"), sizeRow(measured, true))
            if (measured)
                add(qsTr("Contains"), contains(measured))
        } else {
            add(qsTr("Size"), i.sizeText + " (" + i.sizeBytes + ")")
            add(qsTr("Size on disk"), i.allocatedText + " (" + i.allocatedBytes + ")")
        }

        if (inspected && inspected.media && inspected.media.length > 0) {
            section(qsTr("Details"))
            for (const row of inspected.media)
                add(row.label, row.value)
        }

        section(qsTr("Dates"))
        add(qsTr("Created"), i.created || qsTr("Not recorded by this drive"))
        add(qsTr("Modified"), i.modified)
        add(qsTr("Accessed"), i.accessed)
        add(qsTr("Attributes changed"), i.changed)

        section(qsTr("Security"))
        add(qsTr("Owner"), i.owner + " (" + i.uid + ")")
        add(qsTr("Group"), i.group + " (" + i.gid + ")")
        add(qsTr("Permissions"), i.permissions + "  (" + i.mode + ")")
        const can = [i.readable ? qsTr("read") : "", i.writable ? qsTr("change") : "",
                     i.executable ? qsTr("run") : ""].filter(s => s !== "")
        add(qsTr("You can"), can.length > 0 ? can.join(", ") : qsTr("nothing"))
        const attributes = [i.hidden ? qsTr("Hidden") : "", !i.writable ? qsTr("Read-only") : "",
                            i.executable ? qsTr("Executable") : ""].filter(s => s !== "")
        add(qsTr("Attributes"), attributes.join(", "))
        if (i.links > 1 && !i.isDir)
            add(qsTr("Hard links"), i.links)

        if (i.volumeRoot) {
            section(qsTr("Drive"))
            add(qsTr("On"), (i.volumeName ? i.volumeName + " (" + i.volumeRoot + ")" : i.volumeRoot))
            add(qsTr("File system"), (i.volumeType || "").toUpperCase() + (i.volumeReadOnly ? " · " + qsTr("read-only") : ""))
            add(qsTr("Device"), i.volumeDevice)
            add(qsTr("Free space"), qsTr("%1 free of %2").arg(i.volumeFreeText).arg(i.volumeTotalText))
        }
        return out
    }

    contentItem: Flickable {
        id: flick
        implicitHeight: page.implicitHeight + 24
        contentHeight: page.implicitHeight + 24
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar {}

        ColumnLayout {
            id: page
            x: 24
            y: 8
            width: flick.width - 48
            spacing: 6

            // What it is
            RowLayout {
                Layout.fillWidth: true
                Layout.bottomMargin: 8
                spacing: 16
                FeFileIcon {
                    size: 56
                    drive: props.drive
                    kind: props.drive ? "other" : props.single ? (props.info.kind || "other") : "other"
                    isDir: props.drive ? false : props.single ? props.info.isDir === true : false
                    isImage: props.single && props.info.isImage === true
                    isLink: props.single && props.info.isLink === true
                    path: props.single ? props.paths[0] : ""
                    thumbnail: true
                    visible: props.drive !== null || props.single
                }
                Icon {
                    visible: props.drive === null && !props.single
                    path: FeIcons.copy
                    size: 48
                    color: theme.accent
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    TextEdit {
                        Layout.fillWidth: true
                        readOnly: true
                        selectByMouse: true
                        wrapMode: TextEdit.Wrap
                        text: props.title
                        font.pixelSize: 17
                        color: props.Material.foreground
                        selectionColor: theme.accent
                    }
                    Label {
                        Layout.fillWidth: true
                        text: props.drive ? props.kindName(props.drive)
                            : props.single ? (props.info.typeText || "") : ""
                        visible: text !== ""
                        opacity: 0.65
                        elide: Text.ElideRight
                    }
                }
            }

            // Space on a drive: used, free and in all, with the ring.
            RowLayout {
                Layout.fillWidth: true
                Layout.bottomMargin: 8
                visible: props.drive !== null && props.drive.hasUsage === true
                spacing: 24
                GridLayout {
                    Layout.fillWidth: true
                    columns: 3
                    columnSpacing: 12
                    rowSpacing: 6
                    Rectangle { width: 12; height: 12; radius: 2; color: props.drive && props.drive.nearlyFull ? theme.danger : theme.accent }
                    Label { text: qsTr("Used space"); opacity: 0.65 }
                    Label { Layout.fillWidth: true; text: props.drive ? props.drive.usedText || "" : ""; horizontalAlignment: Text.AlignRight }
                    Rectangle { width: 12; height: 12; radius: 2; color: Qt.rgba(props.tint.r, props.tint.g, props.tint.b, 0.2) }
                    Label { text: qsTr("Free space"); opacity: 0.65 }
                    Label { Layout.fillWidth: true; text: props.drive ? props.drive.freeText || "" : ""; horizontalAlignment: Text.AlignRight }
                    Item { width: 12; height: 12 }
                    Label { text: qsTr("Capacity"); font.bold: true }
                    Label { Layout.fillWidth: true; text: props.drive ? props.drive.sizeText || "" : ""; font.bold: true; horizontalAlignment: Text.AlignRight }
                }
                Shape {
                    implicitWidth: 96
                    implicitHeight: 96
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        strokeColor: Qt.rgba(props.tint.r, props.tint.g, props.tint.b, 0.2)
                        strokeWidth: 16
                        fillColor: "transparent"
                        PathAngleArc { centerX: 48; centerY: 48; radiusX: 38; radiusY: 38; startAngle: 0; sweepAngle: 360 }
                    }
                    ShapePath {
                        strokeColor: props.drive && props.drive.nearlyFull ? theme.danger : theme.accent
                        strokeWidth: 16
                        fillColor: "transparent"
                        capStyle: ShapePath.FlatCap
                        PathAngleArc {
                            centerX: 48; centerY: 48; radiusX: 38; radiusY: 38
                            startAngle: -90
                            sweepAngle: 360 * (props.drive ? props.drive.usedFraction || 0 : 0)
                        }
                    }
                }
            }

            Repeater {
                model: props.rows
                delegate: Item {
                    id: line
                    required property var modelData
                    Layout.fillWidth: true
                    implicitHeight: modelData.section ? heading.implicitHeight + 14 : Math.max(labelText.implicitHeight, valueText.implicitHeight) + 2
                    Label {
                        id: heading
                        visible: line.modelData.section !== undefined
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 2
                        text: line.modelData.section || ""
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        color: theme.accent
                    }
                    Rectangle {
                        visible: line.modelData.section !== undefined
                        anchors.left: heading.right
                        anchors.leftMargin: 10
                        anchors.right: parent.right
                        anchors.verticalCenter: heading.verticalCenter
                        height: 1
                        color: Qt.rgba(props.tint.r, props.tint.g, props.tint.b, 0.12)
                    }
                    Label {
                        id: labelText
                        visible: line.modelData.section === undefined
                        width: 150
                        text: line.modelData.label || ""
                        opacity: 0.65
                        wrapMode: Text.WordWrap
                    }
                    TextEdit {
                        id: valueText
                        visible: line.modelData.section === undefined
                        x: 160
                        width: parent.width - 160
                        text: line.modelData.value || ""
                        readOnly: true
                        selectByMouse: true
                        wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
                        color: props.Material.foreground
                        selectionColor: theme.accent
                        font.pixelSize: 14
                    }
                }
            }

            // The drive a file is on: how full it is.
            Rectangle {
                Layout.fillWidth: true
                Layout.leftMargin: 160
                visible: props.single && props.info.volumeRoot !== undefined && props.info.volumeTotal > 0
                implicitHeight: 8
                radius: 2
                color: Qt.rgba(props.tint.r, props.tint.g, props.tint.b, 0.12)
                Rectangle {
                    height: parent.height
                    radius: 2
                    width: parent.width * Math.max(0, Math.min(1, props.info.volumeUsedFraction || 0))
                    color: (props.info.volumeUsedFraction || 0) >= 0.9 ? theme.danger : theme.accent
                }
            }

            // On request: a checksum to compare with what a download page gives.
            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 10
                visible: props.single && props.info.isDir === false
                spacing: 10
                Label { Layout.preferredWidth: 150; text: "SHA-256"; opacity: 0.65 }
                TextEdit {
                    Layout.fillWidth: true
                    visible: props.sha !== ""
                    text: props.sha
                    readOnly: true
                    selectByMouse: true
                    wrapMode: TextEdit.WrapAnywhere
                    font.family: "monospace"
                    font.pixelSize: 12
                    color: props.Material.foreground
                    selectionColor: theme.accent
                }
                Button {
                    visible: props.sha === ""
                    flat: true
                    text: props.hashing ? qsTr("Calculating…") : qsTr("Calculate")
                    enabled: !props.hashing
                    onClicked: {
                        props.hashing = true
                        explorer.checksum(props.paths[0])
                    }
                }
                Item { Layout.fillWidth: true; visible: props.sha === "" }
            }

            Button {
                Layout.topMargin: 6
                visible: props.single && props.info.exists === true
                flat: true
                text: qsTr("Open file location")
                onClicked: {
                    props.close()
                    props.openLocation(props.paths[0])
                }
            }
        }
    }
}
