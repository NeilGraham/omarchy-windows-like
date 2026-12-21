"""On a Windows workspace the active window is the one in front: a window that
gets the keyboard without a click (a browser handed a link, Settings asked for
a page) comes over the others, not only into focus behind them. Under a
fullscreen window it stays where it is.

Runs Omarchy's workspace modes in the nested Hyprland, no shell.

Usage: python -I tests/test_active_in_front.py [artifacts-dir]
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-active-in-front').resolve()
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
hl.config({{ misc = {{ focus_on_activate = true }}, input = {{ follow_mouse = 2 }} }})
package.path = "{state}/?.lua;/usr/share/omarchy/?.lua;" .. package.path
require("default.hypr.helpers")
require("default.hypr.workspace-layouts")
dofile("{REPO / 'hypr/windows-like.lua'}")
'''


def front(n, name):
  """Whose color is where both windows are (clear of the pointer): 'red' or 'green'."""
  n.capture(name)
  r, g, _ = subprocess.run(['magick', str(artifacts / f'{name}.png'), '-crop', '1x1+760+520', '-depth', '8', 'rgb:-'],
                           capture_output=True, check=True).stdout[:3]
  return 'red' if r > g else 'green'


def focus(n, window):
  n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{window["address"]}" }})')
  time.sleep(.5)


with Nested(artifacts, extra_config=CONFIG, extra_env={'HOME': str(home), 'XDG_STATE_HOME': str(state)}) as n:
  assert not n.ctl('configerrors').strip(), n.ctl('configerrors')
  windows = {}
  for name, color in (('red', 'c00000'), ('green', '00c000')):
    windows[name] = n.open_window(title=name, app_id=name, extra=('-o', f'colors-dark.background={color}', '-o', f'colors-light.background={color}'))
    n.ctl('dispatch', f'hl.dsp.window.resize({{ x = 600, y = 400, relative = false, window = "address:{windows[name]["address"]}" }})')
    n.ctl('dispatch', f'hl.dsp.window.move({{ x = 340, y = 200, window = "address:{windows[name]["address"]}" }})')
    time.sleep(.4)
  assert front(n, '1-opened') == 'green'
  focus(n, windows['red'])
  assert front(n, '2-focused') == 'red', 'the window that got the keyboard should be in front'
  focus(n, windows['green'])
  assert front(n, '3-focused-back') == 'green'
  print('PASS: a window that gets the keyboard comes to the front', flush=True)
  print('ALL PASS', flush=True)
