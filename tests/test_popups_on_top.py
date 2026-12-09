"""A window's popups show above the windows in front of it: hover text of a
title in a browser beside the focused window comes out over the focused one,
as on Windows, not behind it.

Usage: python -I tests/test_popups_on_top.py native/drag-events/drag-events.so [artifacts-dir]
Needs google-chrome (or chromium) for its tooltips, which are xdg popups.
"""
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from nested import Nested, TITLEBARS  # noqa: E402

plugin = Path(sys.argv[1]).resolve()
artifacts = Path(sys.argv[2] if len(sys.argv) > 2 else '/tmp/owl-test-popups-on-top')
browser = shutil.which('google-chrome-stable') or shutil.which('chromium')
if not browser:
  sys.exit('needs google-chrome or chromium')

# A title cut off at the window's right edge, with a long hover text.
PAGE = ('<title>owl popup test</title><body style="margin:0;background:#fff">'
        '<div title="' + 'A long title that runs well past the edge of this window ' * 2 + '"'
        ' style="position:absolute;right:0;top:100px;width:120px;height:40px;background:#c00"></div></body>')
Y, W, H, GAP = 80, 560, 400, 20


def place(n, window, x):
  addr = window['address']
  n.ctl('dispatch', f'hl.dsp.window.resize({{ x = {W}, y = {H}, relative = false, window = "address:{addr}" }})')
  n.ctl('dispatch', f'hl.dsp.window.move({{ x = {x}, y = {Y}, window = "address:{addr}" }})')
  time.sleep(.3)
  return n.client(addr)


def pixels(n, name, box):
  n.capture(name)
  x, y, w, h = box
  out = subprocess.run(['magick', str(artifacts / f'{name}.png'), '-crop', f'{w}x{h}+{x}+{y}', '-depth', '8', 'rgb:-'],
                       capture_output=True, check=True).stdout
  return out


# Omarchy's: the pointer gives windows it rests on pointer focus, the keyboard
# stays where it was clicked.
CONFIG = 'hl.config({ input = { follow_mouse = 2, float_switch_override_focus = 1 } })\n'

with Nested(artifacts, extra_config=CONFIG + f'hl.plugin.load("{TITLEBARS}")\n', extra_env={'PULSE_SERVER': 'none'}) as n:
  n.load_plugin(plugin)

  before = {c['address'] for c in n.clients()}
  profile = n.scratch / 'chrome'
  (n.scratch / 'page.html').write_text(PAGE)
  chrome = subprocess.Popen([browser, f'--user-data-dir={profile}', '--no-first-run', '--no-default-browser-check', '--ozone-platform=wayland',
                             '--password-store=basic', f'--app=file://{n.scratch / "page.html"}'],
                            env=dict(n.env, WAYLAND_DEBUG='1'), stdout=subprocess.DEVNULL, stderr=(artifacts / 'chrome.log').open('w'))
  n._clients.append(chrome)
  page = None
  for _ in range(150):
    new = [c for c in n.clients() if c['address'] not in before and 'owl popup test' in c['title']]
    if new:
      page = new[0]
      break
    time.sleep(.1)
  assert page, 'the browser did not open'
  time.sleep(2)
  # Chrome may open a window of its own besides (a sign-in page): close it.
  for c in n.clients():
    if c['address'] not in before and c['address'] != page['address']:
      n.ctl('dispatch', f'hl.dsp.window.close({{ window = "address:{c["address"]}" }})')
  time.sleep(.5)
  page = place(n, page, 20)
  # The window in front is another of the browser's: with it, Chrome shows the
  # hover text of the window behind (with foot in front it showed none).
  (n.scratch / 'front.html').write_text('<title>owl in front</title><body style="background:#123"></body>')
  before = {c['address'] for c in n.clients()}
  n._clients.append(subprocess.Popen([browser, f'--user-data-dir={profile}', '--ozone-platform=wayland', f'--app=file://{n.scratch / "front.html"}'],
                                     env=n.env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
  front = None
  for _ in range(100):
    new = [c for c in n.clients() if c['address'] not in before and 'owl in front' in c['title']]
    if new:
      front = new[0]
      break
    time.sleep(.1)
  assert front, 'the second browser window did not open'
  time.sleep(1)
  front = place(n, front, 20 + W + GAP)
  n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{front["address"]}" }})')
  n.ctl('dispatch', f'hl.dsp.window.alter_zorder({{ mode = "top", window = "address:{front["address"]}" }})')
  time.sleep(.5)
  assert n.client(front['address'])['focusHistoryID'] == 0, 'the window beside the browser should have focus'

  # The red box sits against the page's right edge: rest the pointer on it.
  px, py = page['at']
  pw, ph = page['size']
  hover = (px + pw - 30, py + ph - H + 120)
  # Where the tooltip runs on to: the window in front, just right of the gap.
  fx, fy = front['at']
  box = (fx + 10, hover[1] + 20, 200, 40)

  n.pointer([f'move {fx + 300} {fy + 300}', 'wait 300'])
  quiet = pixels(n, 'without-tooltip', box)
  n.pointer([f'move {hover[0] - 5} {hover[1]}', 'wait 100', f'move {hover[0]} {hover[1]}', 'wait 2500'])
  shown = pixels(n, 'with-tooltip', box)
  popups = sum(1 for line in (artifacts / 'chrome.log').read_text(errors='replace').splitlines() if 'xdg_surface' in line and 'get_popup' in line)
  print(f'xdg popups made by the browser: {popups}', flush=True)
  assert n.client(front['address'])['focusHistoryID'] == 0, 'hovering should not have moved the focus'
  assert shown != quiet, 'the tooltip should show over the focused window beside the browser'
  print('PASS: a tooltip of the window behind shows over the focused window', flush=True)
  print('ALL PASS', flush=True)
