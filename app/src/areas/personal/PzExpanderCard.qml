import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons

// ExpanderCard with room for a control or a value before its chevron
// (`trailingItems`), as Windows puts "Dark" or a color swatch there. What
// it holds when open are its children.
SettingsCard {
    id: card
    property bool expanded: false
    default property alias content: inner.data
    property alias trailingItems: extraRow.data

    clickable: true
    onClicked: expanded = !expanded

    RowLayout {
        id: extraRow
        spacing: 12
        visible: children.length > 0
    }
    Icon {
        path: Icons.expand
        color: Material.foreground
        opacity: 0.7
        size: 16
        rotation: card.expanded ? 180 : 0
        Behavior on rotation { NumberAnimation { duration: 150 } }
    }

    below: ColumnLayout {
        id: inner
        Layout.fillWidth: true
        Layout.topMargin: 6
        visible: card.expanded
        spacing: 8
    }
}
