"""A minimized window has its taskbar button on the workspace it was minimized
from, and on no other. Omarchy's real shell in a nested Hyprland, as
test_moved_windows.py runs it.

Usage: python -I tests/test_minimized_workspace.py [artifacts-dir]
"""
import json
import os
import resource
import shutil
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
sys.path.insert(0, str(HERE))
os.environ['OWL_HEADLESS'] = '1'  # an output hyprctl can remove
from nested import Nested  # noqa: E402

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-minimized-workspace').resolve()
real_home = Path(os.environ['HOME'])
home = artifacts / 'home'
shutil.rmtree(home, ignore_errors=True)
(home / '.config/omarchy/plugins').mkdir(parents=True)
(home / '.local/state/omarchy').mkdir(parents=True)
shutil.copy(real_home / '.config/omarchy/shell.json', home / '.config/omarchy/shell.json')
(home / '.config/omarchy/plugins/io.github.neilgraham.windows-like').symlink_to(REPO)
(home / '.local/state/omarchy/current').symlink_to(real_home / '.local/state/omarchy/current')
settings = home / '.config/omarchy-windows-like/settings.json'
settings.parent.mkdir(parents=True)
settings.write_text(json.dumps({'taskbar': {'style': 'classic', 'position': 'bottom', 'pinned': []}}))
stubs = artifacts / 'stubs'
shutil.rmtree(stubs, ignore_errors=True)
stubs.mkdir()
for name in ('omarchy', 'hyprctl', 'gsettings'):
  (stubs / name).write_text('#!/bin/sh\nexit 0\n')
  (stubs / name).chmod(0o755)
subprocess.run([str(REPO / 'bin/omarchy-windows-like'), 'apply'], check=True,
               env=dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'), XDG_DATA_HOME=str(home / '.local/share'), XDG_STATE_HOME=str(home / '.local/state'), PATH=f'{stubs}:{os.environ["PATH"]}'))


def no_core():
  resource.setrlimit(resource.RLIMIT_CORE, (0, 0))


def bar_there():
  monitors = json.loads(n.ctl('monitors', '-j'))
  return any(m['name'] == 'OWL' and m['reserved'] != [0, 0, 0, 0] for m in monitors)


def wait(what, ok, timeout=10):
  end = time.time() + timeout
  while not ok():
    assert shell.poll() is None, f'{what}: the shell died ({shell.returncode})'
    assert time.time() < end, what
    time.sleep(.05)


def button_seen():
  """Whether an app's button follows Start and the desktops: the taskbar is one flat color without."""
  shot = subprocess.run(['grim', '-g', f'92,{n.height - 38} 32x32', '-t', 'ppm', '-'], env=n.env, capture_output=True, check=True).stdout
  pixels = shot[-32 * 32 * 3:]
  return len({pixels[i:i + 3] for i in range(0, len(pixels), 3)}) > 10


def go(workspace):
  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "%d" })' % workspace)
  time.sleep(1.5)
  n.capture(f'workspace-{workspace}')


with Nested(artifacts) as n:
  shell_log = (artifacts / 'omarchy-shell.log').open('w')
  shell = subprocess.Popen(['quickshell', '-n', '-p', '/usr/share/omarchy/shell'], env=dict(n.env, HOME=str(home), OMARCHY_PATH='/usr/share/omarchy'),
                           stdout=shell_log, stderr=shell_log, preexec_fn=no_core)
  n._clients.append(shell)
  wait('the bar is there', bar_there, 20)
  time.sleep(2)
  window = n.open_window('app', app_id='omacalc')
  time.sleep(1)
  wait('a window has its button', button_seen)
  subprocess.run([str(REPO / 'bin/omarchy-windows-like'), 'minimize', window['address']], env=n.env, check=True)
  time.sleep(1.5)
  assert n.client(window['address'])['workspace']['name'] == 'special:minimized'
  assert button_seen(), 'minimized, it waits on its own workspace\'s taskbar'
  go(2)
  assert not button_seen(), 'and is not on another\'s'
  go(1)
  assert button_seen(), 'and still is on its own'
  print('ok: a minimized window is on the taskbar of its own workspace only', flush=True)
  shell.terminate()
  shell_log.close()
print('all passed', flush=True)
