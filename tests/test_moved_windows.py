"""Windows moved onto a workspace made at that moment keep their taskbar
buttons: as when a display goes away (a remote session turning the real
screen off, say) and its windows are gathered onto a new workspace on the
display that is left. Omarchy's real shell in a nested Hyprland, as
test_display_loss.py runs it.

Usage: python -I tests/test_moved_windows.py [artifacts-dir]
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-moved-windows').resolve()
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
  window = n.open_window('app', app_id='omacalc')
  time.sleep(1)
  wait('a window has its button', button_seen)
  print('ok: a window has its button', flush=True)

  # Onto a workspace that doesn't exist yet, the way a display's windows are
  # gathered when it goes; then to that workspace.
  for target in (7, 8, 9):
    n.ctl('dispatch', 'hl.dsp.window.move({ workspace = "%d", follow = false, window = "address:%s" })' % (target, window['address']))
    time.sleep(.4)
    n.ctl('dispatch', 'hl.dsp.focus({ workspace = "%d" })' % target)
    time.sleep(1.2)
    n.capture(f'moved-{target}')
    assert n.client(window['address'])['workspace']['id'] == target
    assert button_seen(), f'the window moved onto new workspace {target} has its button there'
  print('ok: a window moved onto a new workspace keeps its button there', flush=True)

  # A second display with windows on it, which then goes (as a real screen
  # turned off for a remote session): its workspace and windows come to the
  # display that is left, and keep their buttons there.
  n.ctl('output', 'create', 'headless', 'OWL2')
  time.sleep(1.5)
  n.ctl('eval', 'hl.monitor({ output = "OWL2", mode = "1280x800@60", position = "1280x0", scale = 1 })')
  time.sleep(1)
  n.ctl('dispatch', 'hl.dsp.focus({ monitor = "OWL2" })')
  time.sleep(.5)
  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "4" })')
  time.sleep(.5)
  others = [n.open_window(f'other {i}', app_id='omacalc') for i in range(2)]
  time.sleep(1)
  print('before:', [(c['title'], c['workspace']['name'], c['monitor']) for c in n.clients()], flush=True)
  n.ctl('output', 'remove', 'OWL2')
  time.sleep(2)
  print('after:', [(c['title'], c['workspace']['name'], c['monitor']) for c in n.clients()], flush=True)
  ws = n.client(others[0]['address'])['workspace']['id']
  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "%d" })' % ws)
  time.sleep(1.5)
  n.capture('display-gone')
  assert button_seen(), f'windows from the display that went have their buttons on workspace {ws}'
  print('ok: windows from a display that went keep their buttons', flush=True)

  # A remote session: a new display comes and the one there was is turned
  # off, so the taskbar is made again on the new one, which takes over the
  # workspaces and their windows.
  n.ctl('output', 'create', 'headless', 'REMOTE')
  time.sleep(1.5)
  n.ctl('eval', 'hl.monitor({ output = "REMOTE", mode = "1280x800@60", position = "0x0", scale = 1 })')
  time.sleep(.5)
  n.ctl('eval', 'hl.monitor({ output = "OWL", disabled = true })')
  time.sleep(3)
  print('monitors:', [(m['name'], m['activeWorkspace']['name']) for m in json.loads(n.ctl('monitors', '-j'))], flush=True)
  print('windows:', [(c['title'], c['workspace']['name'], c['monitor']) for c in n.clients()], flush=True)
  ws = n.client(others[0]['address'])['workspace']['id']
  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "%d" })' % ws)
  time.sleep(1.5)
  n.capture('remote-session')
  assert button_seen(), f'on the new display, the windows of workspace {ws} have their buttons'
  print('ok: after a remote session takes over the display, windows keep their buttons', flush=True)
  assert shell.poll() is None, 'the shell is still there'
  shell.terminate()
  shell_log.close()
print('all passed', flush=True)
