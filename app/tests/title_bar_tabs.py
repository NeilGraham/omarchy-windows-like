"""File Explorer's tabs in its title bar, beside foot's, where all of them are one
window's (native/drag-events/apptabs.cpp, app/src/titletabs.h): + and Ctrl + T
open Home, Open in new tab and a middle click a folder; a click, Ctrl + Tab and
Ctrl + W do what they do in Windows; a tab is dragged along, out into a window
of its own, and onto another window's. One more costs next to nothing. Get Info
has none, and without the plugin the window shows them itself.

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

  def bars():
    return json.loads(n.ctl('windowslike-tabs'))

  def bar(address=None):
    address = address or json.loads(n.ctl('activewindow', '-j')).get('address')
    return next((b for b in bars() if b['window'] == address), None)

  def tabs(address=None):
    """The tabs in the focused window's title bar, and the one in front."""
    b = bar(address)
    return ([t['label'] for t in b['tabs']], b['tabs'][b['current']]['label']) if b else ([], '')

  def until(want, address=None, timeout=4):
    end = time.time() + timeout
    while time.time() < end and tabs(address) != want:
      time.sleep(.01)
    return tabs(address) == want

  def middle(box):
    return box[0] + box[2] // 2, box[1] + box[3] // 2

  def click(at, button=''):
    n.pointer([f'move {at[0] - 2} {at[1]}', 'wait 40', f'move {at[0]} {at[1]}', 'wait 40', f'{button}down', 'wait 40', f'{button}up', 'wait 100'])

  def drag(start, *through, hold=0):
    lines = [f'move {start[0]} {start[1]}', 'wait 60', 'down', 'wait 60']
    at = start
    for to in through:
      for i in range(1, 9):
        lines += [f'move {round(at[0] + (to[0] - at[0]) * i / 8)} {round(at[1] + (to[1] - at[1]) * i / 8)}', 'wait 15']
      at = to
    n.pointer(lines + [f'wait {hold + 80}', 'up', 'wait 150'])

  def memory():
    total = 0
    for pid in {c['pid'] for c in explorers()}:
      total += sum(int(l.split()[1]) for l in Path(f'/proc/{pid}/smaps_rollup').read_text().splitlines() if l.startswith('Pss:'))
    return total / 1024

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
  check('a middle click opens a folder in a tab behind', until((['Documents', 'Inner'], 'Documents')), tabs())
  check('and there is one window still', len(explorers()) == 1, explorers())
  n.capture('2-two')
  n.shortcut('Control_L', 'Tab')
  check('Ctrl + Tab goes to it', until((['Documents', 'Inner'], 'Inner')), tabs())
  before, start_at = memory(), time.time()
  n.shortcut('Control_L', 't')
  check('Ctrl + T opens Home, in front', until((['Documents', 'Inner', 'Home'], 'Home')), tabs())
  took = (time.time() - start_at) * 1000
  time.sleep(1)
  print(f'  a new tab: {took:.0f} ms, {memory() - before:.1f} MB', flush=True)
  check('and costs next to nothing', memory() - before < 25 and len(explorers()) == 1, memory() - before)
  n.capture('3-three')
  n.shortcut('Control_L', 'w')
  check('Ctrl + W closes it', until((['Documents', 'Inner'], 'Inner')), tabs())
  n.shortcut('Control_L', 'Shift_L', 't')
  check('Ctrl + Shift + T opens it again', until((['Documents', 'Inner', 'Home'], 'Home')), tabs())
  # The pointer.
  click(middle(bar()['tabs'][0]['box']))
  check('a click on a tab goes to it', until((['Documents', 'Inner', 'Home'], 'Documents')), tabs())
  check('and the window shows it', explorers()[0]['title'].startswith('Documents'), explorers()[0]['title'])
  click(middle(bar()['plus']))
  check('+ opens Home', until((['Documents', 'Inner', 'Home', 'Home'], 'Home')), tabs())
  click(middle(bar()['tabs'][3]['close']))
  check('its close button closes it', until((['Documents', 'Inner', 'Home'], 'Home')), tabs())
  click(middle(bar()['tabs'][2]['box']), 'm')
  check('a middle click on a tab closes that', until((['Documents', 'Inner'], 'Inner')), tabs())
  a, b = middle(bar()['tabs'][0]['box']), middle(bar()['tabs'][1]['box'])
  drag(a, (b[0] + 40, a[1]))
  check('a tab is dragged along', until((['Inner', 'Documents'], 'Documents')), tabs())
  time.sleep(.5)
  check('and stays there', tabs() == (['Inner', 'Documents'], 'Documents'), tabs())
  # Quickly, one after the other.
  for i in range(12):
    click(middle(bar()['tabs'][i % 2]['box']))
  time.sleep(.5)
  check('the title and the tab in front agree after many clicks', explorers()[0]['title'].startswith(tabs()[1]), (explorers()[0]['title'], tabs()))
  click(middle(bar()['tabs'][1]['box']))
  # Out of the window, into one of its own, and back.
  first = explorers()[0]['address']
  tab = middle(bar()['tabs'][1]['box'])
  drag(tab, (tab[0] + 60, tab[1] + 60), (700, 520), hold=1800)
  end = time.time() + 5
  while len(explorers()) < 2 and time.time() < end:
    time.sleep(.05)
  time.sleep(.6)
  n.capture('4-torn')
  second = next((c for c in explorers() if c['address'] != first), None)
  check('a tab dragged out is a window of its own', second and tabs(first)[0] == ['Inner'] and tabs(second['address'])[0] == ['Documents'], (bars(), explorers()))
  check('where it was let go', abs(second['at'][1] - 520) < 60, second['at'])
  n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{second["address"]}" }})')
  time.sleep(.3)
  tab, onto = middle(bar(second['address'])['tabs'][0]['box']), bar(first)['tabs'][0]['box']
  drag(tab, (tab[0] + 20, tab[1] - 60), (onto[0] + onto[2] + 40, onto[1] + onto[3] // 2), hold=200)
  check('dropped on another window\'s tabs it is one of them', until((['Inner', 'Documents'], 'Documents'), first), tabs(first))
  time.sleep(1)
  n.capture('5-merged')
  check('and its window is gone', len(explorers()) == 1, explorers())
  # Without the plugin, as while it is updated, the window has them itself.
  n.ctl('plugin', 'unload', str(plugin))
  time.sleep(1.2)
  n.capture('6-own-strip')
  n.shortcut('Control_L', 't')
  time.sleep(.5)
  n.load_plugin(plugin)
  end = time.time() + 8
  while not bars() and time.time() < end:
    time.sleep(.1)
  n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{first}" }})')
  check('the plugin back, the title bar has them again', until((['Inner', 'Documents', 'Home'], 'Home'), first, 8), tabs(first))
  start('--info', str(home / 'Documents/a.txt'))
  info = [c for c in explorers() if c['title'].endswith(' Info')]
  drawn = json.loads(n.ctl('windowslike-tabs'))
  n.capture('7-info')
  check('Get Info has no tab', info and 'a.txt Info' not in json.dumps(drawn), drawn)
  n.ctl('dispatch', f'hl.dsp.window.close({{ window = "address:{info[0]["address"]}" }})')
  time.sleep(.5)
  start('--file-explorer', 'recycle-bin')
  time.sleep(1)
  n.capture('8-bin')
  # A submenu, as wide as its widest line.
  win = json.loads(n.ctl('activewindow', '-j'))
  n.ctl('dispatch', f'hl.dsp.window.close({{ window = "address:{win["address"]}" }})')
  time.sleep(.6)
  start('--file-explorer', str(home / 'Documents'))
  n.pointer(['move 800 500', 'wait 80', 'move 803 503', 'wait 80', 'rdown', 'wait 50', 'rup', 'wait 900'])
  n.shortcut('Down')
  n.shortcut('Right')
  time.sleep(.6)
  n.capture('9-submenu')
  print('ALL PASS', flush=True)
