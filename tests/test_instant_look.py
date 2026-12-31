"""The bar of a workspace is there with the workspace: from the first frame
after a switch, the right bar is up and the windows are laid out for it, by a
picture that stands in until the shell has the real one in place
(native/drag-events/looks.cpp). And Hyprland gets through whatever comes in
between: switches one after the other, a display that goes, a config reload, a
fullscreen window, a shell that is gone.

Usage: OMARCHY_WINDOWS_LIKE_NATIVE=native/drag-events/drag-events.so python -I tests/test_instant_look.py [artifacts-dir]
"""
import json
import os
import shutil
import io
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
sys.path.insert(0, str(HERE))
os.environ['OWL_HEADLESS'] = '1'
from PIL import Image, ImageChops  # noqa: E402
from nested import Nested  # noqa: E402

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-instant-look').resolve()
real = Path(os.environ['HOME'])
home = artifacts / 'home'
shutil.rmtree(home, ignore_errors=True)
state = home / '.local/state'
(home / '.config/omarchy/plugins').mkdir(parents=True)
(state / 'omarchy/workspace-layouts').mkdir(parents=True)
(state / 'omarchy-windows-like').mkdir(parents=True)
shutil.copy(real / '.config/omarchy/shell.json', home / '.config/omarchy/shell.json')
if (real / '.config/omarchy/shell.toml').exists():
  shutil.copy(real / '.config/omarchy/shell.toml', home / '.config/omarchy/shell.toml')
backup = real / '.local/state/omarchy-windows-like/bar-backup.json'
if backup.exists():
  shutil.copy(backup, state / 'omarchy-windows-like/bar-backup.json')
(home / '.config/omarchy/plugins/io.github.neilgraham.windows-like').symlink_to(REPO)
(state / 'omarchy/current').symlink_to(real / '.local/state/omarchy/current')
# Windows is the default: floating to Omarchy.
(state / 'omarchy/workspace-layouts/default.lua').write_text('o.workspace_mode({ default = "floating" })\n')
settings = home / '.config/omarchy-windows-like/settings.json'
settings.parent.mkdir(parents=True)
settings.write_text(json.dumps({'taskbar': {'pinned': ['foot', 'windows-like-settings']}, 'general': {'defaultLayout': 'windows'}}))
stubs = artifacts / 'stubs'
shutil.rmtree(stubs, ignore_errors=True)
stubs.mkdir()
for name in ('omarchy', 'hyprctl', 'gsettings'):
  (stubs / name).write_text('#!/bin/sh\nexit 0\n')
  (stubs / name).chmod(0o755)
env = dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'), XDG_DATA_HOME=str(home / '.local/share'), XDG_STATE_HOME=str(state), PATH=f'{stubs}:{os.environ["PATH"]}')
subprocess.run([str(REPO / 'bin/omarchy-windows-like'), 'apply'], check=True, env=env)
assert (state / 'omarchy-windows-like/bar-windows.json').exists(), 'apply lays out the taskbar for Windows workspaces'

# A Glassy taskbar beside an opaque Omarchy bar: Omarchy reloaded Hyprland's
# configuration at every step between the two.
shell_json, taskbar_json, backup_json = home / '.config/omarchy/shell.json', state / 'omarchy-windows-like/bar-windows.json', state / 'omarchy-windows-like/bar-backup.json'
taskbar = dict(json.loads(taskbar_json.read_text()), background='glassy')
taskbar_json.write_text(json.dumps(taskbar))
backup_json.write_text(json.dumps(dict(json.loads(backup_json.read_text()), background='opaque')))
config = json.loads(shell_json.read_text())
shell_json.write_text(json.dumps(dict(config, bar=taskbar)))

CONFIG = f'''
package.path = "{state}/?.lua;/usr/share/omarchy/?.lua;" .. package.path
require("default.hypr.helpers")
require("default.hypr.workspace-layouts")
dofile("{REPO / 'hypr/windows-like.lua'}")
'''


def layers(n):
  return [s for m in json.loads(n.ctl('layers', '-j')).values() for level in m['levels'].values() for s in level]


def bar(n):
  for s in layers(n):
    if s['namespace'] == 'omarchy-bar':
      return s
  return None


def look(n):
  b = bar(n)
  if not b:
    return None
  return 'windows' if b['y'] > n.height / 2 else 'omarchy'


def picture(n):
  """The bottom of the screen, where the taskbar is, without the clock."""
  out = subprocess.run(['grim', '-t', 'ppm', '-g', f'300,{n.height - 44} 680x44', '-'], env=n.env, capture_output=True, check=True).stdout
  return Image.open(io.BytesIO(out)).convert('RGB')


def same(a, b):
  return ImageChops.difference(a, b).convert('L').point(lambda v: 255 if v > 24 else 0).getbbox() is None


def until(ok, timeout=5):
  end = time.time() + timeout
  while time.time() < end:
    if ok():
      return True
    time.sleep(.02)
  return False


failed = []
def expect(what, true):
  print('PASS:' if true else 'FAIL:', what, flush=True)
  if not true:
    failed.append(what)
    n.capture(f'failed-{len(failed)}')


def go(n, workspace):
  n.ctl('dispatch', f'hl.dsp.focus({{ workspace = "{workspace}" }})')


