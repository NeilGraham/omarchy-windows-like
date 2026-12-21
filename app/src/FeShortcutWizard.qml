import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "FeIcons.js" as FeIcons

// New > Shortcut: Windows' Create Shortcut wizard. What to open first (a file,
// a folder, a program or a command, a web address), then its name. Enter goes
// on, Esc gives up, and the arrow at the top (or Alt + Left) goes back.
Dialog {
    id: wizard
    property string folder: ""
    property int step: 0
    signal made(string path)
    // Back from Browse's window.
    signal returned()

    property var checked: ({ kind: "", hint: "" })
    property string error: ""
    // The name offered last: typed over, it is kept if the location changes.
    property string offered: ""
    readonly property bool ready: step === 0 ? checked.kind !== "" : fileActions.shortcuts.cleanName(nameField.text) !== ""

    function begin() {
        step = 0
        error = ""
        offered = ""
        place.text = ""
        nameField.text = ""
        checked = { kind: "", hint: "" }
        open()
    }
    function next() {
        if (!ready)
            return
        if (step === 0) {
            const name = fileActions.shortcuts.suggest(place.text)
            if (nameField.text === offered)
                nameField.text = name
            offered = name
            step = 1
            focusField()
            return
        }
        const path = fileActions.shortcuts.create(folder, place.text, nameField.text)
        if (path === "") {
            error = fileActions.shortcuts.lastError()
            return
        }
        close()
        made(path)
    }
    function back() {
        if (step === 0)
            return
        step = 0
        error = ""
        focusField()
    }
    function focusField() {
        const field = step === 0 ? place : nameField
        field.forceActiveFocus()
        field.selectAll()
    }
    function browse() {
        fileActions.shortcuts.browse(place.Window.window, explorer.home, path => {
            if (!wizard.visible)
                return
            // A name with spaces is one thing, not a command with arguments.
            if (path !== "")
                place.text = path.includes(" ") ? "\"" + path + "\"" : path
            back_.restart()
        })
    }
    // Once the picker's window has gone, and the keys with it.
    Timer { id: back_; interval: 350; onTriggered: if (wizard.visible) { wizard.returned(); wizard.focusField() } }

    // In the middle, or by a point of the window (the desktop, which windows
    // may cover: where it was clicked it can be seen).
    property var near: null
    parent: Overlay.overlay
    x: parent ? Math.round(Math.max(8, Math.min(parent.width - width - 8, near ? near.x - 60 : (parent.width - width) / 2))) : 0
    y: parent ? Math.round(Math.max(8, Math.min(parent.height - height - 8, near ? near.y - 40 : (parent.height - height) / 2))) : 0
    modal: true
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.3) }
    focus: true
    // Not lost to a click beside it.
    closePolicy: Popup.CloseOnEscape
    width: Math.min(520, parent ? parent.width - 32 : 520)
    title: qsTr("Create Shortcut")
    onOpened: focusField()

    readonly property color ink: theme.foreground
    background: Rectangle {
        radius: Math.max(8, theme.radius)
        color: theme.card
        border.color: Qt.rgba(wizard.ink.r, wizard.ink.g, wizard.ink.b, 0.14)
    }

    // A box to type in, as the app's others are.
    component Field: TextField {
        id: field
        Layout.fillWidth: true
        Layout.preferredHeight: 36
        topPadding: 0
        bottomPadding: 0
        leftPadding: 10
        rightPadding: 10
        selectByMouse: true
        onAccepted: wizard.next()
        background: Rectangle {
            radius: Math.min(6, theme.radius)
            color: Qt.rgba(wizard.ink.r, wizard.ink.g, wizard.ink.b, 0.05)
            border.width: 1
            border.color: field.activeFocus ? theme.accent : Qt.rgba(wizard.ink.r, wizard.ink.g, wizard.ink.b, 0.25)
        }
    }
    // Enter presses the button it is on, as in Windows.
    component Press: Button {
        hoverEnabled: true
        Keys.onReturnPressed: clicked()
        Keys.onEnterPressed: clicked()
    }

    header: RowLayout {
        spacing: 6
        ToolButton {
            id: backArrow
            Layout.leftMargin: 12
            Layout.topMargin: 14
            implicitWidth: 34
            implicitHeight: 34
            hoverEnabled: true
            enabled: wizard.step === 1
            Accessible.name: qsTr("Back")
            ToolTip.visible: hovered
            ToolTip.delay: 600
            ToolTip.text: qsTr("Back (Alt+Left)")
            Keys.onReturnPressed: clicked()
            Keys.onEnterPressed: clicked()
            onClicked: wizard.back()
            background: Rectangle {
                radius: Math.min(6, theme.radius)
                color: Qt.rgba(wizard.ink.r, wizard.ink.g, wizard.ink.b, backArrow.down ? 0.12 : backArrow.hovered || backArrow.visualFocus ? 0.07 : 0)
            }
            contentItem: Item {
                Icon {
                    anchors.centerIn: parent
                    path: FeIcons.back
                    size: 18
                    mirrorable: true
                    color: theme.foreground
                    opacity: backArrow.enabled ? 1 : 0.35
                }
            }
        }
        Icon {
            Layout.topMargin: 14
            path: FeIcons.shortcut
            size: 18
            color: theme.accent
        }
        Label {
            Layout.fillWidth: true
            Layout.topMargin: 14
            text: wizard.title
            font.pixelSize: 14
            elide: Text.ElideRight
        }
    }

    // Both pages at once, so the dialog is one size.
    contentItem: StackLayout {
        currentIndex: wizard.step

        ColumnLayout {
            spacing: 10
            Label {
                Layout.fillWidth: true
                text: qsTr("What item would you like to create a shortcut for?")
                font.pixelSize: 18
                font.weight: Font.DemiBold
                wrapMode: Text.WordWrap
            }
            Label {
                Layout.fillWidth: true
                text: qsTr("A file, a folder, a program or a command with its arguments, or a web address.")
                wrapMode: Text.WordWrap
                opacity: 0.8
            }
            Label {
                Layout.fillWidth: true
                Layout.topMargin: 4
                text: qsTr("Type the location of the item:")
                wrapMode: Text.WordWrap
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Field {
                    id: place
                    Accessible.name: qsTr("Location of the item")
                    onTextChanged: wizard.checked = fileActions.shortcuts.check(text)
                }
                Press {
                    visible: fileActions.shortcuts.canBrowse
                    text: qsTr("Browse…")
                    onClicked: wizard.browse()
                }
            }
            Label {
                Layout.fillWidth: true
                // Two lines kept for it, so nothing moves while typing.
                Layout.preferredHeight: 34
                textFormat: Text.PlainText
                text: wizard.checked.hint || ""
                font.pixelSize: 12
                opacity: 0.8
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
            Item { Layout.fillHeight: true }
        }

        ColumnLayout {
            spacing: 10
            Label {
                Layout.fillWidth: true
                text: qsTr("What would you like to name the shortcut?")
                font.pixelSize: 18
                font.weight: Font.DemiBold
                wrapMode: Text.WordWrap
            }
            Label {
                Layout.fillWidth: true
                Layout.topMargin: 4
                text: qsTr("Type a name for this shortcut:")
                wrapMode: Text.WordWrap
            }
            Field {
                id: nameField
                Accessible.name: qsTr("Name of the shortcut")
                onTextEdited: wizard.error = ""
            }
            Label {
                Layout.fillWidth: true
                visible: wizard.error !== ""
                textFormat: Text.PlainText
                text: wizard.error
                color: theme.danger
                font.pixelSize: 12
                wrapMode: Text.Wrap
            }
            Item { Layout.fillHeight: true }
        }
    }

    footer: RowLayout {
        spacing: 8
        Item { Layout.fillWidth: true }
        Press {
            Layout.bottomMargin: 14
            Layout.preferredWidth: Math.max(96, implicitWidth)
            text: wizard.step === 0 ? qsTr("Next") : qsTr("Finish")
            highlighted: true
            enabled: wizard.ready
            onClicked: wizard.next()
        }
        Press {
            Layout.bottomMargin: 14
            Layout.rightMargin: 20
            Layout.preferredWidth: Math.max(96, implicitWidth)
            text: qsTr("Cancel")
            onClicked: wizard.reject()
        }
    }

    Shortcut { sequences: ["Alt+Left"]; enabled: wizard.visible && wizard.step === 1; onActivated: wizard.back() }
}
