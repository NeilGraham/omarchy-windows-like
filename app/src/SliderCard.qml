import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// A number in a range as a slider with its value beside it, for anything
// that isn't in settings.json. `moved` while it is dragged (for something
// cheap and live, like volume), `committed` once it is let go.
SettingsCard {
    id: row
    property real from: 0
    property real to: 100
    property real stepSize: 1
    property real value: from
    property string unit: ""
    property int sliderWidth: 220
    // How the value is written beside it: "45 %", "1.5×".
    property var format: v => Math.round(v) + (row.unit !== "" ? " " + row.unit : "")
    signal moved(real value)
    signal committed(real value)

    Label {
        text: row.format(slider.value)
        opacity: 0.8
        Layout.minimumWidth: 44
        horizontalAlignment: Text.AlignRight
    }
    Slider {
        id: slider
        Layout.preferredWidth: row.sliderWidth
        from: row.from
        to: row.to
        stepSize: row.stepSize
        snapMode: Slider.SnapAlways
        enabled: row.enabled
        value: row.value
        onMoved: row.moved(value)
        onPressedChanged: if (!pressed) {
            const v = value
            value = Qt.binding(() => row.value)
            row.committed(v)
        }
        Keys.onReleased: event => {
            if (event.key === Qt.Key_Left || event.key === Qt.Key_Right || event.key === Qt.Key_Up || event.key === Qt.Key_Down)
                row.committed(value)
        }
    }
}
