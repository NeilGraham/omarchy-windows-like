"""A right-click in Start, in Omarchy's real shell inside a nested Hyprland: a
pinned app, a recommended one and a recommended file each open our own
right-click menu (ShellMenu.qml), nothing is started by it, and a click beside
it puts it away. Every program is a stand-in that only says it was started.

Usage: python -I tests/test_start_right_click.py [artifacts-dir]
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-start-right-click').resolve()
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
settings.write_text(json.dumps({'taskbar': {'style': 'windows11', 'position': 'bottom', 'pinned': []}, 'start': {'pinned': ['windows-like-settings', 'owl-one']}, 'desktop': {'enabled': False}}))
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
for app, name in (('owl-one', 'One'), ('owl-two', 'Two')):
  (apps / f'{app}.desktop').write_text(f'[Desktop Entry]\nType=Application\nName={name}\nExec=true\nCategories=Utility;\n')
(home / 'Documents').mkdir()
(home / 'Documents/plan.txt').write_text('plan')
now = time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())
(home / '.local/share/recently-used.xbel').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<xbel version="1.0" xmlns:bookmark="http://www.freedesktop.org/standards/desktop-bookmarks" xmlns:mime="http://www.freedesktop.org/standards/shared-mime-info">
<bookmark href="file://{home}/Documents/plan.txt" added="{now}" modified="{now}" visited="{now}"><info><metadata owner="http://freedesktop.org"><mime:mime-type type="text/plain"/><bookmark:applications><bookmark:application name="Plain" exec="&apos;plain %u&apos;" modified="{now}" count="1"/></bookmark:applications></metadata></info></bookmark>
</xbel>''')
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

  def right(x, y, name):
    calls.write_text('')
    n.pointer([f'move {x} {y - 3}', 'wait 80', f'move {x} {y}', 'wait 80', 'rdown', 'wait 50', 'rup', 'wait 500'])
    n.capture(name)

  def click(x, y):
    n.pointer([f'move {x} {y - 3}', 'wait 80', f'move {x} {y}', 'wait 80', 'down', 'wait 50', 'up', 'wait 500'])

  wait('the taskbar is there', lambda: json.loads(n.ctl('monitors', '-j'))[0]['reserved'] != [0, 0, 0, 0], 20)
  time.sleep(2)
  n.ctl('dispatch', 'hl.dsp.event("windows-like-start")')
  time.sleep(1.5)
  n.capture('start')
  right(425, 140, 'pinned')
  right(1100, 600, 'elsewhere')  # (puts that menu away; Start stays)
  assert panels() >= 1 and calls.read_text() == '', calls.read_text()
  print('PASS: a pinned app has a menu, and a click beside it only closes it', flush=True)

  right(380, 268, 'recommended-app')
  assert calls.read_text() == '', 'a right-click should start nothing'
  n.shortcut('Escape')
  time.sleep(.3)
  assert panels() >= 1, 'Escape closes the menu first'
  right(380, 268, 'recommended-app')
  n.shortcut('Down')
  n.shortcut('Down')
  n.shortcut('Return')
  wait('a recommended app: Pin to Start, with the keys', lambda: 'owl-two' in json.loads(settings.read_text())['start']['pinned'])

  time.sleep(.5)
  n.capture('after-pin')
  right(850, 268, 'recommended-file')
  assert calls.read_text() == '', f'a right-click on a file should not open it: {calls.read_text()}'
  print('PASS: a right-click on a recommended file opens a menu, not the file', flush=True)
  click(920, 325)
  wait('Open file location shows it in File Explorer', lambda: '--file-explorer' in calls.read_text() and 'plan.txt' in calls.read_text())

  # Opened again, and closed with a menu still open: the shell lives.
  shell = n._clients[0]
  for again in range(4):
    n.ctl('dispatch', 'hl.dsp.event("windows-like-start")')
    time.sleep(.8)
    right(380, 268, f'again-{again}')
    n.ctl('dispatch', 'hl.dsp.event("windows-like-start")')
    time.sleep(.6)
  assert shell.poll() is None, 'the shell crashed'
  print('PASS: Start opened and closed with a menu in it, again and again', flush=True)
  n.ctl('dispatch', 'hl.dsp.event("windows-like-start")')
  time.sleep(.8)
  right(347, 448, 'category-app')
  assert shell.poll() is None and calls.read_text() == ''
  print('ALL PASS', flush=True)
