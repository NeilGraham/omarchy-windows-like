"""New > Folder from a menu, on a real compositor: the name stays
there to type over once the menu has gone, and is kept with Enter or a click
elsewhere, and left as it was with Esc. In File Explorer, and on the desktop.

Usage: python -I app/tests/new_folder_onscreen.py [artifacts-dir]   (after app/bin/build)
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-new-folder').resolve()
APP = REPO / 'app/build/windows-like-settings'
CONFIG = '''
hl.config({ input = { follow_mouse = 2 }, misc = { focus_on_activate = true } })
hl.window_rule({ name = "explorer", match = { class = "windows-like-file-explorer" }, float = true, size = { 1000, 640 }, center = true })
'''

with Nested(artifacts, extra_config=CONFIG) as n:
  home = n.scratch / 'home'
  work, desk = home / 'Work', home / 'Desktop'
  desk.mkdir(parents=True)
  for name in ('Alpha', 'Zeta'):
    (work / name).mkdir(parents=True)
  current = home / '.local/state/omarchy/current'
  current.parent.mkdir(parents=True)
  current.symlink_to(Path.home() / '.local/state/omarchy/current')
  env = dict(n.env, HOME=str(home), QT_QPA_PLATFORM='wayland', TMPDIR=str(n.scratch))
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XDG_CACHE_HOME', 'DISPLAY'):
    env.pop(name, None)
  log = (artifacts / 'app.log').open('w')

  def start(*args):
    proc = subprocess.Popen([str(APP), *args], env=env, stdout=log, stderr=log)
    n._clients.append(proc)
    time.sleep(3)
    return proc

  def click(x, y, button=''):
    n.pointer([f'move {x} {y - 4}', 'wait 60', f'move {x} {y}', 'wait 60', f'{button}down', 'wait 50', f'{button}up', 'wait 700'])

  def choose(*keys):
    for key in keys:
      n.shortcut(key)
    time.sleep(1)  # the menu has gone, and the folder been listed again

  def expect(what, folder, names):
    time.sleep(.8)
    found = sorted(p.name for p in folder.iterdir())
    if found != sorted(names):
      n.capture('failed')
      raise AssertionError(f'{what}: expected {sorted(names)}, found {found}')
    print('PASS:', what, flush=True)

  desktop = start('--desktop')
  click(400, 300, 'r')
  n.capture('desktop-menu')
  choose('Down', 'Down', 'Down', 'Down', 'Right', 'Return')
  n.capture('desktop-naming')
  n.key('Plans')
  n.shortcut('Return')
  expect('the desktop: New > Folder, a name, Enter', desk, ['Plans'])
  desktop.terminate()
  desktop.wait(timeout=5)

  start('--file-explorer', str(work))
  wx, wy = next(c for c in n.clients() if c['class'] == 'windows-like-file-explorer')['at']
  # (Once there is something to undo, a line for it comes before New.)
  new_folder = ('Down',) * 5 + ('Right', 'Return')
  after_undo = ('Down', *new_folder)

  click(wx + 600, wy + 400, 'r')
  choose(*new_folder)
  n.capture('naming')
  n.key('Bills')
  n.shortcut('Return')
  expect('right-click, New > Folder, a name, Enter', work, ['Alpha', 'Bills', 'Zeta'])

  click(wx + 600, wy + 400, 'r')
  choose(*after_undo)
  n.key('Cars')
  click(wx + 600, wy + 450)
  expect('a click elsewhere keeps the name', work, ['Alpha', 'Bills', 'Cars', 'Zeta'])

  click(wx + 600, wy + 400, 'r')
  choose(*after_undo)
  n.key('Dogs')
  n.shortcut('Escape')
  expect('Esc leaves it New folder', work, ['Alpha', 'Bills', 'Cars', 'New folder', 'Zeta'])

  # The New button's menu, whose first line is Folder.
  click(wx + 52, wy + 66)
  n.capture('new-button')
  choose('Down', 'Return')
  n.key('Eggs')
  n.shortcut('Return')
  expect('the New button', work, ['Alpha', 'Bills', 'Cars', 'Eggs', 'New folder', 'Zeta'])
