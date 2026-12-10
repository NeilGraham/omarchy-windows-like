"""On a Windows workspace the pointer stays where it is, as on Windows: a
window opening, or focused by a key, doesn't carry it to its middle. On
Omarchy's looks the cursor settings are the user's own again.

Runs Omarchy's workspace modes in the nested Hyprland, no shell.

Usage: python -I tests/test_keep_pointer.py [artifacts-dir]
"""
import json
import os
import shutil
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
sys.path.insert(0, str(HERE))
os.environ['OWL_HEADLESS'] = '1'
from nested import Nested  # noqa: E402

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-keep-pointer').resolve()
home = artifacts / 'home'
shutil.rmtree(home, ignore_errors=True)
state = home / '.local/state'
(state / 'omarchy/workspace-layouts').mkdir(parents=True)
(state / 'omarchy-windows-like').mkdir(parents=True)
(state / 'omarchy/workspace-layouts/default.lua').write_text('o.workspace_mode({ default = "floating" })\n')
(state / 'omarchy/workspace-layouts/2.lua').write_text('o.workspace_mode({ workspace = "2", mode = "dwindle" })\n')
settings = home / '.config/omarchy-windows-like/settings.json'
settings.parent.mkdir(parents=True)
settings.write_text(json.dumps({'taskbar': {'pinned': []}, 'general': {'defaultLayout': 'windows'}}))

# Omarchy's own cursor settings (looknfeel.lua), which Omarchy's looks keep.
CONFIG = f'''
hl.config({{ cursor = {{ warp_on_change_workspace = 1 }} }})
package.path = "{state}/?.lua;/usr/share/omarchy/?.lua;" .. package.path
require("default.hypr.helpers")
require("default.hypr.workspace-layouts")
dofile("{REPO / 'hypr/windows-like.lua'}")
'''


def option(n, name):
  out = n.ctl('getoption', name)
  return out.split(':', 1)[1].split()[0] if ':' in out else out


def pointer(n):
  p = json.loads(n.ctl('cursorpos', '-j'))
  return p['x'], p['y']


with Nested(artifacts, extra_config=CONFIG, extra_env={'HOME': str(home), 'XDG_STATE_HOME': str(state)}) as n:
  assert not n.ctl('configerrors').strip(), n.ctl('configerrors')
  time.sleep(.5)
  n.pointer(['move 40 40', 'wait 100'])
  a = n.open_window(title='a', app_id='a')
  b = n.open_window(title='b', app_id='b')
  time.sleep(.4)
  assert pointer(n) == (40, 40), pointer(n)
  n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{a["address"]}" }})')
  time.sleep(.3)
  n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{b["address"]}" }})')
  time.sleep(.3)
  assert pointer(n) == (40, 40), pointer(n)
  assert option(n, 'cursor:no_warps') == 'true' and option(n, 'cursor:warp_on_change_workspace') == '0', \
    (option(n, 'cursor:no_warps'), option(n, 'cursor:warp_on_change_workspace'))
  print('PASS: on a Windows workspace the pointer stays put as windows open and are focused', flush=True)

  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "2" })')
  time.sleep(.6)
  assert option(n, 'cursor:no_warps') == 'false' and option(n, 'cursor:warp_on_change_workspace') == '1', \
    (option(n, 'cursor:no_warps'), option(n, 'cursor:warp_on_change_workspace'))
  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "1" })')
  time.sleep(.6)
  assert option(n, 'cursor:no_warps') == 'true' and option(n, 'cursor:warp_on_change_workspace') == '0'
  print('PASS: Omarchy\'s looks have the user\'s own cursor settings, and Windows its own again', flush=True)
print('ALL PASS', flush=True)
