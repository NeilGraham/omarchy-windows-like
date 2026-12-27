import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material

// A right-click on a table's headings: which columns show, as on Windows,
// and on Processes how memory, disk and network read (Resource values).
// A column nothing here can fill is there, greyed, as Windows greys GPU
// where it can't tell.
FeMenu {
    id: menu
    property var columns  // a TmColumns
    property bool resourceValues: false

    function setPercent(key, on) {
        const rest = processes.percents.filter(k => k !== key)
        processes.percents = on ? rest.concat([key]) : rest
    }

    Instantiator {
        model: menu.columns ? menu.columns.columns.filter(c => !c.fixed) : []
        delegate: FeMenuItem {
            required property var modelData
            text: modelData.title
            checkable: true
            allowed: modelData.unavailable !== true
            checked: menu.columns.isShown(modelData) && modelData.unavailable !== true
            onTriggered: {
                menu.columns.toggle(modelData.key)
                // Ticking it by hand let go of the binding.
                checked = Qt.binding(() => menu.columns.isShown(modelData) && modelData.unavailable !== true)
            }
        }
        onObjectAdded: (index, object) => menu.insertItem(index, object)
        onObjectRemoved: (index, object) => menu.removeItem(object)
    }
    MenuSeparator {}
    FeSubMenu {
        id: values
        title: qsTr("Resource values")
        enabled: menu.resourceValues
        // In the menu only where the table has them.
        Component.onCompleted: if (!menu.resourceValues) menu.removeMenu(values)
        FeSubMenu {
            title: qsTr("Memory")
            FeMenuItem {
                text: qsTr("Values")
                checkable: true
                checked: !processes.percents.includes("memory")
                onTriggered: menu.setPercent("memory", false)
            }
            FeMenuItem {
                text: qsTr("Percents")
                checkable: true
                checked: processes.percents.includes("memory")
                onTriggered: menu.setPercent("memory", true)
            }
        }
        FeSubMenu {
            title: qsTr("Disk")
            FeMenuItem {
                text: qsTr("Values")
                checkable: true
                checked: !processes.percents.includes("disk")
                onTriggered: menu.setPercent("disk", false)
            }
            FeMenuItem {
                text: qsTr("Percents")
                checkable: true
                checked: processes.percents.includes("disk")
                onTriggered: menu.setPercent("disk", true)
            }
        }
        FeSubMenu {
            title: qsTr("Network")
            FeMenuItem {
                text: qsTr("Values")
                checkable: true
                checked: !processes.percents.includes("network")
                onTriggered: menu.setPercent("network", false)
            }
            FeMenuItem {
                text: qsTr("Percents")
                checkable: true
                checked: processes.percents.includes("network")
                onTriggered: menu.setPercent("network", true)
            }
        }
    }
    FeMenuItem {
        text: qsTr("Reset columns")
        allowed: menu.columns ? menu.columns.changed : false
        onTriggered: menu.columns.reset()
    }
}
