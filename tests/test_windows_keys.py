"""Windows' keys on a Windows workspace: Super + arrows snap (halves, quarters,
maximized and back, minimized, on to the screen beside), Super + Shift +
Left/Right move a window to the screen beside, Super + D shows the desktop
and the windows again, Super + M minimizes, Super + E opens File Explorer
(Files at This PC), Super + V the clipboard history, Super + N the notification centre, Super + R the Run box, Super + . the emojis, and Alt + Tab switches
windows: a quick one to the window before, held with a picture of each.

hypr/windows-like.lua with Omarchy's workspace modes and WindowsLike.qml in a
nested Hyprland with two screens side by side; programs started by keys are
stand-ins that only say they were.

Usage: python -I tests/test_windows_keys.py [artifacts-dir]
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-windows-keys').resolve()
home = artifacts / 'home'
shutil.rmtree(home, ignore_errors=True)
state = home / '.local/state'
(state / 'omarchy/workspace-layouts').mkdir(parents=True)
(state / 'omarchy-windows-like').mkdir(parents=True)
(state / 'omarchy/workspace-layouts/default.lua').write_text('o.workspace_mode({ default = "floating" })\n')
# Workspace 3 tiles: Omarchy's keys there.
(state / 'omarchy/workspace-layouts/3.lua').write_text('o.workspace_mode({ workspace = "3", mode = "dwindle" })\n')
(home / '.local/bin').mkdir(parents=True)
(home / '.local/bin/omarchy-windows-like').symlink_to(REPO / 'bin/omarchy-windows-like')
settings = home / '.config/omarchy-windows-like/settings.json'
settings.parent.mkdir(parents=True)
settings.write_text(json.dumps({'taskbar': {'pinned': []}, 'general': {'defaultLayout': 'windows'}}))
stubs = artifacts / 'stubs'
shutil.rmtree(stubs, ignore_errors=True)
stubs.mkdir()
calls = artifacts / 'calls.txt'
for name in ('folio', 'uwsm-app', 'omarchy-shell'):
  (stubs / name).write_text(f'#!/bin/sh\necho "{name} $*" >> {calls}\n')
  (stubs / name).chmod(0o755)

CONFIG = f'''
package.path = "{state}/?.lua;/usr/share/omarchy/?.lua;" .. package.path
require("default.hypr.helpers")
require("default.hypr.workspace-layouts")
dofile("{REPO / 'hypr/windows-like.lua'}")
-- nested.py floats every window; these two tile, as on Omarchy's tiling.
hl.window_rule({{ name = "owl-test-tiles", match = {{ class = "^(left|right)$" }}, float = false }})
'''
ENV = {'HOME': str(home), 'XDG_STATE_HOME': str(state), 'PATH': f'{stubs}:{os.environ["PATH"]}', 'PULSE_SERVER': 'none'}


def keys(n, *lines):
  subprocess.run([str(n.scratch / 'keyboard')], input='\n'.join(lines) + '\n', text=True, env=n.env, check=True, timeout=20)


def press(n, *combo, settle=.9):
  *mods, last = combo
  keys(n, *[f'down {m}' for m in mods], f'tap {last}', *[f'up {m}' for m in reversed(mods)])
  time.sleep(settle)


def geo(n, w):
  c = n.client(w['address'])
  return c['at'], c['size'], c['monitor'], c['workspace']['name']


def active(n):
  return json.loads(n.ctl('activewindow', '-j')).get('address')


def layers(n):
  return [s['namespace'] for m in json.loads(n.ctl('layers', '-j')).values() for level in m['levels'].values() for s in level]


with Nested(artifacts, extra_config=CONFIG, extra_env=ENV) as n:
  assert not n.ctl('configerrors').strip(), n.ctl('configerrors')
  # A second screen to the right.
  n.ctl('output', 'create', 'headless', 'OWL2')
  time.sleep(1)
  n.ctl('eval', 'hl.monitor({ output = "OWL2", mode = "1280x800@60", position = "1280x0", scale = 1 })')
  time.sleep(1)
  n.ctl('dispatch', 'hl.dsp.focus({ monitor = "OWL" })')
  time.sleep(.3)
  ids = {m['name']: m['id'] for m in json.loads(n.ctl('monitors', '-j'))}
  FIRST, SECOND = ids['OWL'], ids['OWL2']
  n.start_shell(REPO / 'WindowsLike.qml')
  n.ipc('assist', 'off')
  W, H = 1280, 800

  w = n.open_window(title='snap', app_id='snap')
  n.ctl('dispatch', f'hl.dsp.window.move({{ x = 300, y = 200, window = "address:{w["address"]}" }})')
  time.sleep(.5)
  free = geo(n, w)

  press(n, 'Super_L', 'Left')
  at, size, mon, _ = geo(n, w)
  assert at[0] < 40 and 0.4 * W < size[0] < 0.55 * W and size[1] > 0.85 * H, (at, size)
  left = (at, size)
  press(n, 'Super_L', 'Right')
  assert geo(n, w)[:2] == free[:2], (geo(n, w), free)
  print('PASS: Super + Left snaps to the left half; Right from there goes back to where it stood', flush=True)

  press(n, 'Super_L', 'Left')
  press(n, 'Super_L', 'Up')
  at, size, _, _ = geo(n, w)
  assert at[0] < 40 and size[1] < 0.55 * H and 0.4 * W < size[0] < 0.55 * W, (at, size)
  press(n, 'Super_L', 'Down')
  assert geo(n, w)[:2] == left, (geo(n, w), left)
  print('PASS: Super + Up takes a half to its top quarter, Down back to the half', flush=True)

  press(n, 'Super_L', 'Right')  # from the left half: back to where it stood
  press(n, 'Super_L', 'Up')
  at, size, _, _ = geo(n, w)
  assert size[0] > 0.9 * W and size[1] > 0.85 * H, (at, size)
  press(n, 'Super_L', 'Down')
  assert geo(n, w)[:2] == free[:2], (geo(n, w), free)
  print('PASS: Super + Up maximizes, Down restores', flush=True)

  press(n, 'Super_L', 'Right')
  press(n, 'Super_L', 'Right')
  at, size, mon, _ = geo(n, w)
  assert mon == SECOND and W <= at[0] < W + 40 and 0.4 * W < size[0] < 0.55 * W, (at, size, mon)
  print('PASS: Super + Right past the right half goes on to the left half of the screen beside', flush=True)

  press(n, 'Super_L', 'Shift_L', 'Left')
  at, size, mon, _ = geo(n, w)
  assert mon == FIRST and at[0] < 40 and 0.4 * W < size[0] < 0.55 * W, (at, size, mon)
  print('PASS: Super + Shift + Left moves it to the screen on the left, as the same half', flush=True)

  press(n, 'Super_L', 'Right')  # back to where it stood
  press(n, 'Super_L', 'Down')
  assert geo(n, w)[3] == 'special:minimized', geo(n, w)
  print('PASS: Super + Down minimizes a window that is neither snapped nor maximized', flush=True)

  a = n.open_window(title='a', app_id='a')
  b = n.open_window(title='b', app_id='b')
  time.sleep(.3)
  press(n, 'Super_L', 'm')
  assert geo(n, b)[3] == 'special:minimized', geo(n, b)
  assert 'omarchy-minimized-from-1' in n.client(b['address'])['tags']
  print('PASS: Super + M minimizes the focused window', flush=True)

  c = n.open_window(title='c', app_id='c')
  time.sleep(.3)
  press(n, 'Super_L', 'd')
  assert geo(n, a)[3] == 'special:minimized' and geo(n, c)[3] == 'special:minimized', (geo(n, a), geo(n, c))
  press(n, 'Super_L', 'd')
  assert geo(n, a)[3] == '1' and geo(n, c)[3] == '1' and active(n) == c['address'], (geo(n, a), geo(n, c))
  assert geo(n, b)[3] == 'special:minimized', 'a window minimized before stays minimized'
  print('PASS: Super + D shows the desktop, and the same windows again', flush=True)

  calls.write_text('')
  press(n, 'Super_L', 'e')
  press(n, 'Super_L', 'v')
  said = calls.read_text()
  # File Explorer when Settings' package is installed; otherwise Files (at This PC).
  assert ('uwsm-app -- windows-like-settings --file-explorer' in said
          if os.path.exists('/usr/share/applications/windows-like-file-explorer.desktop')
          else 'uwsm-app -- folio' in said), said
  assert 'omarchy-shell shell toggle omarchy.clipboard' in said, said
  print('PASS: Super + E opens File Explorer (or Files), Super + V the clipboard history', flush=True)

  press(n, 'Super_L', 'n')
  assert n.custom('windows-like-notifications'), n.events[-10:]
  print('PASS: Super + N asks for the notification centre', flush=True)
  calls.write_text('')
  press(n, 'Super_L', 'r')
  # (It comes with Settings.)
  if os.path.exists('/usr/share/applications/windows-like-settings.desktop'):
    assert calls.read_text() == 'uwsm-app -- windows-like-settings --run\n', calls.read_text()
    print('PASS: Super + R opens the Run box', flush=True)

  calls.write_text('')
  press(n, 'Super_L', 'period')
  assert calls.read_text() == 'omarchy-shell shell toggle omarchy.emojis\n', calls.read_text()
  print('PASS: Super + . opens the emojis', flush=True)

  # Alt + Tab. Used last: c, then a (b is minimized).
  n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{a["address"]}" }})')
  time.sleep(.2)
  n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{c["address"]}" }})')
  time.sleep(.3)
  keys(n, 'down Alt_L', 'tap Tab', 'up Alt_L')
  time.sleep(.8)
  assert active(n) == a['address'], 'a quick Alt + Tab goes back to the window before'
  assert 'windows-like-switcher' not in layers(n)
  print('PASS: a quick Alt + Tab goes to the window used before, showing nothing', flush=True)

  # Used last: a, c, b (minimized). Held: pictures; two Tabs: b, brought back.
  keys(n, 'down Alt_L', 'tap Tab', 'wait 500')
  time.sleep(.3)
  assert 'windows-like-switcher' in layers(n), layers(n)
  n.capture('1-switcher')
  keys(n, 'tap Tab', 'wait 200', 'up Alt_L')
  time.sleep(.8)
  names = {x['address']: t for x, t in ((w, 'snap'), (a, 'a'), (b, 'b'), (c, 'c'))}
  assert active(n) == b['address'] and geo(n, b)[3] == '1', (names.get(active(n)), geo(n, b))
  assert 'windows-like-switcher' not in layers(n)
  print('PASS: Alt held shows the windows; Tab picks the next; letting go goes to it, a minimized one brought back', flush=True)

  before = active(n)
  keys(n, 'down Alt_L', 'tap Tab', 'wait 500', 'tap Escape', 'wait 200', 'up Alt_L')
  time.sleep(.8)
  assert active(n) == before and 'windows-like-switcher' not in layers(n), (active(n), before)
  print('PASS: Escape leaves things as they were', flush=True)

  # On a tiling workspace the keys are Omarchy's: Super + arrows move focus
  # between tiles and Super + Shift + arrows swap them, nothing snaps; Super +
  # D minimizes nothing; Alt + Tab cycles focus, with no pictures.
  n.ctl('dispatch', 'hl.dsp.focus({ monitor = "OWL" })')
  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "3" })')
  time.sleep(.6)
  left = n.open_window(title='left', app_id='left')
  right = n.open_window(title='right', app_id='right')
  time.sleep(.6)
  tiles = {x['address']: (x['at'], x['size']) for x in (n.client(left['address']), n.client(right['address']))}
  assert not n.client(left['address'])['floating'] and n.client(left['address'])['at'][0] < n.client(right['address'])['at'][0]
  assert active(n) == right['address']
  press(n, 'Super_L', 'Left')
  assert active(n) == left['address'], 'Super + Left moves focus to the tile on the left'
  assert {x['address']: (x['at'], x['size']) for x in (n.client(left['address']), n.client(right['address']))} == tiles, 'and nothing snaps'
  press(n, 'Super_L', 'Shift_L', 'Right')
  assert n.client(left['address'])['at'][0] > n.client(right['address'])['at'][0], 'Super + Shift + Right swaps the tiles'
  press(n, 'Super_L', 'd')
  assert geo(n, left)[3] == '3' and geo(n, right)[3] == '3', 'Super + D minimizes nothing'
  # Super + X cuts there: the window is sent Ctrl + X. On Windows, the menu.
  got = n.scratch / 'got'
  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "3" })')
  n.open_window(title='keys', app_id='keys', command=('sh', '-c', f'stty raw -echo; cat > {got}'))
  before = len(n.custom('windows-like-quick'))
  press(n, 'Super_L', 'x')
  assert got.read_bytes() == b'\x18' and len(n.custom('windows-like-quick')) == before, got.read_bytes()
  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "1" })')
  time.sleep(.4)
  press(n, 'Super_L', 'x')
  assert len(n.custom('windows-like-quick')) == before + 1, 'Super + X asks for the quick menu'
  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "3" })')
  time.sleep(.4)
  print('PASS: Super + X is the quick menu on a Windows workspace, and cuts elsewhere', flush=True)
  calls.write_text('')
  press(n, 'Super_L', 'r')
  press(n, 'Super_L', 'period')
  assert calls.read_text() == '', 'Super + R and Super + . are left to the app'
  before = active(n)
  keys(n, 'down Alt_L', 'tap Tab', 'wait 400')
  time.sleep(.2)
  assert 'windows-like-switcher' not in layers(n), 'no pictures'
  keys(n, 'up Alt_L')
  time.sleep(.5)
  assert active(n) != before, 'Alt + Tab cycles focus'
  print('PASS: on a tiling workspace the keys are Omarchy\'s: focus and swap tiles, nothing snaps or hides', flush=True)
print('ALL PASS', flush=True)
