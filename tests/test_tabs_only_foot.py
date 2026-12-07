"""Only foot shows a tab from the start: an app opened after a foot window closed
(Hyprland often gives it the closed window's address) has a plain title bar.

Usage: python -I tests/test_tabs_only_foot.py native/drag-events/drag-events.so [artifacts-dir]
"""
import json
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from nested import Nested, TITLEBARS  # noqa: E402

plugin = Path(sys.argv[1]).resolve()
artifacts = Path(sys.argv[2] if len(sys.argv) > 2 else '/tmp/owl-test-tabs-only-foot')


def close(n, window):
  n.ctl('dispatch', f'hl.dsp.window.close({{ window = "address:{window["address"]}" }})')
  deadline = time.time() + 5
  while any(c['address'] == window['address'] for c in n.clients()):
    assert time.time() < deadline, 'the window should close'
    time.sleep(.1)
  time.sleep(.5)  # until Hyprland has let go of it


with Nested(artifacts, extra_config=f'hl.plugin.load("{TITLEBARS}")\n') as n:
  n.load_plugin(plugin)

  def tabbed():
    return [b['window'] for b in json.loads(n.ctl('windowslike-tabs'))]

  feet, reused = set(), 0
  for _ in range(12):
    foot = n.open_window(title=None, app_id='foot')
    assert foot['address'] in tabbed(), 'foot should show its tab from the start'
    feet.add(foot['address'])
    close(n, foot)
    other = n.open_minsize_window('other-app', 300)
    again = other['address'] in feet
    reused += again
    assert other['address'] not in tabbed(), f'another app shows a tab (a closed foot\'s address: {again})'
    close(n, other)
    if reused >= 2:
      break
  # Without an address used again the check says nothing.
  assert reused, 'no address was used again; nothing was tested'
  print('PASS: an app opened where a foot window was has no tab', flush=True)
  print('ALL PASS', flush=True)
