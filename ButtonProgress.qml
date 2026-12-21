import QtQuick

// An app's progress in its taskbar button: the tile fills from the left, in
// green, yellow when paused and red when it went wrong; one with no amount
// known has a light sweep across.
Item {
  id: root
  property var progress: null
  property real radius: 4
  readonly property string kind: progress ? progress.state : ""
  // Windows' own three, whatever the theme: they are what is meant by them.
  // See-through, so light and dark bars and the icon show.
  readonly property color tone: kind === "error" ? "#e5484d" : kind === "paused" ? "#e0b13a" : "#2fb35a"
  visible: progress !== null

  Item {
    id: filled
    readonly property bool sweeps: root.kind === "indeterminate"
    height: parent.height
    width: sweeps ? Math.round(root.width * 0.4) : Math.round(root.width * (root.progress ? root.progress.value : 0))
    clip: true
    Behavior on width {
      enabled: root.visible && !filled.sweeps
      NumberAnimation { duration: 180 }
    }
    // The whole tile, seen through what is filled: rounded where it ends.
    Rectangle {
      x: -filled.x
      width: root.width
      height: root.height
      radius: root.radius
      color: root.tone
      opacity: 0.55
    }
    SequentialAnimation on x {
      running: root.visible && filled.sweeps
      loops: Animation.Infinite
      onRunningChanged: if (!running) filled.x = 0
      NumberAnimation { from: -Math.round(root.width * 0.4); to: root.width; duration: 1400; easing.type: Easing.InOutQuad }
    }
  }
  clip: true
}
