"""The taskbar outlives its display: Omarchy's real shell, inside a nested
Hyprland with a scratch home (as preview_shell.py), while the only output goes
away and comes back, as a monitor that drops off the bus in standby does.
Then a window still has its button, and a right-click on the empty taskbar
still opens its menu.

Usage: python -I tests/test_display_loss.py [artifacts-dir] [cycles]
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-display-loss').resolve()
cycles = int(sys.argv[2]) if len(sys.argv) > 2 else 20
PANEL = 'omarchy-keyboard-panel'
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


def layers():
  return [s['namespace'] for m in json.loads(n.ctl('layers', '-j')).values() for level in m['levels'].values() for s in level]


def button_seen():
  """Whether an app's button follows Start and the desktops: the taskbar is one flat color without."""
  shot = subprocess.run(['grim', '-g', f'92,{n.height - 38} 32x32', '-t', 'ppm', '-'], env=n.env, capture_output=True, check=True).stdout
  pixels = shot[-32 * 32 * 3:]
  return len({pixels[i:i + 3] for i in range(0, len(pixels), 3)}) > 10


def right_click(x):
  n.pointer([f'move {x} {n.height - 12}', 'wait 250', 'rdown', 'wait 60', 'rup', 'wait 900'])


with Nested(artifacts) as n:
  shell_log = (artifacts / 'omarchy-shell.log').open('w')
  shell = subprocess.Popen(['quickshell', '-n', '-p', '/usr/share/omarchy/shell'], env=dict(n.env, HOME=str(home), OMARCHY_PATH='/usr/share/omarchy'),
                           stdout=shell_log, stderr=shell_log, preexec_fn=no_core)
  n._clients.append(shell)
  wait('the bar is there', bar_there, 20)
  time.sleep(2)
  for i in range(cycles):
    n.ctl('output', 'remove', 'OWL')
    time.sleep((.05, .3, 1)[i % 3])
    assert shell.poll() is None, f'the shell died ({shell.returncode}) as display loss {i + 1} began'
    n.ctl('output', 'create', 'headless', 'OWL')
    wait(f'the bar is back after display loss {i + 1}', bar_there)
    time.sleep((.8, .1)[i % 2])
    assert shell.poll() is None, f'the shell died ({shell.returncode}) after display loss {i + 1}'
  print(f'ok: the shell outlives its display going away {cycles} times', flush=True)

  n.open_window('app', app_id='omacalc')
  time.sleep(1)
  n.capture('1-taskbar')
  assert button_seen(), 'a window has its button on the taskbar that came back'
  print('ok: a window has its button on the taskbar that came back', flush=True)
  assert PANEL not in layers()
  right_click(600)
  n.capture('2-taskbar-menu')
  assert PANEL in layers(), 'a right-click on the empty taskbar opens its menu'
  print('ok: a right-click on the empty taskbar opens its menu', flush=True)
  n.pointer(['move 640 300', 'down', 'wait 60', 'up', 'wait 700'])
  right_click(108)
  n.capture('3-app-menu')  # the app's own, to look at
  assert shell.poll() is None, 'the shell is still there'
  shell.terminate()
  shell_log.close()
print('all passed', flush=True)
