"""Going between a Windows workspace and one with another of Omarchy's layouts,
as quickly as you like: the taskbar comes back whole, with its icons, rather
than being made anew (Parts.js), and works as before: Start, the taskbar's
menu, and a new window on it. And on Omarchy's bar nothing of it is left.

Usage: python -I tests/test_look_switch.py [artifacts-dir]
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-look-switch').resolve()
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


with Nested(artifacts, extra_config=CONFIG, extra_env={'HOME': str(home), 'XDG_STATE_HOME': str(state), 'PULSE_SERVER': 'none'}) as n:
  log = (artifacts / 'omarchy-shell.log').open('w')
  shell = subprocess.Popen(['quickshell', '-n', '-p', '/usr/share/omarchy/shell'], env=dict(n.env, OMARCHY_PATH='/usr/share/omarchy'), stdout=log, stderr=log)
  n._clients.append(shell)
  until(lambda: look(n) == 'windows', 30)
  time.sleep(4)
  go(n, 2)
  time.sleep(.5)
  n.shortcut('Super_L', 'l')
  until(lambda: look(n) == 'omarchy')
  time.sleep(1.5)
  go(n, 1)
  until(lambda: look(n) == 'windows')
  time.sleep(2)
  whole = picture(n)
  n.capture('1-taskbar')

  n.events.clear()
  times = []
  for i in range(4):
    go(n, 2)
    until(lambda: look(n) == 'omarchy')
    time.sleep(1)
    start = time.time()
    go(n, 1)
    until(lambda: same(picture(n), whole))
    times.append((time.time() - start) * 1000)
    time.sleep(.5)
  print('the whole taskbar, icons and all, after:', ' '.join(f'{t:.0f} ms' for t in times), flush=True)
  expect('the taskbar is whole within 400 ms of the switch', sorted(times)[1] < 400)
  expect("no switch reloads Hyprland's configuration", not [e for e in n.events if 'configreloaded' in str(e)])
  told = n.custom('windows-like-layout:')
  expect('the shell hears of each look once', len(told) == 8 and all(a != b for a, b in zip(told, told[1:])))
  expect('the taskbar is kept as Glassy, and is so by its own means', json.loads(taskbar_json.read_text())['background'] == 'glassy' and json.loads(shell_json.read_text())['bar']['background'] == 'opaque' and 'background-alpha' in (home / '.config/omarchy/shell.toml').read_text())

  for i in range(9):
    go(n, 1 if i % 2 else 2)
    time.sleep(.05)
  expect('flipping fast ends on the look of the workspace shown (Omarchy)', until(lambda: look(n) == 'omarchy') and not time.sleep(1.5) and look(n) == 'omarchy')
  for i in range(9):
    go(n, 2 if i % 2 else 1)
    time.sleep(.05)
  time.sleep(1.5)
  expect('and on the taskbar, whole', look(n) == 'windows' and until(lambda: same(picture(n), whole)))

  quiet = panels(n)
  n.shortcut('Super_L')
  time.sleep(1)
  opened = panels(n)
  n.capture('2-start')
  expect('Super opens Start', opened != quiet)
  n.key('foot')
  time.sleep(1)
  n.capture('3-start-search')
  n.shortcut('Escape')
  n.shortcut('Escape')
  expect('Escape closes it', until(lambda: panels(n) == quiet))

  n.shortcut('Super_L')
  time.sleep(.6)
  go(n, 2)
  expect('Start open as the workspace is left goes with the taskbar', until(lambda: look(n) == 'omarchy') and until(lambda: panels(n) == quiet))
  time.sleep(1)
  n.capture('4-omarchy')
  n.pointer([f'move {n.width // 2 - 300} {13}', 'wait 60', f'move {n.width // 2 - 303} {13}', 'wait 60', 'rdown', 'wait 50', 'rup', 'wait 300'])
  time.sleep(.6)
  expect("a right-click on Omarchy's bar doesn't open the taskbar's menu", panels(n) == quiet)
  go(n, 1)
  until(lambda: look(n) == 'windows')
  time.sleep(1)
  expect('and it is not open on the way back', panels(n) == quiet)
  n.pointer([f'move 300 {n.height - 20}', 'wait 60', f'move 303 {n.height - 20}', 'wait 60', 'rdown', 'wait 50', 'rup', 'wait 300'])
  expect("a right-click on the taskbar opens its menu", until(lambda: panels(n) != quiet))
  n.capture('5-menu')
  n.shortcut('Escape')
  until(lambda: panels(n) == quiet)

  before = picture(n)
  go(n, 2)
  until(lambda: look(n) == 'omarchy')
  time.sleep(.5)
  go(n, 1)
  time.sleep(1)
  n.open_window(title='new', app_id='new')
  time.sleep(1)
  expect('a window opened after gets its button', not same(picture(n), before))
  n.capture('6-window')

  expect('the shell is still there', shell.poll() is None)
  time.sleep(.5)
  wrong = [l for l in (artifacts / 'omarchy-shell.log').read_text().splitlines() if 'windows-like/' in l and ('Error' in l or 'loop' in l)]
  expect('and has nothing to say about the taskbar', not wrong)
  print('\n'.join(wrong[:20]))

print('ALL PASS' if not failed else f'{len(failed)} FAILED', flush=True)
sys.exit(bool(failed))
