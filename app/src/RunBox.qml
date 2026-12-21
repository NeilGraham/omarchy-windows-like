import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "FeIcons.js" as FeIcons

// The Run box, as Windows': what to open, OK, Cancel and Browse, and what was
// opened before in a list (F4, or Alt + Down; Up and Down go through it in the
// box). The window is as big as what shows, so clicks beside it are the
// others': the list opens above, where there is room.
Window {
    id: win
    color: "transparent"
    visible: false
    width: 430
    height: card.height + (listOpen ? list.height + 6 : 0)
    title: qsTr("Run")

    Material.theme: theme.dark ? Material.Dark : Material.Light
    Material.accent: theme.accent
    Material.background: theme.card
    Material.foreground: theme.foreground
    Material.roundedScale: theme.radius
    readonly property color ink: theme.foreground

    property bool listOpen: false
    property string error: ""
    // Where Up and Down are in what was run before; -1: what is typed.
    property int at: 0

    Component.onCompleted: {
        runBox.attach(win)
        field.text = runBox.history.length > 0 ? runBox.history[0] : ""
        appear()
    }
    function appear() {
        visible = true
        runBox.takeKeyboard(win)
        field.forceActiveFocus()
        field.selectAll()
    }
    Connections {
        target: runBox
        function onAskedAgain() { if (win.visible) win.appear() }
    }

    function pick(index) {
        if (index < 0 || index >= runBox.history.length)
            return
        at = index
        field.text = runBox.history[index]
        field.selectAll()
        error = ""
    }
    function accept() {
        if (listOpen) {
            listOpen = false
            return
        }
        if (field.text.trim() === "")
            return
        error = runBox.run(field.text)
        if (error === "")
            Qt.quit()
        else
            field.selectAll()
    }
    function cancel() {
        if (listOpen)
            listOpen = false
        else
            Qt.quit()
    }
    function browse() {
        listOpen = false
        // Out of the way of the picker, which opens under this layer.
        visible = false
        fileActions.shortcuts.browse(null, explorer.home, path => {
            if (path !== "")
                field.text = path.includes(" ") ? "\"" + path + "\"" : path
            error = ""
            appear()
        })
    }

    component Press: Button {
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        hoverEnabled: true
        Keys.onReturnPressed: clicked()
        Keys.onEnterPressed: clicked()
    }

    Item {
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: win.cancel()

        // What was run before.
        Rectangle {
            id: list
            visible: win.listOpen
            width: parent.width
            height: Math.min(8, lines.count) * 32 + 12
            radius: Math.max(6, Math.min(10, theme.radius))
            color: theme.card
            border.color: Qt.rgba(win.ink.r, win.ink.g, win.ink.b, 0.2)
            ListView {
                id: lines
                anchors.fill: parent
                anchors.margins: 6
                clip: true
                model: runBox.history
                currentIndex: win.at
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar {}
                delegate: Rectangle {
                    id: line
                    required property int index
                    required property string modelData
                    width: lines.width
                    height: 32
                    radius: Math.min(4, theme.radius)
                    color: Qt.rgba(win.ink.r, win.ink.g, win.ink.b, line.index === win.at ? 0.12 : pointer.containsMouse ? 0.07 : 0)
                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        x: 10
                        width: parent.width - 20
                        text: line.modelData
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                    }
                    MouseArea {
                        id: pointer
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: {
                            win.pick(line.index)
                            win.listOpen = false
                            field.forceActiveFocus()
                        }
                    }
                }
            }
        }

        Rectangle {
            id: card
            anchors.bottom: parent.bottom
            width: parent.width
            height: column.implicitHeight + 32
            radius: Math.max(8, theme.radius)
            color: theme.card
            border.color: Qt.rgba(win.ink.r, win.ink.g, win.ink.b, 0.2)

            ColumnLayout {
                id: column
                x: 18
                y: 16
                width: parent.width - 36
                spacing: 12
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Icon { path: FeIcons.command; size: 18; color: theme.accent }
                    Label { Layout.fillWidth: true; text: qsTr("Run"); font.weight: Font.DemiBold }
                    ToolButton {
                        id: closeButton
                        implicitWidth: 28
                        implicitHeight: 28
                        hoverEnabled: true
                        focusPolicy: Qt.NoFocus
                        Accessible.name: qsTr("Close")
                        onClicked: Qt.quit()
                        background: Rectangle { radius: Math.min(4, theme.radius); color: Qt.rgba(win.ink.r, win.ink.g, win.ink.b, closeButton.hovered ? 0.1 : 0) }
                        contentItem: Item { Icon { anchors.centerIn: parent; path: FeIcons.close; size: 13; color: theme.foreground } }
                    }
                }
                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: qsTr("Type the name of a program, folder, document, or Internet resource, and it will be opened for you.")
                }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10
                    Label { text: qsTr("Open:") }
                    TextField {
                        id: field
                        Layout.fillWidth: true
                        Layout.preferredHeight: 36
                        topPadding: 0
                        bottomPadding: 0
                        leftPadding: 10
                        rightPadding: 36
                        selectByMouse: true
                        Accessible.name: qsTr("Open")
                        onAccepted: win.accept()
                        onTextEdited: { win.error = ""; win.at = -1 }
                        Keys.onPressed: event => {
                            if (event.key === Qt.Key_F4 || ((event.modifiers & Qt.AltModifier) && (event.key === Qt.Key_Down || event.key === Qt.Key_Up)))
                                win.listOpen = !win.listOpen && runBox.history.length > 0
                            else if (event.key === Qt.Key_Down)
                                win.pick(win.at + 1)
                            else if (event.key === Qt.Key_Up)
                                win.pick(win.at - 1)
                            else
                                return
                            event.accepted = true
                        }
                        background: Rectangle {
                            radius: Math.min(6, theme.radius)
                            color: Qt.rgba(win.ink.r, win.ink.g, win.ink.b, 0.05)
                            border.width: 1
                            border.color: field.activeFocus ? theme.accent : Qt.rgba(win.ink.r, win.ink.g, win.ink.b, 0.25)
                        }
                        ToolButton {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: 32
                            height: 32
                            enabled: runBox.history.length > 0
                            focusPolicy: Qt.NoFocus
                            Accessible.name: qsTr("What was opened before")
                            onClicked: { win.listOpen = !win.listOpen; field.forceActiveFocus() }
                            background: Item {}
                            contentItem: Item { Icon { anchors.centerIn: parent; path: FeIcons.chevronDown; size: 14; color: theme.foreground; opacity: runBox.history.length > 0 ? 1 : 0.35 } }
                        }
                    }
                }
                Label {
                    Layout.fillWidth: true
                    visible: win.error !== ""
                    text: win.error
                    textFormat: Text.PlainText
                    color: theme.danger
                    wrapMode: Text.Wrap
                }
                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 2
                    spacing: 8
                    Press { text: qsTr("OK"); highlighted: true; enabled: field.text.trim() !== ""; onClicked: win.accept() }
                    Press { text: qsTr("Cancel"); onClicked: Qt.quit() }
                    Press { text: qsTr("Browse…"); onClicked: win.browse() }
                }
            }
        }
    }
}
