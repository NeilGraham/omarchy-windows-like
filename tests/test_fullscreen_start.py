"""Start and the taskbar over a fullscreen window, in Omarchy's real shell inside
a nested Hyprland with a scratch home (as preview_shell.py): Start brings the
taskbar up, one click on it brings an app over the fullscreen window, which
stays fullscreen, and going back to that covers the app again.

Usage: python -I tests/test_fullscreen_start.py native/drag-events/drag-events.so [artifacts-dir]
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
from nested import Nested  # noqa: E402

plugin = Path(sys.argv[1]).resolve()
artifacts = Path(sys.argv[2] if len(sys.argv) > 2 else '/tmp/owl-fullscreen-start').resolve()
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
# Nothing pinned: the buttons are the two windows, beside Start.
settings.write_text(json.dumps({'taskbar': {'style': 'classic', 'position': 'bottom', 'pinned': []}}))
stubs = artifacts / 'stubs'
shutil.rmtree(stubs, ignore_errors=True)
stubs.mkdir()
for name in ('omarchy', 'hyprctl', 'gsettings'):
  (stubs / name).write_text('#!/bin/sh\nexit 0\n')
  (stubs / name).chmod(0o755)
subprocess.run([str(REPO / 'bin/omarchy-windows-like'), 'apply'], check=True,
               env=dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'), XDG_DATA_HOME=str(home / '.local/share'), XDG_STATE_HOME=str(home / '.local/state'), PATH=f'{stubs}:{os.environ["PATH"]}'))

extra = f'''
hl.config({{ misc = {{ on_focus_under_fullscreen = 1, focus_on_activate = true }}, input = {{ follow_mouse = 2 }} }})
o = {{ bind = function(k, d, a, opts) hl.bind(k, a, opts or {{ description = d }}) end, window = function() end }}
o.rebind = o.bind
dofile("{REPO / 'hypr/windows-like.lua'}")
hl.config({{ input = {{ follow_mouse = 2 }} }})
'''


def wait(what, ok, timeout=4):
  end = time.time() + timeout
  while not ok():
    if time.time() > end:
      n.capture('failed')
      raise AssertionError(what, [(c['title'], c['focusHistoryID'], c['fullscreen'], c['allowedOverFullscreen'], c['workspace']['name']) for c in n.clients()], bar_layer())
    time.sleep(.1)
  print('ok:', what, flush=True)


def bar_layer():
  """The layer the bar is on: 2 is top, under a fullscreen window; 3 is overlay."""
  for monitor in json.loads(n.ctl('layers', '-j')).values():
    for level, surfaces in monitor['levels'].items():
      if any(s['namespace'] == 'omarchy-bar' for s in surfaces):
        return int(level)


def x11_display():
  """The nested session's own Xwayland, as a program it starts sees it."""
  out = n.scratch / 'display'
  n.ctl('dispatch', f'hl.dsp.exec_cmd("echo $DISPLAY > {out}")')
  for _ in range(50):
    if out.exists() and out.read_text().strip():
      break
    time.sleep(.1)
  display = out.read_text().strip()
  assert display and display != os.environ.get('DISPLAY'), display
  return display


def bar_seen():
  """Whether the taskbar is on screen: the game is one flat color under it."""
  shot = subprocess.run(['grim', '-g', f'0,{n.height - 40} {n.width}x40', '-t', 'ppm', '-'], env=n.env, capture_output=True, check=True).stdout
  pixels = shot[-n.width * 40 * 3:]
  return len({pixels[i:i + 3] for i in range(0, len(pixels), 3)}) > 20


def click(x, y):
  n.pointer([f'move {x} {y}', 'wait 250', 'down', 'wait 60', 'up', 'wait 400'])


def active():
  return json.loads(n.ctl('activewindow', '-j')).get('title')


