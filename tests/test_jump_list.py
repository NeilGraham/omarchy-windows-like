"""Jump lists: a taskbar button's right-click menu starts with the files its
app opened lately (from recently-used.xbel), and a click on one opens it with
that app. Omarchy's real shell in a nested Hyprland with a scratch home, as
test_display_loss.py; gtk-launch is a stand-in that only says what it was asked.

Usage: python -I tests/test_jump_list.py [artifacts-dir]
"""
import json
import os
import resource
import shutil
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
sys.path.insert(0, str(HERE))
os.environ['OWL_HEADLESS'] = '1'  # an output hyprctl can remove
from nested import Nested  # noqa: E402

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-jump-list').resolve()
PANEL = 'omarchy-keyboard-panel'
real_home = Path(os.environ['HOME'])
home = artifacts / 'home'
shutil.rmtree(home, ignore_errors=True)
(home / '.config/omarchy/plugins').mkdir(parents=True)
(home / '.local/state/omarchy').mkdir(parents=True)
shutil.copy(real_home / '.config/omarchy/shell.json', home / '.config/omarchy/shell.json')
(home / '.config/omarchy/plugins/io.github.neilgraham.windows-like').symlink_to(REPO)
(home / '.local/state/omarchy/current').symlink_to(real_home / '.local/state/omarchy/current')
settings = home / '.config/omarchy-windows-like/settings.json'
settings.parent.mkdir(parents=True)
settings.write_text(json.dumps({'taskbar': {'style': 'classic', 'position': 'bottom', 'pinned': []}}))
stubs = artifacts / 'stubs'
shutil.rmtree(stubs, ignore_errors=True)
stubs.mkdir()
calls = artifacts / 'calls.txt'
(stubs / 'gtk-launch').write_text(f'#!/bin/sh\necho "gtk-launch $*" >> {calls}\n')
(stubs / 'gtk-launch').chmod(0o755)
# Runs what it is given here, never in the session the tests run from.
(stubs / 'uwsm-app').write_text('#!/bin/sh\n[ "$1" = -- ] && shift\nexec "$@"\n')
(stubs / 'uwsm-app').chmod(0o755)
for name in ('omarchy', 'hyprctl', 'gsettings'):
  (stubs / name).write_text('#!/bin/sh\nexit 0\n')
  (stubs / name).chmod(0o755)
subprocess.run([str(REPO / 'bin/omarchy-windows-like'), 'apply'], check=True,
               env=dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'), XDG_DATA_HOME=str(home / '.local/share'), XDG_STATE_HOME=str(home / '.local/state'), PATH=f'{stubs}:{os.environ["PATH"]}'))



data = home / '.local/share'
data.mkdir(parents=True, exist_ok=True)
(data / 'recently-used.xbel').write_text('''<?xml version="1.0" encoding="UTF-8"?>
<xbel version="1.0" xmlns:bookmark="http://www.freedesktop.org/standards/desktop-bookmarks">
  <bookmark href="file:///tmp/older%20notes.txt" modified="2026-12-01T10:00:00Z">
    <info><metadata owner="http://freedesktop.org"><bookmark:applications>
      <bookmark:application name="foot" exec="&apos;foot %f&apos;" modified="2026-12-01T10:00:00Z" count="1"/>
    </bookmark:applications></metadata></info>
  </bookmark>
  <bookmark href="file:///tmp/newest.log" modified="2026-12-09T10:00:00Z">
    <info><metadata owner="http://freedesktop.org"><bookmark:applications>
      <bookmark:application name="foot" exec="&apos;foot %f&apos;" modified="2026-12-09T10:00:00Z" count="1"/>
    </bookmark:applications></metadata></info>
  </bookmark>
</xbel>
''')


def bar_there():
  monitors = json.loads(n.ctl('monitors', '-j'))
  return any(m['reserved'] != [0, 0, 0, 0] for m in monitors)


def panel():
  for m in json.loads(n.ctl('layers', '-j')).values():
    for level in m['levels'].values():
      for s in level:
        if s['namespace'] == 'omarchy-keyboard-panel':
          return s
  return None


with Nested(artifacts) as n:
  shell_log = (artifacts / 'omarchy-shell.log').open('w')
  shell_env = dict(n.env, HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'), XDG_DATA_HOME=str(data),
                   XDG_STATE_HOME=str(home / '.local/state'), OMARCHY_PATH='/usr/share/omarchy', PATH=f'{stubs}:{n.env["PATH"]}')
  shell = subprocess.Popen(['quickshell', '-n', '-p', '/usr/share/omarchy/shell'], env=shell_env, stdout=shell_log, stderr=shell_log)
  n._clients.append(shell)
  end = time.time() + 20
  while not bar_there():
    assert time.time() < end and shell.poll() is None, 'the bar should be there'
    time.sleep(.1)
  time.sleep(2)
  n.open_window('jump', app_id='foot')
  time.sleep(1.5)
  # The app's button follows Start and the workspaces (as test_display_loss).
  n.pointer([f'move 108 {n.height - 12}', 'wait 250', 'rdown', 'wait 60', 'rup', 'wait 900'])
  p = panel()
  assert p, 'a right-click on the button opens its menu'
  n.capture('1-jump-list')
  # Its first row says Recent; the first file under it is the newest (where
  # the menu over the button puts it, on this 1280x800 screen).
  n.pointer([f'move 70 {n.height - 199}', 'wait 250', 'down', 'wait 60', 'up', 'wait 900'])
  n.capture('2-after-click')
  said = calls.read_text() if calls.exists() else ''
  assert 'gtk-launch foot /tmp/newest.log' in said, said
  print('PASS: the menu lists the files the app opened lately, newest first, and opens one with it', flush=True)
  shell.terminate()
  shell_log.close()
print('ALL PASS', flush=True)
