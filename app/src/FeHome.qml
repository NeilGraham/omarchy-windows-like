import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "FeIcons.js" as FeIcons

// Home, as in Windows 11: Quick access (the folders pinned, Desktop,
// Downloads, Documents, Pictures, Music and Videos to begin with), the files
// and folders added to Favorites, then the files opened lately.
Flickable {
    id: home
    property string chosen: ""
    property bool quickOpen: true
    property bool recentOpen: true
    property bool favoritesOpen: true
    // Home's Favorites (a file or folder's "Add to Favorites"), as rows.
    readonly property var favoriteItems: fileActions.favorites.map(p => {
        const info = explorer.info(p)
        return { path: p, name: explorer.nameOf(p), isDir: explorer.isDir(p), kind: info.kind || (explorer.isDir(p) ? "folder" : "other"),
                 folder: home.where(p) }
    })
    property var recentItems: []
    readonly property color tint: Material.foreground
    readonly property color accent: theme.accent

    // item: {path, name, isDir, kind, …}
    signal openItem(var item)
    // A middle click on a folder: in a tab behind this one.
    signal openedInTab(string path)
    signal menuRequested(var item, real x, real y)
    signal propertiesRequested(var item)

    clip: true
    contentHeight: column.implicitHeight + 32
    boundsBehavior: Flickable.StopAtBounds
    interactive: false
    ScrollBar.vertical: FeScrollBar { view: home }
    FeWheel { view: home }

    function refresh() {
        recentItems = explorer.recent(25)
    }

    // A folder's subtitle: where it is, as Windows says "Stored locally".
    function where(path) {
        const parent = explorer.parentOf(path)
        if (parent === explorer.home)
            return qsTr("Home")
        if (parent.startsWith(explorer.home + "/"))
            return parent.slice(explorer.home.length + 1)
        return parent
    }

    MouseArea {
        width: home.width
        height: Math.max(home.height, home.contentHeight)
        onPressed: home.chosen = ""
    }

    component Section: RowLayout {
        id: section
        property string title
        property bool open: true
        signal toggled()
        spacing: 6
        ToolButton {
            implicitWidth: 28
            implicitHeight: 28
            focusPolicy: Qt.NoFocus
            onClicked: section.toggled()
            contentItem: Item {
                Icon {
                    anchors.centerIn: parent
                    path: section.open ? FeIcons.chevronDown : FeIcons.chevronRight
                    size: 14
                    color: theme.foreground
                    mirrorable: true
                }
            }
        }
        Label {
            text: section.title
            font.pixelSize: 15
            font.weight: Font.DemiBold
            color: theme.accent
            MouseArea { anchors.fill: parent; onClicked: section.toggled() }
        }
        Rectangle {
            Layout.fillWidth: true
            Layout.leftMargin: 8
            height: 1
            color: Qt.rgba(section.tintColor.r, section.tintColor.g, section.tintColor.b, 0.1)
        }
        readonly property color tintColor: theme.foreground
    }

    ColumnLayout {
        id: column
        x: 20
        y: 12
        width: home.width - 40
        spacing: 8

        Section {
            Layout.fillWidth: true
            title: qsTr("Quick access")
            open: home.quickOpen
            onToggled: home.quickOpen = !home.quickOpen
        }
        Flow {
            Layout.fillWidth: true
            visible: home.quickOpen
            spacing: 4
            Repeater {
                model: explorer.pinned
                delegate: ItemDelegate {
                    id: quick
                    required property string modelData
                    readonly property var item: ({ path: modelData, name: explorer.nameOf(modelData), isDir: true, kind: "folder" })
                    width: 236
                    height: 64
                    padding: 8
                    focusPolicy: Qt.StrongFocus
                    Accessible.name: item.name
                    onClicked: home.chosen = modelData
                    onDoubleClicked: home.openItem(item)
                    Keys.onReturnPressed: event => {
                        if (event.modifiers & Qt.AltModifier) home.propertiesRequested(item)
                        else home.openItem(item)
                    }
                    Keys.onMenuPressed: home.menuRequested(item, width / 2, height / 2)
                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.RightButton | Qt.MiddleButton
                        onClicked: mouse => {
                            if (mouse.button === Qt.MiddleButton) {
                                home.openedInTab(quick.modelData)
                                return
                            }
                            home.chosen = quick.modelData
                            const at = mapToItem(home, mouse.x, mouse.y)
                            home.menuRequested(quick.item, at.x, at.y)
                        }
                    }
                    background: Rectangle {
                        radius: Math.min(6, theme.radius)
                        color: home.chosen === quick.modelData || quick.activeFocus ? Qt.rgba(home.accent.r, home.accent.g, home.accent.b, 0.18)
                             : quick.hovered ? Qt.rgba(home.tint.r, home.tint.g, home.tint.b, 0.06) : "transparent"
                    }
                    contentItem: RowLayout {
                        spacing: 12
                        FeFileIcon {
                            size: 40
                            kind: "folder"
                            path: quick.modelData
                            Layout.alignment: Qt.AlignVCenter
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2
                            Label {
                                Layout.fillWidth: true
                                text: quick.item.name
                                elide: Text.ElideRight
                                font.pixelSize: 13
                            }
                            RowLayout {
                                spacing: 4
                                Layout.fillWidth: true
                                Label {
                                    Layout.fillWidth: true
                                    text: explorer.exists(quick.modelData) ? home.where(quick.modelData) : qsTr("Not there any more")
                                    elide: Text.ElideMiddle
                                    font.pixelSize: 12
                                    opacity: 0.6
                                }
                                Icon {
                                    path: FeIcons.pin
                                    size: 13
                                    color: home.tint
                                    opacity: 0.6
                                }
                            }
                        }
                    }
                }
            }
        }
        Label {
            visible: home.quickOpen && explorer.pinned.length === 0
            Layout.leftMargin: 34
            text: qsTr("Pin folders here from their right-click menu: Pin to Quick access.")
            opacity: 0.6
        }

        Section {
            Layout.fillWidth: true
            Layout.topMargin: 12
            visible: home.favoriteItems.length > 0
            title: qsTr("Favorites")
            open: home.favoritesOpen
            onToggled: home.favoritesOpen = !home.favoritesOpen
        }
        Column {
            Layout.fillWidth: true
            visible: home.favoritesOpen && home.favoriteItems.length > 0
            Repeater {
                model: home.favoriteItems
                delegate: ItemDelegate {
                    id: favoriteRow
                    required property var modelData
                    width: column.width
                    height: 34
                    padding: 0
                    focusPolicy: Qt.StrongFocus
                    Accessible.name: modelData.name
                    onClicked: home.chosen = modelData.path
                    onDoubleClicked: home.openItem(modelData)
                    Keys.onReturnPressed: event => {
                        if (event.modifiers & Qt.AltModifier) home.propertiesRequested(modelData)
                        else home.openItem(modelData)
                    }
                    Keys.onMenuPressed: home.menuRequested(modelData, 60, height / 2)
                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.RightButton | Qt.MiddleButton
                        onClicked: mouse => {
                            if (mouse.button === Qt.MiddleButton) {
                                if (favoriteRow.modelData.isDir)
                                    home.openedInTab(favoriteRow.modelData.path)
                                return
                            }
                            home.chosen = favoriteRow.modelData.path
                            const at = mapToItem(home, mouse.x, mouse.y)
                            home.menuRequested(favoriteRow.modelData, at.x, at.y)
                        }
                    }
                    background: Rectangle {
                        radius: Math.min(4, theme.radius)
                        color: home.chosen === favoriteRow.modelData.path || favoriteRow.activeFocus ? Qt.rgba(home.accent.r, home.accent.g, home.accent.b, 0.18)
                             : favoriteRow.hovered ? Qt.rgba(home.tint.r, home.tint.g, home.tint.b, 0.06) : "transparent"
                    }
                    contentItem: RowLayout {
                        spacing: 10
                        Item { implicitWidth: 26 }
                        FeFileIcon {
                            size: 18
                            kind: favoriteRow.modelData.kind
                            path: favoriteRow.modelData.path
                        }
                        Label {
                            Layout.fillWidth: true
                            Layout.preferredWidth: 3
                            text: favoriteRow.modelData.name
                            elide: Text.ElideRight
                            font.pixelSize: 13
                        }
                        Icon {
                            path: FeIcons.star
                            size: 13
                            color: home.accent
                        }
                        Label {
                            Layout.fillWidth: true
                            Layout.preferredWidth: 2
                            Layout.rightMargin: 10
                            text: favoriteRow.modelData.folder
                            elide: Text.ElideMiddle
                            font.pixelSize: 12
                            opacity: 0.65
                        }
                    }
                }
            }
        }

        Section {
            Layout.fillWidth: true
            Layout.topMargin: 12
            title: qsTr("Recent")
            open: home.recentOpen
            onToggled: home.recentOpen = !home.recentOpen
        }
        Column {
            Layout.fillWidth: true
            visible: home.recentOpen
            Repeater {
                model: home.recentItems
                delegate: ItemDelegate {
                    id: recentRow
                    required property var modelData
                    width: column.width
                    height: 34
                    padding: 0
                    focusPolicy: Qt.StrongFocus
                    Accessible.name: modelData.name
                    onClicked: home.chosen = modelData.path
                    onDoubleClicked: home.openItem(modelData)
                    Keys.onReturnPressed: event => {
                        if (event.modifiers & Qt.AltModifier) home.propertiesRequested(modelData)
                        else home.openItem(modelData)
                    }
                    Keys.onMenuPressed: home.menuRequested(modelData, 60, height / 2)
                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.RightButton
                        onClicked: mouse => {
                            home.chosen = recentRow.modelData.path
                            const at = mapToItem(home, mouse.x, mouse.y)
                            home.menuRequested(recentRow.modelData, at.x, at.y)
                        }
                    }
                    background: Rectangle {
                        radius: Math.min(4, theme.radius)
                        color: home.chosen === recentRow.modelData.path || recentRow.activeFocus ? Qt.rgba(home.accent.r, home.accent.g, home.accent.b, 0.18)
                             : recentRow.hovered ? Qt.rgba(home.tint.r, home.tint.g, home.tint.b, 0.06) : "transparent"
                    }
                    contentItem: RowLayout {
                        spacing: 10
                        Item { implicitWidth: 26 }
                        FeFileIcon {
                            size: 18
                            kind: recentRow.modelData.kind
                            path: recentRow.modelData.path
                        }
                        Label {
                            Layout.fillWidth: true
                            Layout.preferredWidth: 3
                            text: recentRow.modelData.name
                            elide: Text.ElideRight
                            font.pixelSize: 13
                        }
                        Label {
                            Layout.preferredWidth: 170
                            text: recentRow.modelData.whenText
                            font.pixelSize: 12
                            opacity: 0.65
                        }
                        Label {
                            Layout.fillWidth: true
                            Layout.preferredWidth: 2
                            Layout.rightMargin: 10
                            text: recentRow.modelData.folder
                            elide: Text.ElideMiddle
                            font.pixelSize: 12
                            opacity: 0.65
                        }
                    }
                }
            }
        }
        Label {
            visible: home.recentOpen && home.recentItems.length === 0
            Layout.leftMargin: 34
            text: qsTr("Files you open will show here.")
            opacity: 0.6
        }
    }
}
