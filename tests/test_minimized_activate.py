"""A minimized window that asks for the keyboard (a chat app with a message, a
browser handed a link) on a Windows workspace comes back to it, in front, as
a window that comes forward on Windows. Hyprland would show the whole of
special:minimized over the workspace, dimmed behind, and no other window
could be had until it was closed.

Runs Omarchy's workspace modes in the nested Hyprland, no shell.

Usage: python -I tests/test_minimized_activate.py [artifacts-dir]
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-minimized-activate').resolve()
home = artifacts / 'home'
shutil.rmtree(home, ignore_errors=True)
state = home / '.local/state'
(state / 'omarchy/workspace-layouts').mkdir(parents=True)
(state / 'omarchy-windows-like').mkdir(parents=True)
(state / 'omarchy/workspace-layouts/default.lua').write_text('o.workspace_mode({ default = "floating" })\n')
settings = home / '.config/omarchy-windows-like/settings.json'
settings.parent.mkdir(parents=True)
settings.write_text(json.dumps({'taskbar': {'pinned': []}, 'general': {'defaultLayout': 'windows'}}))

CONFIG = f'''
hl.config({{ misc = {{ focus_on_activate = true }}, decoration = {{ dim_special = 0.6 }} }})
package.path = "{state}/?.lua;/usr/share/omarchy/?.lua;" .. package.path
require("default.hypr.helpers")
require("default.hypr.workspace-layouts")
dofile("{REPO / 'hypr/windows-like.lua'}")
'''


def special(n):
  return json.loads(n.ctl('monitors', '-j'))[0]['specialWorkspace']['name']


def active(n):
  return json.loads(n.ctl('activewindow', '-j')).get('address')


with Nested(artifacts, extra_config=CONFIG, extra_env={'HOME': str(home), 'XDG_STATE_HOME': str(state)}) as n:
  assert not n.ctl('configerrors').strip(), n.ctl('configerrors')
  a = n.open_window(title='a', app_id='a')
  b = n.open_window(title='b', app_id='b')
  time.sleep(.4)
  subprocess.run([str(REPO / 'bin/omarchy-windows-like'), 'minimize', b['address']], env=n.env, check=True)
  time.sleep(.4)
  assert n.client(b['address'])['workspace']['name'] == 'special:minimized'
  assert special(n) == '', special(n)

  # What Hyprland does for a window asking to be activated (focus_on_activate).
  n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{b["address"]}" }})')
  time.sleep(.6)
  n.capture('1-after-activate')
  assert special(n) == '', f'special:minimized is shown over the workspace ({special(n)})'
  assert n.client(b['address'])['workspace']['id'] == 1, n.client(b['address'])['workspace']
  assert active(n) == b['address']
  print('PASS: a minimized window asking for the keyboard comes back to the workspace, in front', flush=True)

  n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{a["address"]}" }})')
  time.sleep(.3)
  assert active(n) == a['address'] and special(n) == ''
  print('PASS: and any other window can be had after', flush=True)
print('ALL PASS', flush=True)
