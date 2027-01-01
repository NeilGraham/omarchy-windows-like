import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "FeIcons.js" as FeIcons

// The right-click menus of files and folders, for File Explorer and the
// desktop alike: Windows 11's (icons along the top, then the rest) and its
// "Show more options" one. show() opens one for what is selected.
//
// host is what the menus act for, with:
//   selection        [{ path, isDir, … }] what was right-clicked
//   atFolder         in a folder of its own (rename, delete, shortcuts)
//   searching        the selection is search results, from anywhere
//   tint             the colour lines are drawn in
//   openSelection() cutSelection() copySelection() renameSelection()
//   deleteSelection(permanently) showProperties() copyPaths() togglePin()
//   paste(folder) showInFolder(path) reloadAndSelect(paths)
//   canOpenTabs, openTab(folder)   where there are tabs (not on the desktop)
Item {
    id: menus
    property var host
    readonly property alias itemMenu: itemMenu
    readonly property alias classicMenu: classicMenu
    readonly property alias openWithMenu: openWithMenu
    readonly property bool opened: itemMenu.visible || classicMenu.visible

    // A line that is left out, not just greyed, when it doesn't apply; greyed
    // (allowed false) or left out, the arrow keys pass it by.
    component Item_: MenuItem {
        id: plainItem
        property bool shown: true
        property bool allowed: true
        enabled: shown && allowed
        visible: shown
        height: shown ? implicitHeight : 0
        hoverEnabled: true
        background: Rectangle {
            implicitHeight: 36
            x: 4
            width: plainItem.width - 8
            radius: Math.min(4, theme.radius)
            color: Qt.rgba(menus.host.tint.r, menus.host.tint.g, menus.host.tint.b, plainItem.down ? 0.12 : plainItem.highlighted || plainItem.hovered ? 0.08 : 0)
        }
    }
    component Separator_: MenuSeparator {
        property bool shown: true
        visible: shown
        height: shown ? implicitHeight : 0
    }

// ---------- Right-click on things ----------
// What was clicked is host.selection. Windows 11's menu first: what is
// done most as icons along its top, then the rest, and "Show more options"
// for the full one (Shift + right-click and Shift + F10 open that at
// once, and Settings can make it the one that opens).
readonly property var menuPaths: host.selection.map(i => i.path)
readonly property bool menuSingle: host.selection.length === 1
readonly property bool menuOneFolder: menuSingle && host.selection[0].isDir === true
readonly property bool menuOneFile: menuSingle && host.selection[0].isDir !== true
readonly property bool menuElsewhere: menuSingle && (host.searching || !host.atFolder)
// Everything selected is in one folder (Compress to takes them together).
readonly property bool menuTogether: host.selection.length > 0 && host.selection.every(i => explorer.parentOf(i.path) === explorer.parentOf(host.selection[0].path))
property var menuApps: []
property var menuTools: []
property bool menuOnStart: false
property bool menuFavorite: false
property bool menuText: false
property bool menuArchive: false
property bool menuWindows: false
property string menuEditor: ""
readonly property bool menuPermanent: fileActions.setting("showDeletePermanently", true)

// Where the last right-click menu opened, for Show more options.
property var menuAnchor: ({ item: null, x: 0, y: 0 })
function show(parentItem, x, y, full) {
    const p = menuPaths[0] || ""
    menuApps = menuOneFile ? fileActions.openWithApps(p) : []
    menuTools = fileActions.integrations().filter(t => t.shown && (menuOneFolder ? t.folders : t.files))
    menuOnStart = menuSingle && fileActions.isPinnedToStart(p)
    menuFavorite = menuSingle && fileActions.isFavorite(p)
    menuText = menuOneFile && fileActions.isText(p)
    menuArchive = menuOneFile && fileActions.isArchive(p)
    menuWindows = menuOneFile && fileActions.isWindowsProgram(p)
    menuEditor = menuText ? fileActions.editorName() : ""
    const classic = full || fileActions.setting("classic", false)
    menuAnchor = { item: parentItem, x: x, y: y }
    ;(classic ? classicMenu : itemMenu).openAt(parentItem, x, y)
}
// Where an item is in a menu (to put lines made later before it).
function indexIn(menu, item) {
    for (let i = 0; i < menu.count; ++i)
        if (menu.itemAt(i) === item)
            return i
    return menu.count
}
function compressSelection(format) { fileActions.compress(menuPaths, format) }
function sendTo(folderPath) {
    explorer.copyTo(menuPaths, folderPath)
}
readonly property var compressFormats: [
    { id: "zip", label: qsTr("ZIP File") },
    { id: "7z", label: qsTr("7z File") },
    { id: "tar", label: qsTr("TAR File") },
    { id: "tar.gz", label: qsTr("TAR.GZ File") },
    { id: "tar.xz", label: qsTr("TAR.XZ File") },
    { id: "tar.zst", label: qsTr("TAR.ZST File") }
]

// One of the icons along the top of Windows 11's menu.
component MenuTool: ToolButton {
    id: tool
    property string iconPath
    property string label
    signal chosen()
    Layout.fillWidth: true
    implicitWidth: Math.max(64, labelText.implicitWidth + 16)
    implicitHeight: 62
    hoverEnabled: true
    focusPolicy: Qt.NoFocus
    Accessible.name: label
    ToolTip.visible: hovered && !enabled
    onClicked: { itemMenu.close(); tool.chosen() }
    // A rounded rectangle when pointed at or pressed, not Material's circle.
    background: Rectangle {
        radius: Math.min(6, theme.radius)
        color: Qt.rgba(host.tint.r, host.tint.g, host.tint.b, tool.down ? 0.12 : tool.hovered ? 0.07 : 0)
    }
    contentItem: ColumnLayout {
        spacing: 4
        opacity: tool.enabled ? 1 : 0.4
        Icon {
            Layout.alignment: Qt.AlignHCenter
            path: tool.iconPath
            color: theme.accent
            size: 20
        }
        Label {
            id: labelText
            Layout.alignment: Qt.AlignHCenter
            text: tool.label
            font.pixelSize: 12
        }
    }
}

FeMenu {
    id: itemMenu
    // As wide as Windows 11's, so its lines and shortcuts fit.
    width: 320 + 2 * shade
    // Its submenus' own lines have icons too.
    delegate: FeMenuItem {}
    // The commands done most, as icons.
    Item {
        implicitWidth: tools.implicitWidth + 16
        implicitHeight: tools.implicitHeight + 8
        RowLayout {
            id: tools
            x: 8
            y: 2
            width: parent.width - 16
            spacing: 2
            MenuTool { iconPath: FeIcons.cut; label: qsTr("Cut"); onChosen: host.cutSelection() }
            MenuTool { iconPath: FeIcons.copy; label: qsTr("Copy"); onChosen: host.copySelection() }
            MenuTool { iconPath: FeIcons.rename; label: qsTr("Rename"); enabled: host.atFolder && menus.menuSingle; onChosen: host.renameSelection() }
            MenuTool { visible: !menus.menuOneFolder; iconPath: FeIcons.share; label: qsTr("Share"); onChosen: fileActions.share(menus.menuPaths) }
            MenuTool { iconPath: FeIcons.trash; label: qsTr("Delete"); enabled: host.atFolder; onChosen: host.deleteSelection(false) }
        }
        Rectangle {
            anchors.bottom: parent.bottom
            x: 4
            width: parent.width - 8
            height: 1
            color: Qt.rgba(host.tint.r, host.tint.g, host.tint.b, 0.1)
        }
    }
    FeMenuItem { text: qsTr("Open"); iconPath: FeIcons.open; hint: qsTr("Enter"); font.bold: true; onTriggered: host.openSelection() }
    FeMenuItem { shown: menus.menuOneFolder && host.canOpenTabs === true; text: qsTr("Open in new tab"); iconPath: FeIcons.plus; onTriggered: host.openTab(menus.menuPaths[0]) }
    FeMenuItem { shown: menus.menuOneFolder; text: qsTr("Open in new window"); iconPath: FeIcons.newWindow; onTriggered: explorer.openWindow(menus.menuPaths[0]) }
    FeSubMenu {
        id: openWithMenu
        title: qsTr("Open with")
        iconPath: FeIcons.openWith
        shown: menus.menuOneFile && menus.menuApps.length > 0
        Instantiator {
            model: menus.menuApps
            delegate: FeMenuItem {
                required property var modelData
                text: modelData.isDefault ? qsTr("%1 (default)").arg(modelData.name) : modelData.name
                appIcon: modelData.icon
                onTriggered: fileActions.openWith(modelData.id, menus.menuPaths)
            }
            onObjectAdded: (index, object) => openWithMenu.insertItem(index, object)
            onObjectRemoved: (index, object) => openWithMenu.removeItem(object)
        }
        MenuSeparator {}
        FeMenuItem { text: qsTr("Choose default apps"); onTriggered: fileActions.openSettings("apps/defaults") }
    }
    FeMenuItem { shown: menus.menuElsewhere; text: qsTr("Open file location"); iconPath: FeIcons.open; onTriggered: host.showInFolder(menus.menuPaths[0]) }
    FeMenuItem { shown: menus.menuText; text: qsTr("Edit in %1").arg(menus.menuEditor); iconPath: FeIcons.edit; onTriggered: fileActions.edit(menus.menuPaths[0]) }
    FeMenuItem { shown: menus.menuArchive; text: qsTr("Extract all"); iconPath: FeIcons.extract; onTriggered: fileActions.extract(menus.menuPaths[0]) }
    FeMenuItem { shown: menus.menuWindows; text: qsTr("Troubleshoot compatibility"); iconPath: FeIcons.windows; onTriggered: fileActions.openSettings("compatibility") }
    FeMenuItem {
        shown: menus.menuOneFolder
        text: menus.menuOneFolder && explorer.pinned.indexOf(menus.menuPaths[0]) >= 0 ? qsTr("Unpin from Quick access") : qsTr("Pin to Quick access")
        iconPath: FeIcons.pin
        onTriggered: host.togglePin()
    }
    FeMenuItem {
        shown: menus.menuSingle
        text: menus.menuOnStart ? qsTr("Unpin from Start") : qsTr("Pin to Start")
        iconPath: FeIcons.startPin
        onTriggered: fileActions.setPinnedToStart(menus.menuPaths[0], !menus.menuOnStart)
    }
    FeMenuItem {
        shown: menus.menuSingle
        text: menus.menuFavorite ? qsTr("Remove from Favorites") : qsTr("Add to Favorites")
        iconPath: FeIcons.star
        onTriggered: fileActions.setFavorite(menus.menuPaths[0], !menus.menuFavorite)
    }
    FeSubMenu {
        id: compressMenu
        title: qsTr("Compress to")
        iconPath: FeIcons.compress
        shown: menus.menuTogether && !menus.menuElsewhere
        Instantiator {
            model: menus.compressFormats
            delegate: FeMenuItem {
                required property var modelData
                text: modelData.label
                onTriggered: menus.compressSelection(modelData.id)
            }
            onObjectAdded: (index, object) => compressMenu.insertItem(index, object)
            onObjectRemoved: (index, object) => compressMenu.removeItem(object)
        }
    }
    FeMenuItem { text: qsTr("Copy as path"); iconPath: FeIcons.copyPath; hint: "Ctrl+Shift+C"; onTriggered: host.copyPaths() }
    FeCopyPathMenu { paths: menus.menuPaths }
    FeMenuItem { text: qsTr("Properties"); iconPath: FeIcons.properties; hint: "Alt+Enter"; onTriggered: host.showProperties() }
    // Apps that open files and folders: Open with Code, and your own.
    MenuSeparator { visible: menus.menuTools.length > 0 || menus.menuOneFolder; height: visible ? implicitHeight : 0 }
    Instantiator {
        model: menus.menuTools
        delegate: FeMenuItem {
            required property var modelData
            text: modelData.label
            appIcon: modelData.icon
            iconPath: FeIcons.command
            onTriggered: fileActions.runIntegration(modelData.id, menus.menuPaths)
        }
        onObjectAdded: (index, object) => itemMenu.insertItem(menus.indexIn(itemMenu, terminalLine) + index, object)
        onObjectRemoved: (index, object) => itemMenu.removeItem(object)
    }
    FeMenuItem { id: terminalLine; shown: menus.menuOneFolder; text: qsTr("Open in Terminal"); iconPath: FeIcons.terminal; onTriggered: explorer.openTerminal(menus.menuPaths[0]) }
    MenuSeparator { visible: host.atFolder && menus.menuPermanent; height: visible ? implicitHeight : 0 }
    FeMenuItem { shown: host.atFolder && menus.menuPermanent; text: qsTr("Delete permanently"); iconPath: FeIcons.deleteForever; hint: "Shift+Delete"; onTriggered: host.deleteSelection(true) }
    MenuSeparator {}
    FeMenuItem { text: qsTr("Show more options"); iconPath: FeIcons.moreOptions; hint: "Shift+F10"; onTriggered: classicMenu.openAfter(itemMenu, menus.menuAnchor.item, menus.menuAnchor.x, menus.menuAnchor.y) }
}

// The full menu, as Windows' "Show more options" has it.
FeMenu {
    id: classicMenu
    plain: true
    width: 260 + 2 * shade
    Item_ { text: qsTr("Open"); font.bold: true; onTriggered: host.openSelection() }
    Item_ { shown: menus.menuOneFolder && host.canOpenTabs === true; text: qsTr("Open in new tab"); onTriggered: host.openTab(menus.menuPaths[0]) }
    Item_ { shown: menus.menuOneFolder; text: qsTr("Open in new window"); onTriggered: explorer.openWindow(menus.menuPaths[0]) }
    Item_ {
        shown: menus.menuOneFolder
        text: menus.menuOneFolder && explorer.pinned.indexOf(menus.menuPaths[0]) >= 0 ? qsTr("Unpin from Quick access") : qsTr("Pin to Quick access")
        onTriggered: host.togglePin()
    }
    Item_ { shown: menus.menuOneFolder; text: qsTr("Open in Terminal"); onTriggered: explorer.openTerminal(menus.menuPaths[0]) }
    Instantiator {
        model: menus.menuTools
        delegate: Item_ {
            required property var modelData
            text: modelData.label
            onTriggered: fileActions.runIntegration(modelData.id, menus.menuPaths)
        }
        onObjectAdded: (index, object) => classicMenu.insertItem(5 + index, object)
        onObjectRemoved: (index, object) => classicMenu.removeItem(object)
    }
    Item_ { shown: menus.menuElsewhere; text: qsTr("Open file location"); onTriggered: host.showInFolder(menus.menuPaths[0]) }
    FeMenu {
        id: classicOpenWith
        title: qsTr("Open with")
        Instantiator {
            model: menus.menuApps
            delegate: Item_ {
                required property var modelData
                text: modelData.isDefault ? qsTr("%1 (default)").arg(modelData.name) : modelData.name
                onTriggered: fileActions.openWith(modelData.id, menus.menuPaths)
            }
            onObjectAdded: (index, object) => classicOpenWith.insertItem(index, object)
            onObjectRemoved: (index, object) => classicOpenWith.removeItem(object)
        }
        MenuSeparator {}
        Item_ { text: qsTr("Choose default apps"); onTriggered: fileActions.openSettings("apps/defaults") }
    }
    Item_ { shown: menus.menuText; text: qsTr("Edit in %1").arg(menus.menuEditor); onTriggered: fileActions.edit(menus.menuPaths[0]) }
    Item_ { shown: menus.menuArchive; text: qsTr("Extract all"); onTriggered: fileActions.extract(menus.menuPaths[0]) }
    Item_ { shown: menus.menuWindows; text: qsTr("Troubleshoot compatibility"); onTriggered: fileActions.openSettings("compatibility") }
    Item_ { shown: menus.menuSingle; text: menus.menuOnStart ? qsTr("Unpin from Start") : qsTr("Pin to Start"); onTriggered: fileActions.setPinnedToStart(menus.menuPaths[0], !menus.menuOnStart) }
    Item_ { shown: menus.menuSingle; text: menus.menuFavorite ? qsTr("Remove from Favorites") : qsTr("Add to Favorites"); onTriggered: fileActions.setFavorite(menus.menuPaths[0], !menus.menuFavorite) }
    MenuSeparator {}
    Item_ { text: qsTr("Copy as path"); onTriggered: host.copyPaths() }
    FeCopyPathMenu { paths: menus.menuPaths }
    Item_ { text: qsTr("Share"); onTriggered: fileActions.share(menus.menuPaths) }
    FeMenu {
        id: sendToMenu
        title: qsTr("Send to")
        Item_ {
            text: qsTr("Compressed (zipped) folder")
            allowed: menus.menuTogether && !menus.menuElsewhere
            onTriggered: menus.compressSelection("zip")
        }
        Item_ {
            text: qsTr("Desktop (create shortcut)")
            allowed: fileActions.desktopFolder() !== ""
            onTriggered: { for (const p of menus.menuPaths) fileActions.createShortcut(p, fileActions.desktopFolder()) }
        }
        Item_ {
            text: qsTr("Documents")
            allowed: fileActions.documentsFolder() !== ""
            onTriggered: menus.sendTo(fileActions.documentsFolder())
        }
        Item_ {
            text: qsTr("LocalSend")
            onTriggered: fileActions.share(menus.menuPaths)
        }
        // Drives that can be taken out, as Windows lists them.
        Instantiator {
            model: drives.drives.filter(d => d.removable === true && d.mounted === true && (d.path || "") !== "")
            delegate: Item_ {
                required property var modelData
                text: modelData.label || modelData.name || modelData.path
                onTriggered: menus.sendTo(modelData.path)
            }
            onObjectAdded: (index, object) => sendToMenu.insertItem(4 + index, object)
            onObjectRemoved: (index, object) => sendToMenu.removeItem(object)
        }
    }
    MenuSeparator {}
    Item_ { text: qsTr("Cut"); onTriggered: host.cutSelection() }
    Item_ { text: qsTr("Copy"); onTriggered: host.copySelection() }
    Item_ { shown: menus.menuOneFolder && explorer.canPaste; text: qsTr("Paste into folder"); onTriggered: host.paste(menus.menuPaths[0]) }
    Separator_ { shown: host.atFolder }
    Item_ { shown: host.atFolder; text: qsTr("Create shortcut"); onTriggered: host.reloadAndSelect(menus.menuPaths.map(p => fileActions.createShortcut(p)).filter(p => p !== "")) }
    Item_ { shown: host.atFolder; text: qsTr("Delete"); onTriggered: host.deleteSelection(false) }
    Item_ { shown: host.atFolder && menus.menuPermanent; text: qsTr("Delete permanently"); onTriggered: host.deleteSelection(true) }
    Item_ { shown: host.atFolder && menus.menuSingle; text: qsTr("Rename"); onTriggered: host.renameSelection() }
    MenuSeparator {}
    Item_ { text: qsTr("Properties"); onTriggered: host.showProperties() }
}

}
