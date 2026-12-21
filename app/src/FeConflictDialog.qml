import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// Pasting or dropping over what is there: Windows' Replace or Skip Files.
Dialog {
    id: dialog
    property string folderPath: ""
    property var names: []
    // What to do with the answer: replace, skip or keep. Pastes unless given.
    property var then: null
    function ask(dir, conflicts, action) {
        folderPath = dir
        names = conflicts
        then = action || (policy => explorer.paste(dir, policy))
        open()
    }
    function answer(policy) {
        close()
        then(policy)
    }
    parent: Overlay.overlay
    anchors.centerIn: parent
    modal: true
    width: Math.min(500, parent ? parent.width - 32 : 500)
    title: qsTr("Replace or skip files")
    onOpened: keepButton.forceActiveFocus()
    ColumnLayout {
        width: parent.width
        spacing: 10
        Label {
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            text: dialog.names.length === 1
                  ? qsTr("The destination already has a file named '%1'.").arg(dialog.names[0])
                  : qsTr("The destination has %n item(s) with the same names.", "", dialog.names.length)
        }
        Button {
            Layout.fillWidth: true
            text: qsTr("Replace them")
            onClicked: dialog.answer("replace")
        }
        Button {
            Layout.fillWidth: true
            text: qsTr("Skip them")
            onClicked: dialog.answer("skip")
        }
        Button {
            id: keepButton
            Layout.fillWidth: true
            highlighted: true
            text: qsTr("Keep both (number the new ones)")
            onClicked: dialog.answer("keep")
        }
    }
    footer: DialogButtonBox {
        Button { text: qsTr("Cancel"); DialogButtonBox.buttonRole: DialogButtonBox.RejectRole }
    }
}
