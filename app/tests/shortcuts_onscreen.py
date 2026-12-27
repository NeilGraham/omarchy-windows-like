"""New > Shortcut on a real compositor: the wizard on the desktop with the
keyboard and the mouse, Browse, the icons it makes, starting them, being asked
about a downloaded one, and the same wizard in a narrow File Explorer.

Usage: python -I app/tests/shortcuts_onscreen.py [artifacts-dir] [theme-dir]   (after app/bin/build)
theme-dir: an Omarchy theme to draw with, rather than the one in use.
"""
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / 'tests'))
os.environ['OWL_HEADLESS'] = '1'
from nested import Nested  # noqa: E402

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-shortcuts').resolve()
theme = Path(sys.argv[2]).resolve() if len(sys.argv) > 2 else None
APP = REPO / 'app/build/windows-like-settings'
CONFIG = 'hl.config({ input = { follow_mouse = 2 }, misc = { focus_on_activate = true } })\n'

with Nested(artifacts, extra_config=CONFIG) as n:
  home = n.scratch / 'home'
  desk = home / 'Desktop'
  desk.mkdir(parents=True)
  (desk / 'a.txt').write_text('a')
  (home / 'A folder').mkdir()
  (home / 'A folder/plan.txt').write_text('plan')
  (desk / 'invoice.desktop').write_text('[Desktop Entry]\nType=Application\nName=Invoice.pdf\nIcon=application-pdf\n'
                                        f'Exec=sh -c "touch {home}/ran; echo a long command that goes on and on to its end"\n')
  state = home / '.local/state/omarchy'
  state.mkdir(parents=True)
  if theme:
    (state / 'current').mkdir()
    (state / 'current/theme').symlink_to(theme)
  else:
    (state / 'current').symlink_to(Path.home() / '.local/state/omarchy/current')
  # What starts programs would do it in the real session: here they start in
  # this one, and the browser writes down the address.
  stubs = n.scratch / 'stubs'
  stubs.mkdir()
  (stubs / 'uwsm-app').write_text('#!/bin/sh\n[ "$1" = "--" ] && shift\nexec "$@"\n')
  (stubs / 'xdg-open').write_text(f'#!/bin/sh\necho "$1" >> {n.scratch}/opened\n')
  for stub in stubs.iterdir():
    stub.chmod(0o755)
  env = dict(n.env, HOME=str(home), QT_QPA_PLATFORM='wayland', TMPDIR=str(n.scratch), PATH=f'{stubs}:{os.environ["PATH"]}')
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XDG_CACHE_HOME', 'DISPLAY'):
    env.pop(name, None)
  log = (artifacts / 'app.log').open('w')

  def start(*args):
    proc = subprocess.Popen([str(APP), *args], env=env, stdout=log, stderr=log)
    n._clients.append(proc)
    time.sleep(3)
    return proc

  def names():
    return sorted(p.name for p in desk.iterdir())

  def click(x, y, button='', times=1):
    n.pointer([f'move {x} {y - 4}', 'wait 60', f'move {x} {y}', 'wait 60']
              + [f'{button}down', 'wait 40', f'{button}up', 'wait 60'] * times + ['wait 500'])

  def new_shortcut(x, y):
    click(x, y, 'r')
    for key in ('Down', 'Down', 'Down', 'Down', 'Right', 'Down', 'Return'):
      n.shortcut(key)
    time.sleep(.9)

  def expect(what, true):
    n.capture('last')
    assert true, what
    print('PASS:', what, flush=True)

  start('--desktop')
  # The keyboard in a window first, as it would be.
  window = n.open_window(title='A', app_id='A')
  n.ctl('dispatch', f'hl.dsp.window.move({{ x = 860, y = 560, window = "address:{window["address"]}" }})')
  n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{window["address"]}" }})')
  time.sleep(.5)

  # A program, with the keys alone.
  new_shortcut(300, 120)
  n.capture('wizard-empty')
  n.key('foot --app-id=started')
  n.capture('wizard-location')
  n.shortcut('Return')
  time.sleep(.3)
  n.capture('wizard-name')
  n.key('My terminal')
  n.shortcut('Return')
  time.sleep(1)
  expect('the desktop makes a program\'s shortcut, typed', 'My terminal.desktop' in names())

  # A web address, by mouse after it is typed: Next, Back, Next, Finish.
  new_shortcut(500, 120)
  n.key('https://example.com/page')
  time.sleep(.3)
  n.shortcut('Return')
  n.shortcut('Return')
  time.sleep(1)
  expect('and a web address\'s, with the name offered', 'example.com.desktop' in names())

  # What makes no sense: said, and Enter goes nowhere.
  new_shortcut(700, 120)
  n.key('no-such-thing here')
  n.shortcut('Return')
  time.sleep(.3)
  n.capture('wizard-hint')
  n.shortcut('Escape')
  time.sleep(.6)
  n.capture('desktop-icons')

  # Started: a double click on the program's.
  click(340, 160, times=2)
  time.sleep(1.5)
  expect('a double click starts the program', any(c['class'] == 'started' for c in n.clients()))
  for c in n.clients():
    if c['class'] == 'started':
      n.ctl('dispatch', f'hl.dsp.window.close({{ window = "address:{c["address"]}" }})')
  time.sleep(.6)
  click(540, 160)
  n.shortcut('Return')
  time.sleep(1)
  opened = n.scratch / 'opened'
  expect('Enter opens the web address in the browser', opened.exists() and opened.read_text() == 'https://example.com/page\n')

  # The downloaded one asks (the third icon down, after the Recycle Bin).
  click(56, 250, times=2)
  time.sleep(.8)
  n.capture('ask')
  n.shortcut('Return')
  time.sleep(.6)
  expect('Enter on the question starts nothing', not (home / 'ran').exists() and not os.access(desk / 'invoice.desktop', os.X_OK))
  click(56, 250, times=2)
  time.sleep(.6)
  n.shortcut('Shift_L', 'Tab')
  n.capture('ask-allow')
  n.shortcut('Return')
  time.sleep(1.2)
  expect('Allow launching starts it', (home / 'ran').exists() and os.access(desk / 'invoice.desktop', os.X_OK))

  # Renamed with F2.
  click(340, 160)
  n.shortcut('F2')
  time.sleep(.4)
  n.capture('rename')
  n.key('Terminal two')
  n.shortcut('Return')
  time.sleep(1)
  expect('F2 renames it, by its Name', 'Terminal two.desktop' in names()
         and 'Name=Terminal two\n' in (desk / 'Terminal two.desktop').read_text())

  # Browse: the picker in front, a folder chosen, the keys back in the wizard.
  new_shortcut(300, 300)
  for key in ('Tab', 'Return'):
    n.shortcut(key)
  time.sleep(2.5)
  picker = [c for c in n.clients() if 'Browse' in c['title']]
  expect('Browse opens the picker', picker)
  n.ctl('dispatch', f'hl.dsp.window.move({{ x = 60, y = 60, window = "address:{picker[0]["address"]}" }})')
  n.shortcut('Control_L', 'l')
  n.key(str(home))
  n.shortcut('Return')
  time.sleep(.8)
  box = n.client(picker[0]['address'])
  # The first folder.
  click(box['at'][0] + 320, box['at'][1] + 145)
  n.capture('browse')
  # Its OK, left of Cancel at the bottom right.
  click(box['at'][0] + box['size'][0] - 180, box['at'][1] + box['size'][1] - 36)
  time.sleep(1.2)
  n.capture('browsed')
  expect('OK closes the picker', not [c for c in n.clients() if 'Browse' in c['title']])
  n.shortcut('Return')
  time.sleep(.4)
  n.key('Linked')
  n.shortcut('Return')
  time.sleep(1)
  expect('and what is typed goes on in the wizard', (desk / 'Linked').is_symlink() and (desk / 'Linked').resolve() == (home / 'A folder').resolve())
  n.capture('desktop-end')

  # File Explorer, narrow: from the background's menu.
  start('--file-explorer', str(desk))
  fe = [c for c in n.clients() if 'File Explorer' in c['title']][0]
  n.ctl('dispatch', f'hl.dsp.window.resize({{ x = 640, y = 420, window = "address:{fe["address"]}" }})')
  n.ctl('dispatch', f'hl.dsp.window.move({{ x = 40, y = 40, window = "address:{fe["address"]}" }})')
  n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{fe["address"]}" }})')
  time.sleep(1)
  n.capture('explorer')
  fe = n.client(fe['address'])
  # New, the first button of the command bar.
  click(fe['at'][0] + 40, fe['at'][1] + 64)
  n.capture('explorer-new')
  for key in ('Down', 'Down', 'Return'):
    n.shortcut(key)
  time.sleep(1)
  n.capture('explorer-wizard')
  n.key('www.example.org')
  n.shortcut('Return')
  time.sleep(.4)
  # Back to the location and on again: were Alt + Left not taken, the second
  # Enter would make it, and the name typed go nowhere.
  n.shortcut('Alt_L', 'Left')
  n.shortcut('Return')
  n.key('Example two')
  n.capture('explorer-wizard-name')
  n.shortcut('Return')
  time.sleep(1)
  expect('File Explorer makes one too', 'Example two.desktop' in names())
  n.shortcut('Control_L', 'Shift_L', '2')
  time.sleep(1)
  n.capture('explorer-large')
  n.shortcut('Alt_L', 'Return')
  time.sleep(2)
  n.capture('explorer-info')
  print('ALL PASS', flush=True)
