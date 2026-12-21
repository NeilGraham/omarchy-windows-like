import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// Before a shortcut that isn't executable (a downloaded one) starts anything:
// its file's name, not the one it gives itself, and the whole command. Cancel
// has the focus, as in ConfirmDialog.
Dialog {
    id: dialog
    property string path: ""
    property string command: ""
    signal allowed(string path, string command)

    function ask(file, what) {
        path = file
        command = what
        open()
    }

    // In the middle, or by a point of the window, as the wizard is.
    property var near: null
    parent: Overlay.overlay
    x: parent ? Math.round(Math.max(8, Math.min(parent.width - width - 8, near ? near.x + 40 : (parent.width - width) / 2))) : 0
    y: parent ? Math.round(Math.max(8, Math.min(parent.height - height - 8, near ? near.y - 40 : (parent.height - height) / 2))) : 0
    modal: true
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.3) }
    focus: true
    width: Math.min(480, parent ? parent.width - 32 : 480)
    title: qsTr("Allow this shortcut to start a program?")
    onOpened: cancelButton.forceActiveFocus()
    onAccepted: allowed(path, command)

    readonly property color ink: theme.foreground
    background: Rectangle {
        radius: Math.max(8, theme.radius)
        color: theme.card
        border.color: Qt.rgba(dialog.ink.r, dialog.ink.g, dialog.ink.b, 0.14)
    }
    header: Label {
        text: dialog.title
        padding: 24
        bottomPadding: 0
        font.pixelSize: 18
        font.weight: Font.DemiBold
        wrapMode: Text.WordWrap
    }

    ColumnLayout {
        width: parent.width
        spacing: 12
        // What a stranger's file says is only ever text.
        Label {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: qsTr("'%1' wasn't made here, and may have come from the internet. It would run this command:").arg(explorer.nameOf(dialog.path))
            wrapMode: Text.Wrap
        }
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(120, commandText.implicitHeight + 16)
            radius: Math.min(6, theme.radius)
            color: Qt.rgba(dialog.ink.r, dialog.ink.g, dialog.ink.b, 0.06)
            border.width: commandText.activeFocus ? 1 : 0
            border.color: theme.accent
            ScrollView {
                anchors.fill: parent
                anchors.margins: 8
                clip: true
                TextArea {
                    id: commandText
                    readOnly: true
                    textFormat: TextEdit.PlainText
                    text: dialog.command
                    wrapMode: TextEdit.Wrap
                    font.family: "monospace"
                    font.pixelSize: 12
                    Accessible.name: qsTr("Command")
                    padding: 0
                    topPadding: 0
                    bottomPadding: 0
                    leftPadding: 2
                    rightPadding: 12
                    KeyNavigation.priority: KeyNavigation.BeforeItem
                    KeyNavigation.tab: allowButton
                    background: null
                }
            }
        }
        Label {
            Layout.fillWidth: true
            text: qsTr("Allow it only if you trust where it came from. It won't ask again.")
            wrapMode: Text.WordWrap
        }
    }

    footer: DialogButtonBox {
        background: Item {}
        Button {
            id: allowButton
            text: qsTr("Allow launching")
            Keys.onReturnPressed: clicked()
            Keys.onEnterPressed: clicked()
            DialogButtonBox.buttonRole: DialogButtonBox.AcceptRole
        }
        Button {
            id: cancelButton
            text: qsTr("Cancel")
            Keys.onReturnPressed: clicked()
            Keys.onEnterPressed: clicked()
            DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
        }
    }
}
