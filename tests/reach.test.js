// node tests/reach.test.js
const assert = require("node:assert/strict")
const test = require("node:test")
const R = require("../Reach.js")

const screen = { x: 0, y: 0, w: 1920, h: 1080, reserved: [0, 0, 0, 44] }
const win = (x, y, w = 800, h = 600) => ({ at: [x, y], size: [w, h] })

test("a window whose title bar is on screen stays where it is", () => {
  assert.equal(R.reachFix(win(100, 32), screen, 30, 2), null)
  // Hanging off the left and bottom, but its title bar still grabbable.
  assert.equal(R.reachFix(win(-600, 900), screen, 30, 2), null)
})

test("a title bar above the top comes down below it", () => {
  assert.deepEqual(R.reachFix(win(100, 0), screen, 30, 2), { x: 100, y: 32 })
  assert.deepEqual(R.reachFix(win(100, -400), screen, 30, 2), { x: 100, y: 32 })
  // No title bar (an app that draws its own): only the border needs room.
  assert.deepEqual(R.reachFix(win(100, 0), screen, 0, 2), { x: 100, y: 2 })
})

test("a title bar below the taskbar comes up above it", () => {
  assert.deepEqual(R.reachFix(win(100, 1300), screen, 30, 2), { x: 100, y: 1034 })
})

test("off the left or right, enough of the title bar comes back to grab", () => {
  // 804 wide with its border: 120 of it shows at the left edge.
  assert.deepEqual(R.reachFix(win(-2000, 300), screen, 30, 2), { x: -682, y: 300 })
  assert.deepEqual(R.reachFix(win(5000, 300), screen, 30, 2), { x: 1802, y: 300 })
  // A window narrower than that comes wholly on screen.
  assert.deepEqual(R.reachFix(win(-500, 300, 80, 80), screen, 30, 2), { x: 2, y: 300 })
})

test("a window on a screen that is not at 0,0 is kept to that screen", () => {
  const right = { x: 1920, y: 0, w: 2560, h: 1440, reserved: [0, 0, 0, 0] }
  assert.deepEqual(R.reachFix(win(100, 300), right, 30, 2), { x: 1920 + 120 - 804 + 2, y: 300 })
})

test("brought to a screen, a window goes in the middle, shrunk only if too big", () => {
  assert.deepEqual(R.fitOnScreen(win(5000, 5000), screen, 30, 2), { x: 560, y: 233, w: 800, h: 600 })
  const big = R.fitOnScreen(win(0, 0, 4000, 3000), screen, 30, 2)
  assert.deepEqual(big, { x: 26, y: 56, w: 1868, h: 954 })
})

test("virtual displays are told from real screens", () => {
  assert.equal(R.isVirtual({ name: "HEADLESS-2", make: "", model: "", serial: "" }), true)
  assert.equal(R.isVirtual({ name: "VIRT", make: "", model: "", serial: "" }), true)
  assert.equal(R.isVirtual({ name: "DP-5", make: "Samsung Electric Company", model: "Odyssey G95NC", serial: "X" }), false)
})
