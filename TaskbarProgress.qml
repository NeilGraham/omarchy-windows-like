import QtQuick
import Quickshell.Io
import "Progress.js" as Progress

// What the apps say of their progress, for one taskbar's buttons: byKey[key]
// is { state: normal, paused, error or indeterminate, value: 0 to 1 }. One
// busctl listens for every screen's taskbar, woken only by an Update signal
// or an app leaving the bus; nothing is polled.
Item {
  id: feed
  property bool on: true
  // The button's key for a desktop entry's name.
  property var keyOf: function(app) { return app }
  property var byKey: ({})
  property bool leads: false

  function show() {
    feed.byKey = Progress.view(Progress.shared, feed.keyOf)
  }
  onOnChanged: feed.update()
  Component.onCompleted: feed.update()
  Component.onDestruction: Progress.leave(feed)
  function update() {
    if (feed.on) {
      Progress.join(feed)
      feed.show()
    } else {
      Progress.leave(feed)
      feed.byKey = ({})
    }
  }

  Process {
    id: listener
    running: feed.on && feed.leads
    command: ["busctl", "--user", "monitor", "--json=short",
      "--match=type='signal',interface='com.canonical.Unity.LauncherEntry',member='Update'",
      "--match=type='signal',sender='org.freedesktop.DBus',member='NameOwnerChanged',arg2=''"]
    stdout: SplitParser {
      onRead: line => {
        if (Progress.read(Progress.shared, line))
          Progress.tell()
      }
    }
    // Not listening, who has gone since isn't known.
    onExited: {
      Progress.shared.senders = {}
      Progress.tell()
      again.restart()
    }
  }
  Timer {
    id: again
    interval: 5000
    onTriggered: listener.running = Qt.binding(() => feed.on && feed.leads)
  }
}
