import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "SystemIcons.js" as SysIcons

// Sound, as Windows 11 lays it out: where sound plays and how loud, which
// microphone records and how loud, every device with its own level, and the
// mixer. It is all PipeWire's (`audio`, audio.cpp), changed the way
// Omarchy's keys and audio panel change it, and kept live while it's open.
SettingsPage {
    id: page
    pageId: "system/sound"
    parentId: "system"
    title: qsTr("Sound")
    description: qsTr("Volume levels, output, input, sound devices")
    keywords: "audio speakers headphones volume microphone mic pipewire"

    readonly property var outputs: audio.outputs
    readonly property var inputs: audio.inputs
    // The default output's volume lives on the sink a speaker tuning or
    // EasyEffects plays into, when one is in front of it.
    readonly property var output: outputs.find(d => d.name === audio.volumeOutput) || outputs.find(d => d.isDefault) || null
    readonly property var chosenOutput: outputs.find(d => d.isDefault) || null
    readonly property var input: inputs.find(d => d.isDefault) || null

    Binding { target: audio; property: "active"; value: page.shown }

    function iconFor(device) {
        return { headphones: SysIcons.headphones, display: SysIcons.monitorSpeaker, bluetooth: SysIcons.bluetooth,
                 usb: SysIcons.usbAudio, virtual: SysIcons.virtualSink, microphone: SysIcons.microphone,
                 camera: SysIcons.camera }[device.kind] || SysIcons.speaker
    }
    function detailFor(device) {
        const kinds = { headphones: qsTr("Headphones"), display: qsTr("Display audio"), bluetooth: qsTr("Bluetooth"),
                        usb: qsTr("USB"), virtual: qsTr("Virtual device"), microphone: qsTr("Microphone"),
                        camera: qsTr("Camera microphone"), speakers: qsTr("Speakers") }
        return [kinds[device.kind] || "", device.description.startsWith(device.card) ? "" : device.card].filter(s => s !== "").join(" · ")
    }

    // ---------- Pieces ----------

    // A device to pick, as Windows' radio list does.
    component DeviceRow: ItemDelegate {
        id: row
        required property var modelData
        property string kind: "output"
        Layout.fillWidth: true
        leftPadding: 4
        rightPadding: 4
        topPadding: 6
        bottomPadding: 6
        onClicked: if (!modelData.isDefault) audio.setDefault(kind, modelData)
        background: Rectangle {
            radius: Math.min(6, theme.radius)
            color: row.hovered ? Qt.rgba(Material.foreground.r, Material.foreground.g, Material.foreground.b, 0.05) : "transparent"
        }
        contentItem: RowLayout {
            spacing: 12
            RadioButton {
                checked: row.modelData.isDefault
                focusPolicy: Qt.NoFocus
                onClicked: row.clicked()
                padding: 0
            }
            Icon { path: page.iconFor(row.modelData); color: theme.accent; size: 20 }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Label { Layout.fillWidth: true; text: row.modelData.description; elide: Text.ElideRight }
                Label {
                    Layout.fillWidth: true
                    visible: text !== ""
                    text: page.detailFor(row.modelData)
                    opacity: 0.6
                    font.pixelSize: 12
                    elide: Text.ElideRight
                }
            }
        }
    }

    // A mute button and a level, live while it's dragged.
    component Level: RowLayout {
        id: level
        property var device: null
        property string kind: "output"
        spacing: 8
        enabled: device !== null

        ToolButton {
            implicitWidth: 36
            implicitHeight: 36
            Accessible.name: level.device && level.device.muted ? qsTr("Unmute") : qsTr("Mute")
            ToolTip.visible: hovered
            ToolTip.text: Accessible.name
            onClicked: audio.setMuted(level.kind, level.device.name, !level.device.muted)
            contentItem: Item {
                Icon {
                    anchors.centerIn: parent
                    size: 20
                    color: Material.foreground
                    path: level.kind === "input"
                        ? (level.device && level.device.muted ? SysIcons.micMuted : SysIcons.microphone)
                        : (level.device && level.device.muted ? SysIcons.muted : SysIcons.speaker)
                }
            }
        }
        Slider {
            id: slider
            Layout.preferredWidth: 220
            from: 0
            to: 100
            stepSize: 1
            // What PipeWire says, except while it's being dragged.
            Binding on value {
                when: !slider.pressed
                value: level.device ? Math.min(100, level.device.volume) : 0
                restoreMode: Binding.RestoreNone
            }
            onMoved: if (level.device) audio.setVolume(level.kind, level.device.name, Math.round(value))
            opacity: level.device && level.device.muted ? 0.5 : 1
        }
        Label {
            Layout.minimumWidth: 34
            horizontalAlignment: Text.AlignRight
            text: level.device ? (slider.pressed ? Math.round(slider.value) : level.device.volume) : ""
            opacity: 0.8
        }
    }

    // ---------- Problems ----------

    InfoBar {
        visible: !sys.dryRun && !audio.available && page.shown
        severity: "warning"
        title: qsTr("No sound devices")
        text: qsTr("PipeWire isn't answering. Restarting the audio services usually brings it back.")
        Button {
            text: qsTr("Restart audio")
            onClicked: sys.terminal(["omarchy-restart-audio"])
        }
    }

    // ---------- Output ----------

    SectionHeader { text: qsTr("Output") }

    ExpanderCard {
        iconPath: SysIcons.speaker
        iconDuo: SysIcons.speakerDuo
        title: qsTr("Choose where to play sound")
        description: page.chosenOutput ? page.chosenOutput.description : qsTr("Apps might have their own settings")
        searchDescription: qsTr("Speakers, headphones, display audio")
        keywords: "output device default speakers headphones hdmi playback switch"
        expanded: true

        Repeater {
            model: page.outputs
            DeviceRow { kind: "output"; Layout.leftMargin: 26 }
        }
    }

    SettingsCard {
        iconPath: page.output && page.output.muted ? SysIcons.muted : SysIcons.sound
        title: qsTr("Volume")
        description: page.output && page.output.muted ? qsTr("Muted") : ""
        searchDescription: qsTr("How loud sound plays")
        keywords: "volume loud quiet mute sound level"
        Level { device: page.output; kind: "output" }
    }

    // ---------- Input ----------

    SectionHeader { text: qsTr("Input") }

    ExpanderCard {
        iconPath: SysIcons.microphone
        iconDuo: SysIcons.microphoneDuo
        title: qsTr("Choose a device for speaking or recording")
        description: page.input ? page.input.description : qsTr("No microphone found")
        searchDescription: qsTr("Microphones and cameras")
        keywords: "input microphone mic recording default"
        expanded: true

        Repeater {
            model: page.inputs
            DeviceRow { kind: "input"; Layout.leftMargin: 26 }
        }
    }

    SettingsCard {
        iconPath: page.input && page.input.muted ? SysIcons.micMuted : SysIcons.microphone
        title: qsTr("Input volume")
        description: page.input && page.input.muted ? qsTr("Muted") : ""
        searchDescription: qsTr("How loud the microphone records")
        keywords: "microphone volume mute mic level gain"
        Level { device: page.input; kind: "input" }
    }

    // ---------- Advanced ----------

    SectionHeader { text: qsTr("Advanced") }

    ExpanderCard {
        iconPath: SysIcons.mixer
        title: qsTr("All sound devices")
        description: qsTr("Each output's and input's own volume and mute")
        keywords: "devices properties levels per device"

        Repeater {
            model: page.outputs.concat(page.inputs)
            RowLayout {
                id: deviceLine
                required property var modelData
                required property int index
                readonly property string kind: index < page.outputs.length ? "output" : "input"
                Layout.fillWidth: true
                Layout.leftMargin: 26
                spacing: 12
                Icon { path: page.iconFor(deviceLine.modelData); color: theme.accent; size: 20 }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    Label { Layout.fillWidth: true; text: deviceLine.modelData.description; elide: Text.ElideRight }
                    Label {
                        Layout.fillWidth: true
                        text: (deviceLine.kind === "output" ? qsTr("Output") : qsTr("Input"))
                              + (deviceLine.modelData.isDefault ? " · " + qsTr("Default") : "")
                        opacity: 0.6
                        font.pixelSize: 12
                    }
                }
                Level { device: deviceLine.modelData; kind: deviceLine.kind }
            }
        }
    }

    LinkCard {
        external: true
        iconPath: SysIcons.mixer
        title: qsTr("Volume mixer")
        description: qsTr("Each app's volume, in Omarchy's audio panel (Super + Ctrl + A)")
        keywords: "mixer apps per app volume panel"
        onClicked: sys.run(["omarchy-shell", "shell", "toggle", "omarchy.audio"])
    }

    SettingsCard {
        iconPath: SysIcons.restart
        title: qsTr("Restart audio")
        description: qsTr("When sound stops or a USB device stops answering. Playing sound stops for a moment.")
        keywords: "troubleshoot fix sound not working pipewire wireplumber reset"
        Button {
            text: qsTr("Restart")
            onClicked: sys.terminal(["omarchy-restart-audio"])
        }
    }
}
