"""File Explorer's tabs in its title bar, as foot's (native/drag-events/tabs.cpp):
one row, each tab a window of its own. + and Ctrl + T open Home, Open in new tab
and a middle click a folder, Ctrl + Tab, Ctrl + W and Ctrl + Shift + T do what
they do in Windows, and Get Info has no tab.

Usage: python -I app/tests/title_bar_tabs.py native/drag-events/drag-events.so [artifacts-dir]
"""
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / 'tests'))
os.environ['OWL_HEADLESS'] = '1'
from nested import Nested, TITLEBARS  # noqa: E402

plugin = Path(sys.argv[1]).resolve()
artifacts = Path(sys.argv[2] if len(sys.argv) > 2 else '/tmp/owl-title-bar-tabs').resolve()
APP = str(REPO / 'app/build/windows-like-settings')
binds = '\n'.join(f'hl.bind("{keys}", function() if hl.plugin.windows_like.tab("{action}") then return end return {{ pass_event = true }} end)'
                  for keys, action in (('CTRL + T', 'new'), ('CTRL + W', 'close'), ('CTRL + TAB', 'next')))
# (Hyprland's own groups as hypr/windows-like.lua has them.)
CONFIG = f'''hl.config({{ input = {{ follow_mouse = 2 }}, group = {{ auto_group = false, groupbar = {{ enabled = false }} }} }})
hl.window_rule({{ name = "fe", match = {{ class = "windows-like-file-explorer" }}, float = true, size = {{ 900, 560 }}, move = {{ 200, 120 }} }})
hl.plugin.load("{TITLEBARS}")
if hl.plugin.windows_like then
{binds}
end
'''

home = artifacts / 'home'
shutil.rmtree(home, ignore_errors=True)

