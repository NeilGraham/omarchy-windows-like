import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// Asks before something that can't be taken back, in the app's own style:
// what will happen, an optional tick box (also remove what's left behind),
// and the action by name rather than "OK". Cancel has the focus, so Enter on
// a dialog that came up unexpectedly does nothing.
Dialog {
    id: dialog
    property string text: ""
    property string confirmText: qsTr("OK")
    property string optionText: ""
    property bool optionChecked: false
    property var whenAccepted: null
    property var whenRejected: null

    // ask({ title, text, confirmText, optionText, accepted: checked => …, rejected: () => … })
    function ask(question) {
        title = question.title || ""
        text = question.text || ""
        confirmText = question.confirmText || qsTr("OK")
        optionText = question.optionText || ""
        optionChecked = false
        whenAccepted = question.accepted || null
        whenRejected = question.rejected || null
        open()
    }

    parent: Overlay.overlay
    anchors.centerIn: parent
    modal: true
    width: Math.min(480, parent ? parent.width - 32 : 480)
    onOpened: { cancelButton.forceActiveFocus(); focusAgain.restart() }
    // A menu it was chosen from gives the keys back to what had them as it goes.
    property Timer focusAgain: Timer { interval: 150; onTriggered: if (dialog.opened && !footer.activeFocus) cancelButton.forceActiveFocus() }

    // Its own background in the theme's colors, as Windows' dialogs have,
    // rather than Material's (which some renderers leave see-through).
    readonly property color ink: theme.foreground
    background: Rectangle {
        radius: Math.max(8, theme.radius)
        color: theme.card
        border.color: Qt.rgba(dialog.ink.r, dialog.ink.g, dialog.ink.b, 0.14)
    }
    // The title on the same background (Material's own is a shade apart).
    header: Label {
        text: dialog.title
        visible: text !== ""
        padding: 24
        bottomPadding: 0
        font.pixelSize: 18
        font.weight: Font.DemiBold
        wrapMode: Text.WordWrap
    }
    onAccepted: if (whenAccepted) whenAccepted(optionChecked)
    onRejected: if (whenRejected) whenRejected()

    ColumnLayout {
        width: parent.width
        spacing: 12
        Label {
            Layout.fillWidth: true
            text: dialog.text
            wrapMode: Text.WordWrap
        }
        CheckBox {
            Layout.fillWidth: true
            visible: dialog.optionText !== ""
            text: dialog.optionText
            checked: dialog.optionChecked
            onToggled: dialog.optionChecked = checked
        }
    }

    footer: DialogButtonBox {
        // On the dialog's own background, not a box of Material's.
        background: Item {}
        Button {
            text: dialog.confirmText
            highlighted: true
            DialogButtonBox.buttonRole: DialogButtonBox.AcceptRole
        }
        Button {
            id: cancelButton
            text: qsTr("Cancel")
            DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
        }
    }
}
