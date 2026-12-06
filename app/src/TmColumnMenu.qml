import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material

// A right-click on a table's headings: which columns show, as on Windows.
Menu {
    id: menu
    property var columns  // a TmColumns

    Instantiator {
        model: menu.columns ? menu.columns.columns.filter(c => !c.fixed) : []
        delegate: MenuItem {
            required property var modelData
            text: modelData.title
            checkable: true
            checked: menu.columns.isShown(modelData)
            onTriggered: {
                menu.columns.toggle(modelData.key)
                // Ticking it by hand let go of the binding.
                checked = Qt.binding(() => menu.columns.isShown(modelData))
            }
        }
        onObjectAdded: (index, object) => menu.insertItem(index, object)
        onObjectRemoved: (index, object) => menu.removeItem(object)
    }
    MenuSeparator {}
    MenuItem {
        text: qsTr("Reset columns")
        enabled: menu.columns ? menu.columns.changed : false
        onTriggered: menu.columns.reset()
    }
}
