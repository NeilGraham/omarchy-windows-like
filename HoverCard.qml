import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A card over the bar for the pointer resting on one of its buttons, which
// moves from button to button: the window previews.
//
// Omarchy's PopupCard is a surface as big as its card, so showing another
// button's card moves and resizes a surface that is on screen. Those are
// separate steps to Hyprland: it can draw the old, wider card at the new place
// in between, and then redraws only where the card was and where it ends up,
// which left a piece of the old card beside the new one until something else
// was drawn there. Here the surface is as wide as the bar and stays as it is
// while it shows; the card moves and changes size inside it, in one frame.
// Only the card takes the pointer. For a bar along the top or bottom.
PopupWindow {
  id: root

  required property Item surfaceAnchor  // what stays put on the bar, level with the buttons
  required property QtObject bar
  property Item button: null            // the button the card is over
  property var owner: null
  property bool open: false
  property int margin: Style.gapsOut
  property int padding: Style.spacing.popupPadding
  property real contentWidth: 0         // inside the padding and border
  property real contentHeight: 0        // the same for every card: the surface's height

  default property alias contentItem: holder.children
  readonly property bool containsMouse: cardHover.hovered
  readonly property var barWindow: surfaceAnchor ? surfaceAnchor.QsWindow.window : null
  readonly property bool atBottom: !!bar && bar.position === "bottom"

  visible: open || card.opacity > 0
  color: "transparent"
  mask: Region { item: root.open ? card : null }
  implicitWidth: barWindow ? barWindow.width : 1
  implicitHeight: Math.max(1, Math.ceil(contentHeight + card.contentTopInset + card.contentBottomInset))

  onOpenChanged: {
    root.follow()
    if (!bar)
      return
    if (open)
      bar.requestPopout(owner)
    else if (bar.activePopout === owner)
      bar.releasePopout(owner)
  }

  anchor {
    window: root.barWindow
    adjustment: PopupAdjustment.None
    edges: Edges.Top | Edges.Left
    gravity: Edges.Bottom | Edges.Right
    rect.width: 1
    rect.height: 1
    onAnchoring: {
      if (!root.barWindow)
        return
      var y = root.atBottom ? -root.implicitHeight - root.margin : root.surfaceAnchor.height + root.margin
      root.anchor.rect.x = 0
      root.anchor.rect.y = Math.round(root.barWindow.contentItem.mapFromItem(root.surfaceAnchor, 0, y).y)
    }
  }

  // The middle of the button along the bar, followed while the card is open.
  // Kept while it fades out, and while the buttons are rebuilt.
  property real middle: 0
  TransformWatcher {
    id: watcher
    a: root.barWindow ? root.barWindow.contentItem : null
    b: root.button
    onTransformChanged: root.follow()
  }
  onButtonChanged: root.follow()
  onBarWindowChanged: root.follow()
  Component.onCompleted: root.follow()
  function follow() {
    if (root.open && root.button && root.barWindow)
      root.middle = root.barWindow.contentItem.mapFromItem(root.button, root.button.width / 2, 0).x
  }

  BorderSurface {
    id: card
    width: Math.round(Math.min(root.width - root.margin * 2, root.contentWidth + contentLeftInset + contentRightInset))
    height: parent.height
    x: Math.round(Math.max(root.margin, Math.min(root.middle - width / 2, root.width - width - root.margin)))
    color: Commons.Color.popups.background
    borderSpec: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Math.max(1, Style.space(2)))
    padding: root.padding
    radius: Style.cornerRadius

    // In and out as Omarchy's cards do.
    property real shown: root.open ? 1 : 0
    Behavior on shown {
      id: showing
      NumberAnimation {
        duration: Style.duration(showing.targetValue > 0 ? 180 : 120)
        easing.type: Easing.Bezier
        easing.bezierCurve: Style.easeOut
      }
    }
    opacity: shown
    scale: 0.97 + 0.03 * shown
    transformOrigin: root.atBottom ? Item.Bottom : Item.Top

    Item {
      id: holder
      anchors.fill: parent
      anchors.topMargin: card.contentTopInset
      anchors.rightMargin: card.contentRightInset
      anchors.bottomMargin: card.contentBottomInset
      anchors.leftMargin: card.contentLeftInset
      LayoutMirroring.enabled: Commons.I18n.rightToLeft
      LayoutMirroring.childrenInherit: true
    }

    HoverHandler {
      id: cardHover
    }
  }
}