# (Its home too: + runs File Explorer from the compositor.)
with Nested(artifacts, extra_config=CONFIG, extra_env={'HOME': str(home), 'XDG_DATA_HOME': str(home / '.local/share'), 'QT_QPA_PLATFORM': 'wayland'}) as n:
  n.load_plugin(plugin)
  time.sleep(1)
  for d in ('Documents/Inner', 'Desktop', '.local/share/Trash/files/Old', '.local/share/Trash/info'):
    (home / d).mkdir(parents=True)
  (home / 'Documents/a.txt').write_text('a')
  trash = home / '.local/share/Trash'
  (trash / 'files/big.bin').write_bytes(bytes(3 << 20))
  (trash / 'files/Old/in.bin').write_bytes(bytes(1 << 20))
  for name in ('big.bin', 'Old'):
    (trash / f'info/{name}.trashinfo').write_text(f'[Trash Info]\nPath={home}/Documents/{name}\nDeletionDate=2026-12-20T10:00:00\n')
  state = home / '.local/state/omarchy'
  state.mkdir(parents=True)
  (state / 'current').symlink_to(Path.home() / '.local/state/omarchy/current')
  env = dict(n.env, HOME=str(home), QT_QPA_PLATFORM='wayland', TMPDIR=str(n.scratch), QT_FORCE_STDERR_LOGGING='1')
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XDG_CACHE_HOME', 'DISPLAY'):
    env.pop(name, None)
  log = (artifacts / 'app.log').open('w')

  def start(*args):
    n._clients.append(subprocess.Popen([APP, *args], env=env, stdout=log, stderr=log))
    time.sleep(2.5)

  def explorers():
    return [c for c in n.clients() if c['class'] == 'windows-like-file-explorer']

  def tabs():
    """The titles of the tabs of the group, and the one in front."""
    return sorted(c['title'].split(' - ')[0] for c in explorers()), json.loads(n.ctl('activewindow', '-j')).get('title', '').split(' - ')[0]

  def check(what, ok, got=None):
    n.capture('last')
    assert ok, f'{what}: {got}'
    print(f'PASS: {what}', flush=True)

  # Its icon as Omarchy draws it for the theme: in the home's icon folder, which
  # has no index.theme; drawn again, it is the new one at once.
  icon = home / '.local/share/icons/hicolor/scalable/apps/windows-like-file-explorer.svg'
  icon.parent.mkdir(parents=True)

  def logo(color, name):
    icon.write_text(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="64" height="64"><rect width="64" height="64" fill="{color}"/></svg>')
    if explorers():
      n.ctl('dispatch', 'hl.dsp.force_renderer_reload()')
    else:
      start('--file-explorer', str(home / 'Documents'))
    time.sleep(.6)
    n.capture(name)
    x, y, w, h = json.loads(n.ctl('windowslike-tabs'))[0]['logo']
    return subprocess.run(['magick', str(artifacts / f'{name}.png'), '-crop', f'1x1+{x + w // 2}+{y + h // 2}', '-depth', '8', 'txt:-'],
                          capture_output=True, text=True).stdout.upper()

  first, second = logo('#FF0000', '1-alone'), logo('#00FF00', '1-new-theme')
  check('its icon is the one drawn for the theme, and the next theme\'s', '#FF0000' in first and '#00FF00' in second, (first, second))
  drawn = json.loads(n.ctl('windowslike-tabs'))
  check('one alone has its tab in the title bar', 'Documents' in json.dumps(drawn), drawn)
  # A middle click on the first folder: a tab behind this one.
  n.pointer(['move 560 330', 'wait 200'])
  x, y = explorers()[0]['at']
  spot = (x + 330, y + 145)
  n.pointer([f'move {spot[0]} {spot[1] - 2}', 'wait 80', f'move {spot[0]} {spot[1]}', 'wait 80', 'mdown', 'wait 50', 'mup', 'wait 1800'])
  check('a middle click opens a folder in a tab behind', tabs() == (['Documents', 'Inner'], 'Documents'), tabs())
  assert len({json.dumps(sorted(c['grouped'])) for c in explorers()}) == 1, 'they should be one group'
  n.capture('2-two')
  n.shortcut('Control_L', 'Tab')
  check('Ctrl + Tab goes to it', tabs()[1] == 'Inner', tabs())
  n.shortcut('Control_L', 't')
  time.sleep(2)
  check('Ctrl + T opens Home, in front', tabs() == (['Documents', 'Home', 'Inner'], 'Home'), tabs())
  n.capture('3-three')
  n.shortcut('Control_L', 'w')
  time.sleep(1)
  check('Ctrl + W closes it', tabs()[0] == ['Documents', 'Inner'], tabs())
  n.shortcut('Control_L', 'Shift_L', 't')
  time.sleep(2)
  check('Ctrl + Shift + T opens it again', tabs() == (['Documents', 'Home', 'Inner'], 'Home'), tabs())
  start('--info', str(home / 'Documents/a.txt'))
  info = [c for c in explorers() if c['title'].endswith(' Info')]
  drawn = json.loads(n.ctl('windowslike-tabs'))
  n.capture('4-info')
  check('Get Info has no tab', info and 'a.txt Info' not in json.dumps(drawn), drawn)
  n.ctl('dispatch', f'hl.dsp.window.close({{ window = "address:{info[0]["address"]}" }})')
  time.sleep(.5)
  start('--file-explorer', 'recycle-bin')
  time.sleep(1)
  n.capture('5-bin')
  # A submenu, as wide as its widest line.
  win = json.loads(n.ctl('activewindow', '-j'))
  n.ctl('dispatch', f'hl.dsp.window.close({{ window = "address:{win["address"]}" }})')
  time.sleep(.6)
  start('--file-explorer', str(home / 'Documents'))
  n.pointer(['move 800 500', 'wait 80', 'move 803 503', 'wait 80', 'rdown', 'wait 50', 'rup', 'wait 900'])
  n.shortcut('Down')
  n.shortcut('Right')
  time.sleep(.6)
  n.capture('6-submenu')
  print('ALL PASS', flush=True)
