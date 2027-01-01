import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import QtQuick.Shapes
import QtQuick.Window
import "FeIcons.js" as FeIcons

// Get Info, as on a Mac: a window of its own for one file, folder or drive,
// one column read top to bottom. What it is, its size and when it changed
// first; then a preview (a picture, a video's frame, a song's cover, a PDF's
// first page, a text's first lines), and sections that open and close (each
// remembered): General, More Info (a picture's size, a video's length and
// codecs, a song's tags), Name & Extension, Sharing & Permissions (which the
// owner can change), the drive it is on, and a checksum.
ApplicationWindow {
    id: info
    // One of: a path, a drive (Drives' item), or several paths.
    property string path: ""
    property var drive: null
    property var paths: []
    readonly property bool several: paths.length > 1
    readonly property bool single: !several && drive === null && path !== ""

    property var facts: ({})
    property var measured: null
    property var inspected: null
    property var previewed: null
    property string sha: ""
    property bool hashing: false
    property string renameError: ""
    readonly property string key: several ? paths.join("\n") : path
    readonly property color tint: Material.foreground
    readonly property color accent: theme.accent

    // Opened from a File Explorer window, which shows where it is (reveal)
    // and goes when it closes; on its own (--info), Show opens a new one.
    property bool owned: false
    signal reveal(string path)

    // Narrow and tall, as a Mac's Get Info, and the same size whatever is
    // open in it: sections opening and closing scroll, they don't resize
    // the window (a window resizing itself as it draws shows old frames and
    // what is under it). hypr/windows-like.lua gives it this size too.
    width: 400
    height: Math.min(720, Math.max(420, Math.round((Screen.desktopAvailableHeight || 1000) * 0.7)))
    minimumWidth: 320
    minimumHeight: 260
    visible: true
    // "… Info" floats on any workspace (hypr/windows-like.lua).
    title: qsTr("%1 Info").arg(drive ? drive.title : several ? qsTr("%n item(s)", "", paths.length) : (facts.label || facts.name || explorer.nameOf(path)))
    color: theme.window
    background: Rectangle { color: theme.window }

    Material.theme: theme.dark ? Material.Dark : Material.Light
    Material.accent: theme.accent
    Material.background: theme.card
    Material.foreground: theme.foreground
    Material.roundedScale: theme.radius

    onClosing: if (info.owned) Qt.callLater(info.destroy)

    Component.onCompleted: load()

    function load() {
        facts = single ? explorer.info(path) : ({})
        measured = null
        inspected = null
        previewed = null
        sha = ""
        if (several || (single && facts.isDir))
            explorer.measure(several ? paths : [path])
        if (single && facts.exists) {
            explorer.inspect(path)
            if (!facts.isImage)
                explorer.preview(path)
        }
    }

    Connections {
        target: explorer
        function onMeasured(key, result) { if (key === info.key) info.measured = result }
        function onInspected(path, result) { if (info.single && path === info.path) info.inspected = result }
        function onPreviewed(path, result) { if (info.single && path === info.path) info.previewed = result }
        function onChecksummed(path, value) {
            if (info.single && path === info.path) {
                info.sha = value || qsTr("Couldn't read the file.")
                info.hashing = false
            }
        }
    }

    // Renaming from the name at the top: the name without its extension is
    // selected, as in File Explorer; Enter or a click away keeps it, Esc not.
    function startRename() {
        renameError = ""
        // A shortcut by the Name it shows (Shortcuts.rename).
        const label = facts.isLink ? "" : facts.label || ""
        nameEdit.text = label || facts.name || ""
        nameEdit.visible = true
        nameEdit.forceActiveFocus()
        const dot = facts.isDir || label !== "" ? -1 : nameEdit.text.lastIndexOf(".")
        nameEdit.select(0, dot > 0 ? dot : nameEdit.text.length)
    }

    function finishRename(keep) {
        if (!nameEdit.visible)
            return
        nameEdit.visible = false
        const wanted = nameEdit.text.trim()
        if (!keep || wanted === "" || wanted === facts.name)
            return
        const shortcut = fileActions.shortcuts.rename(path, wanted)
        const error = shortcut.handled ? shortcut.error : explorer.rename(path, wanted)
        renameError = error
        if (error === "") {
            path = shortcut.path || explorer.parentOf(path) + "/" + wanted
            load()
        }
    }

    function kindName(d) {
        return ({ system: qsTr("System drive"), drive: qsTr("Local Disk"), usb: qsTr("USB Drive"), sdcard: qsTr("SD Card"),
                  optical: qsTr("CD/DVD Drive"), phone: qsTr("Portable device"), network: qsTr("Network location"),
                  windows: qsTr("Windows programs' drive") })[d.kind] || qsTr("Drive")
    }

    function sizeText(m, onDisk) {
        if (!m)
            return qsTr("Counting…")
        const text = onDisk ? m.allocatedText + " (" + m.allocatedExact + ")" : m.bytesText + " (" + m.bytesExact + ")"
        return m.done ? text : qsTr("%1 so far…").arg(text)
    }

    function contains(m) {
        return qsTr("%1, %2").arg(qsTr("%n file(s)", "", m.files)).arg(qsTr("%n folder(s)", "", m.folders))
    }

    // Rows of a section: [label, value], left out when there's no value.
    function rows(list) {
        return list.filter(r => r[1] !== undefined && r[1] !== null && String(r[1]) !== "")
    }

    readonly property var generalRows: {
        if (drive) {
            const d = drive
            return rows([[qsTr("Kind"), kindName(d)], [qsTr("File system"), (d.fstype || "").toUpperCase()],
                         [qsTr("Where"), d.mounted ? explorer.addressOf(d.path) : qsTr("Not mounted")], [qsTr("Device"), d.device],
                         [qsTr("Disk"), d.model],
                         [qsTr("Connection"), ({ nvme: "NVMe", sata: "SATA", usb: "USB", ata: "ATA", mmc: "SD/MMC", scsi: "SCSI" })[d.connection]
                                              || (d.connection || "").toUpperCase()],
                         [qsTr("Server"), d.host]])
        }
        if (several) {
            const all = paths.map(p => explorer.info(p))
            const kinds = Array.from(new Set(all.map(i => i.typeText)))
            const folders = Array.from(new Set(all.map(i => i.folder)))
            return rows([[qsTr("Kind"), kinds.length === 1 ? kinds[0] : qsTr("Several kinds")],
                         [qsTr("Where"), folders.length === 1 ? explorer.addressOf(folders[0]) : qsTr("Several folders")],
                         [qsTr("Size"), sizeText(measured, false)], [qsTr("On disk"), sizeText(measured, true)],
                         [qsTr("Contains"), measured ? contains(measured) : ""]])
        }
        const f = facts
        if (!f.exists)
            return rows([[qsTr("Where"), explorer.addressOf(f.folder)], [qsTr("Status"), qsTr("Not there any more")]])
        return rows([[qsTr("Kind"), f.isDir ? f.typeText : f.typeText + " (" + f.mime + ")"],
                     [qsTr("Size"), f.isDir ? sizeText(measured, false) : f.sizeText + " (" + f.sizeBytes + ")"],
                     [qsTr("On disk"), f.isDir ? sizeText(measured, true) : f.allocatedText + " (" + f.allocatedBytes + ")"],
                     [qsTr("Contains"), f.isDir && measured ? contains(measured) : ""],
                     [qsTr("Where"), explorer.addressOf(f.folder)],
                     [qsTr("Link to"), f.isLink ? f.linkTarget : ""],
                     [qsTr("Target"), f.shortcutTarget],
                     [qsTr("Opens with"), f.isDir || f.shortcutTarget ? "" : inspected ? (inspected.opensWith || qsTr("Nothing set")) : "…"],
                     [qsTr("Created"), f.created || qsTr("Not recorded by this drive")],
                     [qsTr("Modified"), f.modified],
                     [qsTr("Last opened"), f.accessed],
                     [qsTr("Attributes changed"), f.changed]])
    }

    readonly property var moreRows: inspected && inspected.media ? inspected.media.map(r => [r.label, r.value]) : []

    // ---------- Pieces ----------

    // A section that opens and closes; whether it is open is kept.
    component Section: ColumnLayout {
        id: section
        property string sectionId
        property string title
        property bool startsOpen: true
        property bool open: explorer.setting("info/" + sectionId, startsOpen)
        default property alias content: body.data
        Layout.fillWidth: true
        spacing: 4

        ItemDelegate {
            Layout.fillWidth: true
            implicitHeight: 30
            padding: 0
            leftPadding: 2
            focusPolicy: Qt.TabFocus
            Accessible.name: section.title
            onClicked: {
                section.open = !section.open
                explorer.setSetting("info/" + section.sectionId, section.open)
            }
            background: Rectangle {
                radius: 4
                color: parent.hovered ? Qt.rgba(info.tint.r, info.tint.g, info.tint.b, 0.06) : "transparent"
            }
            contentItem: RowLayout {
                spacing: 6
                Icon {
                    path: section.open ? FeIcons.chevronDown : FeIcons.chevronRight
                    size: 13
                    color: info.tint
                    mirrorable: true
                }
                Label {
                    Layout.fillWidth: true
                    text: section.title
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                }
            }
        }
        ColumnLayout {
            id: body
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.bottomMargin: 6
            visible: section.open
            spacing: 3
        }
        Rectangle {
            Layout.fillWidth: true
            height: 1
            color: Qt.rgba(info.tint.r, info.tint.g, info.tint.b, 0.1)
        }
    }

    // Label: value, the value selectable to copy.
    component Facts: GridLayout {
        property var list: []
        Layout.fillWidth: true
        columns: 2
        columnSpacing: 10
        rowSpacing: 3
        Repeater {
            model: parent.list.reduce((cells, r) => cells.concat([r[0], r[1]]), [])
            delegate: TextEdit {
                required property var modelData
                required property int index
                Layout.alignment: Qt.AlignTop | (index % 2 === 0 ? Qt.AlignRight : Qt.AlignLeft)
                Layout.fillWidth: index % 2 === 1
                Layout.preferredWidth: index % 2 === 0 ? 108 : -1
                horizontalAlignment: index % 2 === 0 ? Text.AlignRight : Text.AlignLeft
                text: String(modelData) + (index % 2 === 0 ? ":" : "")
                readOnly: true
                selectByMouse: index % 2 === 1
                wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
                color: info.Material.foreground
                opacity: index % 2 === 0 ? 0.6 : 1
                selectionColor: theme.accent
                font.pixelSize: 12
            }
        }
    }

    // ---------- The page ----------

    Flickable {
        id: scrolled
        anchors.fill: parent
        contentHeight: page.implicitHeight + 24

        Shortcut { sequences: ["Esc", "Ctrl+W", "Ctrl+I"]; enabled: !nameEdit.visible; onActivated: info.close() }
        // F2 renames, as in File Explorer.
        Shortcut { sequence: "F2"; enabled: info.single && info.facts.exists === true; onActivated: info.startRename() }        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: false
        ScrollBar.vertical: FeScrollBar { view: scrolled }
        FeWheel { view: scrolled }

        ColumnLayout {
            id: page
            x: 14
            y: 12
            width: parent.width - 28
            spacing: 6

            // What it is, how big, when it changed.
            RowLayout {
                Layout.fillWidth: true
                Layout.bottomMargin: 6
                spacing: 12
                FeFileIcon {
                    size: 48
                    drive: info.drive
                    kind: info.single ? (info.facts.kind || "other") : info.several ? "other" : "other"
                    isDir: info.single && info.facts.isDir === true
                    isImage: info.single && info.facts.isImage === true
                    isLink: info.single && info.facts.isLink === true
                    appIcon: info.single ? info.facts.appIcon || "" : ""
                    path: info.single ? info.path : ""
                    thumbnail: true
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1
                    RowLayout {
                        Layout.fillWidth: true
                        // The name; a click on it renames it there, extension and all.
                        Item {
                            Layout.fillWidth: true
                            implicitHeight: 28
                            readonly property bool renamable: info.single && info.facts.exists === true
                            Label {
                                id: nameLabel
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                visible: !nameEdit.visible
                                text: info.drive ? info.drive.title : info.several ? qsTr("%n item(s)", "", info.paths.length) : (info.facts.label || info.facts.name || "")
                                textFormat: Text.PlainText
                                font.pixelSize: 15
                                font.weight: Font.DemiBold
                                elide: Text.ElideMiddle
                                Accessible.name: qsTr("Name")
                                Rectangle {
                                    // A hint that it can be clicked.
                                    anchors.fill: parent
                                    anchors.margins: -3
                                    radius: 4
                                    color: "transparent"
                                    border.width: nameHover.hovered && parent.parent.renamable ? 1 : 0
                                    border.color: Qt.rgba(info.tint.r, info.tint.g, info.tint.b, 0.25)
                                }
                                HoverHandler {
                                    id: nameHover
                                    cursorShape: parent.parent.renamable ? Qt.IBeamCursor : Qt.ArrowCursor
                                }
                                TapHandler {
                                    enabled: parent.parent.renamable
                                    onTapped: info.startRename()
                                }
                                ToolTip.visible: nameHover.hovered && parent.renamable && !nameEdit.visible
                                ToolTip.delay: 700
                                ToolTip.text: qsTr("Click to rename")
                            }
                            TextField {
                                id: nameEdit
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                visible: false
                                implicitHeight: 30
                                topPadding: 2
                                bottomPadding: 2
                                leftPadding: 4
                                font.pixelSize: 15
                                font.weight: Font.DemiBold
                                selectByMouse: true
                                Accessible.name: qsTr("Name")
                                background: Rectangle {
                                    radius: 4
                                    color: theme.card
                                    border.width: 1
                                    border.color: theme.accent
                                }
                                onAccepted: info.finishRename(true)
                                Keys.onEscapePressed: info.finishRename(false)
                                // Clicking elsewhere keeps what was typed, as on a Mac.
                                onActiveFocusChanged: if (!activeFocus && visible) info.finishRename(true)
                            }
                        }
                        Label {
                            text: info.drive ? (info.drive.sizeText || "")
                                : info.single && !info.facts.isDir ? (info.facts.sizeText || "")
                                : info.measured ? info.measured.bytesText : ""
                            font.pixelSize: 13
                            opacity: 0.8
                        }
                    }
                    Label {
                        Layout.fillWidth: true
                        visible: info.renameError !== ""
                        text: info.renameError
                        color: theme.danger
                        wrapMode: Text.WordWrap
                        font.pixelSize: 12
                    }
                    Label {
                        Layout.fillWidth: true
                        text: info.drive ? (info.drive.hasUsage ? qsTr("%1 free of %2").arg(info.drive.freeText).arg(info.drive.sizeText) : info.kindName(info.drive))
                            : info.single && info.facts.modified ? qsTr("Modified: %1").arg(info.facts.modified) : ""
                        visible: text !== ""
                        font.pixelSize: 12
                        opacity: 0.65
                        elide: Text.ElideRight
                    }
                }
            }
            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: Qt.rgba(info.tint.r, info.tint.g, info.tint.b, 0.1)
            }

            // A drive: the space used and free, with the ring.
            Section {
                sectionId: "usage"
                title: qsTr("Space")
                visible: info.drive !== null && info.drive.hasUsage === true
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 16
                    GridLayout {
                        Layout.fillWidth: true
                        columns: 3
                        columnSpacing: 8
                        rowSpacing: 4
                        Rectangle { width: 10; height: 10; radius: 2; color: info.drive && info.drive.nearlyFull ? theme.danger : theme.accent }
                        Label { text: qsTr("Used"); opacity: 0.65; font.pixelSize: 12 }
                        Label { Layout.fillWidth: true; text: info.drive ? info.drive.usedText || "" : ""; horizontalAlignment: Text.AlignRight; font.pixelSize: 12 }
                        Rectangle { width: 10; height: 10; radius: 2; color: Qt.rgba(info.tint.r, info.tint.g, info.tint.b, 0.2) }
                        Label { text: qsTr("Free"); opacity: 0.65; font.pixelSize: 12 }
                        Label { Layout.fillWidth: true; text: info.drive ? info.drive.freeText || "" : ""; horizontalAlignment: Text.AlignRight; font.pixelSize: 12 }
                        Item { width: 10; height: 10 }
                        Label { text: qsTr("Capacity"); font.bold: true; font.pixelSize: 12 }
                        Label { Layout.fillWidth: true; text: info.drive ? info.drive.sizeText || "" : ""; font.bold: true; horizontalAlignment: Text.AlignRight; font.pixelSize: 12 }
                    }
                    Shape {
                        implicitWidth: 84
                        implicitHeight: 84
                        preferredRendererType: Shape.CurveRenderer
                        ShapePath {
                            strokeColor: Qt.rgba(info.tint.r, info.tint.g, info.tint.b, 0.2)
                            strokeWidth: 14
                            fillColor: "transparent"
                            PathAngleArc { centerX: 42; centerY: 42; radiusX: 33; radiusY: 33; startAngle: 0; sweepAngle: 360 }
                        }
                        ShapePath {
                            strokeColor: info.drive && info.drive.nearlyFull ? theme.danger : theme.accent
                            strokeWidth: 14
                            fillColor: "transparent"
                            capStyle: ShapePath.FlatCap
                            PathAngleArc {
                                centerX: 42; centerY: 42; radiusX: 33; radiusY: 33
                                startAngle: -90
                                sweepAngle: 360 * (info.drive ? info.drive.usedFraction || 0 : 0)
                            }
                        }
                    }
                }
            }

            Section {
                id: previewSection
                sectionId: "preview"
                title: qsTr("Preview")
                readonly property string image: info.single && info.facts.isImage ? FeIcons.url(info.path)
                                              : info.previewed && info.previewed.image ? info.previewed.image : ""
                readonly property string text: info.previewed && info.previewed.text !== undefined ? info.previewed.text : ""
                visible: info.single && info.facts.exists === true && (image !== "" || text !== "")
                // Small, as a Mac's: the picture fits in 200 × 180, centered.
                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: previewImage.height
                    visible: previewSection.image !== ""
                    Rectangle {
                        // A PDF's page on white paper, as its viewer shows it.
                        visible: previewImage.status === Image.Ready && info.facts.kind !== "image"
                        anchors.centerIn: previewImage
                        width: previewImage.paintedWidth
                        height: previewImage.paintedHeight
                        color: "white"
                    }
                    Image {
                        id: previewImage
                        anchors.horizontalCenter: parent.horizontalCenter
                        // As big as the picture at most 200 × 180: no more room than it takes.
                        readonly property real ratio: implicitWidth > 0 ? implicitHeight / implicitWidth : 0
                        width: status === Image.Ready ? Math.min(Math.min(parent.width, 200), 180 / Math.max(ratio, 0.01)) : 0
                        height: status === Image.Ready ? width * ratio : 0
                        source: previewSection.open ? previewSection.image : ""
                        sourceSize.width: 400
                        sourceSize.height: 360
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                        smooth: true
                    }
                }
                Rectangle {
                    Layout.fillWidth: true
                    visible: previewSection.text !== ""
                    implicitHeight: Math.min(150, textPreview.implicitHeight + 16)
                    radius: Math.min(6, theme.radius)
                    color: theme.card
                    clip: true
                    Text {
                        id: textPreview
                        x: 8
                        y: 8
                        width: parent.width - 16
                        text: previewSection.text
                        textFormat: Text.PlainText
                        font.family: "monospace"
                        font.pixelSize: 11
                        color: info.Material.foreground
                        opacity: 0.85
                        wrapMode: Text.NoWrap
                        elide: Text.ElideRight
                    }
                }
            }

            Section {
                sectionId: "general"
                title: qsTr("General")
                Facts { list: info.generalRows }
                RowLayout {
                    visible: info.single && info.facts.exists === true
                    Layout.topMargin: 2
                    Button {
                        flat: true
                        text: qsTr("Show in File Explorer")
                        font.pixelSize: 12
                        onClicked: {
                            if (info.owned)
                                info.reveal(info.path)
                            else
                                explorer.openWindow(info.path)
                        }
                    }
                }
            }

            Section {
                sectionId: "more"
                title: qsTr("More Info")
                visible: info.moreRows.length > 0
                Facts { list: info.moreRows }
            }

            Section {
                id: sharing
                sectionId: "permissions"
                title: qsTr("Sharing & Permissions")
                startsOpen: false
                visible: info.single && info.facts.exists === true
                readonly property int bits: info.facts.modeBits || 0
                readonly property bool mine: info.facts.isMine === true
                property string error: ""
                function flip(bit) {
                    const error = explorer.setPermissions(info.path, sharing.bits ^ bit)
                    sharing.error = error
                    info.facts = explorer.info(info.path)
                }
                Label {
                    Layout.fillWidth: true
                    text: sharing.mine ? qsTr("You own this and can change who may do what.")
                         : qsTr("Owned by %1: only they can change this.").arg(info.facts.owner || "")
                    wrapMode: Text.WordWrap
                    font.pixelSize: 12
                    opacity: 0.7
                }
                GridLayout {
                    Layout.fillWidth: true
                    columns: 4
                    columnSpacing: 4
                    rowSpacing: 0
                    Label { text: qsTr("Who"); font.pixelSize: 12; opacity: 0.6; Layout.fillWidth: true }
                    Label { text: qsTr("Read"); font.pixelSize: 12; opacity: 0.6; Layout.preferredWidth: 44; horizontalAlignment: Text.AlignHCenter }
                    Label { text: qsTr("Write"); font.pixelSize: 12; opacity: 0.6; Layout.preferredWidth: 44; horizontalAlignment: Text.AlignHCenter }
                    Label { text: info.facts.isDir ? qsTr("Enter") : qsTr("Run"); font.pixelSize: 12; opacity: 0.6; Layout.preferredWidth: 44; horizontalAlignment: Text.AlignHCenter }
                    Repeater {
                        model: [
                            { who: qsTr("%1 (owner)").arg(info.facts.owner || ""), shift: 6 },
                            { who: qsTr("%1 (group)").arg(info.facts.group || ""), shift: 3 },
                            { who: qsTr("Everyone"), shift: 0 }
                        ]
                        delegate: Item {
                            id: whoRow
                            required property var modelData
                            Layout.columnSpan: 4
                            Layout.fillWidth: true
                            implicitHeight: 32
                            RowLayout {
                                anchors.fill: parent
                                spacing: 4
                                Label { Layout.fillWidth: true; text: whoRow.modelData.who; font.pixelSize: 12; elide: Text.ElideRight }
                                Repeater {
                                    model: [4, 2, 1]
                                    delegate: CheckBox {
                                        required property int modelData
                                        Layout.preferredWidth: 44
                                        padding: 0
                                        enabled: sharing.mine
                                        checked: (sharing.bits & (modelData << whoRow.modelData.shift)) !== 0
                                        onClicked: sharing.flip(modelData << whoRow.modelData.shift)
                                    }
                                }
                            }
                        }
                    }
                }
                Label {
                    text: (info.facts.permissions || "") + "  (" + (info.facts.mode || "") + ")"
                    font.family: "monospace"
                    font.pixelSize: 12
                    opacity: 0.7
                }
                Label {
                    visible: sharing.error !== ""
                    Layout.fillWidth: true
                    text: sharing.error
                    color: theme.danger
                    wrapMode: Text.WordWrap
                    font.pixelSize: 12
                }
            }

            Section {
                sectionId: "drive"
                title: qsTr("Drive")
                startsOpen: false
                visible: info.single && info.facts.volumeRoot !== undefined
                Facts {
                    list: info.rows([[qsTr("On"), info.facts.volumeName ? info.facts.volumeName + " (" + info.facts.volumeRoot + ")" : info.facts.volumeRoot],
                                     [qsTr("File system"), (info.facts.volumeType || "").toUpperCase() + (info.facts.volumeReadOnly ? " · " + qsTr("read-only") : "")],
                                     [qsTr("Device"), info.facts.volumeDevice],
                                     [qsTr("Free"), qsTr("%1 free of %2").arg(info.facts.volumeFreeText).arg(info.facts.volumeTotalText)]])
                }
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 6
                    radius: 2
                    color: Qt.rgba(info.tint.r, info.tint.g, info.tint.b, 0.12)
                    Rectangle {
                        height: parent.height
                        radius: 2
                        width: parent.width * Math.max(0, Math.min(1, info.facts.volumeUsedFraction || 0))
                        color: (info.facts.volumeUsedFraction || 0) >= 0.9 ? theme.danger : theme.accent
                    }
                }
            }

            Section {
                sectionId: "checksum"
                title: qsTr("Checksum")
                startsOpen: false
                visible: info.single && info.facts.exists === true && info.facts.isDir === false
                TextEdit {
                    Layout.fillWidth: true
                    visible: info.sha !== ""
                    text: "SHA-256: " + info.sha
                    readOnly: true
                    selectByMouse: true
                    wrapMode: TextEdit.WrapAnywhere
                    font.family: "monospace"
                    font.pixelSize: 11
                    color: info.Material.foreground
                    selectionColor: theme.accent
                }
                Button {
                    visible: info.sha === ""
                    flat: true
                    text: info.hashing ? qsTr("Calculating SHA-256…") : qsTr("Calculate SHA-256")
                    enabled: !info.hashing
                    font.pixelSize: 12
                    onClicked: {
                        info.hashing = true
                        explorer.checksum(info.path)
                    }
                }
            }
        }
    }
}
