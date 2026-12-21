import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "FeIcons.js" as FeIcons

// The preview pane at the right of the list (Alt + P), as Windows 11's: the
// one file selected, as big as the pane lets it be, with its name and a few
// facts under it. It is what Get Info shows at its top (Explorer::preview: a
// picture, a video's frame, a song's cover, a PDF's first page, a text's
// start), made in the background, once the selection has rested on the file
// for a moment, and never for a file that is too big for a glance.
Rectangle {
    id: pane
    // What is selected in the window: [{ path, name, isDir, … }].
    property var selection: []
    property bool active: true
    // How long the selection must rest: arrows held down pass files by.
    property int rest: 250

    readonly property color tint: Material.foreground
    readonly property var chosen: selection.length === 1 ? selection[0] : null
    // The file to show; only the path, so that a list read again (the same
    // file, a new item) doesn't start it over.
    readonly property string wanted: active && chosen !== null && chosen.isDir !== true ? chosen.path : ""
    // The one shown, with what came of it (null: still being made).
    property var file: null
    property var made: null
    property var facts: null
    readonly property bool tooBig: file !== null && file.size > limit(file.kind)
    readonly property string image: file === null || tooBig ? "" : file.isImage ? FeIcons.url(file.path)
                                  : made && made.image ? made.image : ""
    readonly property string text: made && made.text !== undefined ? made.text : ""
    readonly property bool waiting: wanted !== "" && !tooBig && (file === null || (file.isImage ? picture.status === Image.Loading : made === null))

    // A video is only opened, a picture is read whole.
    function limit(kind) {
        const mb = 1024 * 1024
        return kind === "video" || kind === "audio" ? 8192 * mb : 100 * mb
    }

    onWantedChanged: {
        // Gone at once: a preview under another file's selection would be wrong.
        file = null
        made = null
        facts = null
        if (wanted === "")
            settle.stop()
        else
            settle.restart()
    }
    Timer {
        id: settle
        interval: pane.rest
        onTriggered: {
            pane.file = pane.chosen
            if (pane.tooBig)
                return
            explorer.inspect(pane.wanted)
            if (pane.file.isImage !== true)
                explorer.preview(pane.wanted)
        }
    }
    Connections {
        target: explorer
        function onPreviewed(path, result) { if (pane.file !== null && path === pane.file.path) pane.made = result }
        function onInspected(path, result) { if (pane.file !== null && path === pane.file.path) pane.facts = result }
    }

    color: theme.card

    Rectangle {
        anchors.left: parent.left
        width: 1
        height: parent.height
        color: Qt.rgba(pane.tint.r, pane.tint.g, pane.tint.b, 0.12)
    }

    Label {
        anchors.centerIn: parent
        width: parent.width - 32
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        opacity: 0.65
        visible: text !== ""
        text: pane.chosen === null ? qsTr("Select a file to preview")
            : pane.chosen.isDir === true ? qsTr("No preview available")
            : pane.tooBig ? qsTr("This file is too big to preview")
            : pane.waiting || pane.image !== "" && picture.status !== Image.Error || pane.text !== "" ? ""
            : qsTr("No preview available")
    }
    BusyIndicator {
        anchors.centerIn: parent
        // Only what takes a while: a flash of it would be a flicker.
        visible: slow.shown && pane.waiting
        running: visible
        Timer {
            id: slow
            property bool shown: false
            interval: 600
            running: pane.waiting
            onRunningChanged: if (!running) shown = false
            onTriggered: shown = true
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 14
        spacing: 10
        visible: pane.file !== null

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            Rectangle {
                // A PDF's page on white paper, as its viewer shows it.
                visible: picture.visible && pane.file !== null && pane.file.isImage !== true
                anchors.centerIn: picture
                width: picture.paintedWidth
                height: picture.paintedHeight
                color: "white"
            }
            Image {
                id: picture
                anchors.centerIn: parent
                visible: pane.image !== "" && status === Image.Ready
                // As big as there is room for, never bigger than it is.
                width: Math.min(parent.width, implicitWidth)
                height: Math.min(parent.height, implicitHeight)
                source: pane.image
                sourceSize: Qt.size(1024, 1024)
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                cache: false
                smooth: true
            }
            Rectangle {
                anchors.fill: parent
                visible: pane.text !== ""
                radius: Math.min(6, theme.radius)
                color: Qt.rgba(pane.tint.r, pane.tint.g, pane.tint.b, 0.04)
                clip: true
                Text {
                    x: 10
                    y: 10
                    width: parent.width - 20
                    text: pane.text
                    textFormat: Text.PlainText
                    font.family: "monospace"
                    font.pixelSize: 11
                    color: pane.tint
                    opacity: 0.85
                    wrapMode: Text.Wrap
                }
            }
        }

        Label {
            Layout.fillWidth: true
            text: pane.file !== null ? pane.file.name || explorer.nameOf(pane.file.path) : ""
            textFormat: Text.PlainText
            font.weight: Font.DemiBold
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            maximumLineCount: 2
            elide: Text.ElideRight
        }
        Repeater {
            model: {
                if (pane.file === null)
                    return []
                const rows = []
                if (pane.file.typeText)
                    rows.push([qsTr("Type"), pane.file.typeText])
                if (pane.file.size >= 0)
                    rows.push([qsTr("Size"), explorer.formatSize(pane.file.size)])
                if (pane.file.modifiedText)
                    rows.push([qsTr("Date modified"), pane.file.modifiedText])
                // Dimensions, or a song's length and title.
                for (const r of (pane.facts && pane.facts.media || []).slice(0, 3))
                    rows.push([r.label, r.value])
                return rows
            }
            delegate: RowLayout {
                required property var modelData
                Layout.fillWidth: true
                Layout.topMargin: -6
                spacing: 10
                Label { text: modelData[0]; font.pixelSize: 12; opacity: 0.6; Layout.preferredWidth: 90; elide: Text.ElideRight }
                Label { text: modelData[1]; textFormat: Text.PlainText; font.pixelSize: 12; Layout.fillWidth: true; elide: Text.ElideRight }
            }
        }
    }
}
