"""Dialogs on a real compositor: each a window of its own over every other, in
the middle of its app's window (of the screen, for the desktop's), with nothing
drawn over the app, and closed by Esc. The desktop's, File Explorer's, Task
Manager's and Settings'; then a menu and a drop-down past their window's edge.

Usage: python -I app/tests/dialogs_onscreen.py native/drag-events/drag-events.so [artifacts-dir]   (after app/bin/build)
"""
import os
import re
import subprocess
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / 'tests'))
os.environ['OWL_HEADLESS'] = '1'
from nested import Nested  # noqa: E402

plugin = Path(sys.argv[1]).resolve()
artifacts = Path(sys.argv[2] if len(sys.argv) > 2 else '/tmp/owl-dialogs').resolve()
APP = REPO / 'app/build/windows-like-settings'
# The rules as they are shipped, without nested.py's own, which centres everything.
RULES = '\n'.join(re.findall(r'^hl\.window_rule\(\{ name = "windows-like-(?:dialogs|desktop-dialogs)".*$|^hl\.config\(\{ decoration = \{ dim_modal.*$',
                             (REPO / 'hypr/windows-like.lua').read_text(), re.M))
assert RULES.count('hl.') == 3, RULES
CONFIG = '''
hl.config({ input = { follow_mouse = 2 }, misc = { focus_on_activate = true } })
hl.window_rule({ name = "test-float", enabled = false })
hl.window_rule({ name = "apps", match = { class = "^windows-like-.*$", modal = false }, float = true, size = { 760, 460 }, move = { 480, 300 } })
hl.window_rule({ name = "cover", match = { class = "^A$" }, float = true, size = { 1000, 700 }, move = { 200, 50 } })
''' + RULES + '\n'

