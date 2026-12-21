"""Super + Shift + S on a Windows workspace: the bar, then Omasnap for real, on
scratch folders. The picture is in the screenshots folder and on the
clipboard, without the bar in it, and the notification opens it to draw on;
Escape and the keys again take nothing. On an Omarchy layout the key is still
Omarchy's.

Usage: python -I tests/test_snip.py [artifacts-dir]
"""
import json
import os
import shutil
import struct
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
sys.path.insert(0, str(HERE))
os.environ['OWL_HEADLESS'] = '1'
from nested import Nested  # noqa: E402

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-snip').resolve()
home = artifacts / 'home'
shutil.rmtree(home, ignore_errors=True)
state = home / '.local/state'
(state / 'omarchy/workspace-layouts').mkdir(parents=True)
(state / 'omarchy/workspace-layouts/default.lua').write_text('o.workspace_mode({ default = "floating" })\n')
(state / 'omarchy/workspace-layouts/3.lua').write_text('o.workspace_mode({ workspace = "3", mode = "dwindle" })\n')
settings = home / '.config/omarchy-windows-like/settings.json'
settings.parent.mkdir(parents=True)
settings.write_text(json.dumps({'general': {'defaultLayout': 'windows'}}))
shots = home / 'shots'
shots.mkdir()
stubs = artifacts / 'stubs'
shutil.rmtree(stubs, ignore_errors=True)
stubs.mkdir()
calls = artifacts / 'calls.txt'
calls.write_text('')
for name in ('omarchy-notification-send', 'omarchy-launch-webapp', 'omarchy-launch-or-focus-webapp', 'omarchy-launch-or-focus', 'uwsm-app', 'xdg-open'):
  (stubs / name).write_text(f'#!/bin/sh\necho "{name} $*" >> {calls}\n')
  (stubs / name).chmod(0o755)

CONFIG = f'''
package.path = "{state}/?.lua;/usr/share/omarchy/?.lua;" .. package.path
require("default.hypr.helpers")
require("default.hypr.workspace-layouts")
dofile("{REPO / 'hypr/windows-like.lua'}")
'''
ENV = {'HOME': str(home), 'XDG_STATE_HOME': str(state), 'XDG_CONFIG_HOME': str(home / '.config'), 'XDG_CACHE_HOME': str(home / '.cache'),
       'XDG_DATA_HOME': str(home / '.local/share'), 'XDG_PICTURES_DIR': str(home / 'Pictures'), 'OMARCHY_REGION_FILE': '/nonexistent',
       'OMARCHY_SCREENSHOT_DIR': str(shots), 'PATH': f'{stubs}:{os.environ["PATH"]}', 'PULSE_SERVER': 'none', 'QT_QPA_PLATFORM': 'wayland',
       'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/nonexistent'}


def size_of(png):
  return struct.unpack('>II', png[16:24])


with Nested(artifacts, extra_config=CONFIG, extra_env=ENV) as n:
  assert not n.ctl('configerrors').strip(), n.ctl('configerrors')
  n.start_shell(REPO / 'WindowsLike.qml')
  w = n.open_window(title='snap', app_id='snap')
  time.sleep(.5)

  def layers():
    return [s['namespace'] for m in json.loads(n.ctl('layers', '-j')).values() for level in m['levels'].values() for s in level]

  def keys():
    n.shortcut('Super_L', 'Shift_L', 's')
    time.sleep(.6)

  def bar():
    return 'windows-like-snip' in layers()

  def taken(before, what):
    """The new picture, once it is saved, copied and told of."""
    for _ in range(60):
      new = [p for p in shots.iterdir() if p not in before and p.suffix == '.png']
      if new and str(new[0]) in calls.read_text():
        break
      time.sleep(.1)
    else:
      n.capture('nothing-taken')
      raise AssertionError(f'{what}: no picture; layers {layers()}, calls {calls.read_text()}')
    time.sleep(.3)
    png = new[0].read_bytes()
    copied = subprocess.run(['wl-paste', '-t', 'image/png'], env=n.env, capture_output=True, timeout=5).stdout
    assert copied[:8] == png[:8] and size_of(copied) == size_of(png), f'{what}: not on the clipboard'
    said = [line for line in calls.read_text().splitlines() if str(new[0]) in line][-1]
    return png, said

  keys()
  assert bar(), layers()
  n.capture('bar')
  n.shortcut('Escape')
  time.sleep(.4)
  assert not bar()
  keys()
  keys()
  assert not bar() and not list(shots.iterdir())
  print('PASS: the keys open the bar; Escape, or the keys again, leave it', flush=True)

  before = set(shots.iterdir())
  keys()
  n.shortcut('f')
  png, said = taken(before, 'Full screen')
  assert size_of(png) == (1280, 800), size_of(png)
  (artifacts / 'full.png').write_bytes(png)
  assert '--exec' in said and 'omasnap' in said, said
  print('PASS: Full screen is saved and copied; the notification opens it in the editor:', said, flush=True)

  # Rectangle, by pointer: the bar's first, then a box.
  before = set(shots.iterdir())
  keys()
  n.pointer(['move 640 500', 'wait 100', 'down', 'wait 60', 'up', 'wait 1500'])
  n.drag((100, 100), (400, 300))
  png, _ = taken(before, 'Rectangle')
  assert abs(size_of(png)[0] - 300) <= 3 and abs(size_of(png)[1] - 200) <= 3, size_of(png)
  print('PASS: Rectangle takes the box drawn', flush=True)

  before = set(shots.iterdir())
  keys()
  n.shortcut('Right')
  n.shortcut('Return')
  time.sleep(1.5)
  at, size = n.client(w['address'])['at'], n.client(w['address'])['size']
  x, y = at[0] + 200, at[1] + 150
  n.pointer([f'move {x} {y}', 'wait 200', f'move {x + 5} {y}', 'wait 300', 'down', 'wait 60', 'up', 'wait 200'])
  png, _ = taken(before, 'Window')
  assert size[0] - 4 <= size_of(png)[0] < 1000 and size[1] - 4 <= size_of(png)[1] < 700, (size_of(png), size)
  print('PASS: Window takes the window clicked', flush=True)

  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "3" })')
  time.sleep(.5)
  calls.write_text('')
  keys()
  assert not bar() and 'maps.google.com' in calls.read_text(), (layers(), calls.read_text())
  print('PASS: on an Omarchy layout the key is still Omarchy\'s', flush=True)

  # What `omarchy-windows-like apply` makes of settings.json.
  (settings.parent / 'settings.lua').write_text('return { general = { defaultLayout = "windows" }, keys = { snip = false } }\n')
  n.ctl('reload')
  time.sleep(1)
  n.ctl('dispatch', 'hl.dsp.focus({ workspace = "1" })')
  time.sleep(.5)
  keys()
  assert not bar(), layers()
  print('PASS: keys.snip off: no bar', flush=True)
  print('ALL PASS', flush=True)
