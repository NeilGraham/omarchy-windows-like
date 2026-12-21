"""File Explorer's tabs on a real compositor, with a real pointer and keyboard:
+, a middle click on a folder, a tab dragged along the strip, × and the
middle button, the strip's right-click menu, "Open in new tab" in a folder's,
Ctrl + T, Ctrl + W, Ctrl + Tab, Ctrl + 1 … 9 and Ctrl + Shift + T; then the
strip in the smallest window with more tabs than fit. The window's title says
which tab is in front.

Usage: python -I app/tests/explorer_tabs.py [artifacts-dir] [theme]   (after app/bin/build)
theme is one of Omarchy's (catppuccin-latte for a light one); the one in use otherwise.
"""
import os
import subprocess
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / 'tests'))
os.environ['OWL_HEADLESS'] = '1'
from nested import Nested  # noqa: E402

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-explorer-tabs').resolve()
theme = sys.argv[2] if len(sys.argv) > 2 else ''
APP = REPO / 'app/build/windows-like-settings'
CONFIG = '''
hl.config({ input = { follow_mouse = 2 }, misc = { focus_on_activate = true }, decoration = { rounding = 8 } })
hl.window_rule({ name = "explorer", match = { class = "windows-like-file-explorer" }, float = true, size = { 1000, 640 }, center = true })
'''

with Nested(artifacts, extra_config=CONFIG) as n:
  home = n.scratch / 'home'
  for folder in ('Documents/Taxes', 'Downloads', 'Music', 'Pictures/Holiday'):
    (home / folder).mkdir(parents=True)
  for i in range(60):
    (home / 'Documents' / f'letter {i}.txt').write_text('x')
  current = home / '.local/state/omarchy/current'
  current.parent.mkdir(parents=True)
  if theme:
    current.mkdir()
    (current / 'theme').symlink_to(f'/usr/share/omarchy/themes/{theme}')
  else:
    current.symlink_to(Path.home() / '.local/state/omarchy/current')
  env = dict(n.env, HOME=str(home), QT_QPA_PLATFORM='wayland', TMPDIR=str(n.scratch), QT_FORCE_STDERR_LOGGING='1')
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XDG_CACHE_HOME', 'DISPLAY'):
    env.pop(name, None)
  log = (artifacts / 'app.log').open('w')
  n._clients.append(subprocess.Popen([str(APP), '--file-explorer', str(home)], env=env, stdout=log, stderr=log))
  time.sleep(3)

  def explorers():
    return [c for c in n.clients() if c['class'] == 'windows-like-file-explorer']

  def is_at(name, what):
    for _ in range(20):
      title = explorers()[0]['title']
      if title == f'{name} - File Explorer':
        print(f'PASS: {what}', flush=True)
        return
      time.sleep(.1)
    n.capture('failed')
    raise AssertionError(f'{what}: expected {name}, the window says {title!r}')

  def click(x, y, button=''):
    wx, wy = explorers()[0]['at']
    n.pointer([f'move {wx + x} {wy + y - 3}', 'wait 60', f'move {wx + x} {wy + y}', 'wait 60', f'{button}down', 'wait 50', f'{button}up', 'wait 400'])

  def tab(i, wide=220):
    """The middle of a tab, in the window."""
    return 8 + wide * i + wide // 2, 24

  user = home.name
  is_at(user, 'opens with one tab')
  n.capture('one-tab')
  # The + after it: Home.
  click(8 + 220 + 17, 20)
  is_at('Home', '+ opens Home in a new tab')
  n.shortcut('Control_L', '1')
  is_at(user, 'Ctrl + 1')
  n.shortcut('Control_L', 'Tab')
  is_at('Home', 'Ctrl + Tab')
  n.shortcut('Control_L', 'Shift_L', 'Tab')
  is_at(user, 'Ctrl + Shift + Tab')

  # Documents (the first row in Details): Enter from the keyboard, back again.
  n.shortcut('Home')
  n.shortcut('Return')
  is_at('Documents', 'a folder opened stays in its tab')
  n.shortcut('End')
  time.sleep(.3)
  n.capture('scrolled')
  n.shortcut('Control_L', 't')
  is_at('Home', 'Ctrl + T')
  n.capture('three-tabs')
  n.shortcut('Control_L', '1')
  is_at('Documents', 'back to the first')
  time.sleep(.3)
  n.capture('scrolled-again')

  # Taxes, with its menu from the keyboard: Open, then Open in new tab.
  n.shortcut('Home')
  n.shortcut('Menu')
  time.sleep(.8)
  n.shortcut('Down')
  n.shortcut('Down')
  time.sleep(.3)
  n.capture('folder-menu')
  n.shortcut('Return')
  is_at('Taxes', 'Open in new tab, from a folder\'s menu')

  # Four tabs: Documents, Home, Home, Taxes. The last dragged to the front.
  wx, wy = explorers()[0]['at']
  start, end = tab(3), tab(0)
  points = [(wx + start[0] + (end[0] - start[0]) * i // 4, wy + 24) for i in range(1, 5)]
  n.drag((wx + start[0], wy + 24), *points)
  time.sleep(.4)
  n.capture('dragged')
  n.shortcut('Control_L', '2')
  is_at('Documents', 'a tab dragged to the front')
  n.shortcut('Control_L', '1')
  is_at('Taxes', 'and it is the first')
  # × on it, then the middle button on the next.
  click(8 + 220 - 18, 24)
  is_at('Documents', '× closes a tab')
  n.shortcut('Control_L', 'Shift_L', 't')
  is_at('Taxes', 'Ctrl + Shift + T')
  click(*tab(1), button='m')
  n.shortcut('Control_L', '2')
  is_at('Home', 'the middle button closes a tab')
  # And on a folder in the sidebar (Home, a line, then what is pinned; the row
  # after the line) opens it behind this one.
  click(120, 40 + 48 + 46 + 32 + 13 + 16, button='m')
  is_at('Home', 'a middle click opens a folder behind this tab')
  n.shortcut('Control_L', '4')
  is_at('Downloads', 'and there it is')
  n.shortcut('Control_L', '1')

  # The strip's own menu, by the pointer: its last line, Move to new window, seen.
  click(*tab(0), button='r')
  time.sleep(.8)
  n.capture('tab-menu')
  n.shortcut('Escape')
  time.sleep(.5)
  is_at('Taxes', 'Esc leaves the menu')
  n.shortcut('Control_L', 'w')
  time.sleep(.3)
  n.shortcut('Control_L', 'w')
  time.sleep(.3)

  # The smallest window, and more tabs than fit.
  for _ in range(8):
    n.shortcut('Control_L', 't')
  address = explorers()[0]['address']
  n.ctl('dispatch', f'hl.dsp.window.resize({{ x = 640, y = 480, window = "address:{address}" }})')
  time.sleep(1)
  n.capture('narrow')
  print('window', explorers()[0]['size'], flush=True)
  while explorers():
    before = len(explorers())
    n.shortcut('Control_L', 'w')
    time.sleep(.2)
  print('PASS: Ctrl + W on the last tab closes the window', flush=True)
  log.flush()
  said = [line for line in (artifacts / 'app.log').read_text().splitlines() if 'qrc:' in line and 'of null' not in line]  # (null: as it quits)
  assert not said, said
print('all passed')
