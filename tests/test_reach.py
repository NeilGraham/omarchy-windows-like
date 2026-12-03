"""Windows stay within reach: a floating window whose title bar is off its
screen comes back when it is focused, moved or dropped, and when a display
comes or goes; one on a virtual display stays there.

Usage: python -I tests/test_reach.py native/drag-events/drag-events.so [artifacts-dir]
"""
import json
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from nested import Nested, TITLEBARS  # noqa: E402

plugin = Path(sys.argv[1]).resolve()
artifacts = Path(sys.argv[2] if len(sys.argv) > 2 else '/tmp/owl-test-reach')

BORDER, BAR, GRAB = 2, 30, 120


def settle(n, addr, ok, timeout=3):
  deadline = time.time() + timeout
  while True:
    c = n.client(addr)
    if ok(c) or time.time() > deadline:
      return c, ok(c)
    time.sleep(.1)


def check(name, n, addr, ok):
  c, good = settle(n, addr, ok)
  n.capture(name)
  assert good, (name, {'at': c['at'], 'size': c['size'], 'monitor': c['monitor']})
  print(f'PASS: {name}', flush=True)
  return c


with Nested(artifacts) as n:
  n.ctl('eval', 'hl.config({ general = { border_size = %d } })' % BORDER)
  n.load_plugin(TITLEBARS)
  n.ctl('reload')
  n.load_plugin(plugin)
  n.ctl('eval', 'hl.config({ plugin = { hyprbars = { workspace_tag = "omarchy-floating-workspace" } } })')
  w = n.open_window('reach')['address']
  n.ctl('dispatch', f'hl.dsp.window.tag({{ tag = "+omarchy-floating-workspace", window = "address:{w}" }})')
  other = n.open_window('other')['address']
  n.start_shell(HERE.parent / 'WindowsLike.qml')
  WIDTH, HEIGHT = n.size()

  def bar_reachable(c):
    left, right = c['at'][0] - BORDER, c['at'][0] + c['size'][0] + BORDER
    shown = min(right, WIDTH) - max(left, 0)
    return c['at'][1] - BAR - BORDER >= 0 and c['at'][1] <= HEIGHT and shown >= min(GRAB, right - left)

  def push_then_focus(x, y):
    n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{other}" }})')
    n.ctl('dispatch', f'hl.dsp.window.move({{ x = {x}, y = {y}, window = "address:{w}" }})')
    time.sleep(.8)
    n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{w}" }})')

  push_then_focus(WIDTH + 400, 200)
  check('a window off the right edge comes back when focused', n, w, bar_reachable)

  push_then_focus(200, -300)
  check('a window with its title bar above the top comes back when focused', n, w, bar_reachable)

  push_then_focus(-2000, 300)
  check('a window off the left edge comes back when focused', n, w, bar_reachable)

  # A virtual display, right of the screen: a window there stays there.
  n.ctl('eval', 'hl.monitor({ output = "VIRT", mode = "1280x800@60", position = "%dx0", scale = 1 })' % (WIDTH + 200))
  n.ctl('output', 'create', 'headless', 'VIRT')
  time.sleep(1)
  virt = [m for m in json.loads(n.ctl('monitors', '-j')) if m['name'] == 'VIRT'][0]
  n.ctl('dispatch', f'hl.dsp.window.move({{ workspace = "{virt["activeWorkspace"]["id"]}", follow = false, window = "address:{w}" }})')
  time.sleep(1.5)
  c = n.client(w)
  assert c['monitor'] == virt['id'] and c['at'][0] >= WIDTH + 200, ('a window on a virtual display stays there', c['at'], c['monitor'])
  print('PASS: a window on a virtual display stays there', flush=True)

  n.ctl('output', 'remove', 'VIRT')
  check('when the virtual display goes, its window is left within reach', n, w, lambda c: c['monitor'] == 0 and bar_reachable(c))

  print('ALL PASS', flush=True)
