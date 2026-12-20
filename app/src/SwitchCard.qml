import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// A setting that's on or off, for anything that isn't in settings.json (a
// radio, an Omarchy toggle): the page says whether it is on and what to do
// when it's flipped. The whole card toggles it, as does Space. `busy` while
// the change is being made, so it can't be flipped twice.
//
//   SwitchCard { title: qsTr("Wi-Fi"); isOn: page.wifiOn; onSwitched: on => page.setWifi(on) }
// (Not checked/toggled: the card is an ItemDelegate, whose own are final.)
SettingsCard {
    id: row
    property bool isOn: false
    property bool busy: false
    // A second line under "On"/"Off" is the card's description; this is the
    // word beside the switch.
    property string onText: qsTr("On")
    property string offText: qsTr("Off")
    signal switched(bool on)

    clickable: enabled && !busy
    onClicked: row.switched(!row.isOn)

    BusyIndicator {
        visible: row.busy
        running: visible
        implicitWidth: 22
        implicitHeight: 22
    }
    Label {
        text: row.isOn ? row.onText : row.offText
        opacity: 0.8
    }
    Switch {
        checked: row.isOn
        enabled: row.enabled && !row.busy
        focusPolicy: Qt.NoFocus
        onToggled: {
            const want = checked
            // The page decides: put the switch back to what's true until it says.
            checked = Qt.binding(() => row.isOn)
            row.switched(want)
        }
    }
}
