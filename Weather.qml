pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Windows 11's weather, at the left of the taskbar: the sky's icon in its own
// color, the temperature, and in words what the sky is doing underneath.
// Rest on it for the place, feels-like, wind and humidity; click for
// Omarchy's forecast; middle-click refreshes; right-click sends the report
// as a notification, as Omarchy's own weather does.
//
// The forecast is Omarchy's weather panel, loaded here unchanged: it fetches
// the weather, keeps it fresh, and is the popup this opens. Its settings
// (unit, refreshMinutes) come from this widget's bar entry, which
// `omarchy-windows-like apply` copies from Omarchy's weather widget.
Item {
  id: root

  property var host: null      // the taskbar widget (a BarWidget)
  property var bar: null
  property var settings: ({})
  property int barSize: 44

  readonly property var panel: panelLoader.item
  readonly property bool panelOpened: !!panel && panel.opened === true
  readonly property bool popoutSwitchClosing: !!panel && panel.popoutSwitchClosing === true

  function closePanel() {
    if (root.panel && root.panel.close)
      root.panel.close()
  }

  function closeForPopoutSwitch() {
    if (root.panel && root.panel.closeForPopoutSwitch)
      root.panel.closeForPopoutSwitch()
  }
  readonly property var current: panel ? panel.current : null
  readonly property bool hasReport: !!panel && panel.label !== "" && panel.reportTempNum !== ""

  implicitWidth: hasReport ? content.implicitWidth + Style.space(16) : 0
  implicitHeight: barSize
  visible: hasReport

  Loader {
    id: panelLoader
    source: "file://" + Quickshell.shellDir + "/plugins/panels/weather/Panel.qml"
    visible: false
    onLoaded: root.inject()
  }

  function inject() {
    var p = panelLoader.item
    if (!p)
      return
    if ("bar" in p) p.bar = root.bar
    if ("settings" in p) p.settings = root.settings
    if ("anchorItem" in p) p.anchorItem = face
    if ("hostWidget" in p) p.hostWidget = root.host
  }
  onBarChanged: inject()
  onSettingsChanged: inject()
  onHostChanged: inject()

  // ---------- What the sky is doing ----------

  // Open-Meteo's WMO codes (and wttr.in's own description when that is all
  // there is), in words.
  readonly property string condition: {
    var c = root.current
    if (!c)
      return ""
    var night = Number(c.isDay) === 0
    if (c.openMeteoWeatherCode !== undefined && c.openMeteoWeatherCode !== null)
      return root.wmoText(parseInt(c.openMeteoWeatherCode, 10), night)
    if (c.weatherDesc && c.weatherDesc[0] && c.weatherDesc[0].value)
      return String(c.weatherDesc[0].value).trim()
    return ""
  }

  function wmoText(code, night) {
    switch (code) {
    case 0: return night ? "Clear" : "Sunny"
    case 1: return night ? "Mostly clear" : "Mostly sunny"
    case 2: return "Partly cloudy"
    case 3: return "Cloudy"
    case 45: case 48: return "Fog"
    case 51: case 53: case 55: return "Drizzle"
    case 56: case 57: return "Freezing drizzle"
    case 61: return "Light rain"
    case 63: return "Rain"
    case 65: return "Heavy rain"
    case 66: case 67: return "Freezing rain"
    case 71: return "Light snow"
    case 73: return "Snow"
    case 75: return "Heavy snow"
    case 77: return "Snow grains"
    case 80: case 81: return "Rain showers"
    case 82: return "Heavy showers"
    case 85: case 86: return "Snow showers"
    case 95: return "Thunderstorms"
    case 96: case 99: return "Storms and hail"
    }
    return ""
  }

  // The icon's color: warm for sun, cool for rain and snow, as Windows'
  // weather icons are; mixed a little toward the theme so it sits in the bar.
  readonly property string sky: {
    var t = root.condition.toLowerCase()
    var night = root.current && Number(root.current.isDay) === 0
    if (t.indexOf("thunder") >= 0 || t.indexOf("storm") >= 0) return "storm"
    if (t.indexOf("snow") >= 0 || t.indexOf("sleet") >= 0 || t.indexOf("ice") >= 0 || t.indexOf("freezing") >= 0) return "snow"
    if (t.indexOf("rain") >= 0 || t.indexOf("drizzle") >= 0 || t.indexOf("shower") >= 0) return "rain"
    if (t.indexOf("fog") >= 0 || t.indexOf("mist") >= 0 || t.indexOf("haze") >= 0) return "fog"
    if (t === "cloudy" || t.indexOf("overcast") >= 0) return "cloud"
    return night ? "night" : "sun"
  }

  readonly property color foreground: root.bar ? root.bar.foreground : Commons.Color.foreground

  function mix(a, b, t) {
    return Qt.rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, 1)
  }

  readonly property color iconColor: {
    var tints = {
      sun: "#f6b73c",
      night: "#c3cbf4",
      rain: "#5aa9e6",
      snow: "#cfe7ff",
      storm: "#a98bf5",
      cloud: root.foreground,
      fog: root.foreground
    }
    var tint = Qt.color(tints[root.sky] || root.foreground)
    return root.sky === "fog" ? Commons.Util.alpha(root.foreground, 0.6) : root.mix(tint, root.foreground, 0.18)
  }

  readonly property string details: {
    var p = root.panel
    if (!p)
      return ""
    var parts = []
    if (p.reportLocation) parts.push(p.reportLocation)
    var line = root.condition
    if (p.reportFeels) line += (line ? " · " : "") + "Feels like " + p.reportFeels
    if (line) parts.push(line)
    var air = []
    if (p.reportWind) air.push("Wind " + p.reportWind)
    if (p.reportHumidity) air.push("Humidity " + p.reportHumidity)
    if (air.length) parts.push(air.join(" · "))
    return parts.join("\n")
  }

  // ---------- The face ----------

  Rectangle {
    id: face
    // Omarchy's bar shows a label only for an item that says it is hovered.
    readonly property bool tooltipHovered: faceMouse.containsMouse && !(root.panel && root.panel.opened)
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.verticalCenter: parent.verticalCenter
    height: Math.round(root.barSize * 0.9)
    radius: Math.max(Style.cornerRadius, 4)
    color: faceMouse.pressed ? Style.pressedFill : (faceMouse.containsMouse || (root.panel && root.panel.opened) ? Style.hoverFill : "transparent")

    Row {
      id: content
      anchors.centerIn: parent
      spacing: Style.space(8)

      Text {
        id: icon
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: root.panel ? root.panel.label : ""
        color: root.iconColor
        font.family: root.bar ? root.bar.fontFamily : Style.font.family
        font.pixelSize: Math.round(root.barSize * 0.5)
      }

      Column {
        anchors.verticalCenter: parent.verticalCenter
        spacing: -1

        Text {
          textFormat: Text.PlainText
          text: root.panel ? root.panel.reportTempNum + root.panel.tempUnit : ""
          color: root.foreground
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Math.round(root.barSize * 0.3)
          font.bold: true
        }
        Text {
          visible: text !== ""
          textFormat: Text.PlainText
          text: root.condition
          color: Commons.Util.alpha(root.foreground, 0.68)
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Math.round(root.barSize * 0.25)
        }
      }
    }

    MouseArea {
      id: faceMouse
      anchors.fill: parent
      hoverEnabled: true
      acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
      cursorShape: Qt.PointingHandCursor
      onClicked: function(mouse) {
        if (root.bar)
          root.bar.hideTooltip(face)
        if (mouse.button === Qt.RightButton) {
          if (root.bar)
            root.bar.run("omarchy-notification-send \"$(omarchy-weather-status)\"")
        } else if (mouse.button === Qt.MiddleButton) {
          if (root.panel && root.panel.refresh)
            root.panel.refresh()
        } else if (root.panel && root.panel.toggle) {
          root.panel.toggle()
        }
      }
      onContainsMouseChanged: {
        if (!root.bar)
          return
        if (containsMouse && root.details !== "" && !(root.panel && root.panel.opened))
          Qt.callLater(root.bar.showTooltip, face, root.details)
        else
          root.bar.hideTooltip(face)
      }
    }
  }
}
