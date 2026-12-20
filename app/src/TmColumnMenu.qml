import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material

// A right-click on a table's headings: which columns show, as on Windows,
// and on Processes how memory, disk and network read (Resource values).
// A column nothing here can fill is there, greyed, as Windows greys GPU
// where it can't tell.
Menu {
    id: menu
    property var columns  // a TmColumns
    property bool resourceValues: false

    function setPercent(key, on) {
        const rest = processes.percents.filter(k => k !== key)
        processes.percents = on ? rest.concat([key]) : rest
    }

    Instantiator {
        model: menu.columns ? menu.columns.columns.filter(c => !c.fixed) : []
        delegate: MenuItem {
            required property var modelData
            text: modelData.title
            checkable: true
            enabled: modelData.unavailable !== true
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
    Menu {
        id: values
        title: qsTr("Resource values")
        enabled: menu.resourceValues
        // In the menu only where the table has them.
        Component.onCompleted: if (!menu.resourceValues) menu.removeMenu(values)
        Menu {
            title: qsTr("Memory")
            MenuItem {
                text: qsTr("Values")
                checkable: true
                checked: !processes.percents.includes("memory")
                onTriggered: menu.setPercent("memory", false)
            }
            MenuItem {
                text: qsTr("Percents")
                checkable: true
                checked: processes.percents.includes("memory")
                onTriggered: menu.setPercent("memory", true)
            }
        }
        Menu {
            title: qsTr("Disk")
            MenuItem {
                text: qsTr("Values")
                checkable: true
                checked: !processes.percents.includes("disk")
                onTriggered: menu.setPercent("disk", false)
            }
            MenuItem {
                text: qsTr("Percents")
                checkable: true
                checked: processes.percents.includes("disk")
                onTriggered: menu.setPercent("disk", true)
            }
        }
        Menu {
            title: qsTr("Network")
            MenuItem {
                text: qsTr("Values")
                checkable: true
                checked: !processes.percents.includes("network")
                onTriggered: menu.setPercent("network", false)
            }
            MenuItem {
                text: qsTr("Percents")
                checkable: true
                checked: processes.percents.includes("network")
                onTriggered: menu.setPercent("network", true)
            }
        }
    }
    MenuItem {
        text: qsTr("Reset columns")
        enabled: menu.columns ? menu.columns.changed : false
        onTriggered: menu.columns.reset()
    }
}
