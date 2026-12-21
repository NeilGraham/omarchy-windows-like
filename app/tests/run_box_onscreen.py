"""The Run box on a real compositor: it opens at the bottom left with the keys,
starts what is typed, says what it can't find, lists what was opened before,
and is back with the keys after Browse.

Usage: python -I app/tests/run_box_onscreen.py [artifacts-dir]   (after app/bin/build)
"""
import json
import os
import subprocess
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / 'tests'))
os.environ['OWL_HEADLESS'] = '1'
from nested import Nested  # noqa: E402

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-run-box').resolve()
APP = REPO / 'app/build/windows-like-settings'
CONFIG = 'hl.config({ input = { follow_mouse = 2 }, misc = { focus_on_activate = true } })\n'

with Nested(artifacts, extra_config=CONFIG) as n:
  home = n.scratch / 'home'
  (home / 'A folder').mkdir(parents=True)
  state = home / '.local/state/omarchy'
  state.mkdir(parents=True)
  (state / 'current').symlink_to(Path.home() / '.local/state/omarchy/current')
  # Nothing starts in the real session: these say what they were given.
  stubs, calls = n.scratch / 'stubs', n.scratch / 'calls'
  stubs.mkdir()
  calls.touch()
  (stubs / 'uwsm-app').write_text(f'#!/bin/sh\nshift\nprintf "%s|" "$@" >> {calls}\necho >> {calls}\n')
  (stubs / 'uwsm-app').chmod(0o755)
  env = dict(n.env, HOME=str(home), QT_QPA_PLATFORM='wayland', TMPDIR=str(n.scratch), PATH=f'{stubs}:{os.environ["PATH"]}')
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XDG_CACHE_HOME', 'DISPLAY'):
    env.pop(name, None)
  log = (artifacts / 'app.log').open('w')

  def run():
    proc = subprocess.Popen([str(APP), '--run'], env=env, stdout=log, stderr=log)
    n._clients.append(proc)
    time.sleep(1.5)
    return proc

  def boxes():
    return [s for m in json.loads(n.ctl('layers', '-j')).values() for level in m['levels'].values() for s in level
            if s['namespace'] == 'windows-like-run']

  def expect(what, true):
    if not true:
      n.capture('failed')
    assert true, (what, calls.read_text())
    print('PASS:', what, flush=True)

  n.open_window(title='A', app_id='A')
  proc = run()
  box = boxes()[0]
  expect('it is at the bottom left', box['x'] < 40 and box['y'] + box['h'] > n.height - 40)
  n.key('no-such-thing')
  n.shortcut('Return')
  n.capture('run-error')
  expect('what can\'t be found keeps it open', proc.poll() is None and calls.read_text() == '')
  # The text is selected: typed over.
  n.key('sh -c "a b"')
  n.shortcut('Return')
  time.sleep(.5)
  expect('a command is started in a terminal, its words as they are', calls.read_text() == 'omarchy-launch-tui|sh|-c|a b|\n' and proc.poll() == 0)

  calls.write_text('')
  proc = run()
  n.key('https://example.com')
  n.shortcut('Return')
  time.sleep(.5)
  expect('an address goes to the browser', calls.read_text() == 'xdg-open|https://example.com|\n')

  calls.write_text('')
  proc = run()
  again = run()
  expect('asked for again, there is one box', again.poll() == 0 and proc.poll() is None and len(boxes()) == 1)
  n.shortcut('F4')
  time.sleep(.3)
  n.capture('run-list')
  n.shortcut('Down')
  n.shortcut('Return')  # closes the list
  n.shortcut('Return')
  time.sleep(.5)
  expect('Down and Enter run the one before', calls.read_text() == 'omarchy-launch-tui|sh|-c|a b|\n')

  calls.write_text('')
  proc = run()
  for key in ('Tab', 'Tab', 'Tab', 'Return'):
    n.shortcut(key)
  time.sleep(2)
  picker = [c for c in n.clients() if 'Browse' in c['title']]
  expect('Browse opens the picker, and the box steps aside', picker and not boxes())
  # The only thing in the home folder.
  at = picker[0]['at']
  n.pointer([f'move {at[0] + 330} {at[1] + 140}', 'wait 60', f'move {at[0] + 330} {at[1] + 145}', 'wait 60', 'down', 'wait 40', 'up', 'wait 300'])
  n.capture('run-browse')
  size = picker[0]['size']
  x, y = at[0] + size[0] - 180, at[1] + size[1] - 36
  n.pointer([f'move {x} {y - 5}', 'wait 60', f'move {x} {y}', 'wait 60', 'down', 'wait 40', 'up', 'wait 900'])
  n.shortcut('Return')
  time.sleep(.6)
  expect('what was picked is opened with Enter', calls.read_text().endswith(f'--file-explorer|{home}/A folder|\n'))
  proc = run()
  n.shortcut('Escape')
  time.sleep(.5)
  expect('Esc closes it', proc.poll() == 0 and not boxes())
  print('ALL PASS', flush=True)
