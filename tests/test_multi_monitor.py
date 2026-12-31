"""Two screens side by side, with Omarchy's real shell, hypr/windows-like.lua
and the overlay: a taskbar on each; Super + Left snaps within the screen the
window is on; Alt + Tab offers the windows of both screens and goes across
to the other; and a screen unplugged and plugged back leaves its window
within reach, the other screen's workspaces alone, and both taskbars back.

Usage: python -I tests/test_multi_monitor.py [artifacts-dir]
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-multi-monitor').resolve()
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
hl.monitor({{ output = "OWL2", mode = "1280x800@60", position = "1280x0", scale = 1 }})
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



def bars():
  """The monitors with a taskbar: a bar layer, and room kept for it."""
  out = set()
  monitors = {m['name']: m for m in json.loads(n.ctl('monitors', '-j'))}
  for name, m in json.loads(n.ctl('layers', '-j')).items():
    if any(s['namespace'] == 'omarchy-bar' for level in m['levels'].values() for s in level) and monitors.get(name, {}).get('reserved', [0, 0, 0, 0]) != [0, 0, 0, 0]:
      out.add(name)
  return out


def wait(what, ok, timeout=20):
  end = time.time() + timeout
  while not ok():
    assert time.time() < end, what
    time.sleep(.1)


def keys(*lines):
  subprocess.run([str(n.scratch / 'keyboard')], input='\n'.join(lines) + '\n', text=True, env=n.env, check=True, timeout=20)


def active():
  return json.loads(n.ctl('activewindow', '-j')).get('address')


with Nested(artifacts, extra_config=CONFIG, extra_env={'HOME': str(home), 'XDG_STATE_HOME': str(state), 'PULSE_SERVER': 'none'}) as n:
  assert not n.ctl('configerrors').strip(), n.ctl('configerrors')
  n.ctl('output', 'create', 'headless', 'OWL2')
  time.sleep(1)
  n.ctl('eval', 'hl.monitor({ output = "OWL2", mode = "1280x800@60", position = "1280x0", scale = 1 })')
  time.sleep(1)
  log = (artifacts / 'omarchy-shell.log').open('w')
  shell = subprocess.Popen(['quickshell', '-n', '-p', '/usr/share/omarchy/shell'], env=dict(n.env, OMARCHY_PATH='/usr/share/omarchy'), stdout=log, stderr=log)
  n._clients.append(shell)
  wait('a taskbar on each screen', lambda: bars() == {'OWL', 'OWL2'}, 40)
  print('PASS: a taskbar on each screen', flush=True)

  n.ctl('dispatch', 'hl.dsp.focus({ monitor = "OWL" })')
  time.sleep(.3)
  a = n.open_window(title='one', app_id='one')
  n.ctl('dispatch', 'hl.dsp.focus({ monitor = "OWL2" })')
  time.sleep(.3)
  b = n.open_window(title='two', app_id='two')
  time.sleep(.5)
  ids = {m['name']: m['id'] for m in json.loads(n.ctl('monitors', '-j'))}
  assert n.client(b['address'])['monitor'] == ids['OWL2']
  second = next(m for m in json.loads(n.ctl('monitors', '-j')) if m['name'] == 'OWL2')
  keys('down Super_L', 'tap Left', 'up Super_L')
  time.sleep(1)
  c = n.client(b['address'])
  assert c['monitor'] == ids['OWL2'] and 1280 <= c['at'][0] < 1320 and 500 < c['size'][0] < 700, (c['at'], c['size'])
  assert c['at'][1] + c['size'][1] <= second['height'] - second['reserved'][3], 'clear of the taskbar'
  print('PASS: Super + Left snaps within the screen the window is on, clear of its taskbar', flush=True)

  keys('down Alt_L', 'tap Tab', 'up Alt_L')
  time.sleep(1)
  assert active() == a['address'], 'Alt + Tab goes across to the window on the other screen'
  keys('down Alt_L', 'tap Tab', 'up Alt_L')
  time.sleep(1)
  assert active() == b['address'], 'and back'
  print('PASS: Alt + Tab switches across screens', flush=True)
  n.capture('1-two-screens')

  n.ctl('output', 'remove', 'OWL2')
  time.sleep(2)
  c = n.client(b['address'])
  first = next(m for m in json.loads(n.ctl('monitors', '-j')) if m['name'] == 'OWL')
  assert c['monitor'] == ids['OWL'] or c['workspace']['name'].startswith('special'), c
  assert -20 <= c['at'][0] < first['width'] - 100 and 0 <= c['at'][1] < first['height'] - 100, ('within reach', c['at'])
  assert not (state / 'omarchy-windows-like/display-away.lua').exists(), 'one screen of two gone is no standby'
  print('PASS: its screen unplugged, a window comes over within reach', flush=True)
  n.ctl('output', 'create', 'headless', 'OWL2')
  time.sleep(1)
  n.ctl('eval', 'hl.monitor({ output = "OWL2", mode = "1280x800@60", position = "1280x0", scale = 1 })')
  wait('both taskbars back', lambda: bars() == {'OWL', 'OWL2'}, 30)
  assert n.client(a['address'])['workspace']['id'] == 1, n.client(a['address'])['workspace']
  assert shell.poll() is None
  print('PASS: plugged back, both taskbars are back and the first screen kept its workspace', flush=True)
print('ALL PASS', flush=True)
