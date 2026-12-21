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

    clip: true
    contentHeight: column.implicitHeight + 32
    boundsBehavior: Flickable.StopAtBounds
    ScrollBar.vertical: ScrollBar {}

    function focusFirst() {
        if (driveRepeater.count > 0)
            driveRepeater.itemAt(0).forceActiveFocus()
    }

    MouseArea {
        width: pc.width
        height: Math.max(pc.height, pc.contentHeight)
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onPressed: pc.chosenId = ""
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
            visible: drives.network.length > 0
            title: qsTr("Network locations")
            open: pc.networkOpen
            onToggled: pc.networkOpen = !pc.networkOpen
        }
        Flow {
            Layout.fillWidth: true
            visible: pc.networkOpen && drives.network.length > 0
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
        }
    }
}