# Workspaces Windows-like (floating to Omarchy, the default layout), so Super
# opens Start.
state = artifacts / 'state'
(state / 'omarchy/workspace-layouts').mkdir(parents=True, exist_ok=True)
(state / 'omarchy/workspace-layouts/default.lua').write_text('o.workspace_mode({ default = "floating" })\n')
with Nested(artifacts, extra_config=extra, extra_env={'OMARCHY_WINDOWS_LIKE_NATIVE': str(plugin), 'OMARCHY_WINDOWS_LIKE_SETTINGS': str(artifacts / 'none.lua'),
                                                      'XDG_STATE_HOME': str(state)}) as n:
  shell_log = (artifacts / 'omarchy-shell.log').open('w')
  shell = subprocess.Popen(['quickshell', '-n', '-p', '/usr/share/omarchy/shell'], env=dict(n.env, HOME=str(home), OMARCHY_PATH='/usr/share/omarchy'),
                           stdout=shell_log, stderr=shell_log)
  n._clients.append(shell)
  wait('the bar is there', lambda: json.loads(n.ctl('monitors', '-j'))[0]['reserved'] != [0, 0, 0, 0], 20)
  time.sleep(2)
  # As apps that come with Omarchy, so each window has its own button, in this order.
  other = n.open_window('other', app_id='chromium')
  app = n.open_window('app', app_id='omacalc')
  subprocess.run(['cc', str(HERE / 'x11_game.c'), '-lX11', '-o', str(n.scratch / 'x11-game')], check=True)
  n._clients.append(subprocess.Popen([str(n.scratch / 'x11-game')], env=dict(n.env, DISPLAY=x11_display()), stdout=n.log, stderr=n.log))
  wait('the game is there', lambda: any(c['title'] == 'game' for c in n.clients()))
  game = next(c for c in n.clients() if c['title'] == 'game')
  sel = {w['title']: "window = 'address:%s'" % w['address'] for w in (other, app, game)}
  n.ctl('dispatch', 'hl.dsp.window.fullscreen({ mode = "fullscreen", action = "set", %s })' % sel['game'])
  wait('and fullscreen', lambda: n.client(game['address'])['fullscreen'] == 2)
  over = lambda w: n.client(w['address'])['allowedOverFullscreen']
  covering = lambda: n.client(game['address'])['fullscreen'] == 2
  start = lambda: n.shortcut('Super_L')
  time.sleep(1)
  n.capture('1-game')
  assert bar_layer() == 2 and not bar_seen(), bar_layer()

  start()
  wait('Start brings the taskbar over the fullscreen window', lambda: bar_layer() == 3 and bar_seen())
  time.sleep(.6)
  n.capture('2-start')
  start()
  wait('closing Start puts it away', lambda: bar_layer() == 2 and not bar_seen())
  wait('the game has the keyboard', lambda: active() == 'game')

  bar_y = n.height - 12
  start()
  time.sleep(.6)
  click(600, bar_y)
  wait('a click on the empty taskbar closes Start', lambda: bar_layer() == 2 and not bar_seen())
  # After Start and the desktops, a button every 42.
  BUTTON = {'other': 108, 'app': 150, 'game': 192}
  start()
  time.sleep(.6)
  click(BUTTON['app'], bar_y)
  wait('one click on the taskbar brings the app forward', lambda: active() == 'app' and over(app))
  assert covering() and not over(other)
  time.sleep(.6)
  n.capture('3-app')
  assert active() == 'app', 'the game asking for the keyboard gets nothing'
  assert bar_layer() == 3 and bar_seen(), 'the taskbar stays while the app is in front'
  click(BUTTON['other'], bar_y)
  wait('and another, without Start', lambda: active() == 'other' and over(other) and over(app))

  click(60, 60)
  wait('a click on the game covers both', lambda: active() == 'game' and not over(app) and not over(other))
  wait('and puts the taskbar away', lambda: bar_layer() == 2 and not bar_seen())
  n.capture('4-game')
  order = [c['title'] for c in n.clients()]
  assert order.index('app') < order.index('other'), order

  n.ctl('dispatch', 'hl.dsp.window.move({ workspace = "special:minimized", follow = false, %s })' % sel['app'])
  start()
  time.sleep(.6)
  click(BUTTON['app'], bar_y)
  wait('a minimized app comes back over the game', lambda: active() == 'app' and over(app) and covering())
  start()
  time.sleep(.6)
  click(BUTTON['game'], bar_y)
  wait("the game's button brings it back", lambda: active() == 'game' and not over(app) and covering())
  wait('and puts the taskbar away again', lambda: bar_layer() == 2 and not bar_seen())
  start()
  time.sleep(.6)
  click(BUTTON['game'], bar_y)
  wait("from Start over the game, its button goes back to it", lambda: active() == 'game' and covering())

  new = n.open_window('new', app_id='owl-new')
  wait('a window that opens is in front, with the taskbar', lambda: active() == 'new' and over(new) and covering() and bar_layer() == 3)
  n.capture('5-new')
  n.ctl('dispatch', 'hl.dsp.window.close({ window = "address:%s" })' % new['address'])
  wait('closing it goes back to the game', lambda: active() == 'game' and bar_layer() == 2 and not bar_seen())
  n.ctl('dispatch', 'hl.dsp.window.fullscreen({ mode = "fullscreen", action = "unset", %s })' % sel['game'])
  wait('out of fullscreen, the taskbar is there', lambda: bar_layer() == 2 and bar_seen())
  shell.terminate()
  shell_log.close()
print('all passed', flush=True)
