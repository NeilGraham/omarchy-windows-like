import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// A choice between a few values as a drop-down at the end of the card, for
// anything that isn't in settings.json. `options` is [{ value, label }] (or
// plain strings), `value` what is chosen now.
//
//   ChoiceCard { title: qsTr("Power mode"); options: [...]; value: page.profile; onActivated: v => page.setProfile(v) }
SettingsCard {
    id: choice
    property var options: []
    property var value
    property bool busy: false
    property int comboWidth: 200
    signal activated(var value)

    readonly property var normalized: (options || []).map(o => typeof o === "object" && o !== null ? o : { value: o, label: String(o) })

    BusyIndicator {
        visible: choice.busy
        running: visible
        implicitWidth: 22
        implicitHeight: 22
    }
    AppComboBox {
        Layout.preferredWidth: choice.comboWidth
        enabled: choice.enabled && !choice.busy
        model: choice.normalized
        textRole: "label"
        valueRole: "value"
        currentIndex: choice.normalized.findIndex(o => o.value === choice.value)
        displayText: currentIndex < 0 ? (choice.value === undefined || choice.value === null ? "" : String(choice.value)) : currentText
        onActivated: {
            const v = currentValue
            currentIndex = Qt.binding(() => choice.normalized.findIndex(o => o.value === choice.value))
            choice.activated(v)
        }
    }
}
