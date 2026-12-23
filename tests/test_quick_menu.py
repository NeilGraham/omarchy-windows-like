"""Start's quick menu (Super + X, or a right-click on Start) in Omarchy's real
shell inside a nested Hyprland with a scratch home: it opens over Start, its
letters, arrows and mouse pick a line, and what isn't a command (Desktop,
Search, Taskbar options) works too. Every program is a stand-in that only says
it was started: nothing here can shut anything down.

Usage: python -I tests/test_quick_menu.py [artifacts-dir]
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-quick-menu').resolve()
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
settings.write_text(json.dumps({'taskbar': {'style': 'classic', 'position': 'bottom', 'pinned': []}, 'desktop': {'enabled': False}}))
quiet, stubs, calls = artifacts / 'quiet', artifacts / 'stubs', artifacts / 'calls.txt'
for folder in (quiet, stubs):
  shutil.rmtree(folder, ignore_errors=True)
  folder.mkdir()
for name in ('omarchy', 'hyprctl', 'gsettings'):
  (quiet / name).write_text('#!/bin/sh\nexit 0\n')
  (quiet / name).chmod(0o755)
for name in ('uwsm-app', 'omarchy-system', 'systemctl', 'omarchy-launch-terminal', 'omarchy-launch-tui', 'omarchy-launch-files', 'omarchy-menu', 'uwsm',
             'loginctl', 'omarchy-system-lock'):
  (stubs / name).write_text(f'#!/bin/sh\necho "{name} $*" >> {calls}\n')
  (stubs / name).chmod(0o755)
apps = home / '.local/share/applications'
apps.mkdir(parents=True)
(apps / 'windows-like-settings.desktop').write_text('[Desktop Entry]\nType=Application\nName=Settings\nExec=true\n')
subprocess.run([str(REPO / 'bin/omarchy-windows-like'), 'apply'], check=True,
               env=dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'), XDG_DATA_HOME=str(home / '.local/share'),
                        XDG_STATE_HOME=str(state), PATH=f'{quiet}:{os.environ["PATH"]}'))

CONFIG = f'''
package.path = "{state}/?.lua;/usr/share/omarchy/?.lua;" .. package.path
require("default.hypr.helpers")
require("default.hypr.workspace-layouts")
dofile("{REPO / 'hypr/windows-like.lua'}")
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

  def quick():
    calls.write_text('')
    n.shortcut('Super_L', 'x')
    time.sleep(.7)

  def said(line):
    return lambda: calls.read_text().splitlines() == [line]

  calls.write_text('')
  wait('the taskbar is there', lambda: json.loads(n.ctl('monitors', '-j'))[0]['reserved'] != [0, 0, 0, 0], 20)
  time.sleep(2)
  a = n.open_window(title='a', app_id='a')
  time.sleep(.5)

  quick()
  assert panels() >= 1
  n.capture('quick-menu')
  # First one that harms nothing: the stand-ins are what is started.
  n.shortcut('n')
  wait('N opens Settings', said('uwsm-app -- windows-like-settings'))
  assert Path(shutil.which('omarchy-system', path=env['PATH'])).parent == stubs and Path(shutil.which('systemctl', path=env['PATH'])).parent == stubs
  quick()
  n.shortcut('u')
  time.sleep(.3)
  n.capture('quick-shutdown')
  n.shortcut('u')
  wait('U, then U, shuts down', said('omarchy-system shutdown'))
  quick()
  for key in ('u', 'Down', 'Return'):
    n.shortcut(key)
  wait('so do the arrows and Enter: Sleep', said('systemctl suspend'))
  quick()
  for key in ('Down', 'Down', 'Return'):
    n.shortcut(key)
  wait('the second line is Power options', said('uwsm-app -- windows-like-settings --page system/power'))
  quick()
  n.shortcut('r')
  wait('R opens the Run box', said('uwsm-app -- windows-like-settings --run'))
  quick()
  n.shortcut('d')
  wait('D shows the desktop', lambda: n.client(a['address'])['workspace']['name'] == 'special:minimized')
  quick()
  for key in ('u', 'Escape', 'Escape'):
    n.shortcut(key)
  wait('Esc closes one, then the other', lambda: panels() == 0 and calls.read_text() == '')

  # By mouse: a right-click on Start, at the left of a classic taskbar.
  start = f'move 20 {n.height - 20}'
  n.pointer([f'move 26 {n.height - 24}', 'wait 60', start, 'wait 200', 'rdown', 'wait 50', 'rup', 'wait 900'])
  wait('a right-click on Start opens it', lambda: panels() >= 1)
  n.capture('quick-mouse')
  n.shortcut('a')
  time.sleep(1)
  n.capture('quick-taskbar-options')
  wait('Taskbar options opens the taskbar\'s menu', lambda: panels() >= 1)
  n.shortcut('Escape')
  n.pointer(['move 900 300', 'wait 60', 'down', 'wait 50', 'up', 'wait 500'])
  wait('which a click elsewhere closes', lambda: panels() == 0)
print('ALL PASS', flush=True)
