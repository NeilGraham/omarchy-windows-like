import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// What a program left behind once its uninstaller has run, as a list to
// tick: settings, caches and its own folders are ticked to go; saves and
// what's in your own folders are shown, but they are yours and stay. Each
// group says where it is and how big, and can show its files.
Dialog {
    id: dialog
    property string program: ""
    property string name: ""
    readonly property var groups: compat.leftovers.groups || []
    // Ticks by group key (two folders of one kind go together).
    property var ticked: ({})
    property var expanded: ({})
    readonly property var chosen: {
        const keys = []
        for (const group of groups)
            if (group.removable !== false && ticked[group.key] === true && !keys.includes(group.key))
                keys.push(group.key)
        return keys
    }
    readonly property real chosenSize: groups.reduce((sum, g) => sum + (chosen.includes(g.key) ? (g.size || 0) : 0), 0)
    // More files than this in one group are counted rather than listed.
    readonly property int shown: 100

    function show(program, name) {
        dialog.program = program
        dialog.name = name || compat.programName(program) || program
        const ticks = {}
        for (const group of groups)
            if (group.removable !== false)
                ticks[group.key] = true
        ticked = ticks
        expanded = ({})
        open()
    }
    function tick(key, on) {
        const ticks = Object.assign({}, ticked)
        ticks[key] = on
        ticked = ticks
    }
    function toggle(index) {
        const open = Object.assign({}, expanded)
        open[index] = !open[index]
        expanded = open
    }

    parent: Overlay.overlay
    anchors.centerIn: parent
    modal: true
    width: Math.min(620, parent ? parent.width - 32 : 620)
    height: Math.min(implicitHeight, parent ? parent.height - 48 : 560)
    title: qsTr("What %1 left behind").arg(name)
    onOpened: keepButton.forceActiveFocus()
    onAccepted: compat.removeLeftovers(program, chosen)

    contentItem: ScrollView {
        id: scroll
        contentWidth: availableWidth
        clip: true
        ColumnLayout {
            width: scroll.availableWidth
            spacing: 10
            Label {
                Layout.fillWidth: true
                text: qsTr("Its uninstaller has finished. What is ticked is deleted; saves and what is in your own folders stay.")
                wrapMode: Text.WordWrap
                opacity: 0.8
            }
            Repeater {
                model: dialog.groups
                ColumnLayout {
                    id: groupItem
                    required property var modelData
                    required property int index
                    readonly property bool removable: modelData.removable !== false
                    readonly property var entries: modelData.files || []
                    readonly property bool open: dialog.expanded[index] === true
                    Layout.fillWidth: true
                    spacing: 2
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        CheckBox {
                            enabled: groupItem.removable
                            checked: groupItem.removable && dialog.ticked[groupItem.modelData.key] === true
                            Accessible.name: groupItem.modelData.label || groupItem.modelData.key
                            onToggled: dialog.tick(groupItem.modelData.key, checked)
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            Label {
                                Layout.fillWidth: true
                                text: (groupItem.modelData.label || groupItem.modelData.key || "")
                                      + (groupItem.removable ? "" : "  ·  " + qsTr("yours, kept"))
                                elide: Text.ElideRight
                            }
                            Label {
                                Layout.fillWidth: true
                                text: [groupItem.modelData.path || "",
                                       qsTr("%n file(s)", "", groupItem.modelData.count !== undefined ? groupItem.modelData.count : groupItem.entries.length),
                                       groupItem.modelData.sizeText || ""].filter(t => t !== "").join("  ·  ")
                                font.pixelSize: 12
                                opacity: 0.65
                                elide: Text.ElideMiddle
                            }
                        }
                        Button {
                            text: groupItem.open ? qsTr("Hide") : qsTr("Show")
                            flat: true
                            visible: groupItem.entries.length > 0
                            Material.roundedScale: theme.radius
                            Accessible.name: (groupItem.open ? qsTr("Hide the files in %1") : qsTr("Show the files in %1")).arg(groupItem.modelData.label || "")
                            onClicked: dialog.toggle(groupItem.index)
                        }
                    }
                    Repeater {
                        model: groupItem.open ? groupItem.entries.slice(0, dialog.shown) : []
                        RowLayout {
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.leftMargin: 44
                            spacing: 12
                            Label {
                                Layout.fillWidth: true
                                text: modelData.path || ""
                                font.pixelSize: 12
                                elide: Text.ElideMiddle
                            }
                            Label {
                                text: modelData.sizeText || ""
                                font.pixelSize: 12
                                opacity: 0.65
                            }
                        }
                    }
                    Label {
                        Layout.leftMargin: 44
                        visible: groupItem.open && groupItem.entries.length > dialog.shown
                        text: qsTr("and %1 more").arg(groupItem.entries.length - dialog.shown)
                        font.pixelSize: 12
                        opacity: 0.65
                    }
                }
            }
        }
    }

    footer: DialogButtonBox {
        Button {
            text: dialog.chosen.length > 0 ? qsTr("Remove what's ticked (%1)").arg(compat.formatSize(dialog.chosenSize))
                                           : qsTr("Remove what's ticked")
            highlighted: true
            enabled: dialog.chosen.length > 0
            DialogButtonBox.buttonRole: DialogButtonBox.AcceptRole
        }
        Button {
            id: keepButton
            text: qsTr("Keep everything")
            DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
        }
    }
}
