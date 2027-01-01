"""File Explorer's windows, all in one program: one started while another is open
opens there and leaves; closing one leaves the others; the last one closed ends
it; a copy goes on with its window closed, and the other windows with it; one
that doesn't answer is not waited on for long. And the memory that it takes.

Usage: python -I app/tests/explorer_windows.py [artifacts-dir]   (after app/bin/build)
"""
import json
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(REPO / 'tests')]
os.environ['OWL_HEADLESS'] = '1'
from nested import Nested  # noqa: E402

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-explorer-windows').resolve()
APP = os.environ.get('OWL_APP', str(REPO / 'app/build/windows-like-settings'))
CONFIG = '''
hl.config({ input = { follow_mouse = 2 }, misc = { focus_on_activate = true } })
hl.window_rule({ name = "apps", match = { class = "^windows-like-.*$", modal = false }, float = true, size = { 1000, 640 }, move = { 120, 60 } })
'''

with Nested(artifacts, extra_config=CONFIG) as n:
  home = n.scratch / 'home'
  for name in ('Documents', 'Music', 'Pictures', 'Videos'):
    (home / name).mkdir(parents=True)
    for i in range(60):
      (home / name / f'{name} {i}.txt').write_text('x')
  env = dict(n.env, HOME=str(home), QT_QPA_PLATFORM='wayland', QT_FORCE_STDERR_LOGGING='1')
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XDG_CACHE_HOME', 'DISPLAY'):
    env.pop(name, None)
  log = (artifacts / 'app.log').open('w')

  def start(folder):
    proc = subprocess.Popen([APP, '--file-explorer', str(home / folder)], env=env, stdout=log, stderr=log)
    n._clients.append(proc)
    return proc

  def windows():
    return {c['title'].split(' - ')[0]: c for c in n.clients() if c['class'] == 'windows-like-file-explorer'}

  def until(ok, timeout=8):
    end = time.time() + timeout
    while time.time() < end:
      if ok():
        return True
      time.sleep(.01)
    return False

  def expect(what, true, got=''):
    if not true:
      n.capture('failed')
    assert true, f'{what}: {got}'
    print('PASS:', what, flush=True)

  def memory(pid):
    of = {line.split(':')[0]: int(line.split()[1]) // 1024 for line in Path(f'/proc/{pid}/smaps_rollup').read_text().splitlines()[1:]}
    return f"{of['Rss']} MB, {of['Private_Dirty']} MB of it its own"

  def close(title):
    n.ctl('dispatch', f'hl.dsp.window.close({{ window = "address:{windows()[title]["address"]}" }})')

  began = time.time()
  first = start('Documents')
  expect('a window opens', until(lambda: 'Documents' in windows()))
  print(f'  in {time.time() - began:.2f} s')
  time.sleep(2)
  print('  one window:', memory(first.pid))
  for folder in ('Music', 'Pictures'):
    began = time.time()
    other = start(folder)
    expect('another opens', until(lambda: folder in windows()), windows())
    print(f'  in {time.time() - began:.2f} s')
    expect('in the program that is there', until(lambda: other.poll() == 0, 3) and windows()[folder]['pid'] == first.pid, (other.poll(), windows()))
    time.sleep(2)
    print(f'  {len(windows())} windows:', memory(first.pid))
  n.capture('1-three')

  # Each is its own: what is done in one is not done in the others.
  n.shortcut('Alt_L', 'Up')
  expect('going up in one leaves the others where they are', until(lambda: set(windows()) == {'home', 'Documents', 'Music'}), list(windows()))
  n.shortcut('Alt_L', 'Left')
  until(lambda: 'Pictures' in windows())

  # A question in one doesn't hold up the others, the second time neither.
  def front(title):
    n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{windows()[title]["address"]}" }})')
    time.sleep(.3)
  for turn in ('a question', 'another'):
    front('Pictures')
    n.shortcut('Control_L', 'a')
    n.shortcut('Shift_L', 'Delete')
    expect(turn + ' is asked in one', until(lambda: len(n.clients()) == 4), n.clients())
    time.sleep(.3)
    front('Music')
    n.shortcut('Alt_L', 'Up')
    expect('and another window answers all the same', until(lambda: 'home' in windows(), 2), list(windows()))
    n.shortcut('Alt_L', 'Left')
    until(lambda: 'Music' in windows())
    asked = next(c for c in n.clients() if c['title'] not in [w['title'] for w in windows().values()] or 'elete' in c['title'])
    n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{asked["address"]}" }})')
    time.sleep(.3)
    n.shortcut('Escape')
    expect('Esc leaves the files', until(lambda: len(n.clients()) == 3) and len(list((home / 'Pictures').iterdir())) == 60, n.clients())
  front('Pictures')

  close('Documents')
  expect('closing the first leaves the others', until(lambda: set(windows()) == {'Music', 'Pictures'}) and first.poll() is None, list(windows()))
  time.sleep(1.5)
  expect('which go on', first.poll() is None and set(windows()) == {'Music', 'Pictures'})
  print('  two again:', memory(first.pid))

  # Its Get Info windows go with a window, and no other's.
  n.shortcut('Alt_L', 'Return')
  expect('Properties opens', until(lambda: any(t.endswith('Info') for t in windows())), list(windows()))
  close('Pictures')
  expect('and goes with its window', until(lambda: set(windows()) == {'Music'}), list(windows()))

  # Files under way go on without the window they were asked from.
  big = home / 'Videos/big.bin'
  with big.open('wb') as f:
    f.truncate(1)
  start('Videos')
  until(lambda: 'Videos' in windows())
  for i in range(40):
    subprocess.run(['dd', 'if=/dev/urandom', f'of={home}/Videos/big{i}.bin', 'bs=1M', 'count=100', 'status=none'], check=True)
  time.sleep(1)
  n.shortcut('Control_L', 'a')
  n.shortcut('Control_L', 'c')
  (home / 'Copies').mkdir()
  n.shortcut('Control_L', 'l')
  n.key(str(home / 'Copies'))
  n.shortcut('Return')
  until(lambda: 'Copies' in windows())
  time.sleep(.4)
  n.shortcut('Control_L', 'v')
  until(lambda: list((home / 'Copies').iterdir()))
  close('Copies')
  done = lambda: len(list((home / 'Copies').iterdir())) == len(list((home / 'Videos').iterdir())) and (home / 'Copies/big39.bin').stat().st_size == 100 << 20
  expect('a copy goes on with its window closed', until(lambda: 'Copies' not in windows(), 2) and until(done, 60), len(list((home / 'Copies').iterdir())))
  expect('and as it ends the other window stays', until(lambda: set(windows()) == {'Music'}, 4), list(windows()))
  time.sleep(1)
  expect('and its program', first.poll() is None and set(windows()) == {'Music'})
  for f in list((home / 'Copies').iterdir()) + list((home / 'Videos').glob('big*')):
    f.unlink()

  # Stuck: another start doesn't wait for it for long.
  until(lambda: set(windows()) == {'Music'})
  os.kill(first.pid, signal.SIGSTOP)
  alone = start('Videos')
  expect('with the program stuck, a window opens in one of its own', until(lambda: 'Videos' in windows(), 12), list(windows()))
  expect('(its own)', windows()['Videos']['pid'] == alone.pid)
  os.kill(first.pid, signal.SIGCONT)
  time.sleep(1)
  expect('and the stuck one does not open it too', len(windows()) == 2, list(windows()))

  close('Videos')
  expect('the last one closed ends its program', until(lambda: alone.poll() is not None, 5) and alone.returncode == 0, alone.poll())
  close('Music')
  expect('and here too', until(lambda: first.poll() is not None, 5) and first.returncode == 0, first.poll())

  again = start('Music')
  expect('and it starts again', until(lambda: 'Music' in windows()) and windows()['Music']['pid'] == again.pid)
  again.kill()
  again.wait()
  last = start('Videos')
  expect('also after it was killed', until(lambda: 'Videos' in windows()) and windows()['Videos']['pid'] == last.pid)
  second = start('Music')
  expect('and takes others again', until(lambda: second.poll() == 0) and until(lambda: len(windows()) == 2), list(windows()))
  log.flush()
  said = [line for line in (artifacts / 'app.log').read_text().splitlines() if 'qrc:/' in line]
  expect('with nothing wrong said', not said, said[:5])
  print('ALL PASS', flush=True)
