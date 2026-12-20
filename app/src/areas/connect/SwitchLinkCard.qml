import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons

// A card with a switch that also leads to a page of its own, like Windows'
// Wi-Fi and Bluetooth cards: the switch turns it on or off, the rest of the
// card opens the page. The page sets `isOn` once the change is made.
SettingsCard {
    id: card
    property bool isOn: false
    property bool busy: false
    property bool switchEnabled: true
    signal switched(bool value)

    clickable: true

    BusyIndicator {
        visible: card.busy
        running: visible
        implicitWidth: 22
        implicitHeight: 22
    }
    Label {
        text: card.isOn ? qsTr("On") : qsTr("Off")
        opacity: 0.8
    }
    Switch {
        checked: card.isOn
        enabled: card.enabled && card.switchEnabled && !card.busy
        onToggled: {
            const want = checked
            checked = Qt.binding(() => card.isOn)
            card.switched(want)
        }
    }
    Icon {
        path: Icons.chevron
        color: Material.foreground
        opacity: 0.7
        size: 16
        mirrorable: true
    }
}
