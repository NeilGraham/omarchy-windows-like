"""The window for files being copied, on a real compositor: as Windows 11's,
folded and with More details, over the File Explorer it was asked from; Pause
and Cancel; that the copy goes on when that window is closed and the program
goes when it is done; and the desktop's own, over a window.

Usage: python -I app/tests/transfer_onscreen.py [artifacts-dir] [theme-dir]   (after app/bin/build)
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-transfer').resolve()
theme = Path(sys.argv[2]).resolve() if len(sys.argv) > 2 else Path('/usr/share/omarchy/themes/gruvbox')
APP = REPO / 'app/build/windows-like-settings'
CONFIG = '''
hl.window_rule({ name = "test-float", enabled = false })
hl.config({ input = { follow_mouse = 2 }, misc = { focus_on_activate = true }, decoration = { rounding = 8 } })
hl.window_rule({ name = "explorer", match = { title = ".* - File Explorer" }, float = true, size = { 900, 560 }, move = { 100, 60 } })
hl.window_rule({ name = "cover", match = { class = "^A$" }, float = true, size = { 1000, 600 }, move = { 200, 100 } })
'''

with Nested(artifacts, extra_config=CONFIG) as n:
  home = n.scratch / 'home'
  docs, music, desk = home / 'Documents', home / 'Music', home / 'Desktop'
  for folder in (docs, music, desk):
    folder.mkdir(parents=True)
  for i in range(9):
    (docs / f'4KCaptureUtility_1.7.15 - Copy ({i}).bin').write_bytes(b'x' * (14 << 20))
  current = home / '.local/state/omarchy/current'
  current.mkdir(parents=True)
  (current / 'theme').symlink_to(theme)
  env = dict(n.env, HOME=str(home), QT_QPA_PLATFORM='wayland', TMPDIR=str(n.scratch), OWL_TRANSFER_SLOW='60', QT_FORCE_STDERR_LOGGING='1')
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XDG_CACHE_HOME', 'DISPLAY'):
    env.pop(name, None)
  log = (artifacts / 'app.log').open('w')

  def start(*args):
    proc = subprocess.Popen([str(APP), *args], env=env, stdout=log, stderr=log)
    n._clients.append(proc)
    time.sleep(3)
    return proc

  def transfer():
    return next((c for c in n.clients() if c['title'].endswith('% complete')), None)

  def percent():
    return int(re.search(r'(\d+)%', transfer()['title'])[1])

  def click(x, y):
    """In the transfer window, wherever it is."""
    at = transfer()['at']
    n.pointer([f'move {at[0] + x} {at[1] + y - 3}', 'wait 60', f'move {at[0] + x} {at[1] + y}', 'wait 60', 'down', 'wait 50', 'up', 'wait 250'])

  def expect(what, true, detail=''):
    if not true:
      n.capture('failed')
      raise AssertionError(f'{what} {detail}')
    print('PASS:', what, flush=True)

  def copy(to):
    n.shortcut('Control_L', 'a')
    n.shortcut('Control_L', 'c')
    n.shortcut('Control_L', 'l')
    n.key(str(to))
    n.shortcut('Return')
    time.sleep(.6)
    n.shortcut('Control_L', 'v')
    time.sleep(1.3)

  def ended(proc):
    for _ in range(60):
      if proc.poll() is not None:
        return True
      time.sleep(.3)
    return False

  app = start('--file-explorer', str(docs))
  copy(music)
  n.capture('folded')
  w = transfer()
  expect('a copy has a window of its own', w is not None, n.clients())
  expect("of File Explorer's, for the taskbar", w['class'] == 'windows-like-file-explorer')
  expect("Windows' size", w['size'] == [448, 164], w['size'])
  off = [abs(w['at'][i] + w['size'][i] / 2 - m) for i, m in enumerate((550, 340))]
  expect('in the middle of the window it was asked from', max(off) <= 20, w['at'])
  click(70, 142)
  time.sleep(.4)
  n.capture('details')
  expect('More details', transfer()['size'] == [448, 289], transfer()['size'])
  click(365, 72)
  at = percent()
  time.sleep(.8)
  n.capture('paused')
  expect('Pause holds it', transfer()['title'] == f'Paused - {at}% complete', transfer()['title'])
  click(365, 72)
  time.sleep(.6)
  expect('and lets it go on', percent() > at and 'Paused' not in transfer()['title'])
  explorer = next(c for c in n.clients() if c['title'].endswith('File Explorer'))
  n.ctl('dispatch', f'hl.dsp.window.close({{ window = "address:{explorer["address"]}" }})')
  time.sleep(.5)
  expect('it goes on with File Explorer closed', [c['title'] for c in n.clients()] == [transfer()['title']])
  expect('and the program ends when it is done', ended(app) and app.returncode == 0, app.returncode)
  expect('with every file there', [f.stat().st_size for f in music.iterdir()] == [14 << 20] * 9)

  # Again, as it was left (More details), then cancelled.
  app = start('--file-explorer', str(docs))
  (home / 'Other').mkdir()
  copy(home / 'Other')
  expect('More details is remembered', transfer()['size'] == [448, 289], transfer()['size'])
  click(413, 72)
  time.sleep(.8)
  expect('Cancel ends it', transfer() is None)
  left = [f.stat().st_size for f in (home / 'Other').iterdir()]
  expect('with nothing half copied', len(left) < 9 and all(size == 14 << 20 for size in left), left)
  n.shortcut('F5')
  app.terminate()
  app.wait(timeout=5)

  # The desktop's: pasted there, with a window over the middle.
  app = start('--file-explorer', str(docs))
  n.shortcut('Control_L', 'a')
  n.shortcut('Control_L', 'c')
  start('--desktop')
  n.open_window(title='A', app_id='A')
  n.pointer(['move 60 400', 'wait 60', 'move 60 404', 'wait 60', 'down', 'wait 50', 'up', 'wait 500'])
  n.shortcut('Control_L', 'v')
  time.sleep(1.5)
  n.capture('desktop')
  w = transfer()
  expect("the desktop's copies have it too", w is not None and w['class'] == 'windows-like-file-explorer', n.clients())
  expect('over the window in front', w['focusHistoryID'] == 0)
  off = [abs(w['at'][i] + w['size'][i] / 2 - m) for i, m in enumerate((n.width / 2, n.height / 2))]
  expect('in the middle of the screen', max(off) <= 20, w['at'])
  click(424, 14)
  time.sleep(.8)
  expect('its X ends it', transfer() is None)
  print('ALL PASS', flush=True)
