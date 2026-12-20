import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// Themes as a grid of their previews: click one to apply it, with
// `omarchy theme set`, as Omarchy's theme picker does. Switching takes a few
// seconds (the background, the bar, Hyprland and the terminals all follow);
// the tile spins meanwhile and the others wait. `applied` once it's done, so
// the page can look again.
//
//   PzThemeGrid { themes: page.themes; current: page.current; onApplied: page.refresh() }
Item {
    id: grid
    property var themes: []
    property string current: ""
    // At most this many (0: all), the current one first.
    property int limit: 0
    property int minimumTileWidth: 150
    property int spacing: 12
    property string applying: ""
    property string error: ""
    signal applied(string id)

    readonly property var shown: {
        const list = grid.themes || []
        if (grid.limit <= 0)
            return list
        const now = list.filter(t => t.id === grid.current)
        // Whole rows of them.
        const count = Math.max(grid.columns, Math.floor(grid.limit / grid.columns) * grid.columns)
        return now.concat(list.filter(t => t.id !== grid.current)).slice(0, count)
    }
    readonly property int columns: Math.max(2, Math.floor((width + spacing) / (minimumTileWidth + spacing)))
    readonly property real tileWidth: (width - (columns - 1) * spacing) / columns

    function apply(id) {
        if (grid.applying !== "" || id === grid.current)
            return
        grid.applying = id
        grid.error = ""
        sys.run(["omarchy", "theme", "set", id], (code, out, err) => {
            grid.applying = ""
            if (code !== 0)
                grid.error = (err || out).trim() || qsTr("The theme couldn't be applied.")
            grid.applied(id)
        }, 120000)
    }

    Layout.fillWidth: true
    implicitHeight: flow.implicitHeight + (errorLabel.visible ? errorLabel.implicitHeight + 8 : 0)

    Flow {
        id: flow
        width: parent.width
        spacing: grid.spacing
        Repeater {
            model: grid.shown
            PzPictureTile {
                required property var modelData
                width: grid.tileWidth
                source: modelData.preview
                title: modelData.name
                selected: modelData.id === grid.current
                busy: grid.applying === modelData.id
                enabled: grid.applying === ""
                swatch: modelData.accent || ""
                onClicked: grid.apply(modelData.id)
            }
        }
    }
    Label {
        id: errorLabel
        anchors.top: flow.bottom
        anchors.topMargin: 8
        width: parent.width
        visible: grid.error !== ""
        text: grid.error
        color: theme.danger
        wrapMode: Text.WordWrap
    }
}