def panels(n):
  """What of the taskbar's is open: the shell's popups and panels."""
  return sorted(s['namespace'] for s in layers(n) if s['namespace'] not in ('omarchy-bar', 'omarchy-bar-mist') and 'dock' not in s['namespace'] and s['w'] > 1 and s['h'] > 1)


def frame(n):
  out = subprocess.run(['grim', '-o', 'OWL', '-t', 'ppm', '-'], env=n.env, capture_output=True, check=True).stdout
  return Image.open(io.BytesIO(out)).convert('RGB')


def apart(a, b):
  """How much of the picture is not the same, in parts of a thousand."""
  d = ImageChops.difference(a, b).convert('L').point(lambda v: 255 if v > 24 else 0)
  return 1000 * d.histogram()[255] / (a.width * a.height)


def reserved(n):
  return next(m['reserved'] for m in json.loads(n.ctl('monitors', '-j')) if m['name'] == 'OWL')


with Nested(artifacts, extra_config=CONFIG, extra_env={'HOME': str(home), 'XDG_STATE_HOME': str(state), 'PULSE_SERVER': 'none'}) as n:
  log = (artifacts / 'omarchy-shell.log').open('w')
  shell = subprocess.Popen(['quickshell', '-n', '-p', '/usr/share/omarchy/shell'], env=dict(n.env, OMARCHY_PATH='/usr/share/omarchy'), stdout=log, stderr=log)
  n._clients.append(shell)
  until(lambda: look(n) == 'windows', 30)
  time.sleep(3)
  one = n.open_window(title='one', app_id='one')
  go(n, 2)
  time.sleep(.5)
  n.shortcut('Super_L', 'l')
  until(lambda: look(n) == 'omarchy')
  n.open_window(title='two', app_id='two')
  time.sleep(1)
  for ws in (1, 2, 1, 2):
    go(n, ws)
    time.sleep(1.5)

  time.sleep(8)  # Hyprland's own banner, on how it was started
  worst = 0
  for i in range(8):
    ws = 2 if i % 2 else 1
    go(n, ws)
    first = frame(n)
    room = reserved(n)
    time.sleep(1.5)
    last = frame(n)
    worst = max(worst, apart(first, last))
    if apart(first, last) > 5 or room != reserved(n):
      first.save(artifacts / f'first-{i}.png')
      last.save(artifacts / f'last-{i}.png')
    expect(f'workspace {ws}: the first frame has its bar and its windows in place ({apart(first, last):.1f} in 1000 differ)', apart(first, last) <= 5 and room == reserved(n))

  alive = lambda: n.compositor.poll() is None
  for i in range(60):
    go(n, 1 + i % 2)
    time.sleep((0, .01, .03, .08, .15)[i % 5])
  time.sleep(2)
  expect('switches one after the other', alive() and look(n) == 'omarchy')
  go(n, 1)
  n.ctl('reload')
  time.sleep(.05)
  go(n, 2)
  n.ctl('reload')
  time.sleep(2)
  expect('a reload in between', alive() and look(n) == 'omarchy')
  go(n, 1)
  time.sleep(1.5)
  n.ctl('output', 'create', 'headless', 'OWL2')
  time.sleep(3)
  for i in range(6):
    n.ctl('dispatch', f'hl.dsp.focus({{ workspace = "{1 + i % 2}" }})')
    time.sleep(.8)
  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "1" })')
  n.ctl('output', 'remove', 'OWL2')
  time.sleep(2.5)
  expect('a display that goes during one', alive())
  n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{one["address"]}" }})')
  n.ctl('dispatch', 'hl.dsp.window.fullscreen()')
  time.sleep(.5)
  for i in range(5):
    go(n, 2 if i % 2 == 0 else 1)
    time.sleep(.3)
  time.sleep(1.5)
  go(n, 1)
  over = frame(n)
  n.capture('fullscreen')
  expect('a fullscreen window keeps the whole screen, from the first frame', len(over.crop((0, over.height - 44, over.width, over.height)).getcolors()) == 1)
  time.sleep(1.5)
  go(n, 2)
  time.sleep(1.5)
  n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{one["address"]}" }})')
  n.ctl('dispatch', 'hl.dsp.window.fullscreen()')
  time.sleep(1.5)
  go(n, 2)
  time.sleep(1.5)
  go(n, 1)
  first = frame(n)
  time.sleep(1.5)
  expect('and leaves the bar its picture', apart(first, frame(n)) <= 5)
  go(n, 2)
  time.sleep(1.5)
  # As omarchy-windows-like build does, and in the middle of a switch.
  native = os.environ.get('OMARCHY_WINDOWS_LIKE_NATIVE') or str(real / '.local/lib/omarchy-windows-like/drag-events.so')
  for i in range(3):
    go(n, 1 + i % 2)
    time.sleep(.05)
    n.ctl('plugin', 'unload', native)
    time.sleep(1)
    n.ctl('plugin', 'load', native)
    time.sleep(1.5)
    go(n, 2 - i % 2)
    time.sleep(1)
  expect('the plugin taken out and put back', alive())
  go(n, 2)
  time.sleep(1.5)
  go(n, 1)
  shell.kill()
  time.sleep(2)
  go(n, 2)
  time.sleep(2)
  go(n, 1)
  time.sleep(1)
  expect('a shell that is gone: its bar goes too, and the windows get the room', alive() and reserved(n) == [0, 0, 0, 0])

print('ALL PASS' if not failed else f'{len(failed)} FAILED', flush=True)
sys.exit(bool(failed))
