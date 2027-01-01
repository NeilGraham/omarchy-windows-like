"""Scrolling a folder of thousands of files with a real pointer: the wheel, a
touchpad and its running on, and the scroll bar taken hold of. Where it is
scrolled to is read from the file that lies under the pointer.

Usage: python -I app/tests/scrolling_onscreen.py [artifacts-dir]   (after app/bin/build)
"""
import os
import re
import subprocess
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(REPO / 'tests')]
os.environ['OWL_HEADLESS'] = '1'
from nested import Nested  # noqa: E402

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-scrolling').resolve()
APP = os.environ.get('OWL_APP', str(REPO / 'app/build/windows-like-settings'))
CONFIG = '''
hl.config({ input = { follow_mouse = 2 }, misc = { focus_on_activate = true } })
hl.window_rule({ name = "apps", match = { class = "^windows-like-.*$" }, float = true, size = { 1000, 640 }, move = { 120, 60 } })
'''
COUNT = 5000

with Nested(artifacts, extra_config=CONFIG) as n:
  home = n.scratch / 'home'
  big = home / 'Big'
  big.mkdir(parents=True)
  for i in range(COUNT):
    (big / f'file {i:04}.txt').write_text('x')
  # More pinned than there is room for: the sidebar scrolls too.
  pinned = [home / f'Pinned {i}' for i in range(14)]
  for p in pinned:
    p.mkdir()
  (home / '.config/omarchy-windows-like').mkdir(parents=True)
  (home / '.config/omarchy-windows-like/file-explorer.ini').write_text('[quickAccess]\npinned=' + ', '.join(map(str, pinned)) + '\n')
  env = dict(n.env, HOME=str(home), QT_QPA_PLATFORM='wayland', QT_FORCE_STDERR_LOGGING='1')
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XDG_CACHE_HOME', 'DISPLAY'):
    env.pop(name, None)
  log = (artifacts / 'app.log').open('w')
  app = subprocess.Popen([APP, '--file-explorer', str(big)], env=env, stdout=log, stderr=log)
  n._clients.append(app)
  end = time.time() + 10
  while not n.clients() and time.time() < end:
    time.sleep(.05)
  time.sleep(2)
  X, Y = 640, 404  # in the list: the sixth row, unscrolled

  def expect(what, true, got=''):
    n.capture('last')
    assert true, f'{what}: {got}'
    print('PASS:', what, got, flush=True)

  def under():
    """The number of the file under the pointer's place."""
    n.pointer([f'move {X} {Y - 2}', 'wait 40', f'move {X} {Y}', 'wait 40', 'down', 'wait 40', 'up', 'wait 120'])
    n.shortcut('Control_L', 'Shift_L', 'c')
    time.sleep(.15)
    said = subprocess.run(['wl-paste', '-n'], env=n.env, capture_output=True, text=True, timeout=5).stdout
    return int(re.search(r'file (\d+)', said).group(1))

  first = under()
  expect('unscrolled, one of the first files is there', first < 10, first)
  n.capture('1-top')
  n.pointer([f'move {X} {Y}', 'wheel 1', 'wait 400'])
  expect('a notch of the wheel is three rows', under() == first + 3, under() - first)
  n.pointer([f'move {X} {Y}'] + ['wheel 1', 'wait 110'] * 10 + ['wait 400'])
  expect('and ten are thirty', under() == first + 33, under() - first)
  n.pointer([f'move {X} {Y}'] + ['wheel 1', 'wait 15'] * 20 + ['wait 500'])
  spun = under()
  expect('spun quickly, it goes further', first + 33 + 100 < spun <= first + 33 + 180, spun - first)
  n.pointer([f'move {X} {Y}'] + ['wheel 1', 'wait 15'] * 10 + ['wheel -1', 'wait 400'])
  turned = under()
  expect('turned back, it goes back at once', spun <= turned < spun + 45, turned - spun)
  n.pointer([f'move {X} {Y}'] + ['wheel -1', 'wait 8'] * 60 + ['wait 400'])
  expect('and up to the top', under() == first, under() - first)

  slow = ['finger 4', 'wait 12'] * 20
  n.pointer([f'move {X} {Y}', *slow, 'wait 200', 'lift', 'wait 700'])
  rested = under()
  expect('a touchpad moves it as far as elsewhere, and it stays where the fingers rest', abs(rested - first - 200 / 32) <= 1, rested - first)
  n.pointer([f'move {X} {Y}', *slow, 'lift', 'wait 1500'])
  ran = under()
  expect('let go of as they move, it runs on', ran - rested > 9, ran - rested)
  n.pointer([f'move {X} {Y}', *['finger 12', 'wait 10'] * 15, 'lift', 'wait 60', 'down', 'wait 30', 'up', 'wait 50'])
  caught = under()
  time.sleep(.8)
  expect('a press stops it', under() == caught, under() - caught)

  # The bar, at the right of the files.
  BAR = 1113
  n.capture('2-bar')
  n.pointer([f'move {BAR} 400', 'wait 200'])
  n.capture('3-pointed-at')
  n.shortcut('Home')
  time.sleep(.3)
  n.drag((BAR, 240), (BAR, 448))
  half = under()
  expect('the bar dragged half way down goes half way', COUNT * .4 < half < COUNT * .6, half)
  n.capture('4-half')
  n.drag((BAR, 448), (BAR, 700))
  n.capture('5-end')
  expect('and to the end', under() > COUNT - 20, under())
  # A click right after the sidebar is scrolled opens what it is on.
  def title():
    return n.clients()[0]['title'].split(' - ')[0]
  LAST = (210, 652)  # the Recycle Bin, scrolled to the end
  n.pointer(['move 210 400', 'wait 50'] + ['wheel 1', 'wait 110'] * 3 + ['wait 300'])
  n.capture('6-sidebar')
  for wait in (0, 60, 200, 500):
    n.shortcut('Control_L', 'l')
    n.key(str(big))
    n.shortcut('Return')
    time.sleep(.4)
    n.pointer(['move 210 400', 'wait 50'] + ['wheel -1', 'wait 15'] * 12 + ['wait 500'] + ['wheel 1', 'wait 20'] * 12
              + [f'wait {wait}', f'move {LAST[0]} {LAST[1]}', 'wait 15', 'down', 'wait 60', 'up', 'wait 400'])
    expect(f'a click {wait} ms after scrolling the sidebar counts', title() == 'Recycle Bin', title())
  log.flush()
  said = [line for line in (artifacts / 'app.log').read_text().splitlines() if 'qrc:/' in line]
  expect('with nothing wrong said', not said, said[:5])
  print('ALL PASS', flush=True)
