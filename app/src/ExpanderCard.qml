import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons

// A card that opens to show more under it, with Windows' chevron at the
// end (Display's "Multiple displays", Power's "Screen and sleep"). What it
// holds goes in `below`; controls can still go at the end of the row.
SettingsCard {
    id: card
    property bool expanded: false
    default property alias content: inner.data

    clickable: true
    onClicked: expanded = !expanded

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