with Nested(artifacts, extra_config=CONFIG) as n:
  n.load_plugin(plugin)
  home = n.scratch / 'home'
  work = home / 'Work'
  (work / 'Alpha').mkdir(parents=True)
  (home / 'Desktop').mkdir()
  trash = home / '.local/share/Trash'
  (trash / 'files').mkdir(parents=True)
  (trash / 'info').mkdir()
  (trash / 'files/x.txt').write_text('x')
  (trash / 'info/x.txt.trashinfo').write_text(f'[Trash Info]\nPath={home}/x.txt\nDeletionDate=2026-12-01T10:00:00\n')
  current = home / '.local/state/omarchy/current'
  current.parent.mkdir(parents=True)
  current.symlink_to(Path.home() / '.local/state/omarchy/current')
  env = dict(n.env, HOME=str(home), QT_QPA_PLATFORM='wayland', TMPDIR=str(n.scratch), QT_FORCE_STDERR_LOGGING='1')
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XDG_CACHE_HOME', 'DISPLAY'):
    env.pop(name, None)
  log = (artifacts / 'app.log').open('w')

  def start(*args):
    before = {c['address'] for c in n.clients()}
    proc = subprocess.Popen([str(APP), *args], env=env, stdout=log, stderr=log)
    n._clients.append(proc)
    time.sleep(3.5)
    return proc, next((c for c in n.clients() if c['address'] not in before), None)

  def stop(proc):
    proc.terminate()
    proc.wait(timeout=5)
    time.sleep(.5)

  def click(x, y, button=''):
    n.pointer([f'move {x} {y - 4}', 'wait 60', f'move {x} {y}', 'wait 60', f'{button}down', 'wait 50', f'{button}up', 'wait 700'])

  def expect(what, true, detail=''):
    if not true:
      n.capture('failed')
      raise AssertionError(f'{what} {detail}')
    print('PASS:', what, flush=True)

  def middle(box):
    return [box['at'][i] + box['size'][i] / 2 for i in (0, 1)]

  def dialog(what, open_it, over):
    """Opens one, checks where it is, that it has the keys, and that Esc closes it."""
    before = {c['address'] for c in n.clients()}
    plain = pixel(over)
    open_it()
    time.sleep(1)
    n.capture(what.replace(' ', '-'))
    new = [c for c in n.clients() if c['address'] not in before]
    expect(f'{what}: a window of its own', len(new) == 1, new)
    want = middle(over) if over else [n.width / 2, n.height / 2]
    off = [abs(a - b) for a, b in zip(middle(new[0]), want)]
    expect(f'{what}: in the middle', max(off) <= 20, f'{new[0]["at"]} {new[0]["size"]}, wanted {want}')
    expect(f'{what}: in front, with the keyboard', new[0]['focusHistoryID'] == 0)
    expect(f'{what}: nothing drawn over the app', pixel(over) == plain, f'{plain} {pixel(over)}')
    if over:
      # A click on the app doesn't bury it.
      click(over['at'][0] + 20, over['at'][1] + over['size'][1] - 12)
      front = min(n.clients(), key=lambda c: c['focusHistoryID'])
      expect(f'{what}: still in front after a click on the app', front['address'] == new[0]['address'], front['title'])
    n.shortcut('Escape')
    time.sleep(.6)
    expect(f'{what}: Esc closes it', {c['address'] for c in n.clients()} == before)

  def pixel(over):
    """A bit of the app's window (of the desktop), away from its middle."""
    x, y = (over['at'][0] + over['size'][0] - 30, over['at'][1] + over['size'][1] - 8) if over else (100, 700)
    n.capture('pixel')
    return subprocess.check_output(['magick', str(artifacts / 'pixel.png'), '-crop', f'1x1+{x}+{y}', '-depth', '8', 'txt:-'], text=True).split('#')[-1][:6]

  desktop, _ = start('--desktop')
  n.open_window(title='A', app_id='A')

  def empty():
    click(56, 50, 'r')
    n.shortcut('Down')
    n.shortcut('Down')
    n.shortcut('Return')
  dialog('empty recycle bin', empty, None)
  empty()
  time.sleep(1)
  n.shortcut('Tab')
  n.shortcut('space')
  time.sleep(1)
  if (trash / 'files/x.txt').exists():
    n.shortcut('Tab')
    n.shortcut('space')
    time.sleep(1)
  expect('and Delete empties it', not (trash / 'files/x.txt').exists())
  stop(desktop)

  app, window = start('--file-explorer', str(work))

  def delete():
    n.shortcut('Home')
    n.shortcut('Shift_L', 'Delete')
  click(window['at'][0] + 500, window['at'][1] + 300)
  dialog('delete permanently', delete, window)
  dialog('file explorer keys', lambda: n.shortcut('F1'), window)
  stop(app)

  app, window = start('--task-manager')
  dialog('run new task', lambda: n.shortcut('Control_L', 'n'), window)
  dialog('task manager keys', lambda: n.key('?'), window)
  # A row's menu, low in the window: past its edge.
  click(window['at'][0] + 400, window['at'][1] + window['size'][1] - 40, 'r')
  n.capture('task-menu')
  n.shortcut('Escape')
  stop(app)

  app, window = start('--page', 'about')
  dialog('settings keys', lambda: n.key('?'), window)
  stop(app)

  app, window = start('--page', 'system/about')
  dialog('rename pc', lambda: click(window['at'][0] + 440, window['at'][1] + 145), window)
  stop(app)

  # A long list in a small window: past the window's edge, and off its box.
  app, window = start('--page', 'system/power')
  n.ctl('dispatch', f'hl.dsp.window.move({{ x = 480, y = 320, window = "address:{window["address"]}" }})')
  time.sleep(.5)
  window = n.client(window['address'])
  x, y = window['at'][0] + 610, window['at'][1] + 255
  def shows(name, px, py, w, h):
    n.capture(name)
    return subprocess.check_output(['magick', str(artifacts / f'{name}.png'), '-crop', f'{w}x{h}+{px}+{py}', '-depth', '8', 'rgb:-'])
  outside, box = (x - 100, window['at'][1] - 150, 180, 100), (x - 95, y - 8, 60, 16)
  was_outside, was_box = shows('pixel', *outside), shows('pixel', *box)
  click(x, y)
  expect("a drop-down's list goes past the window's edge", shows('drop-down', *outside) != was_outside)
  expect('and leaves its box to be seen', shows('drop-down', *box) == was_box)
  n.shortcut('Escape')
  stop(app)
  print('ALL PASS', flush=True)
