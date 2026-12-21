"""What File Explorer's and the desktop's features do together, with a real
pointer: a file dragged onto the Recycle Bin (the desktop's and the sidebar's)
is deleted and Ctrl + Z brings it back, a dragged move is undone, and the bin's
own icon moves about the desktop.

Usage: python -I app/tests/together_onscreen.py [artifacts-dir]   (after app/bin/build)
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-together').resolve()
APP = str(REPO / 'app/build/windows-like-settings')
CONFIG = '''hl.config({ input = { follow_mouse = 2 } })
hl.window_rule({ name = "fe", match = { class = "windows-like-file-explorer" }, float = true, size = { 860, 560 }, move = { 390, 60 } })
'''

with Nested(artifacts, extra_config=CONFIG) as n:
  home = n.scratch / 'home'
  desk, docs = home / 'Desktop', home / 'Documents'
  for d in (desk / 'Folder', docs, home / '.local/share'):
    d.mkdir(parents=True)
  for name in ('a.txt', 'b.txt'):
    (desk / name).write_text(name)
  (docs / 'report.txt').write_text('report')
  # (This PC folded in the sidebar, whatever drives there are.)
  conf = home / '.config/omarchy-windows-like'
  conf.mkdir(parents=True)
  (conf / 'file-explorer.ini').write_text('[view]\nthisPcOpen=false\n')
  state = home / '.local/state/omarchy'
  state.mkdir(parents=True)
  (state / 'current').symlink_to(Path.home() / '.local/state/omarchy/current')
  env = dict(n.env, HOME=str(home), QT_QPA_PLATFORM='wayland', TMPDIR=str(n.scratch), QT_FORCE_STDERR_LOGGING='1')
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XDG_CACHE_HOME', 'DISPLAY'):
    env.pop(name, None)
  log = (artifacts / 'app.log').open('w')
  n._clients.append(subprocess.Popen([APP, '--desktop'], env=env, stdout=log, stderr=log))
  time.sleep(3)

  def check(what, ok):
    n.capture('last')
    assert ok, what
    print(f'PASS: {what}', flush=True)

  # Down the left: the bin, Folder, a.txt, b.txt, 100 px apart.
  bin_, folder, a, b = (55, 45), (55, 145), (55, 245), (55, 345)
  n.capture('1-desktop')
  n.drag(a, (150, 200), bin_)
  time.sleep(1)
  check('a file dropped on the desktop\'s Recycle Bin is deleted', not (desk / 'a.txt').exists()
        and (home / '.local/share/Trash/files/a.txt').exists())
  n.pointer(['move 250 700', 'wait 80', 'down', 'wait 50', 'up', 'wait 400'])
  n.shortcut('Control_L', 'z')
  time.sleep(1)
  check('Ctrl + Z brings it back', (desk / 'a.txt').exists())
  n.drag(a, (150, 200), folder)
  time.sleep(1)
  check('dropped on a folder it moves there', (desk / 'Folder/a.txt').exists() and not (desk / 'a.txt').exists())
  n.shortcut('Control_L', 'z')
  time.sleep(1)
  check('and Ctrl + Z undoes that', (desk / 'a.txt').exists() and not (desk / 'Folder/a.txt').exists())
  n.drag(bin_, (200, 200), (250, 445))
  time.sleep(.8)
  n.capture('2-bin-moved')
  ini = (home / '.config/omarchy-windows-like/file-explorer.ini').read_text()
  check('the bin\'s own icon moves', 'recycle-bin:/' in ini)

  n._clients.append(subprocess.Popen([APP, '--file-explorer', str(docs)], env=env, stdout=log, stderr=log))
  time.sleep(3)
  n.capture('3-explorer')
  ex = [c for c in n.clients() if c['class'] == 'windows-like-file-explorer'][0]
  x, y = ex['at']
  report, side = (x + 330, y + 185), (x + 80, y + 305)
  n.drag(report, (report[0] - 100, report[1] + 40), side)
  time.sleep(1)
  check('a file dropped on the sidebar\'s Recycle Bin is deleted', not (docs / 'report.txt').exists())
  n.shortcut('Control_L', 'z')
  time.sleep(1)
  check('Ctrl + Z in the window brings it back', (docs / 'report.txt').exists())
  log.flush()
  bad = [l for l in (artifacts / 'app.log').read_text(errors='replace').splitlines() if 'qrc:/' in l and 'Error' in l and 'decoding' not in l]
  assert not bad, bad[:5]
  print('ALL PASS', flush=True)
