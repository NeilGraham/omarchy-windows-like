"""Maximize, as on Windows: a maximized window is an ordinary window that fills
the screen, so one brought forward over it takes the clicks. With
hypr/windows-like.lua, the drag-events plugin, Omarchy's title bars and
WindowsLike.qml all running in a nested Hyprland.

Usage: python -I tests/test_maximize.py native/drag-events/drag-events.so [artifacts-dir]
"""
import json
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
sys.path.insert(0, str(HERE))
from nested import Nested, TITLEBARS  # noqa: E402

plugin = Path(sys.argv[1]).resolve()
artifacts = Path(sys.argv[2] if len(sys.argv) > 2 else '/tmp/owl-test-maximize')
extra = f'''
hl.plugin.load("{TITLEBARS}")
o = o or {{ window = function() end, bind = function(k, d, a, opts) hl.bind(k, a, opts or {{ description = d }}) end,
            rebind = function(k, d, a, opts) hl.bind(k, a, opts or {{ description = d }}) end }}
dofile("{REPO / 'hypr/windows-like.lua'}")
hl.config({{ plugin = {{ hyprbars = {{ enabled = true, bar_height = 30, bar_part_of_window = true, bar_precedence_over_border = true, workspace_tag = "omarchy-floating-workspace" }} }} }})
'''
with Nested(artifacts, extra_config=extra, extra_env={'OMARCHY_WINDOWS_LIKE_NATIVE': str(plugin), 'OMARCHY_WINDOWS_LIKE_SETTINGS': '/nonexistent'}) as n:
  w1 = n.open_window('first')
  w2 = n.open_window('second')
  for w in (w1, w2):
    n.ctl('dispatch', 'hl.dsp.window.tag({ tag = "+omarchy-floating-workspace", window = "address:%s" })' % w['address'])
  n.start_shell(REPO / 'WindowsLike.qml')
  n.ipc('assist', 'off')
  a1, a2 = w1['address'], w2['address']
  n.ctl('dispatch', 'hl.dsp.window.move({ x = 200, y = 150, window = "address:%s" })' % a1)
  time.sleep(.3)
  before = n.client(a1)

  def toggle(a):
    n.ctl('dispatch', 'hl.dsp.window.fullscreen({ mode = "maximized", action = "toggle", window = "address:%s" })' % a)
    time.sleep(1.2)

  toggle(a1)
  c = n.client(a1)
  print('maximized:', c['fullscreen'], c['at'], c['size'], 'floating', c['floating'])
  assert c['fullscreen'] == 0 and c['size'][0] > 1200 and c['size'][1] > 700, c
  # another window brought forward over it, as the taskbar does, then a click on it
  n.ctl('dispatch', 'hl.dsp.focus({ window = "address:%s" })' % a2)
  n.ctl('dispatch', 'hl.dsp.window.alter_zorder({ mode = "top", window = "address:%s" })' % a2)
  time.sleep(.4)
  c2 = n.client(a2)
  cx, cy = c2['at'][0] + c2['size'][0] // 2, c2['at'][1] + c2['size'][1] // 2
  n.pointer(['move %d %d' % (cx, cy), 'wait 150', 'down', 'wait 60', 'up', 'wait 300'])
  act = json.loads(n.ctl('activewindow', '-j'))
  print('after click on the window over it, active:', act['title'])
  assert act['address'] == a2, act
  n.capture('over-maximized')
  # and a click beside it reaches the maximized window
  n.pointer(['move 60 400', 'wait 150', 'down', 'wait 60', 'up', 'wait 300'])
  assert json.loads(n.ctl('activewindow', '-j'))['address'] == a1
  toggle(a1)
  c = n.client(a1)
  print('restored:', c['at'], c['size'], 'was', before['at'], before['size'])
  assert c['at'] == before['at'] and c['size'] == before['size'], (c['at'], c['size'])
  # dragged to the top edge
  n.drag((c['at'][0] + 150, c['at'][1] - 15), (640, 0))
  time.sleep(1.2)
  c = n.client(a1)
  print('drag to top:', c['fullscreen'], c['at'], c['size'])
  assert c['fullscreen'] == 0 and c['size'][0] > 1200
  # dragged away again: old size back
  n.drag((c['at'][0] + 150, c['at'][1] - 15), (640, 400))
  time.sleep(1)
  c = n.client(a1)
  print('dragged away:', c['at'], c['size'])
  assert c['size'] == before['size'], c['size']
  print('ALL PASS')
