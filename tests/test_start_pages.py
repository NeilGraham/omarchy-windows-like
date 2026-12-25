"""The original Start's pages of pins, in Omarchy's real shell inside a nested
Hyprland: a wheel's notch, a touchpad's swipe, the arrows and the dots each turn
the page, and opening Start again is back on the first. Every program is a
stand-in that only says it was started.

Usage: python -I tests/test_start_pages.py [artifacts-dir]
"""
import json
import os
import re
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-start-pages').resolve()
real_home = Path(os.environ['HOME'])
home = artifacts / 'home'
shutil.rmtree(home, ignore_errors=True)
(home / '.config/omarchy/plugins').mkdir(parents=True)
state = home / '.local/state'
(state / 'omarchy/workspace-layouts').mkdir(parents=True)
(state / 'omarchy/workspace-layouts/default.lua').write_text('o.workspace_mode({ default = "floating" })\n')
shutil.copy(real_home / '.config/omarchy/shell.json', home / '.config/omarchy/shell.json')
(home / '.config/omarchy/plugins/io.github.neilgraham.windows-like').symlink_to(REPO)
(state / 'omarchy/current').symlink_to(real_home / '.local/state/omarchy/current')
settings = home / '.config/omarchy-windows-like/settings.json'
settings.parent.mkdir(parents=True)
settings.write_text(json.dumps({'taskbar': {'style': 'windows11', 'position': 'bottom', 'pinned': []}, 'start': {'layout': 'original', 'pinned': [f'owl-{i}' for i in range(40)]}, 'desktop': {'enabled': False}}))
quiet, stubs, calls = artifacts / 'quiet', artifacts / 'stubs', artifacts / 'calls.txt'
for folder in (quiet, stubs):
  shutil.rmtree(folder, ignore_errors=True)
  folder.mkdir()
for name in ('omarchy', 'hyprctl', 'gsettings'):
  (quiet / name).write_text('#!/bin/sh\nexit 0\n')
  (quiet / name).chmod(0o755)
for name in ('xdg-open', 'uwsm-app', 'omarchy-system', 'systemctl', 'omarchy-launch-terminal', 'omarchy-launch-tui', 'omarchy-launch-files', 'omarchy-menu', 'uwsm',
             'loginctl', 'omarchy-system-lock'):
  (stubs / name).write_text(f'#!/bin/sh\necho "{name} $*" >> {calls}\n')
  (stubs / name).chmod(0o755)
apps = home / '.local/share/applications'
apps.mkdir(parents=True)
for i in range(40):
  (apps / f'owl-{i}.desktop').write_text(f'[Desktop Entry]\nType=Application\nName=Pin {i}\nExec=true\nCategories=Utility;\n')
(apps / 'windows-like-settings.desktop').write_text('[Desktop Entry]\nType=Application\nName=Settings\nExec=true\n')
subprocess.run([str(REPO / 'bin/omarchy-windows-like'), 'apply'], check=True,
               env=dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'), XDG_DATA_HOME=str(home / '.local/share'),
                        XDG_STATE_HOME=str(state), PATH=f'{quiet}:{os.environ["PATH"]}'))

CONFIG = f'''
package.path = "{state}/?.lua;/usr/share/omarchy/?.lua;" .. package.path
require("default.hypr.helpers")
require("default.hypr.workspace-layouts")
dofile("{REPO / 'hypr/windows-like.lua'}")
hl.config({{ animations = {{ enabled = true }} }})  -- the pages slide only with them on
'''
ENV = {'HOME': str(home), 'XDG_STATE_HOME': str(state), 'PATH': f'{stubs}:{os.environ["PATH"]}'}

with Nested(artifacts, extra_config=CONFIG, extra_env=ENV) as n:
  env = dict(n.env, OMARCHY_PATH='/usr/share/omarchy')
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_CACHE_HOME'):
    env.pop(name, None)
  shell_log = (artifacts / 'omarchy-shell.log').open('w')
  n._clients.append(subprocess.Popen(['quickshell', '-n', '-p', '/usr/share/omarchy/shell'], env=env, stdout=shell_log, stderr=shell_log))

  def wait(what, ok, timeout=5):
    end = time.time() + timeout
    while not ok():
      if time.time() > end:
        n.capture('failed')
        raise AssertionError(what, calls.read_text())
      time.sleep(.1)
    print('PASS:', what, flush=True)

  def panels():
    return sum(s['namespace'] == 'omarchy-keyboard-panel' for m in json.loads(n.ctl('layers', '-j')).values() for level in m['levels'].values() for s in level)


  def start():
    n.ctl('dispatch', 'hl.dsp.event("windows-like-start")')
    time.sleep(1.2)

  def first_pin():
    """Which pin is first on the page: a click on it starts it, and closes Start."""
    calls.write_text('')
    n.pointer(['move 385 227', 'wait 80', 'move 385 230', 'wait 80', 'down', 'wait 50', 'up', 'wait 600'])
    return calls.read_text()

  def turned(what, commands, pin):
    start()
    n.pointer(['move 640 250', 'wait 80', 'move 640 255', 'wait 150', *commands, 'wait 500'])
    n.capture(what.replace(' ', '-'))
    started = first_pin()
    assert re.search(rf'owl-{pin}\b', started), (what, pin, started)
    print('PASS:', what, flush=True)

  wait('the taskbar is there', lambda: json.loads(n.ctl('monitors', '-j'))[0]['reserved'] != [0, 0, 0, 0], 20)
  time.sleep(2)
  swipe = ['vscroll 4', 'wait 16'] * 20
  turned('Start opens on the first page', [], 0)
  turned('a notch turns a page', ['wheel 1'], 18)
  turned('two notches turn two', ['wheel 1', 'wait 60', 'wheel 1'], 36)
  turned('and back up', ['wheel 1', 'wait 60', 'wheel 1', 'wait 60', 'wheel -1'], 18)
  turned('a swipe turns one page', swipe, 18)
  turned('a second swipe turns another', [*swipe, 'wait 300', *swipe], 36)
  back = ['vscroll -4', 'wait 16'] * 6
  turned('turning back mid-swipe turns the page back', [*swipe, *back], 0)
  turned('and down again', [*swipe, *back, *swipe], 18)
  turned('a finger wavering does not', [*swipe, 'vscroll -4', 'wait 16', *swipe], 18)
  down, press = ['move 935 350', 'wait 80', 'move 935 353', 'wait 200'], ['down', 'wait 50', 'up', 'wait 400']
  turned('the down arrow turns a page', [*down, *press], 18)
  turned('a dot goes to its page', ['move 935 329', 'wait 80', 'move 935 331', 'wait 100', *press], 36)
  print('ALL PASS', flush=True)
