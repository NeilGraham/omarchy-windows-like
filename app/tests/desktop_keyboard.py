"""The desktop and the keyboard: passing the pointer over it leaves the keyboard
with the window being typed in; a click on it takes it (F2 renames); a window
that becomes active, or is clicked, has it back. And an open menu has the
pointer to itself: no resizing from the edge of a window under it. And the
desktop is clicked through no other layer: Omarchy lays one of its own on the
same level when a video wallpaper starts, after ours.

Usage: python -I app/tests/desktop_keyboard.py [artifacts-dir]   (after app/bin/build)
"""
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / 'tests'))
os.environ['OWL_HEADLESS'] = '1'
from nested import Nested  # noqa: E402

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-desktop-keyboard').resolve()
APP = REPO / 'app/build/windows-like-settings'
# As Omarchy has it: a click moves the keyboard, passing over doesn't.
CONFIG = 'hl.config({ input = { follow_mouse = 2 }, misc = { focus_on_activate = true } })\n'

with Nested(artifacts, extra_config=CONFIG) as n:
  home = n.scratch / 'home'
  (home / 'Desktop').mkdir(parents=True)
  (home / 'Desktop/a.txt').write_text('a')
  state = home / '.local/state/omarchy'
  state.mkdir(parents=True)
  (state / 'current').symlink_to(Path.home() / '.local/state/omarchy/current')
  env = dict(n.env, HOME=str(home), QT_QPA_PLATFORM='wayland', TMPDIR=str(n.scratch), WAYLAND_DEBUG='1')
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XDG_CACHE_HOME', 'DISPLAY'):
    env.pop(name, None)
  log = (artifacts / 'app.log').open('w')
  n._clients.append(subprocess.Popen([str(APP), '--desktop'], env=env, stdout=log, stderr=log))
  time.sleep(3)

  typed = n.scratch / 'typed'
  typed.touch()
  windows = {}
  for name, x in (('A', 300), ('B', 400)):
    windows[name] = n.open_window(title=name, app_id=name, command=('sh', '-c', f'while read -r l; do echo "{name}:$l" >> {typed}; done'))
    n.ctl('dispatch', f'hl.dsp.window.move({{ x = {x}, y = 200, window = "address:{windows[name]["address"]}" }})')
  time.sleep(.3)

  def focus(name):
    n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{windows[name]["address"]}" }})')
    time.sleep(.5)

  def click(x, y, button=''):
    n.pointer([f'move {x} {y - 4}', 'wait 60', f'move {x} {y}', 'wait 60', f'{button}down', 'wait 50', f'{button}up', 'wait 500'])

  def goes_to(who, what):
    """A key typed now reaches the window named (or None: no window)."""
    typed.write_text('')
    n.shortcut('x')
    n.shortcut('Return')
    time.sleep(.3)
    got = typed.read_text().strip()
    assert got == (f'{who}:x' if who else ''), f'{what}: expected {who}, got {got!r}'
    print(f'PASS: {what}', flush=True)

  def opens_a_menu(x, y, what):
    """A right-click with the keyboard in a window opens a menu, and it stays."""
    focus('A')
    log.flush()
    seen = len((artifacts / 'app.log').read_text(errors='replace'))
    click(x, y, 'r')
    time.sleep(.5)
    n.capture(what.replace(' ', '-'))
    new = (artifacts / 'app.log').read_text(errors='replace')[seen:]
    assert '.get_popup(' in new, f'a right-click on {what} should open a menu'
    assert 'popup_done' not in new, f'the menu of {what} closed by itself'
    print(f'PASS: a right-click on {what} opens its menu', flush=True)
    n.shortcut('Escape')
    time.sleep(.5)

  def more_options(x, y, what, held=False):
    """Show more options, clicked: the full menu opens and stays."""
    if not held:
      focus('A')
    log.flush()
    seen = len((artifacts / 'app.log').read_text(errors='replace'))
    click(x, y, 'r')
    time.sleep(.6)
    # The menu's last line, by where Hyprland put its window.
    new = (artifacts / 'app.log').read_text(errors='replace')[seen:]
    mx, my, mw, mh = map(int, re.findall(r'xdg_popup#\d+\.configure\((-?\d+), (-?\d+), (\d+), (\d+)\)', new)[-1])
    click(mx + 120, my + mh - 38)
    time.sleep(1.2)
    n.capture('more-' + what.replace(' ', '-'))
    new = (artifacts / 'app.log').read_text(errors='replace')[seen:]
    assert new.count('get_xdg_surface(') >= 2 or new.count('.grab(') >= 2, f'Show more options of {what} should open the full menu'
    # Only the first menu's window is gone.
    gone = len(re.findall(r'xdg_popup#\d+\.destroy\(', new))
    assert gone == 1 and 'popup_done' not in new, f'the full menu of {what} closed by itself'
    print(f'PASS: Show more options of {what} opens the full menu', flush=True)
    n.shortcut('Escape')
    time.sleep(.5)

  for again in range(3):
    more_options(100, 300, 'the desktop')
    more_options(55, 140, 'a file')
  click(100, 600)
  more_options(100, 300, 'the desktop clicked before', held=True)
  more_options(55, 140, 'a file on the desktop clicked before', held=True)

  opens_a_menu(100, 600, 'the desktop')
  opens_a_menu(55, 140, 'a file')
  goes_to(None, 'closed again, the desktop has the keyboard')
  # New > Folder, with the keys, from a window: its name is typed at once.
  focus('A')
  click(100, 600, 'r')
  for key in ('Down', 'Down', 'Down', 'Down', 'Right', 'Return'):
    n.shortcut(key)
  time.sleep(.8)
  for key in 'made':
    n.shortcut(key)
  n.shortcut('Return')
  time.sleep(.8)
  names = sorted(p.name for p in (home / 'Desktop').iterdir())
  assert 'made' in names, f'New > Folder should take the name typed: {names}'
  print('PASS: New > Folder is named at once', flush=True)
  (home / 'Desktop/made').rmdir()
  time.sleep(.8)

  focus('A')
  goes_to('A', 'a focused window has the keyboard')
  n.pointer(['move 90 610', 'wait 60', 'move 100 600', 'wait 600'])
  goes_to('A', 'and keeps it as the pointer passes over the desktop')
  click(100, 600)
  goes_to(None, 'a click on the desktop takes it')
  click(320, 400)
  goes_to('A', 'a click in the window used before gives it back')
  click(100, 600)
  focus('B')
  goes_to('B', 'a window made active has it, the pointer still on the desktop')
  click(100, 600)
  opened = n.open_window(title='C', app_id='A3', command=('sh', '-c', f'while read -r l; do echo "C:$l" >> {typed}; done'))
  goes_to('C', 'so has a new window')

  # The desktop's own keys, after a click on an icon.
  click(55, 140)
  n.shortcut('F2')
  time.sleep(.4)
  n.shortcut('Control_L', 'a')
  for key in 'new':
    n.shortcut(key)
  n.shortcut('Return')
  time.sleep(.8)
  names = sorted(p.name for p in (home / 'Desktop').iterdir())
  assert 'a.txt' not in names, f'F2 should rename the icon clicked: {names}'
  print('PASS: F2 renames the icon clicked', flush=True)
  click(100, 600, 'r')
  n.shortcut('Escape')
  time.sleep(.4)
  goes_to(None, 'Escape closes the menu, the desktop still has the keyboard')

  # A menu over a window's edge.
  before = n.client(windows['A']['address'])
  click(before['at'][0] - 100, 260, 'r')
  n.capture('menu-over-window')
  x = before['at'][0] - 1
  n.drag((x, 340), (x - 60, 340))
  after = n.client(windows['A']['address'])
  assert (after['at'], after['size']) == (before['at'], before['size']), 'a press in the menu resized the window under it'
  print('PASS: a press in a menu is the menu\'s, not the edge of the window under it', flush=True)

  # Omarchy's Background.qml, as a video wallpaper starts (suspended).
  if shutil.which('quickshell'):
    click(1200, 760)
    clicks = n.scratch / 'clicks'
    clicks.mkdir()
    (clicks / 'shell.qml').write_text('''
import QtQuick
import Quickshell
import Quickshell.Wayland
ShellRoot {
  PanelWindow {
    color: "transparent"
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "omarchy-background"
    WlrLayershell.layer: WlrLayer.Bottom
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }
  }
}
''')
    n._clients.append(subprocess.Popen(['quickshell', '-p', str(clicks / 'shell.qml')], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
    for _ in range(50):
      if '"omarchy-background"' in n.ctl('-j', 'layers'):
        break
      time.sleep(.1)
    else:
      raise AssertionError('the stand-in for Omarchy\'s layer did not open')
    time.sleep(1)
    opens_a_menu(1150, 300, 'the desktop under a video wallpaper')
    opens_a_menu(55, 140, 'a file under a video wallpaper')
  print('ALL PASS', flush=True)
