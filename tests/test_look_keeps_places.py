"""Windows stay where they are as the bar swaps between looks. Omarchy's bar at
the top and the taskbar at the bottom reserve different edges, and a layout
change reloads Hyprland's config, after which every window used to be
checked for a title bar out of reach: those at the top of the screen were
pushed down under Omarchy's bar and stayed there, behind the taskbar, once
it was back (on every workspace, not only the one changed).

Runs Omarchy's own shell in the nested Hyprland, as test_workspace_layouts.py.

Usage: python -I tests/test_look_keeps_places.py [artifacts-dir]
"""
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
sys.path.insert(0, str(HERE))
os.environ['OWL_HEADLESS'] = '1'
from nested import Nested  # noqa: E402

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-look-keeps-places').resolve()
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
settings.write_text(json.dumps({'taskbar': {'pinned': []}, 'general': {'defaultLayout': 'windows'}}))
stubs = artifacts / 'stubs'
shutil.rmtree(stubs, ignore_errors=True)
stubs.mkdir()
for name in ('omarchy', 'hyprctl', 'gsettings'):
  (stubs / name).write_text('#!/bin/sh\nexit 0\n')
  (stubs / name).chmod(0o755)
env = dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'), XDG_DATA_HOME=str(home / '.local/share'), XDG_STATE_HOME=str(state), PATH=f'{stubs}:{os.environ["PATH"]}')
subprocess.run([str(REPO / 'bin/omarchy-windows-like'), 'apply'], check=True, env=env)
assert (state / 'omarchy-windows-like/bar-windows.json').exists(), 'apply lays out the taskbar for Windows workspaces'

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


written = []


def wait_look(n, want, start, timeout=5):
  shell_json = home / '.config/omarchy/shell.json'
  mtime = shell_json.stat().st_mtime_ns
  seen = None
  while time.time() - start < timeout:
    if seen is None and shell_json.stat().st_mtime_ns != mtime:
      seen = (time.time() - start) * 1000
    if look(n) == want:
      if seen is not None:
        written.append(seen)
      return (time.time() - start) * 1000
    time.sleep(.002)
  raise AssertionError(f'the bar should be {want}\'s (it is {look(n)})')


def press(n, *keys):
  """As n.shortcut, without its wait afterwards, so the time it takes is the
  compositor's and the shell's."""
  *mods, last = keys
  lines = [f'down {m}' for m in mods] + [f'tap {last}'] + [f'up {m}' for m in reversed(mods)]
  subprocess.run([str(n.scratch / 'keyboard')], input='\n'.join(lines) + '\n', text=True, env=n.env, check=True, timeout=10)


def layout(n):
  """The focused workspace's layout, as Hyprland's side sees it (hyprctl eval
  answers only "ok", so it is told back as an event)."""
  n.events.clear()
  n.ctl('eval', 'hl.dispatch(hl.dsp.event("owl-test-layout:" .. tostring(windows_like_layout())))')
  end = time.time() + 2
  while time.time() < end:
    told = n.custom('owl-test-layout:')
    if told:
      return told[0].split(':', 1)[1]
    time.sleep(.02)
  raise AssertionError('no answer from windows_like_layout()')



def geo(n, ws):
  return {c['title']: (c['at'], c['size']) for c in n.clients() if c['workspace']['id'] == 1}
def reserved(n):
  return json.loads(n.ctl('monitors', '-j'))[0]['reserved']

with Nested(artifacts, extra_config=CONFIG, extra_env={'HOME': str(home), 'XDG_STATE_HOME': str(state), 'PULSE_SERVER': 'none'}) as n:
  log = (artifacts / 'omarchy-shell.log').open('w')
  shell = subprocess.Popen(['quickshell', '-n', '-p', '/usr/share/omarchy/shell'], env=dict(n.env, OMARCHY_PATH='/usr/share/omarchy'), stdout=log, stderr=log)
  n._clients.append(shell)
  start = time.time()
  while bar(n) is None:
    assert time.time() - start < 30
    time.sleep(.1)
  wait_look(n, 'windows', time.time(), 10)
  time.sleep(1)
  print('reserved windows', reserved(n), 'bar', bar(n)['y'], flush=True)
  top = n.open_window(title='top', app_id='top')
  low = n.open_window(title='low', app_id='low')
  time.sleep(.5)
  r = reserved(n)
  n.ctl('dispatch', f'hl.dsp.window.move({{ x = 10, y = 40, window = "address:{top["address"]}" }})')
  n.ctl('dispatch', f'hl.dsp.window.move({{ x = 600, y = {n.height - r[3] - 400 - 10}, window = "address:{low["address"]}" }})')
  time.sleep(1)
  before = geo(n, 1)
  print('windows look ', before, flush=True)
  n.ctl('eval', 'windows_like_set_layout("floating")')
  wait_look(n, 'omarchy', time.time())
  time.sleep(2)
  print('reserved omarchy', reserved(n), flush=True)
  print('omarchy float', geo(n, 1), flush=True)
  assert geo(n, 1) == before, 'Omarchy\'s bar at the top moves no window'
  n.capture('1-omarchy')
  n.ctl('eval', 'windows_like_set_layout("windows")')
  wait_look(n, 'windows', time.time())
  time.sleep(2)
  print('reserved back', reserved(n), flush=True)
  print('windows again', geo(n, 1), flush=True)
  assert geo(n, 1) == before, 'back on Windows, every window is where it was'
  print('PASS: windows stay where they are as the bar swaps between looks', flush=True)

  # A window at the very top, focused just before going to a workspace with
  # Omarchy's bar: that bar is over its title bar there, but not on its own.
  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "2" })')
  time.sleep(.5)
  n.ctl('eval', 'windows_like_set_layout("dwindle")')
  wait_look(n, 'omarchy', time.time())
  n.open_window(title='tiled', app_id='tiled')
  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "1" })')
  wait_look(n, 'windows', time.time())
  time.sleep(1.5)
  n.ctl('dispatch', f'hl.dsp.window.move({{ x = 10, y = 32, window = "address:{top["address"]}" }})')
  time.sleep(1)
  before = geo(n, 1)
  for wait in (0, .1, .2, .3, .4, .45, .5):
    n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{low["address"]}" }})')
    n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{top["address"]}" }})')
    time.sleep(wait)
    n.ctl('dispatch', 'hl.dsp.focus({ workspace = "2" })')
    time.sleep(1.2)
    assert geo(n, 1) == before, (f'gone to the other workspace {wait} s after focusing it', before, geo(n, 1))
    n.ctl('dispatch', 'hl.dsp.focus({ workspace = "1" })')
    time.sleep(.1 + wait)
    assert geo(n, 1) == before, ('and back', before, geo(n, 1))
  time.sleep(1.5)
  assert geo(n, 1) == before, (before, geo(n, 1))
  # One whose title bar is out of reach is still brought back.
  n.ctl('dispatch', f'hl.dsp.window.move({{ x = 10, y = -300, window = "address:{top["address"]}" }})')
  n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{low["address"]}" }})')
  n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{top["address"]}" }})')
  time.sleep(2.5)
  assert geo(n, 1)['top'][0][1] >= 0, geo(n, 1)
  print('PASS: nor does a window at the top move for the bar of the workspace gone to', flush=True)
print('ALL PASS', flush=True)
