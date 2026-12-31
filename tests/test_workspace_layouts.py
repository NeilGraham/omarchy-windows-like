"""Windows as a fourth workspace layout: Super + L cycles Windows -> tiling ->
floating -> scrolling -> Windows on the focused workspace, Omarchy's real
workspace modes underneath; the bar is the taskbar on a Windows workspace and
Omarchy's bar (and dock) on the others, swapped as the layout or the focused
workspace changes, and how long that takes; floating windows come back where
they were after the workspace tiled; Super alone opens Start only on Windows.

Runs Omarchy's own shell in the nested Hyprland, with a scratch home holding
copies of the real shell.json and kept Omarchy bar.

Usage: python -I tests/test_workspace_layouts.py [artifacts-dir]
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-workspace-layouts').resolve()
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


timings = {'key': [], 'switch': []}
with Nested(artifacts, extra_config=CONFIG, extra_env={'HOME': str(home), 'XDG_STATE_HOME': str(state), 'PULSE_SERVER': 'none'}) as n:
  assert not n.ctl('configerrors').strip(), n.ctl('configerrors')
  log = (artifacts / 'omarchy-shell.log').open('w')
  shell = subprocess.Popen(['quickshell', '-n', '-p', '/usr/share/omarchy/shell'], env=dict(n.env, OMARCHY_PATH='/usr/share/omarchy'), stdout=log, stderr=log)
  n._clients.append(shell)
  start = time.time()
  while bar(n) is None:
    assert time.time() - start < 30 and shell.poll() is None, 'the shell should show a bar'
    time.sleep(.1)
  wait_look(n, 'windows', time.time(), 10)
  print('PASS: a workspace with the default layout shows the taskbar', flush=True)

  w = n.open_window(title='kept', app_id='kept')
  time.sleep(.5)
  n.ctl('dispatch', f'hl.dsp.window.move({{ x = 222, y = 211, window = "address:{w["address"]}" }})')
  time.sleep(.3)
  before = n.client(w['address'])
  assert before['floating'], 'a window on a Windows workspace floats'
  n.capture('1-windows')

  n.events.clear()
  told = []
  # Super + L: Windows -> tiling -> floating -> scrolling -> Windows.
  for want, want_look, name in (('dwindle', 'omarchy', 'tiling'), ('floating', 'omarchy', 'floating'), ('scrolling', 'omarchy', 'scrolling'), ('windows', 'windows', 'windows')):
    shown = look(n)
    t0 = time.time()
    press(n, 'Super_L', 'l')
    if shown != want_look:
      timings['key'].append(wait_look(n, want_look, t0))
    time.sleep(.6)
    told += n.custom('windows-like-layout:')
    assert layout(n) == want, (layout(n), want)
    assert look(n) == want_look, (name, look(n))
    n.capture(f'2-{name}')
  saved = (state / 'omarchy/workspace-layouts/1.lua')
  assert not saved.exists(), 'back on Omarchy\'s default mode, the workspace has no file of its own'
  # (Told again when a config reload starts it over: once each is what matters.)
  told = [t for i, t in enumerate(told) if i == 0 or t != told[i - 1]]
  assert told == ['windows-like-layout:omarchy', 'windows-like-layout:windows'], told
  print('PASS: Super + L cycles Windows, tiling, floating, scrolling and back, the bar following', flush=True)

  after = n.client(w['address'])
  assert after['floating'] and after['at'] == before['at'] and after['size'] == before['size'], (before['at'], before['size'], after['at'], after['size'])
  print('PASS: a floating window comes back where it was after the workspace tiled', flush=True)

  # Super + Alt + L goes back one.
  n.shortcut('Super_L', 'Alt_L', 'l')
  time.sleep(.6)
  assert layout(n) == 'scrolling', layout(n)
  n.shortcut('Super_L', 'l')
  time.sleep(.6)
  assert layout(n) == 'windows'
  print('PASS: Super + Alt + L cycles back', flush=True)

  # Workspace 2 tiles; going between the two swaps the bar.
  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "2" })')
  time.sleep(.6)
  n.shortcut('Super_L', 'l')
  wait_look(n, 'omarchy', time.time())
  time.sleep(.6)
  assert (state / 'omarchy/workspace-layouts/2.lua').read_text().strip() == 'o.workspace_mode({ workspace = "2", mode = "dwindle" })'
  for i in range(4):
    target, want = ('1', 'windows') if i % 2 == 0 else ('2', 'omarchy')
    t0 = time.time()
    n.ctl('dispatch', f'hl.dsp.focus({{ workspace = "{target}" }})')
    timings['switch'].append(wait_look(n, want, t0))
    time.sleep(.8)
  print('PASS: switching between a Windows and a tiling workspace swaps the bar', flush=True)

  # Super alone opens Start on Windows workspaces only.
  n.events.clear()
  n.shortcut('Super_L')
  time.sleep(.4)
  on_tiling = n.custom('windows-like-start')
  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "1" })')
  time.sleep(.6)
  n.shortcut('Super_L')
  time.sleep(.4)
  on_windows = n.custom('windows-like-start')
  assert on_tiling == [] and on_windows == ['windows-like-start'], (on_tiling, on_windows)
  print('PASS: Super alone opens Start on a Windows workspace only', flush=True)

  # The Omarchy bar came back as it was kept, and so did the dock and height.
  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "2" })')
  wait_look(n, 'omarchy', time.time())
  time.sleep(.8)
  config = json.loads((home / '.config/omarchy/shell.json').read_text())
  kept = json.loads((state / 'omarchy-windows-like/bar-backup.json').read_text())
  assert config['bar'] == kept, 'Omarchy\'s bar comes back as it was'
  assert config['dock']['visibility'].lower() != 'off'
  assert 'omarchy-windows-like taskbar' not in (home / '.config/omarchy/shell.toml').read_text() if (home / '.config/omarchy/shell.toml').exists() else True
  n.capture('3-omarchy')
  print('PASS: Omarchy\'s bar, dock and bar height come back', flush=True)
  assert shell.poll() is None, 'the shell is still there'

def summary(values):
  values = sorted(values)
  return f'median {values[len(values) // 2]:.0f} ms, worst {values[-1]:.0f} ms over {len(values)}'

print('bar swap after Super + L:', summary(timings['key']), flush=True)
print('bar swap after a workspace switch:', summary(timings['switch']), flush=True)
print('of which until shell.json is written (the rest is Omarchy\'s shell laying out the bar):', summary(written), flush=True)
print('ALL PASS', flush=True)
