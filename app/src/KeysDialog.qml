import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// An app's keyboard shortcuts, in a window of their own.
AppDialog {
    id: help
    // A key, then what it does, and so on.
    property var keys: []
    property int columns: 2
    // F1 shows them: here it hides them again.
    property bool withF1: false

    wide: grid.implicitWidth + leftPadding + rightPadding
    title: qsTr("Keyboard shortcuts")
    onOpened: closeButton.forceActiveFocus()

    contentItem: GridLayout {
        id: grid
        columns: help.columns
        columnSpacing: 28
        rowSpacing: 8
        Repeater {
            model: help.keys
            delegate: Label {
                required property var modelData
                required property int index
                text: modelData
                font.bold: index % 2 === 0
            }
        }
    }
    footer: DialogButtonBox {
        background: Item {}
        Button {
            id: closeButton
            text: qsTr("Close")
            Keys.onPressed: event => { if (help.withF1 && event.key === Qt.Key_F1) help.close() }
            DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
        }
    }
}
