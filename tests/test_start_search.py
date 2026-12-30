"""Start's search with more found than there is room for: the list stops above
the footer and scrolls, and the arrows bring the one they are on into view. In
Omarchy's real shell inside a nested Hyprland, in each of the Starts. Every
program is a stand-in that only says it was started.

Usage: python -I tests/test_start_search.py [artifacts-dir]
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-start-search').resolve()
if len(sys.argv) < 3:
  sys.exit(any([subprocess.run([sys.executable, '-I', __file__, str(artifacts / style), style]).returncode for style in ('new', 'original', 'classic')]))
style = sys.argv[2]
artifacts.mkdir(parents=True, exist_ok=True)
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
settings.write_text(json.dumps({'taskbar': {'style': 'classic' if style == 'classic' else 'windows11', 'position': 'bottom', 'pinned': []}, 'start': {'layout': 'original' if style == 'original' else 'new', 'pinned': []}, 'desktop': {'enabled': False}}))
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
  (apps / f'owl-{i}.desktop').write_text(f'[Desktop Entry]\nType=Application\nName=Dozen {i:02}\nExec=true\nCategories=Utility;\n')
(apps / 'windows-like-settings.desktop').write_text('[Desktop Entry]\nType=Application\nName=Settings\nExec=true\n')
# Documents opened lately, whose names match too.
docs = [home / 'Documents' / f'Document {i}.txt' for i in range(4)]
docs[0].parent.mkdir()
for doc in docs:
  doc.write_text('x')
(home / '.local/share/recently-used.xbel').write_text('<?xml version="1.0"?>\n<xbel version="1.0">' + ''.join(
  f'<bookmark href="file://{str(doc).replace(" ", "%20")}" added="2026-12-0{i + 1}T10:00:00Z" modified="2026-12-0{i + 1}T10:00:00Z" visited="2026-12-0{i + 1}T10:00:00Z"><info/></bookmark>' for i, doc in enumerate(docs)) + '</xbel>')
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

  def panel():
    return next(s for m in json.loads(n.ctl('layers', '-j')).values() for level in m['levels'].values() for s in level if s['namespace'] == 'omarchy-keyboard-panel')

  def picture(name):
    n.capture(f'{name}')
    return artifacts / f'{name}.png'

  def differs(a, b, x, y, w, h):
    crop = lambda p: subprocess.check_output(['magick', str(p), '-crop', f'{w}x{h}+{x}+{y}', '-depth', '8', 'rgb:-'])
    return crop(a) != crop(b)

  wait('the taskbar is there', lambda: json.loads(n.ctl('monitors', '-j'))[0]['reserved'] != [0, 0, 0, 0], 20)
  time.sleep(2)
  n.pointer(['move 1270 400'])
  before = picture('before')
  start()
  empty = picture('open')
  n.key('d')
  time.sleep(1)
  found = picture('found')
  # The taskbar, and what is beside it, as before; the footer as without a search.
  bar = json.loads(n.ctl('monitors', '-j'))[0]['reserved'][3]
  assert not differs(empty, found, 0, n.height - bar, n.width - 260, bar), 'the results go over the taskbar'
  print('PASS: the results stay off the taskbar', flush=True)
  if style != 'classic':
    footer = (n.width // 2 - 250, n.height - bar - 48, 500, 30)
    assert not differs(empty, found, *footer), 'the results go over the footer'
    print('PASS: and off the footer', flush=True)
  # Up from the first is the last, a document, brought into view.
  n.shortcut('Up')
  time.sleep(.6)
  last = picture('last')
  assert differs(found, last, n.width // 4 if style != 'classic' else 60, 200, 300, 200), 'the list scrolls to the last'
  calls.write_text('')
  n.shortcut('Return')
  wait('the arrows reach the last one, and Enter opens it', lambda: 'Document' in calls.read_text())
  # A setting by its name, over the Settings app whose keywords have it.
  start()
  n.key('display')
  time.sleep(.6)
  n.capture('display')
  calls.write_text('')
  n.shortcut('Return')
  wait('"display" and Enter opens Display settings', lambda: '--page display ' in calls.read_text())
  start()
  n.key('dozen 07')
  time.sleep(.6)
  calls.write_text('')
  n.shortcut('Return')
  wait('an app by its name is still first', lambda: 'owl-7' in calls.read_text())
  # The wheel scrolls it; typing on starts at the top.
  start()
  n.key('d')
  time.sleep(.6)
  x = 200 if style == 'classic' else n.width // 2
  n.pointer([f'move {x} 400', 'wait 80', f'move {x} 404', 'wait 100', 'wheel 3', 'wait 500'])
  scrolled = picture('wheel')
  assert differs(found, scrolled, x - 150, 200, 120, 200), 'the wheel scrolls the list'
  print('PASS: the wheel scrolls it', flush=True)
  print('ALL PASS', style, flush=True)
