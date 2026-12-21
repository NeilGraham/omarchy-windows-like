"""Task Manager and Settings open one window each, but one left running without
a window (started while the graphics memory was full) doesn't keep the next
from opening; one with a window does.

Usage: python -I app/tests/windowless_start.py [artifacts-dir]   (after app/bin/build)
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-windowless-start').resolve()
APP = str(REPO / 'app/build/windows-like-settings')

with Nested(artifacts) as n:
  home = n.scratch / 'home'
  home.mkdir()
  # TMPDIR: Settings' socket, or it would find the one in the real session.
  env = dict(n.env, HOME=str(home), QT_QPA_PLATFORM='wayland', TMPDIR=str(n.scratch))
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XDG_CACHE_HOME', 'DISPLAY'):
    env.pop(name, None)
  log = (artifacts / 'app.log').open('w')

  def start(args, **more):
    proc = subprocess.Popen([APP, *args], env=dict(env, **more), stdout=log, stderr=log)
    n._clients.append(proc)
    return proc

  def windows(of):
    return [c['pid'] for c in n.clients() if c['class'] == of]

  for args, of in ((['--task-manager'], 'windows-like-task-manager'), ([], 'windows-like-settings')):
    stuck = start(args, QT_QPA_PLATFORM='offscreen')
    time.sleep(3)
    assert stuck.poll() is None and not windows(of)
    fresh = start(args)
    time.sleep(8)
    assert stuck.poll() is not None, f'{of}: the one without a window should be gone'
    assert windows(of) == [fresh.pid], f'{of}: {windows(of)}'
    print(f'PASS: {of} opens past one without a window', flush=True)
    again = start(args)
    again.wait(timeout=8)
    assert windows(of) == [fresh.pid], f'{of}: {windows(of)}'
    print(f'PASS: {of} is still only one', flush=True)
  print('ALL PASS', flush=True)
