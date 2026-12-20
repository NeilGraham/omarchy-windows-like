import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// The top of a category page, as Windows 11 has it: a picture (the PC, the
// Wi-Fi it's on, the account), what it is and a line under it, a button or
// two, and on the right a few small tiles (HeroTile) for related things.
//
//   PageHero {
//       picture: Icon { ... }         // or an Image, a drawing
//       title: sys.hostName
//       subtitle: "ThinkPad X1"
//       actions: Button { text: qsTr("Rename") }
//       tiles: [ HeroTile { ... }, HeroTile { ... } ]
//   }
Item {
    id: hero
    property alias picture: pictureSlot.data
    property alias actions: actionRow.data
    property alias tiles: tileRow.data
    property string title
    property string subtitle
    property string detail: ""
    property int pictureWidth: 120
    property int pictureHeight: 84

    Layout.fillWidth: true
    Layout.bottomMargin: 16
    implicitHeight: Math.max(pictureHeight, textColumn.implicitHeight, tileRow.implicitHeight) + 8

    RowLayout {
        anchors.fill: parent
        spacing: 20

        Item {
            id: pictureSlot
            Layout.preferredWidth: hero.pictureWidth
            Layout.preferredHeight: hero.pictureHeight
            Layout.alignment: Qt.AlignVCenter
            visible: children.length > 0
        }
        ColumnLayout {
            id: textColumn
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: 2
            Label {
                Layout.fillWidth: true
                text: hero.title
                font.pixelSize: 20
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
            Label {
                Layout.fillWidth: true
                visible: hero.subtitle !== ""
                text: hero.subtitle
                opacity: 0.7
                elide: Text.ElideRight
            }
            Label {
                Layout.fillWidth: true
                visible: hero.detail !== ""
                text: hero.detail
                opacity: 0.55
                font.pixelSize: 12
                elide: Text.ElideRight
            }
            RowLayout {
                id: actionRow
                visible: children.length > 0
                Layout.topMargin: 6
                spacing: 8
            }
        }
        RowLayout {
            id: tileRow
            Layout.alignment: Qt.AlignVCenter
            spacing: 24
            visible: children.length > 0
        }
    }
}
