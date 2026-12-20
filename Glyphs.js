// Icons drawn for omarchy-windows-like in the colors of the Omarchy theme.
//
// Task Manager, File Explorer and This PC: see their functions below.
//
// Settings: a gear in the manner of Omarchy's own app icons (flat, in two or
// three tones, with one simple detail): the theme's accent, lit from above
// (its upper half lighter), a darker hub, and a ring in the theme's text
// color round a see-through middle. Written as the app's icon by
// Taskbar.qml whenever the theme changes, in a 64x64 box.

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

// "#rrggbb" `hex` moved `t` of the way to `other`.
function mix(hex, other, t) {
  var part = function(h, i) {
    return parseInt(h.slice(i, i + 2), 16)
  }
  var out = "#"
  for (var i = 1; i < 7; i += 2) {
    var v = Math.round(part(hex, i) + (part(other, i) - part(hex, i)) * t)
    out += (v < 16 ? "0" : "") + v.toString(16)
  }
  return out
}

// A ring from radius `inner` to `outer` round the middle, as one path.
function ring(outer, inner) {
  var c = 32
  var circle = function(r) {
    return "M " + (c + r) + " " + c + " A " + r + " " + r + " 0 1 0 " + (c - r) + " " + c
      + " A " + r + " " + r + " 0 1 0 " + (c + r) + " " + c + " Z"
  }
  return circle(outer) + " " + circle(inner)
}

// `accent` and `text`: the theme's, as "#rrggbb".
function settingsSvg(accent, text) {
  var gear = gearPath()
  var light = mix(accent, "#ffffff", 0.3)
  var dark = mix(accent, "#000000", 0.35)
  return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="64" height="64">\n'
    + '  <!-- Settings (omarchy-windows-like), in the Omarchy theme\'s colors. -->\n'
    + '  <defs><clipPath id="upper"><rect x="0" y="0" width="64" height="32"/></clipPath></defs>\n'
    + '  <path fill="' + accent + '" fill-rule="evenodd" d="' + gear + '"/>\n'
    + '  <path fill="' + light + '" fill-rule="evenodd" clip-path="url(#upper)" d="' + gear + '"/>\n'
    + '  <path fill="' + dark + '" fill-rule="evenodd" d="' + ring(14.5, 5) + '"/>\n'
    + '  <path fill="' + (text || "#f5f5f7") + '" fill-rule="evenodd" d="' + ring(11.5, 8.5) + '"/>\n'
    + '</svg>\n'
}

// Task Manager: a screen in the theme's accent, lit from above like the
// gear, with a dark face and the pulse of a graph across it in the theme's
// text color.
function taskManagerSvg(accent, text) {
  var light = mix(accent, "#ffffff", 0.3)
  var face = mix(accent, "#000000", 0.78)
  // The face is dark on every theme: a light theme's dark text would be lost on it.
  var pulse = text || "#f5f5f7"
  if (parseInt(pulse.slice(1, 3), 16) * 0.3 + parseInt(pulse.slice(3, 5), 16) * 0.59 + parseInt(pulse.slice(5, 7), 16) * 0.11 < 128)
    pulse = "#f5f5f7"
  return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="64" height="64">\n'
    + '  <!-- Task Manager (omarchy-windows-like), in the Omarchy theme\'s colors. -->\n'
    + '  <defs><clipPath id="upper"><rect x="0" y="0" width="64" height="32"/></clipPath></defs>\n'
    + '  <rect x="5" y="9" width="54" height="46" rx="8" fill="' + accent + '"/>\n'
    + '  <rect x="5" y="9" width="54" height="46" rx="8" fill="' + light + '" clip-path="url(#upper)"/>\n'
    + '  <rect x="11" y="15" width="42" height="34" rx="3.5" fill="' + face + '"/>\n'
    + '  <path fill="none" stroke="' + pulse + '" stroke-width="3.4" stroke-linecap="round" stroke-linejoin="round"'
    + ' d="M15.5 35 H22 L26.5 23 L32.5 42 L37.5 29 L40.5 35 H48.5"/>\n'
    + '</svg>\n'
}

// File Explorer: a folder in the theme's accent, its back a shade darker
// and its front lit from above like the gear, with two lines of a file list
// on it, dark.
function fileExplorerSvg(accent, text) {
  var back = mix(accent, "#000000", 0.25)
  var light = mix(accent, "#ffffff", 0.3)
  var lines = mix(accent, "#000000", 0.78)
  return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="64" height="64">\n'
    + '  <!-- File Explorer (omarchy-windows-like), in the Omarchy theme\'s colors. -->\n'
    + '  <defs><clipPath id="upper"><rect x="0" y="0" width="64" height="36"/></clipPath></defs>\n'
    + '  <path fill="' + back + '" d="M6 16a5 5 0 0 1 5-5h13.5l5 5H53a5 5 0 0 1 5 5v27a5 5 0 0 1-5 5H11a5 5 0 0 1-5-5z"/>\n'
    + '  <path fill="' + accent + '" d="M6 24a5 5 0 0 1 5-5h42a5 5 0 0 1 5 5v24a5 5 0 0 1-5 5H11a5 5 0 0 1-5-5z"/>\n'
    + '  <path fill="' + light + '" clip-path="url(#upper)" d="M6 24a5 5 0 0 1 5-5h42a5 5 0 0 1 5 5v24a5 5 0 0 1-5 5H11a5 5 0 0 1-5-5z"/>\n'
    + '  <rect x="17" y="30" width="30" height="4" rx="2" fill="' + lines + '"/>\n'
    + '  <rect x="17" y="38" width="20" height="4" rx="2" fill="' + lines + '"/>\n'
    + '</svg>\n'
}

// This PC: a display on a stand in the theme's accent, lit from above, with
// a dark face and a drive's bar across it, filled part-way in the accent.
function thisPcSvg(accent, text) {
  var light = mix(accent, "#ffffff", 0.3)
  var face = mix(accent, "#000000", 0.78)
  var stand = mix(accent, "#000000", 0.25)
  return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="64" height="64">\n'
    + '  <!-- This PC (omarchy-windows-like), in the Omarchy theme\'s colors. -->\n'
    + '  <defs><clipPath id="upper"><rect x="0" y="0" width="64" height="26"/></clipPath></defs>\n'
    + '  <path fill="' + stand + '" d="M27 44h10v6h7a2.5 2.5 0 0 1 0 5H20a2.5 2.5 0 0 1 0-5h7z"/>\n'
    + '  <rect x="5" y="8" width="54" height="38" rx="7" fill="' + accent + '"/>\n'
    + '  <rect x="5" y="8" width="54" height="38" rx="7" fill="' + light + '" clip-path="url(#upper)"/>\n'
    + '  <rect x="11" y="14" width="42" height="26" rx="3.5" fill="' + face + '"/>\n'
    + '  <rect x="17" y="24.5" width="30" height="7" rx="2" fill="' + (text || "#f5f5f7") + '" opacity="0.3"/>\n'
    + '  <rect x="17" y="24.5" width="19" height="7" rx="2" fill="' + accent + '"/>\n'
    + '</svg>\n'
}

if (typeof module !== "undefined") {
  module.exports = {
    gearPath: gearPath,
    mix: mix,
    settingsSvg: settingsSvg,
    taskManagerSvg: taskManagerSvg,
    fileExplorerSvg: fileExplorerSvg,
    thisPcSvg: thisPcSvg
  }
}
