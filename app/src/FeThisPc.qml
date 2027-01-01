import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "FeIcons.js" as FeIcons

// This PC: every drive there is, with how full it is, then network
// locations. A drive that isn't mounted is mounted when opened.
Flickable {
    id: pc
    property string chosenId: ""
    readonly property color tint: Material.foreground

    signal openDrive(var drive)
    // A middle click on a drive: in a tab behind this one.
    signal openedInTab(string path)
    signal menuRequested(var drive, real x, real y)
    signal propertiesRequested(var drive)
    // A right-click on nothing; the button after the network locations.
    signal backgroundMenuRequested(real x, real y)
    signal addNetwork()
    property bool canAdd: false

    clip: true
    contentHeight: column.implicitHeight + 32
    boundsBehavior: Flickable.StopAtBounds
    interactive: false
    ScrollBar.vertical: FeScrollBar { view: pc }
    FeWheel { view: pc }

    function focusFirst() {
        if (driveRepeater.count > 0)
            driveRepeater.itemAt(0).forceActiveFocus()
    }

    MouseArea {
        width: pc.width
        height: Math.max(pc.height, pc.contentHeight)
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onPressed: pc.chosenId = ""
        onClicked: mouse => {
            if (mouse.button !== Qt.RightButton)
                return
            const at = mapToItem(pc, mouse.x, mouse.y)
            pc.backgroundMenuRequested(at.x, at.y)
        }
    }

    component Section: RowLayout {
        id: section
        property string title
        property bool open: true
        signal toggled()
        spacing: 6
        ToolButton {
            implicitWidth: 28
            implicitHeight: 28
            focusPolicy: Qt.NoFocus
            onClicked: section.toggled()
            contentItem: Item {
                Icon {
                    anchors.centerIn: parent
                    path: section.open ? FeIcons.chevronDown : FeIcons.chevronRight
                    size: 14
                    color: theme.foreground
                    mirrorable: true
                }
            }
        }
        Label {
            text: section.title
            font.pixelSize: 15
            font.weight: Font.DemiBold
            color: theme.accent
            MouseArea { anchors.fill: parent; onClicked: section.toggled() }
        }
        Rectangle {
            Layout.fillWidth: true
            Layout.leftMargin: 8
            height: 1
            color: Qt.rgba(section.tintColor.r, section.tintColor.g, section.tintColor.b, 0.1)
        }
        readonly property color tintColor: theme.foreground
    }

    property bool drivesOpen: true
    property bool networkOpen: true

    ColumnLayout {
        id: column
        x: 20
        y: 12
        width: pc.width - 40
        spacing: 8

        Section {
            Layout.fillWidth: true
            title: qsTr("Devices and drives")
            open: pc.drivesOpen
            onToggled: pc.drivesOpen = !pc.drivesOpen
        }
        Flow {
            Layout.fillWidth: true
            visible: pc.drivesOpen
            spacing: 6
            Repeater {
                id: driveRepeater
                model: drives.drives
                delegate: FeDriveTile {
                    required property var modelData
                    entry: modelData
                    chosen: pc.chosenId === modelData.id
                    onClicked: pc.chosenId = modelData.id
                    onActivated: pc.openDrive(modelData)
                    onMiddleClicked: if (modelData.mounted && modelData.path) pc.openedInTab(modelData.path)
                    onPropertiesRequested: pc.propertiesRequested(modelData)
                    onMenuRequested: (x, y) => {
                        pc.chosenId = modelData.id
                        const at = mapToItem(pc, x, y)
                        pc.menuRequested(modelData, at.x, at.y)
                    }
                }
            }
        }
        Label {
            visible: pc.drivesOpen && drives.drives.length === 0
            text: drives.busy ? qsTr("Looking for drives…") : qsTr("No drives found.")
            opacity: 0.65
            Layout.leftMargin: 34
        }

        Section {
            Layout.fillWidth: true
            Layout.topMargin: 12
            visible: drives.network.length > 0 || pc.canAdd
            title: qsTr("Network locations")
            open: pc.networkOpen
            onToggled: pc.networkOpen = !pc.networkOpen
        }
        Flow {
            Layout.fillWidth: true
            visible: pc.networkOpen && (drives.network.length > 0 || pc.canAdd)
            spacing: 6
            Repeater {
                model: drives.network
                delegate: FeDriveTile {
                    required property var modelData
                    entry: modelData
                    chosen: pc.chosenId === modelData.id
                    onClicked: pc.chosenId = modelData.id
                    onActivated: pc.openDrive(modelData)
                    onMiddleClicked: if (modelData.mounted && modelData.path) pc.openedInTab(modelData.path)
                    onPropertiesRequested: pc.propertiesRequested(modelData)
                    onMenuRequested: (x, y) => {
                        pc.chosenId = modelData.id
                        const at = mapToItem(pc, x, y)
                        pc.menuRequested(modelData, at.x, at.y)
                    }
                }
            }
            ItemDelegate {
                id: adder
                visible: pc.canAdd
                width: 320
                height: 78
                padding: 10
                Accessible.name: qsTr("Add a network drive")
                onClicked: pc.addNetwork()
                Keys.onReturnPressed: pc.addNetwork()
                background: Rectangle {
                    radius: Math.min(6, theme.radius)
                    color: adder.hovered || adder.activeFocus ? Qt.rgba(pc.tint.r, pc.tint.g, pc.tint.b, 0.06) : "transparent"
                }
                contentItem: RowLayout {
                    spacing: 12
                    Item {
                        implicitWidth: 44
                        implicitHeight: 44
                        Icon { anchors.centerIn: parent; path: FeIcons.plus; size: 24; color: theme.accent }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        Label { text: qsTr("Add a network drive"); font.pixelSize: 14 }
                        Label { text: qsTr("SFTP, an SSH host, or FTP"); font.pixelSize: 12; opacity: 0.65 }
                    }
                }
            }
        }
    }
}
