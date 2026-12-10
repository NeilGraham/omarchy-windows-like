"""Alt + Enter: on a Windows workspace the focused window goes full screen
(borderless, over the bars) and back; on Omarchy's looks the key is the
app's, and nothing happens to the window.

Runs Omarchy's workspace modes in the nested Hyprland, no shell.

Usage: python -I tests/test_alt_enter.py [artifacts-dir]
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-alt-enter').resolve()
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
dofile("{REPO / 'hypr/windows-like.lua'}")
'''


def fullscreen(n, w):
  return n.client(w['address'])['fullscreen']


with Nested(artifacts, extra_config=CONFIG, extra_env={'HOME': str(home), 'XDG_STATE_HOME': str(state)}) as n:
  assert not n.ctl('configerrors').strip(), n.ctl('configerrors')
  w = n.open_window(title='kept', app_id='kept')
  time.sleep(.5)
  assert fullscreen(n, w) == 0
  n.shortcut('Alt_L', 'Return')
  time.sleep(.4)
  assert fullscreen(n, w) == 2, n.client(w['address'])
  n.capture('1-full-screen')
  n.shortcut('Alt_L', 'Return')
  time.sleep(.4)
  assert fullscreen(n, w) == 0, n.client(w['address'])
  print('PASS: Alt + Enter on a Windows workspace: full screen, and back', flush=True)

  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "2" })')
  time.sleep(.5)
  t = n.open_window(title='tiled', app_id='tiled')
  time.sleep(.5)
  n.shortcut('Alt_L', 'Return')
  time.sleep(.4)
  assert fullscreen(n, t) == 0, n.client(t['address'])
  print('PASS: on a tiling workspace the key is the app\'s', flush=True)
print('ALL PASS', flush=True)
