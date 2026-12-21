import QtQuick
import QtQuick.Controls
import "FeIcons.js" as FeIcons

// Group by, in the Sort button's menu and the background's: by what, and
// which group comes first.
FeSubMenu {
    id: menu
    title: qsTr("Group by")
    iconPath: FeIcons.details

    function pick(key) {
        // Dates begin with today's, the rest from the start, as Windows has them.
        if (key !== folder.groupKey && key !== "")
            folder.groupDescending = key === "modified"
        folder.groupKey = key
    }
    component Choice: FeMenuItem {
        id: choice
        property string key: ""
        checkable: true
        checked: folder.groupKey === key
        onTriggered: { menu.pick(key); checked = Qt.binding(() => folder.groupKey === choice.key) }
    }
    Choice { text: qsTr("(None)"); key: "" }
    Choice { text: qsTr("Name"); key: "name" }
    Choice { text: qsTr("Date modified"); key: "modified" }
    Choice { text: qsTr("Type"); key: "type" }
    Choice { text: qsTr("Size"); key: "size" }
    MenuSeparator {}
    FeMenuItem { text: qsTr("Ascending"); checkable: true; allowed: folder.groupKey !== ""; checked: !folder.groupDescending; onTriggered: { folder.groupDescending = false; checked = Qt.binding(() => !folder.groupDescending) } }
    FeMenuItem { text: qsTr("Descending"); checkable: true; allowed: folder.groupKey !== ""; checked: folder.groupDescending; onTriggered: { folder.groupDescending = true; checked = Qt.binding(() => folder.groupDescending) } }
}
