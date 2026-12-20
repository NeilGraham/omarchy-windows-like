import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// One row of a page, as a card the way Windows 11 lays settings out: an
// optional icon, a title and a line on what it does, and the control at the
// end. Clickable cards (a switch, a link to another page) light up on hover.
// Search finds every card by its title and description.
ItemDelegate {
    id: card
    property string title
    property string description: ""
    property string iconPath: ""
    // The lighter part of a two-tone icon (Icon.duo).
    property string iconDuo: ""
    property string keywords: ""
    property bool clickable: false
    // The control at the end of the row.
    default property alias trailing: trailingRow.data
    // Anything under the title, the card's full width (pinned apps).
    property alias below: belowColumn.data

    // Search skips a card that's hidden for good (not just on another page).
    property bool searchable: true
    // What search finds it by, when the title or description changes with
    // what's there ("Checking…", "3 devices"): the index is written once,
    // from a machine with nothing in it, so it must not depend on either.
    property string searchTitle: title
    property string searchDescription: description
    readonly property color tint: Material.foreground
    // On a narrow card a wide control (a drop-down, a slider) goes under the
    // words, which would be squeezed beside it.
    readonly property bool stacked: trailingRow.implicitWidth > 170 && width - trailingRow.implicitWidth < 290

    // Points a search result at this card.
    function flash() { flashAnimation.restart() }

    Layout.fillWidth: true
    hoverEnabled: clickable
    focusPolicy: clickable ? Qt.StrongFocus : Qt.NoFocus
    topPadding: 12
    bottomPadding: 12
    leftPadding: 16
    rightPadding: 16
    implicitHeight: Math.max(description !== "" ? 68 : 52, implicitContentHeight + topPadding + bottomPadding)

    background: Rectangle {
        radius: theme.radius
        color: card.down && card.clickable ? Qt.tint(theme.card, Qt.rgba(card.tint.r, card.tint.g, card.tint.b, 0.02))
             : card.hovered ? Qt.tint(theme.card, Qt.rgba(card.tint.r, card.tint.g, card.tint.b, 0.05))
             : theme.card
        border.width: card.visualFocus ? 2 : 1
        border.color: card.visualFocus ? theme.accent : Qt.rgba(card.tint.r, card.tint.g, card.tint.b, 0.06)

        Rectangle {
            id: flashRect
            anchors.fill: parent
            radius: parent.radius
            color: "transparent"
            border.width: 2
            border.color: theme.accent
            opacity: 0
            SequentialAnimation {
                id: flashAnimation
                NumberAnimation { target: flashRect; property: "opacity"; to: 1; duration: 150 }
                PauseAnimation { duration: 900 }
                NumberAnimation { target: flashRect; property: "opacity"; to: 0; duration: 400 }
            }
        }
    }

    contentItem: ColumnLayout {
        // No gap for what's under the title while nothing is (a list
        // folded away, or not filled yet).
        spacing: belowColumn.implicitHeight > 0 ? 10 : 0
        GridLayout {
            Layout.fillWidth: true
            columnSpacing: 16
            rowSpacing: 10
            Icon {
                Layout.row: 0
                Layout.column: 0
                visible: card.iconPath !== ""
                path: card.iconPath
                duo: card.iconDuo
                color: theme.accent
                size: 22
            }
            ColumnLayout {
                Layout.row: 0
                Layout.column: 1
                Layout.fillWidth: true
                spacing: 2
                Label {
                    Layout.fillWidth: true
                    text: card.title
                    font.pixelSize: 15
                    wrapMode: Text.WordWrap
                }
                Label {
                    Layout.fillWidth: true
                    visible: card.description !== ""
                    text: card.description
                    opacity: 0.65
                    font.pixelSize: 13
                    wrapMode: Text.WordWrap
                }
            }
            RowLayout {
                id: trailingRow
                Layout.row: card.stacked ? 1 : 0
                Layout.column: card.stacked ? 1 : 2
                Layout.alignment: card.stacked ? Qt.AlignLeft : Qt.AlignRight | Qt.AlignVCenter
                spacing: 12
            }
        }
        // Always there (a hidden layout would never see what's put in it
        // later); with nothing showing it is no height.
        ColumnLayout {
            id: belowColumn
            Layout.fillWidth: true
            visible: children.length > 0
        }
    }
}
