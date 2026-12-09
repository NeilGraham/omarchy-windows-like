"""More tabs than fit: they get a little narrower, and an arrow lies over the
tabs at each end that has more.

Usage: python -I tests/test_tab_overflow.py native/drag-events/drag-events.so [artifacts-dir]
"""
import json
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from nested import Nested, TITLEBARS  # noqa: E402

plugin = Path(sys.argv[1]).resolve()
artifacts = Path(sys.argv[2] if len(sys.argv) > 2 else '/tmp/owl-test-tab-overflow')
artifacts.mkdir(parents=True, exist_ok=True)

EXTRA = f'''
hl.plugin.load("{TITLEBARS}")
o = o or {{
  bind = function(keys, desc, action, opts) hl.bind(keys, action, opts or {{ description = desc }}) end,
  rebind = function(keys, desc, action, opts) hl.bind(keys, action, opts or {{ description = desc }}) end,
  window = function() end,
}}
dofile("{HERE.parent / 'hypr' / 'windows-like.lua'}")
'''


def wait_for(fn, timeout=5, what='condition'):
  deadline = time.time() + timeout
  while time.time() < deadline:
    value = fn()
    if value:
      return value
    time.sleep(.1)
  raise AssertionError(f'timed out waiting for {what}')


def center(box):
  x, y, w, h = box
  return x + w // 2, y + h // 2


no_settings = artifacts / 'no-settings.lua'
no_settings.write_text('return {}\n')

with Nested(artifacts, extra_config=EXTRA, extra_env={'OMARCHY_WINDOWS_LIKE_NATIVE': str(plugin),
                                                      'OMARCHY_WINDOWS_LIKE_SETTINGS': str(no_settings)}) as n:
  def bar():
    return json.loads(n.ctl('windowslike-tabs'))[0]

  def arrows():
    b = bar()
    return b['left'][2] > 0, b['right'][2] > 0

  def click(x, y, times=1):
    n.pointer([f'move {x} {y}', 'wait 120'] + ['down', 'wait 30', 'up', 'wait 60'] * times + ['wait 200'])

  def new_tab(count):
    n.shortcut('Control_L', 't')
    wait_for(lambda: len(bar()['tabs']) == count and bar()['current'] == count - 1, what=f'tab {count}')
    return bar()

  wait_for(lambda: any(p['name'] == 'windows-like-drag-events' for p in json.loads(n.ctl('plugin', 'list', '-j'))), what='plugin')
  w = n.open_window(title=None, app_id='foot', command=None)
  n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{w["address"]}" }})')
  wait_for(lambda: json.loads(n.ctl('windowslike-tabs')), what='a tab')

  # Tabs narrow as they are added: to 140 while all fit, then slowly, and
  # never to less than half of their widest (220).
  widths = [bar()['tabs'][0]['box'][2]]
  fitted = None
  for count in range(2, 13):
    b = new_tab(count)
    widths.append(b['tabs'][0]['box'][2])
    if b['maxScroll'] == 0:
      fitted = widths[-1]
      assert arrows() == (False, False), b
  print('widths', widths, flush=True)
  assert all(b <= a + 1 for a, b in zip(widths, widths[1:])), widths
  assert fitted and fitted > widths[-1] >= 110, (fitted, widths)
  print('PASS: tabs get narrower as more are out of view, by half at most', flush=True)

  # At the end: more to the left only.
  b = bar()
  assert b['scroll'] == b['maxScroll'] > 0 and arrows() == (True, False), b
  n.capture('overflow-end')
  # Off the end, even a little: both.
  n.pointer(['move %d %d' % center(b['area']), 'wait 150', 'hscroll -4', 'wait 200'])
  b = bar()
  assert 0 < b['maxScroll'] - b['scroll'] < 20 and arrows() == (True, True), b
  n.capture('overflow-middle')
  n.pointer(['hscroll -5000', 'wait 200'])
  assert bar()['scroll'] == 0 and arrows() == (False, True), bar()
  n.capture('overflow-start')
  print('PASS: an arrow shows at each end with more tabs, and goes at the edge', flush=True)

  # A click on an arrow goes one tab further, and selects nothing.
  b = bar()
  click(*center(b['right']))
  now = bar()
  assert abs(now['scroll'] - b['tabs'][0]['box'][2]) <= 1 and now['current'] == b['current'], (b, now)
  # Clicking on quickly past the end doesn't reach the tab under the arrow.
  click(*center(now['left']), times=4)
  assert bar()['scroll'] == 0 and bar()['current'] == b['current'], bar()
  # Held, it goes on to the end.
  n.pointer(['move %d %d' % center(b['right']), 'wait 120', 'down', 'wait 2500', 'up', 'wait 200'])
  assert bar()['scroll'] == bar()['maxScroll'] and bar()['current'] == b['current'], bar()
  print('PASS: arrows scroll by a tab, go on while held, and select nothing', flush=True)

  # The current tab comes into view clear of the arrows.
  for key, index in (('1', 0), ('5', 4), ('9', 11), ('6', 5)):
    n.shortcut('Control_L', key)
    wait_for(lambda: bar()['current'] == index, what=f'Ctrl+{key}')
    b = bar()
    x, _, tw, _ = b['tabs'][index]['box']
    left = b['left'][0] + b['left'][2] if b['left'][2] else b['area'][0]
    right = b['right'][0] if b['right'][2] else b['area'][0] + b['area'][2]
    assert left - 1 <= x and x + tw <= right + 1, (index, b)
  n.capture('overflow-current')
  print('PASS: the current tab is shown clear of the arrows', flush=True)

  # On a scaled screen, the current tab scrolled out of view leaves the title
  # bar beside the tabs as it was. (Hyprland leaves out what is under an opaque
  # rectangle, and reads a rectangle's clip box wrongly on a scaled screen,
  # which shows near its top left.)
  monitor = json.loads(n.ctl('monitors', '-j'))[0]['name']
  n.ctl('eval', f'hl.monitor({{ output = "{monitor}", mode = "preferred", position = "0x0", scale = 1.6 }})')
  time.sleep(1.5)
  assert json.loads(n.ctl('monitors', '-j'))[0]['scale'] == 1.6
  n.ctl('dispatch', f'hl.dsp.window.move({{ x = 4, y = 36, window = "address:{bar()["window"]}" }})')
  time.sleep(.5)
  n.shortcut('Control_L', '8')
  wait_for(lambda: bar()['current'] == 7, what='Ctrl+8')

  def beside_tabs():
    b = bar()
    x = b['plus'][0] + b['plus'][2] + 1
    region = f'{x},{b["bar"][1] + 1} {b["bar"][0] + b["bar"][2] - 2 - x}x{b["bar"][3] - 2}'
    return subprocess.run(['grim', '-t', 'ppm', '-g', region, '-'], env=n.env, check=True, capture_output=True).stdout

  want = beside_tabs()
  n.pointer(['move %d %d' % center(bar()['area']), 'wait 150', 'hscroll -5000', 'wait 300'])
  wrong = []
  while bar()['scroll'] < bar()['maxScroll']:
    if beside_tabs() != want:
      wrong.append(bar()['scroll'])
      n.capture(f'overflow-hole-{wrong[-1]}')
    n.pointer(['hscroll 7', 'wait 40'])
  assert not wrong, f'the title bar beside the tabs changed, scrolled to {wrong}'
  print('PASS: tabs out of view leave no holes in the title bar on a scaled screen', flush=True)
