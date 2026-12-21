pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Attention.js" as Attention
import "BarWidgets.js" as Widgets
import "Notices.js" as Notices

// Windows 11's notification centre: a click on the clock (or Super + N) opens
// one panel at the right with the notifications, by app, and the calendar
// under them. What came since it was last open is counted on the clock.
//
// The notifications are Omarchy's: its service shows them as they come and
// writes them down (~/.local/state/omarchy/notifications), and that is what is
// listed here; what is done to them goes back through its IPC. The calendar is
// counted by Omarchy's clock (its Model.js). The clock itself stays Omarchy's
// too: a button lies over it for the left click and the count, and its right
// and middle clicks are passed on. taskbar.notificationCentre off takes the
// button away, and a click opens Omarchy's calendar again.
Item {
  id: root

  property var host: null      // the taskbar widget (a BarWidget), its apps part
  property var bar: null

  // ---------- What Omarchy ships ----------

  // Loaded where it is, as Weather.qml does; without it (an Omarchy that has
  // moved it) there is no centre, and the clock does what it always did.
  property var omarchy: null
  Component.onCompleted: {
    var plugins = "file://" + Quickshell.shellDir + "/plugins/"
    try {
      root.omarchy = Qt.createQmlObject('import QtQuick\n'
        + 'import "' + plugins + 'panels/clock/Model.js" as Model\n'
        + 'import "' + plugins + 'notifications/Security.js" as Security\n'
        + 'import "' + plugins + 'notifications/Markup.js" as Markup\n'
        + 'QtObject {\n'
        + '  function weekStart(set, fallback) { return Model.normalizedWeekStart(set, fallback) }\n'
        + '  function weekdays(start) { return Model.weekdayOrder(start) }\n'
        + '  function grid(y, m, start, today) { return Model.monthGrid(y, m, start, today) }\n'
        + '  function step(y, m, by) { return Model.stepMonth(y, m, by) }\n'
        + '  function key(date) { return Model.keyForDate(date) }\n'
        + '  function argv(text) { return Security.parseExecArgv(text) }\n'
        + '  function host(source) { return Markup.hostname(source) }\n'
        + '  function open(url) { return Security.openExternalUrl(url) }\n'
        + '  function line(body) { return Markup.oneLine(body) }\n'
        + '}', root, "OmarchyParts")
      root.omarchy.grid(2026, 0, 1, "")
    } catch (e) {
      console.warn("windows-like: no notification centre:", e)
      root.omarchy = null
    }
  }

  // ---------- The clock ----------

  property var clockWidget: null
  property var clockButton: null
  function findClock() {
    var found = root.omarchy ? Widgets.find(root.QsWindow.contentItem, function(name) { return name === "omarchy.clock" }) : []
    var widget = found.length ? found[0].widget : null
    if (widget === root.clockWidget && (!widget || root.clockButton))
      return
    if (root.clockButton)
      root.clockButton.destroy()
    root.clockWidget = widget
    // The clock's own child, so it goes when the bar makes the clock anew.
    root.clockButton = widget ? overClock.createObject(widget) : null
  }
  // As in QuickSettings: the bar makes its widgets as it lays itself out.
  property int looks: 0
  Timer {
    interval: root.looks < 20 ? 150 : 4000
    repeat: true
    running: true
    onTriggered: {
      root.looks++
      root.findClock()
    }
  }
  Component.onDestruction: if (root.clockButton) root.clockButton.destroy()

  Component {
    id: overClock
    WidgetButton {
      id: over
      anchors.fill: parent
      z: 10
      bar: root.bar
      hasVisualContent: true
      labelVisible: false
      tooltipText: root.opened ? "" : root.today.toLocaleDateString(root.labels, Locale.LongFormat)
                   + (root.unread > 0 ? "\n" + root.unread + (root.unread === 1 ? " new notification" : " new notifications") : "")
      onPressed: function(b) {
        var own = Widgets.findButton(root.clockWidget)
        if (b === Qt.LeftButton)
          root.toggle()
        else if (own && own !== over)
          own.triggerPress(b)
      }

      // How many are new; a bell crossed out while Do not disturb is on.
      Rectangle {
        visible: root.unread > 0 || root.quiet
        anchors.right: parent.right
        y: Math.round(parent.height / 2 - Style.space(17))
        height: Style.space(14)
        width: Math.max(height, mark.implicitWidth + Style.space(7))
        radius: height / 2
        color: root.quiet ? (root.bar ? root.bar.foreground : Commons.Color.foreground) : Commons.Color.accent
        Text {
          id: mark
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: root.quiet ? "\u{F009B}" : root.unread > 99 ? "99+" : root.unread
          color: root.quiet ? Commons.Color.background : root.accentInk
          font.family: Style.font.family
          font.pixelSize: Style.space(9)
          font.bold: true
        }
      }
    }
  }

  // ---------- The notifications ----------

  readonly property string noticesDir: Quickshell.env("HOME") + "/.local/state/omarchy/notifications"
  property var live: []
  property var history: []
  property bool quiet: false
  property var state: Notices.readState("")
  readonly property var rows: Notices.rows(root.live, root.history, root.state)
  readonly property var groups: Notices.groups(root.rows)
  readonly property int unread: root.opened ? 0 : Notices.unread(root.rows, root.state)

  FileView {
    id: liveFile
    path: root.noticesDir + "/live.json"
    watchChanges: true
    printErrors: false
    onLoaded: root.live = Notices.parse(text())
    onFileChanged: reload()
  }
  FileView {
    id: historyFile
    path: root.noticesDir + "/history.json"
    watchChanges: true
    printErrors: false
    onLoaded: root.history = Notices.parse(text())
    onFileChanged: reload()
  }
  FileView {
    id: quietFile
    path: root.noticesDir + "/quiet.json"
    watchChanges: true
    printErrors: false
    onLoaded: {
      try {
        root.quiet = JSON.parse(text()).dnd === true
      } catch (e) {
        root.quiet = false
      }
    }
    onFileChanged: reload()
  }
  // What was seen and dismissed here, the same on every screen's taskbar.
  FileView {
    id: stateFile
    path: Quickshell.env("HOME") + "/.local/state/omarchy-windows-like/notices.json"
    watchChanges: true
    printErrors: false
    atomicWrites: true
    onLoaded: root.state = Notices.readState(text())
    onFileChanged: reload()
  }
  function keep(changes) {
    root.state = Object.assign({}, root.state, changes)
    stateFile.setText(JSON.stringify(root.state) + "\n")
  }

  function tell(method, argument) {
    Quickshell.execDetached(["omarchy-shell", "-q", "notifications", method].concat(argument === undefined ? [] : [argument]))
  }

  function toggleQuiet() {
    root.quiet = !root.quiet
    root.tell("setDnd", root.quiet ? "on" : "off")
  }

  function dismiss(gone) {
    // Those still on the screen go from there too.
    gone.forEach(function(row) {
      if (row.live && Notices.onlyOne(root.live, row))
        root.tell("dismiss", String(row.summary))
    })
    root.keep({ dismissed: Notices.dismiss(root.state, gone, root.live.concat(root.history)).dismissed })
  }

  function clearAll() {
    if (root.live.length > 0)
      root.tell("dismissAll")
    root.keep({ cleared: Date.now() / 1000, dismissed: {} })
  }

  function ownerOf(row) {
    if (!root.host)
      return ""
    return Attention.ownerOf(row, root.host.allWindows, root.host.pinned, function(name) {
      var entry = root.host.entryForAppId(name)
      return entry ? entry.id : ""
    })
  }

  function iconOf(row) {
    var entry = root.host ? root.host.entryForAppId(root.ownerOf(row) || String(row.app || "")) : null
    return Quickshell.iconPath(String(row.appIcon || ""), true) || (entry ? Quickshell.iconPath(entry.icon, true) : "") || ""
  }

  // What it is about, as a click on it while it was on the screen would have:
  // Omarchy's own command, what the sender does (while it can be asked: the
  // only one still on the screen), its window, its site, its app.
  function openRow(row) {
    root.opened = false
    var argv = root.omarchy.argv(row.execArgv)
    var owner = root.ownerOf(row)
    var windows = root.host ? root.host.allWindows.filter(function(w) { return w.key === owner }) : []
    var site = root.omarchy.host(row.source)
    if (argv)
      Commons.Util.execArgv(argv)
    else if (row.live && root.live.length === 1)
      root.tell("invokeLast")
    else if (owner !== "" && windows.length)
      root.host.bringForward(windows[0])
    else if (site)
      root.omarchy.open("https://" + site + "/")
    else if (owner !== "")
      root.host.launch(owner)
    else if (row.app)
      Quickshell.execDetached(["omarchy-hyprland-focus-app", String(row.app)])
    root.dismiss([row])
  }

  // ---------- The calendar ----------

  property date today: new Date()
  readonly property var labels: Qt.locale(Commons.I18n.formatLocale)
  property int year: today.getFullYear()
  property int month: today.getMonth()
  readonly property int weekStart: root.omarchy
    ? root.omarchy.weekStart(root.clockWidget && root.clockWidget.settings ? root.clockWidget.settings.weekStartDay : null, root.labels.firstDayOfWeek) : 1
  readonly property var weeks: root.omarchy ? root.omarchy.grid(root.year, root.month, root.weekStart, root.omarchy.key(root.today)) : []

  function stepMonth(by) {
    var next = root.omarchy.step(root.year, root.month, by)
    root.year = next.year
    root.month = next.month
  }
  function goToToday() {
    root.today = new Date()
    root.year = root.today.getFullYear()
    root.month = root.today.getMonth()
  }
  // Today, across midnight and a sleep; and how long ago each one came.
  property real now: Date.now() / 1000
  Timer {
    interval: 20000
    repeat: true
    running: true
    onTriggered: {
      root.now = Date.now() / 1000
      if (new Date().toDateString() !== root.today.toDateString()) {
        var following = root.year === root.today.getFullYear() && root.month === root.today.getMonth()
        root.today = new Date()
        if (following)
          root.goToToday()
      }
    }
  }

  // ---------- Opening ----------

  property bool opened: false
  function toggle() {
    root.opened = !root.opened
  }
  onOpenedChanged: {
    if (root.opened) {
      root.cursor = ""
      root.now = Date.now() / 1000
      root.goToToday()
    }
    // Seen: what was there as it opened, and what came while it was open.
    root.keep({ seen: Date.now() / 1000 })
  }

  // Super + N (hypr/windows-like.lua), on the screen in use.
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (event && event.name === "custom" && event.data === "windows-like-notifications" && root.host && root.host.onFocusedMonitor
          && root.clockButton)
        root.toggle()
    }
  }

  // Where the keys are: "quiet", "clear", "app:<name>", "row:<key>" or "calendar".
  property string cursor: ""
  readonly property var stops: {
    var out = ["quiet"]
    if (root.rows.length)
      out.push("clear")
    root.groups.forEach(function(g) {
      out.push("app:" + g.name)
      g.rows.forEach(function(r) { out.push("row:" + r.key) })
    })
    return out.concat(["calendar"])
  }
  function move(by) {
    var at = root.stops.indexOf(root.cursor)
    // The first press goes to the first notification.
    if (at < 0)
      at = by > 0 ? (root.rows.length ? 2 : -1) : root.stops.length
    root.cursor = root.stops[Math.max(0, Math.min(root.stops.length - 1, at + by))]
  }
  function rowsAt(cursor) {
    if (cursor.indexOf("row:") === 0)
      return root.rows.filter(function(r) { return "row:" + r.key === cursor })
    var group = root.groups.filter(function(g) { return "app:" + g.name === cursor })[0]
    return group ? group.rows : []
  }
  function activate() {
    if (root.cursor === "quiet")
      root.toggleQuiet()
    else if (root.cursor === "clear")
      root.clearAll()
    else if (root.cursor === "calendar")
      root.keep({ calendar: !root.state.calendar })
    else if (root.cursor.indexOf("row:") === 0 && root.rowsAt(root.cursor).length)
      root.openRow(root.rowsAt(root.cursor)[0])
  }
  function dismissAtCursor() {
    var gone = root.rowsAt(root.cursor)
    if (!gone.length)
      return
    // On to what comes after what goes.
    var going = gone.map(function(r) { return "row:" + r.key })
    if (gone.length === 1 && root.groups.some(function(g) { return g.rows.length === 1 && g.rows[0].key === gone[0].key }))
      going.push("app:" + Notices.sender(gone[0]))
    going.push(root.cursor)
    var next = root.stops.slice(root.stops.indexOf(root.cursor)).filter(function(s) { return going.indexOf(s) < 0 })[0]
    root.dismiss(gone)
    root.cursor = root.stops.indexOf(next) >= 0 ? next : ""
  }

  // ---------- The panel ----------

  readonly property color ink: Commons.Color.popups.text
  // Dark on a light accent, light on a dark one.
  readonly property color accentInk: {
    var c = Commons.Color.accent
    return 0.299 * c.r + 0.587 * c.g + 0.114 * c.b > 0.5 ? "#1a1a1a" : "#ffffff"
  }

  QtObject {
    id: panelOwner
    function close() {
      root.opened = false
    }
  }

  component Words: Text {
    textFormat: Text.PlainText
    color: root.ink
    font.family: Style.font.menuFamily
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  // A small button: a glyph, or words.
  component Press: Rectangle {
    id: press
    property string glyph: ""
    property string text: ""
    property string tip: ""
    property bool lit: false
    property bool on: false
    signal pressed()
    implicitWidth: glyph !== "" ? Style.space(28) : pressWords.implicitWidth + Style.space(16)
    implicitHeight: Style.space(28)
    radius: Math.max(Style.cornerRadius, 4)
    color: press.on ? Commons.Color.accent : pressMouse.pressed ? Style.pressedFill : pressMouse.containsMouse ? Style.hoverFill : "transparent"
    border.width: press.lit ? 2 : 0
    border.color: root.ink
    OpticalGlyph {
      visible: press.glyph !== ""
      anchors.centerIn: parent
      width: Style.space(18)
      height: width
      text: press.glyph
      fontFamily: Style.font.family
      fontSize: Style.space(14)
      paintedSize: Style.space(12)
      color: press.on ? root.accentInk : root.ink
    }
    Words {
      id: pressWords
      visible: press.text !== ""
      anchors.centerIn: parent
      text: press.text
      font.pixelSize: Style.font.bodySmall
    }
    MouseArea {
      id: pressMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: press.pressed()
    }
    PanelToolTip {
      visible: pressMouse.containsMouse && press.tip !== ""
      text: press.tip
    }
  }

  Loader {
    active: root.opened || item !== null
    sourceComponent: KeyboardPanel {
      id: panel
      anchorItem: root.clockButton || root
      bar: root.bar
      owner: panelOwner
      open: root.opened
      focusTarget: keys
      contentWidth: panel.fittedContentWidth(Style.space(380))
      contentHeight: panel.fittedContentHeight(top.height + list.wanted + calendar.height + Style.space(20))

      PanelKeyCatcher {
        id: keys
        anchors.fill: parent
        onMoveRequested: function(dx, dy) {
          if (dy !== 0)
            root.move(dy)
          else
            root.stepMonth(dx)
        }
        onTabRequested: function(direction) { root.move(direction) }
        onActivateRequested: root.activate()
        onDeleteRequested: root.dismissAtCursor()
        onCloseRequested: root.opened = false

        // In from the right, as Windows 11's.
        transform: Translate {
          x: root.opened ? 0 : Style.space(48)
          Behavior on x { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }
        }

        Item {
          id: top
          width: parent.width
          height: Style.space(32)
          Words {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: "Notifications"
            font.pixelSize: Style.font.title
            font.bold: true
          }
          Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(6)
            Press {
              glyph: root.quiet ? "\u{F009B}" : "\u{F009A}"
              tip: root.quiet ? "Do not disturb is on" : "Do not disturb"
              on: root.quiet
              lit: root.cursor === "quiet"
              onPressed: root.toggleQuiet()
            }
            Press {
              visible: root.rows.length > 0
              text: "Clear all"
              lit: root.cursor === "clear"
              onPressed: root.clearAll()
            }
          }
        }

        Flickable {
          id: list
          readonly property real wanted: root.rows.length ? groupColumn.implicitHeight : Style.space(72)
          anchors.top: top.bottom
          anchors.topMargin: Style.space(8)
          anchors.bottom: calendar.top
          anchors.bottomMargin: Style.space(12)
          width: parent.width
          contentHeight: groupColumn.implicitHeight
          boundsBehavior: Flickable.StopAtBounds
          clip: true

          function show(item) {
            var y = item.mapToItem(groupColumn, 0, 0).y
            if (y < contentY)
              contentY = y
            else if (y + item.height > contentY + height)
              contentY = y + item.height - height
          }

          Words {
            visible: root.rows.length === 0
            width: list.width
            height: list.height
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: "No new notifications"
            opacity: 0.65
          }

          Column {
            id: groupColumn
            width: list.width
            spacing: Style.space(6)

            Repeater {
              model: root.groups
              Column {
                id: group
                required property var modelData
                readonly property bool lit: root.cursor === "app:" + modelData.name
                width: groupColumn.width
                spacing: Style.space(4)

                Item {
                  id: groupHead
                  width: parent.width
                  height: Style.space(28)
                  readonly property bool lit: group.lit
                  onLitChanged: if (lit) list.show(groupHead)
                  Image {
                    id: appIcon
                    anchors.verticalCenter: parent.verticalCenter
                    width: Style.space(16)
                    height: width
                    sourceSize: Qt.size(32, 32)
                    source: root.iconOf(group.modelData.rows[0])
                    visible: status === Image.Ready
                  }
                  Words {
                    anchors.left: parent.left
                    anchors.leftMargin: appIcon.visible ? Style.space(24) : 0
                    anchors.right: groupClose.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: group.modelData.name || "Notifications"
                    opacity: 0.8
                  }
                  Press {
                    id: groupClose
                    anchors.right: parent.right
                    glyph: "\u{F0156}"
                    tip: "Clear all from this app"
                    lit: group.lit
                    onPressed: root.dismiss(group.modelData.rows)
                  }
                }

                Repeater {
                  model: group.modelData.rows
                  Rectangle {
                    id: card
                    required property var modelData
                    readonly property bool lit: root.cursor === "row:" + modelData.key
                    readonly property string body: root.omarchy ? root.omarchy.line(modelData.body) : ""
                    onLitChanged: if (lit) list.show(card)
                    width: group.width
                    height: cardWords.height + Style.space(16)
                    radius: Math.max(Style.cornerRadius, 4)
                    color: cardMouse.containsMouse ? Style.hoverFill : Style.normalFill
                    border.width: card.lit ? 2 : 1
                    border.color: card.lit ? root.ink : Style.normalBorderColor

                    MouseArea {
                      id: cardMouse
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                      onClicked: function(mouse) {
                        if (mouse.button === Qt.MiddleButton)
                          root.dismiss([card.modelData])
                        else
                          root.openRow(card.modelData)
                      }
                    }
                    Column {
                      id: cardWords
                      x: Style.space(10)
                      y: Style.space(8)
                      width: parent.width - Style.space(48)
                      spacing: Style.space(2)
                      Row {
                        width: parent.width
                        spacing: Style.space(8)
                        Words {
                          width: Math.min(implicitWidth, parent.width - when.implicitWidth - parent.spacing)
                          text: String(card.modelData.summary || "")
                          font.bold: true
                        }
                        Words {
                          id: when
                          anchors.verticalCenter: parent.verticalCenter
                          text: Notices.ago(card.modelData.ts, root.now, new Date(card.modelData.ts * 1000).toLocaleTimeString(root.labels, Locale.ShortFormat))
                          font.pixelSize: Style.font.bodySmall
                          opacity: 0.6
                        }
                      }
                      Words {
                        visible: text !== ""
                        width: parent.width
                        text: card.body
                        wrapMode: Text.Wrap
                        maximumLineCount: 3
                        opacity: 0.8
                      }
                    }
                    Press {
                      anchors.right: parent.right
                      anchors.top: parent.top
                      anchors.margins: Style.space(4)
                      glyph: "\u{F0156}"
                      tip: "Dismiss"
                      onPressed: root.dismiss([card.modelData])
                    }
                  }
                }
              }
            }
          }
        }

        Column {
          id: calendar
          anchors.bottom: parent.bottom
          width: parent.width
          spacing: Style.space(8)

          PanelSeparator { width: parent.width }

          Item {
            width: parent.width
            height: Style.space(28)
            Words {
              anchors.left: parent.left
              anchors.right: fold.left
              anchors.verticalCenter: parent.verticalCenter
              text: root.today.toLocaleDateString(root.labels, Locale.LongFormat)
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.goToToday()
              }
            }
            Press {
              id: fold
              anchors.right: parent.right
              glyph: root.state.calendar ? "\u{F0140}" : "\u{F0143}"
              tip: root.state.calendar ? "Hide the calendar" : "Show the calendar"
              lit: root.cursor === "calendar"
              onPressed: root.keep({ calendar: !root.state.calendar })
            }
          }

          Column {
            visible: root.state.calendar
            width: parent.width
            spacing: Style.space(4)

            Item {
              width: parent.width
              height: Style.space(28)
              Words {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: root.labels.standaloneMonthName(root.month, Locale.LongFormat) + " " + root.year
                font.bold: true
              }
              Row {
                anchors.right: parent.right
                Press { glyph: "\u{F0143}"; tip: "Previous month"; onPressed: root.stepMonth(-1) }
                Press { glyph: "\u{F0140}"; tip: "Next month"; onPressed: root.stepMonth(1) }
              }
            }

            Grid {
              id: days
              columns: 7
              width: parent.width
              readonly property real cell: Math.floor(width / 7)
              WheelHandler {
                property real rest: 0
                onWheel: function(event) {
                  var wheel = Util.wheelSteps(rest, event.angleDelta.y)
                  rest = wheel.remainder
                  if (wheel.steps !== 0)
                    root.stepMonth(-wheel.steps)
                }
              }
              Repeater {
                model: root.omarchy ? root.omarchy.weekdays(root.weekStart) : []
                Words {
                  required property var modelData
                  width: days.cell
                  height: Style.space(24)
                  horizontalAlignment: Text.AlignHCenter
                  verticalAlignment: Text.AlignVCenter
                  text: root.labels.dayName(modelData, Locale.ShortFormat).slice(0, 3)
                  font.pixelSize: Style.font.bodySmall
                  opacity: 0.7
                }
              }
              Repeater {
                model: root.weeks.reduce(function(all, week) { return all.concat(week.days) }, [])
                Item {
                  id: day
                  required property var modelData
                  width: days.cell
                  height: Style.space(32)
                  Rectangle {
                    anchors.centerIn: parent
                    width: Style.space(28)
                    height: width
                    radius: width / 2
                    color: day.modelData.today ? Commons.Color.accent : "transparent"
                  }
                  Words {
                    anchors.centerIn: parent
                    text: Commons.I18n.formatNumber(day.modelData.day)
                    color: day.modelData.today ? root.accentInk : root.ink
                    opacity: day.modelData.inMonth || day.modelData.today ? 1 : 0.4
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}
