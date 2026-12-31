import QtQuick
import Quickshell
import qs.Ui
import "Parts.js" as Parts

// A part of the taskbar's place on Omarchy's bar (a bar.layout entry with
// "part": "start", "desktops", "apps"...). The bar makes its widgets anew when
// the taskbar takes the place of Omarchy's own bar, and that is at every step
// between a Windows workspace and one with another layout. So this is only the
// place: what is in it (TaskbarPart.qml, the Start menu with it) is handed over
// from where it was kept, icons and all, and goes back there with the bar.
BarWidget {
  id: root
  moduleName: "io.github.neilgraham.windows-like"

  readonly property string part: String(setting("part", "apps"))
  readonly property string screenName: QsWindow.window && QsWindow.window.screen ? QsWindow.window.screen.name : ""
  property var content: null

  implicitWidth: content ? content.implicitWidth : 0
  implicitHeight: barSize

  // The settings come after the bar, and the bar after the window: once all
  // three are in.
  onBarChanged: Qt.callLater(root.fill)
  onPartChanged: Qt.callLater(root.fill)
  onScreenNameChanged: Qt.callLater(root.fill)

  function fill() {
    if (!root.bar || root.screenName === "")
      return
    if (root.content && root.content.part === root.part)
      return
    root.empty()
    // Quick settings has Omarchy's own widgets behind it, which are made anew.
    var kept = root.part !== "quick" && Parts.keeper ? Parts.keeper.takePart(root.part, root.screenName) : null
    root.content = kept || own.createObject(root, { part: root.part })
    if (root.content)
      root.content.dock(root)
  }

  function empty() {
    var was = root.content
    root.content = null
    if (!was || was.widget !== root)
      return
    if (Parts.keeper && Parts.keeper.keeps(was))
      Parts.keeper.keepPart(was)
    else {
      was.undock(null)
      was.destroy()
    }
  }
  Component.onDestruction: root.empty()

  Component {
    id: own
    TaskbarPart {}
  }

  Binding { target: root.content; property: "bar"; value: root.bar; when: root.content !== null; restoreMode: Binding.RestoreNone }
  Binding { target: root.content; property: "settings"; value: root.settings; when: root.content !== null; restoreMode: Binding.RestoreNone }
  Binding { target: root.content; property: "underFullscreen"; value: root.underFullscreen; when: root.content !== null; restoreMode: Binding.RestoreNone }
  Binding { target: root.content; property: "width"; value: root.width; when: root.content !== null; restoreMode: Binding.RestoreNone }
  Binding { target: root.content; property: "height"; value: root.height; when: root.content !== null; restoreMode: Binding.RestoreNone }

  // What the bar and a popup read off the widget they know it by.
  readonly property bool acceptsUnderFullscreen: true
  readonly property bool opened: !!content && content.opened
  readonly property bool popoutSwitchClosing: !!content && content.popoutSwitchClosing
  function close() {
    if (root.content)
      root.content.close()
  }
  function closeForPopoutSwitch() {
    if (root.content)
      root.content.closeForPopoutSwitch()
  }
}
