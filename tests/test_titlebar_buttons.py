"""Omarchy's title bar buttons on a Windows workspace: no tile button (it
would hand the window to the tiling layout, where nothing brings it back),
and a minimize that works though Omarchy's dock is off, which its own doesn't
since Omarchy 4.6. On Omarchy's floating, its buttons as it made them. Both
after a config reload too, which has Omarchy add its buttons afresh.

Runs Omarchy's workspace modes (and so its titlebars plugin) in the nested
Hyprland with a fresh build of the native plugin; no shell.

Usage: python -I tests/test_titlebar_buttons.py [artifacts-dir]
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-titlebar-buttons').resolve()
home = artifacts / 'home'
shutil.rmtree(home, ignore_errors=True)
state = home / '.local/state'
(state / 'omarchy/workspace-layouts').mkdir(parents=True)
(state / 'omarchy-windows-like').mkdir(parents=True)
(state / 'omarchy/workspace-layouts/default.lua').write_text('o.workspace_mode({ default = "floating" })\n')
# Workspace 2: Omarchy's own floating, not Windows.
(state / 'omarchy-windows-like/workspace-layouts.lua').write_text('return {\n  ["2"] = "floating",\n}\n')
(home / '.local/bin').mkdir(parents=True)
(home / '.local/bin/omarchy-windows-like').symlink_to(REPO / 'bin/omarchy-windows-like')
settings = home / '.config/omarchy-windows-like/settings.json'
settings.parent.mkdir(parents=True)
settings.write_text(json.dumps({'taskbar': {'pinned': []}, 'general': {'defaultLayout': 'windows'}}))

CONFIG = f'''
package.path = "{state}/?.lua;/usr/share/omarchy/?.lua;" .. package.path
require("default.hypr.helpers")
require("default.hypr.workspace-layouts")
dofile("{REPO / 'hypr/windows-like.lua'}")
'''
native = REPO / 'native/drag-events/drag-events.so'


def buttons(n):
  return json.loads(n.ctl('windowslike-titlebar'))


def shapes(n):
  return [b['shape'] for b in buttons(n)]


def click_button(n, w, index):
  """Presses the index-th button from the right of a window's title bar."""
  c = n.client(w['address'])
  top = json.loads(n.ctl('windowslike-frames'))[c['address']]
  sizes = [b['size'] for b in buttons(n)]
  pad, gap = 10, 8  # Omarchy's bar_padding and bar_button_padding
  right = c['at'][0] + c['size'][0]
  x = right - pad - sum(s + gap for s in sizes[:index]) - sizes[index] / 2
  y = c['at'][1] - top / 2  # the title bar sits above the content hyprctl reports
  n.pointer([f'move {round(x)} {round(y)}', 'wait 150', 'down', 'wait 60', 'up', 'wait 600'])


def focus(n, ws):
  n.ctl('dispatch', f'hl.dsp.focus({{ workspace = "{ws}" }})')
  time.sleep(.6)


env = {'HOME': str(home), 'XDG_STATE_HOME': str(state), 'OMARCHY_WINDOWS_LIKE_NATIVE': str(native), 'PULSE_SERVER': 'none'}
with Nested(artifacts, extra_config=CONFIG, extra_env=env) as n:
  assert not n.ctl('configerrors').strip(), n.ctl('configerrors')
  time.sleep(.5)
  omarchy = buttons(n)
  assert omarchy is not None, 'the titlebars plugin and its buttons are there'

  for round_ in ('', ' after a config reload'):
    focus(n, '2')
    assert shapes(n) == ['close', 'tile', 'maximize', 'minimize'], shapes(n)
    assert 'omarchy-hyprland-window-minimize' in buttons(n)[3]['cmd'], buttons(n)[3]
    focus(n, '1')
    assert shapes(n) == ['close', 'maximize', 'minimize'], shapes(n)
    assert buttons(n)[2]['cmd'].endswith("/.local/bin/omarchy-windows-like' minimize %WINDOW%"), buttons(n)[2]
    print(f'PASS: no tile button and our minimize on Windows, Omarchy\'s on its floating{round_}', flush=True)
    if not round_:
      n.ctl('reload')
      time.sleep(1.5)

  w = n.open_window(title='kept', app_id='kept')
  time.sleep(.5)
  assert n.client(w['address'])['workspace']['id'] == 1
  n.capture('1-windows-titlebar')
  click_button(n, w, 2)
  c = n.client(w['address'])
  assert c['workspace']['name'] == 'special:minimized', c['workspace']
  assert 'omarchy-minimized-from-1' in c['tags'], c['tags']
  print('PASS: minimize on a Windows workspace minimizes, to come back to workspace 1', flush=True)

  # Omarchy's floating keeps its own buttons, its minimize included (which,
  # with no dock here, does nothing: as Omarchy has it).
  n.ctl('dispatch', f'hl.dsp.window.move({{ workspace = "2", window = "address:{w["address"]}" }})')
  time.sleep(.8)
  assert shapes(n) == ['close', 'tile', 'maximize', 'minimize'], shapes(n)
  n.capture('2-omarchy-titlebar')
print('ALL PASS', flush=True)
