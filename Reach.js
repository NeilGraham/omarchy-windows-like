// Keeping windows within reach, for WindowsLike.qml and Taskbar.qml.
//
// A floating window can end up where it can't be grabbed: opened by its app
// with its title bar above the screen, left behind when a display goes, or on
// a virtual display (a headless output) that nothing shows. reachFix() says
// where to put a window so its title bar is on its screen again; fitOnScreen()
// where to put one brought to a screen on purpose ("Move to this screen").
//
// Windows are hyprctl clients ({ at: [x, y], size: [w, h] }: the content,
// without border or title bar); screens are { x, y, w, h, reserved:
// [left, top, right, bottom] } in layout coordinates.

// The part of a screen windows may use: all of it but what bars reserve.
function workArea(m) {
  var r = m.reserved || [0, 0, 0, 0]
  return { x: m.x + r[0], y: m.y + r[1], w: m.w - r[0] - r[2], h: m.h - r[1] - r[3] }
}

// How much of a title bar has to show to be grabbed: `grab` pixels of it, or
// all of it when the window is narrower.
var GRAB = 120

function clamp(v, lo, hi) {
  return hi < lo ? lo : Math.max(lo, Math.min(hi, v))
}

// Where to move window `c` (title bar `bar` high, border `border` wide) so
// its title bar is on screen `m`: wholly below the top of the work area and
// above its bottom, with at least `grab` pixels of it across. null when it
// already is. The rest of the window may hang off the screen, as on Windows.
function reachFix(c, m, bar, border, grab) {
  if (!c || !c.at || !c.size || !m)
    return null
  var a = workArea(m)
  var b = border || 0
  var outerW = c.size[0] + 2 * b
  var g = Math.min(grab === undefined ? GRAB : grab, outerW, a.w)
  var x = clamp(c.at[0], a.x + g - outerW + b, a.x + a.w - g + b)
  var y = clamp(c.at[1], a.y + b + (bar || 0), a.y + a.h - b)
  x = Math.round(x)
  y = Math.round(y)
  return x === Math.round(c.at[0]) && y === Math.round(c.at[1]) ? null : { x: x, y: y }
}

// Where window `c` goes when brought to screen `m`: in the middle of its
// work area, made smaller (keeping `margin` clear around it) only if it
// doesn't fit. Returns the content's { x, y, w, h }.
function fitOnScreen(c, m, bar, border, margin) {
  var a = workArea(m)
  var b = border || 0
  var t = bar || 0
  var gap = margin === undefined ? 24 : margin
  var w = c && c.size ? c.size[0] : 800
  var h = c && c.size ? c.size[1] : 600
  w = Math.max(1, Math.min(w, a.w - 2 * b - 2 * gap))
  h = Math.max(1, Math.min(h, a.h - 2 * b - t - 2 * gap))
  return {
    x: Math.round(a.x + (a.w - w - 2 * b) / 2 + b),
    y: Math.round(a.y + (a.h - h - 2 * b - t) / 2 + b + t),
    w: Math.round(w),
    h: Math.round(h)
  }
}

// A virtual display: a headless output, which no screen shows. Hyprland names
// them HEADLESS-n unless told otherwise, and gives them no make, model or
// serial, which every real screen reports.
function isVirtual(m) {
  if (!m)
    return false
  if (/^HEADLESS-/.test(String(m.name || "")))
    return true
  return !m.make && !m.model && !m.serial
}

if (typeof module !== "undefined") {
  module.exports = {
    workArea: workArea,
    reachFix: reachFix,
    fitOnScreen: fitOnScreen,
    isVirtual: isVirtual,
    GRAB: GRAB
  }
}
