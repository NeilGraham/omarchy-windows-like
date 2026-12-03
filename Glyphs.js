// Icons drawn for omarchy-windows-like in the colors of the Omarchy theme.
//
// Settings: a flat gear with a round hole, in the theme's accent color, as
// simple as Windows 11's own Settings glyph. One path, used as an SVG file
// (the app's icon, written by Taskbar.qml whenever the theme changes) and by
// QML's PathSvg alike, in a 64x64 box.

// Eight teeth: each a trapezoid from the gear's rim (r) out to its tips (R),
// joined along the rim; the hole cut out by the even-odd rule.
function gearPath() {
  var cx = 32, cy = 32
  var R = 28, r = 20.5, hole = 9.5
  var teeth = 8
  var tip = 0.19, base = 0.28  // half-widths of a tooth, in radians
  function pt(radius, angle) {
    return (cx + radius * Math.cos(angle)).toFixed(2) + " " + (cy + radius * Math.sin(angle)).toFixed(2)
  }
  var d = ""
  for (var i = 0; i < teeth; i++) {
    var a = i * 2 * Math.PI / teeth - Math.PI / 2
    d += (i === 0 ? "M " : " L ") + pt(r, a - base)
    d += " L " + pt(R, a - tip) + " L " + pt(R, a + tip) + " L " + pt(r, a + base)
    var next = (i + 1) * 2 * Math.PI / teeth - Math.PI / 2
    d += " A " + r + " " + r + " 0 0 1 " + pt(r, next - base)
  }
  d += " Z"
  d += " M " + (cx + hole) + " " + cy
  d += " A " + hole + " " + hole + " 0 1 0 " + (cx - hole) + " " + cy
  d += " A " + hole + " " + hole + " 0 1 0 " + (cx + hole) + " " + cy + " Z"
  return d
}

function settingsSvg(color) {
  return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="64" height="64">\n'
    + '  <!-- Settings (omarchy-windows-like), in the Omarchy theme\'s accent color. -->\n'
    + '  <path fill="' + color + '" fill-rule="evenodd" d="' + gearPath() + '"/>\n'
    + '</svg>\n'
}

if (typeof module !== "undefined") {
  module.exports = {
    gearPath: gearPath,
    settingsSvg: settingsSvg
  }
}
