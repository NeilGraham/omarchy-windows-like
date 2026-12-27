import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "TmIcons.js" as TmIcons

// The bar along the top of a page, as Windows 11's Task Manager has it: the
// page's name, and its commands at the end. What doesn't fit, and what is
// only ever in the menu, goes under ⋯.
//
// actions: [{ text, icon, enabled, run: () => {}, gap: true (a line before it),
//             items: [{ text, checked, enabled, run }] (a drop-down: View) }]
Item {
    id: header
    property string title
    property var actions: []
    property var more: []

    implicitHeight: 54

    readonly property real room: width - titleLabel.implicitWidth - 48 - 40
    // How many commands fit beside the name, in order.
    readonly property int fitting: {
        let used = 0, n = 0
        for (let i = 0; i < repeater.count; ++i) {
            const item = repeater.itemAt(i)
            if (!item)
                break
            used += item.implicitWidth + 6
            if (used > room)
                break
            ++n
        }
        return n
    }
    readonly property var overflow: actions.slice(fitting).concat(more.length > 0 && fitting < actions.length ? [{ separator: true }] : []).concat(more)

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 20
        anchors.rightMargin: 10
        spacing: 2

        Label {
            id: titleLabel
            text: header.title
            font.pixelSize: 16
            font.weight: Font.DemiBold
        }
        Item { Layout.fillWidth: true }
        Repeater {
            id: repeater
            model: header.actions.length
            RowLayout {
                id: slot
                required property int index
                readonly property var action: header.actions[index] || ({})
                visible: index < header.fitting
                spacing: 2
                Rectangle {
                    visible: slot.action.gap === true && slot.index > 0
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 22
                    Layout.leftMargin: 4
                    Layout.rightMargin: 4
                    color: Qt.rgba(Material.foreground.r, Material.foreground.g, Material.foreground.b, 0.14)
                }
                TmCommand {
                    id: command
                    text: slot.action.text || ""
                    iconPath: slot.action.icon || ""
                    dropDown: (slot.action.items || []).length > 0
                    enabled: slot.action.enabled !== false
                    onClicked: {
                        if (dropDown)
                            header.popItems(slot.action.items, command)
                        else if (slot.action.run)
                            slot.action.run()
                    }
                }
            }
        }
        ToolButton {
            id: moreButton
            visible: header.overflow.length > 0
            implicitWidth: 40
            implicitHeight: 36
            focusPolicy: Qt.TabFocus
            Accessible.name: qsTr("See more")
            ToolTip.visible: hovered
            ToolTip.text: qsTr("See more")
            onClicked: header.popItems(header.overflow, moreButton)
            contentItem: Item {
                Icon { anchors.centerIn: parent; path: TmIcons.more; color: Material.foreground; size: 18; lineWidth: 2.6 }
            }
        }
    }
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 1
        color: Qt.rgba(Material.foreground.r, Material.foreground.g, Material.foreground.b, 0.1)
    }

    // A menu of actions (an action with items lists them, under its name).
    function popItems(list, under) {
        const flat = []
        for (const a of list) {
            if (a.items && a.items.length > 0 && list !== a.items) {
                flat.push({ separator: flat.length > 0 })
                for (const i of a.items)
                    flat.push(i)
            } else {
                flat.push(a)
            }
        }
        popup.entries = flat.filter((e, i) => !(e.separator && (i === 0 || flat[i - 1].separator)))
        popup.openAt(under, 0, under.height)
    }

    FeMenu {
        id: popup
        property var entries: []
        Instantiator {
            model: popup.entries
            delegate: FeMenuItem {
                required property var modelData
                text: modelData.text || ""
                shown: !modelData.separator
                height: shown ? implicitHeight : 8
                allowed: !modelData.separator && modelData.enabled !== false
                checkable: modelData.checked !== undefined
                checked: modelData.checked === true
                onTriggered: if (modelData.run) modelData.run()
            }
            onObjectAdded: (index, object) => popup.insertItem(index, object)
            onObjectRemoved: (index, object) => popup.removeItem(object)
        }
    }
}
