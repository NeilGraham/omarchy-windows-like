"""A display that goes and comes back (standby) leaves workspaces where they
were. Omarchy's per-monitor workspaces renumber the workspace shown while the
display is away (1 -> 11 on Hyprland's stand-in monitor) and, as Hyprland
parks the returning display on 1, bring it back as 2: its windows on a
number with a layout of its own (tiling here), and no workspace.active to say
so. The window must wake up on 1, and the bar be 1's.

Runs Omarchy's workspace modes and per-monitor workspaces in the nested
Hyprland, with a scratch state folder; no shell (the look is an event).

Usage: python -I tests/test_display_return_look.py [artifacts-dir]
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
os.environ['OWL_HEADLESS'] = '1'  # an output hyprctl can remove
from nested import Nested  # noqa: E402

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-display-return-look').resolve()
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

CONFIG = f'''
package.path = "{state}/?.lua;/usr/share/omarchy/?.lua;" .. package.path
require("default.hypr.helpers")
require("default.hypr.workspace-layouts")
require("default.hypr.monitor-workspaces")
dofile("{REPO / 'hypr/windows-like.lua'}")
'''


def active(n):
  return json.loads(n.ctl('activeworkspace', '-j'))['id']


with Nested(artifacts, extra_config=CONFIG, extra_env={'HOME': str(home), 'XDG_STATE_HOME': str(state)}) as n:
  assert not n.ctl('configerrors').strip(), n.ctl('configerrors')
  w = n.open_window(title='kept', app_id='kept')
  time.sleep(.5)
  assert active(n) == 1 and n.client(w['address'])['workspace']['id'] == 1
  # And one on workspace 3, which Omarchy takes away as 12.
  other = n.open_window(title='other', app_id='other')
  n.ctl('dispatch', f'hl.dsp.window.move({{ workspace = "3", follow = false, window = "address:{other["address"]}" }})')
  time.sleep(.5)
  for cycle in range(3):
    n.events.clear()
    n.ctl('output', 'remove', 'OWL')
    time.sleep(1)
    n.ctl('output', 'create', 'headless', 'OWL')
    time.sleep(2)
    landed = n.client(w['address'])['workspace']['id']
    told = n.custom('windows-like-layout:')
    print(f'cycle {cycle + 1}: the window is on workspace {landed} (focused {active(n)}), told {told}', flush=True)
    assert landed == 1, f'the window wakes up on workspace {landed}, not 1'
    assert n.client(other['address'])['workspace']['id'] == 3, n.client(other['address'])['workspace']
    assert active(n) == 1
    assert told and told[-1] == 'windows-like-layout:windows', f'workspace 1 wants the windows look, last told {told}'
    assert not (state / 'omarchy-windows-like/display-away.lua').exists(), 'the note is gone once used'
  print('PASS: after its display comes back, the window is on its own workspace, with its look', flush=True)
print('ALL PASS', flush=True)
