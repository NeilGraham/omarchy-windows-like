"""Files dragged between windows, on a real compositor: from one File Explorer to
another, to the desktop and back, onto folders, the sidebar and the address
bar, and to and from another app. What is asserted is the files on disk, and
that a window dragged from works on after a drop elsewhere or Esc.

Usage: python -I app/tests/drag_files.py [artifacts-dir]   (after app/bin/build)
"""
import os
import subprocess
import sys
import threading
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / 'tests'))
os.environ['OWL_HEADLESS'] = '1'
from nested import Nested  # noqa: E402

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-drag-files').resolve()
APP = REPO / 'app/build/windows-like-settings'
# As Omarchy has it: a click moves the keyboard, passing over doesn't.
CONFIG = 'hl.config({ input = { follow_mouse = 2 }, misc = { focus_on_activate = true } })\n'

with Nested(artifacts, extra_config=CONFIG) as n:
  home = n.scratch / 'home'
  for folder in ('Desktop/Box', 'one/Sub/Deep', 'two', 'Pinned'):
    (home / folder).mkdir(parents=True)
  state = home / '.local/state/omarchy'
  state.mkdir(parents=True)
  (state / 'current').symlink_to(Path.home() / '.local/state/omarchy/current')
  settings = home / '.config/omarchy-windows-like'
  settings.mkdir(parents=True)
  # This PC closed: this machine's own drives are not in the way of a drop.
  (settings / 'file-explorer.ini').write_text(f'[quickAccess]\npinned={home}/Pinned\n\n[view]\nthisPcOpen=false\n')
  env = dict(n.env, HOME=str(home), QT_QPA_PLATFORM='wayland', TMPDIR=str(n.scratch), QT_FORCE_STDERR_LOGGING='1',
             GDK_BACKEND='wayland', GTK_A11Y='none')
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XDG_CACHE_HOME', 'DISPLAY'):
    env.pop(name, None)
  logs = []

  def start(name, *argv):
    logs.append(artifacts / f'{name}.log')
    log = logs[-1].open('w')
    n._clients.append(subprocess.Popen(argv, env=env, stdout=log, stderr=log))

  def window(name, x, y, w, h, *argv):
    before = {c['address'] for c in n.clients()}
    start(name, *argv)
    for _ in range(100):
      new = [c['address'] for c in n.clients() if c['address'] not in before]
      if new:
        break
      time.sleep(.1)
    else:
      raise AssertionError(f'{name} did not open')
    time.sleep(1)
    n.ctl('dispatch', f'hl.dsp.window.resize({{ x = {w}, y = {h}, window = "address:{new[0]}" }})')
    n.ctl('dispatch', f'hl.dsp.window.move({{ x = {x}, y = {y}, window = "address:{new[0]}" }})')
    time.sleep(.4)
    return new[0]

  def held(keys, during):
    """Keys held down while something is done with the pointer."""
    keyboard = subprocess.Popen([str(n.scratch / 'keyboard')], stdin=subprocess.PIPE, text=True, env=n.env)
    keyboard.stdin.write(''.join(f'down {k}\n' for k in keys))
    keyboard.stdin.flush()
    time.sleep(.2)
    during()
    keyboard.stdin.write(''.join(f'up {k}\n' for k in reversed(keys)))
    keyboard.stdin.close()
    keyboard.wait()

  def drag(start_at, to, name=None, rest=400, meanwhile=None):
    """Press, move, rest there, let go; a screenshot of it at rest."""
    (sx, sy), (ex, ey) = start_at, to
    commands = [f'move {sx} {sy}', 'wait 150', 'down', 'wait 150']
    for i in range(1, 21):
      commands += [f'move {round(sx + (ex - sx) * i / 20)} {round(sy + (ey - sy) * i / 20)}', 'wait 25']
    commands += [f'wait {rest + (200 if name or meanwhile else 0)}', 'up', 'wait 200']
    moving = threading.Thread(target=n.pointer, args=(commands,))
    moving.start()
    time.sleep(1.0)
    if name:
      n.capture(name)
    if meanwhile:
      meanwhile()
    moving.join()
    time.sleep(.6)

  def click(x, y):
    n.pointer([f'move {x} {y - 3}', 'wait 60', f'move {x} {y}', 'wait 60', 'down', 'wait 50', 'up', 'wait 300'])

  def files(folder):
    return sorted(p.name for p in (home / folder).iterdir())

  def reset(**want):
    """Only these files in each folder (what a drop left is cleared)."""
    for folder, names in {'one': 'abc', 'two': '', 'Desktop': '', 'Pinned': '', 'one/Sub': '', 'Desktop/Box': '', **want}.items():
      for p in (home / folder).iterdir():
        if p.is_symlink() or p.is_file():
          p.unlink()
      for name in names:
        (home / folder / f'{name}.txt').write_text(f'{folder} {name}')
    time.sleep(.9)

  def passed(what):
    print(f'PASS: {what}', flush=True)

  def has(folder, *names):
    got = [f for f in files(folder) if f not in ('Sub', 'Box')]
    assert got == sorted(names), f'{folder} should have {sorted(names)}, has {got}'

  # (Without the Recycle Bin: together_onscreen.py has it.)
  conf = home / '.config/omarchy-windows-like'
  conf.mkdir(parents=True, exist_ok=True)
  ini = conf / 'file-explorer.ini'
  ini.write_text((ini.read_text() if ini.exists() else '') + '\n[desktop]\nrecycleBin=false\n')
  reset()
  start('desktop', str(APP), '--desktop')
  time.sleep(3)
  window('one', 0, 330, 640, 420, str(APP), '--file-explorer', str(home / 'one'))
  window('two', 645, 330, 635, 420, str(APP), '--file-explorer', str(home / 'two'))

  # Where things are, in windows of that size: the rows of one (Sub, a, b, c).
  SUB, A, B, C = (300, 515), (300, 547), (300, 579), (300, 611)
  TWO = (1000, 640)          # the empty room in two
  PIN = (78, 526)            # the pinned folder, in one's sidebar
  HOME_CRUMB = (205, 441)    # one's address bar: home > one
  DESK = (500, 150)          # nothing there on the desktop
  BOX = (55, 45)             # its first icon

  # Between two windows.
  drag(A, TWO, 'one-to-two')
  has('one', 'b.txt', 'c.txt')
  has('two', 'a.txt')
  assert (home / 'two/a.txt').read_text() == 'one a'
  passed('a file dragged to another File Explorer moves there')
  drag((945, 515), (300, 680))
  has('one', 'a.txt', 'b.txt', 'c.txt')
  has('two')
  passed('and back')
  held(['Control_L'], lambda: drag(A, TWO, 'ctrl'))
  has('one', 'a.txt', 'b.txt', 'c.txt')
  has('two', 'a.txt')
  passed('with Ctrl, it is copied')
  held(['Alt_L'], lambda: drag(B, TWO, 'alt'))
  link = home / 'two/b - Shortcut.txt'
  assert link.is_symlink() and link.resolve() == (home / 'one/b.txt').resolve(), files('two')
  passed('with Alt, a shortcut is made')

  # Several, which stay selected when one is taken hold of.
  reset()
  click(*A)
  held(['Shift_L'], lambda: click(*C))
  drag(B, TWO, 'several')
  has('one')
  has('two', 'a.txt', 'b.txt', 'c.txt')
  passed('several selected go together')

  # The names there already: asked, as pasting asks.
  reset(two='a')
  drag(A, TWO)
  n.capture('conflict')
  has('one', 'a.txt', 'b.txt', 'c.txt')
  assert (home / 'two/a.txt').read_text() == 'two a'
  click(*TWO)
  n.shortcut('Escape')
  time.sleep(.5)
  has('one', 'a.txt', 'b.txt', 'c.txt')
  passed('a name that is there already asks first; Esc leaves both')

  # Within a window: a folder in the list, the sidebar, the address bar.
  reset()
  drag(A, SUB, 'onto-folder')
  has('one/Sub', 'Deep', 'a.txt')
  passed('onto a folder in the list')
  reset()
  drag(A, PIN, 'onto-pin')
  has('Pinned', 'a.txt')
  passed('onto a pinned folder in the sidebar')
  drag(B, HOME_CRUMB, 'onto-crumb')
  # (a.txt went before, so B is c.txt's row now.)
  assert (home / 'c.txt').exists() and files('one') == ['Sub', 'b.txt'], files('one')
  passed('onto a folder of the address bar')
  for name in 'abc':
    (home / f'{name}.txt').unlink(missing_ok=True)

  # Nothing to do: where it is already; a folder onto itself.
  reset()
  drag(A, (350, 690), 'stays')
  drag(SUB, (330, 520))
  has('one', 'a.txt', 'b.txt', 'c.txt')
  assert (home / 'one/Sub').is_dir()
  passed('dropped where it is, nothing changes')

  # The desktop.
  drag(A, DESK, 'one-to-desktop')
  has('one', 'b.txt', 'c.txt')
  has('Desktop', 'a.txt')
  passed('a file dragged to the desktop moves there')
  n.capture('landed')
  drag(DESK, TWO, 'desktop-to-two')
  has('Desktop')
  has('two', 'a.txt')
  passed('taken hold of where it landed, it goes from the desktop to a File Explorer')
  drag((945, 515), DESK)
  drag(DESK, (900, 60), 'rearrange')
  has('Desktop', 'a.txt')
  drag((900, 60), BOX, 'desktop-to-box')
  has('Desktop')
  has('Desktop/Box', 'a.txt')
  passed('an icon moved about the desktop stays where it is put, and goes into a folder')

  # Esc, and a window dragged from is itself again.
  reset(Desktop='d')
  for start_at, what in ((A, 'File Explorer'), ((55, 145), 'the desktop')):
    drag(start_at, TWO, meanwhile=lambda: (n.shortcut('Escape'), n.capture('escape-' + what.split()[-1])))
    has('one', 'a.txt', 'b.txt', 'c.txt')
    has('two')
    has('Desktop', 'd.txt')
    passed(f'Esc stops a drag from {what}')
  # Passed over, not pressed: no box is drawn, nothing goes along.
  n.pointer(['move 300 660', 'wait 100', 'move 420 520', 'wait 100', 'move 300 480', 'wait 200'])
  n.capture('after')
  has('one', 'a.txt', 'b.txt', 'c.txt')
  drag(A, TWO)
  has('two', 'a.txt')
  drag((55, 145), (1000, 660))
  has('two', 'a.txt', 'd.txt')
  passed('and both drag again after')

  # Resting on a folder opens it.
  reset()
  drag(A, SUB, rest=1500)
  n.capture('rested')
  # Deep is just there once Sub is open: dropped in Sub's list, not on Sub.
  assert files('one/Sub/Deep') == ['a.txt'], files('one/Sub/Deep')
  passed('resting on a folder opens it, and the drop goes to what is in it')

  # Another app.
  reset(two='x')
  note = n.scratch / 'client'
  note.touch()
  client = window('client', 645, 20, 400, 260, sys.executable, '-I', str(REPO / 'app/tests/drag_client.py'), 'client', str(note),
                  str(home / 'two/x.txt'))
  spot = n.client(client)
  left, right = (spot['at'][0] + 100, spot['at'][1] + 150), (spot['at'][0] + 300, spot['at'][1] + 150)
  drag((945, 515), left, 'to-client')
  assert f'dropped {home}/two/x.txt' in note.read_text(), note.read_text()
  has('two', 'x.txt')
  passed('another app is given the file dropped on it')
  drag(right, DESK, 'client-to-desktop')
  assert 'x.txt' in files('Desktop'), files('Desktop')
  passed('a file from another app lands on the desktop')
  # Another that takes a drop and never says it is done with it.
  reset(two='x')
  window('late', 645, 20, 400, 260, sys.executable, '-I', str(REPO / 'app/tests/drag_client.py'), 'late', str(note), str(home / 'two/x.txt'), 'late')
  drag((945, 515), left)
  assert 'kept waiting' in note.read_text(), note.read_text()
  n.pointer(['move 1000 650', 'wait 100', 'move 1000 660', 'wait 900'])
  drag((945, 515), (300, 680))
  assert 'x.txt' in files('one/Sub'), files('one/Sub')
  passed('a drop on an app that never finishes it leaves the window able to drag')
  web = window('web', 645, 20, 400, 260, sys.executable, '-I', str(REPO / 'app/tests/drag_client.py'), 'web', str(note), 'https://example.com/run.sh')
  before = {d: files(d) for d in ('Desktop', 'two')}
  drag(right, DESK, 'web-address')
  drag(right, TWO)
  assert before == {d: files(d) for d in ('Desktop', 'two')}, 'a web address should be left alone'
  passed('a web address is not taken')

  for log in logs[:3]:
    bad = [line for line in log.read_text(errors='replace').splitlines() if 'qrc:/' in line]
    assert not bad, '\n'.join(bad)
  left_over = [p.name for p in n.scratch.glob('windows-like-drag-*')]
  assert not left_over, left_over
  passed('no warnings, nothing left behind')
  print('ALL PASS', flush=True)
