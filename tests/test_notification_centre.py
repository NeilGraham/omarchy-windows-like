"""The notification centre in Omarchy's real shell, in a nested Hyprland with a
scratch home and a session bus of its own (so its notification service is the
one asked, and the real one never is): notifications sent with notify-send are
counted on the clock, and listed by app in the panel a click on it opens;
dismissing one, an app's and all; Do not disturb; the calendar; Esc, a click
outside and Super + N's event; and the setting off, which gives the clock back.

Usage: python -I tests/test_notification_centre.py native/drag-events/drag-events.so [artifacts-dir]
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
from nested import Nested, TITLEBARS  # noqa: E402

plugin = Path(sys.argv[1]).resolve()
artifacts = Path(sys.argv[2] if len(sys.argv) > 2 else '/tmp/owl-notification-centre').resolve()
style, position = 'windows11', 'bottom'
artifacts.mkdir(parents=True, exist_ok=True)
real_home = Path(os.environ['HOME'])

# ---------- A scratch home with the taskbar applied ----------
home = artifacts / 'home'
shutil.rmtree(home, ignore_errors=True)
(home / '.config/omarchy/plugins').mkdir(parents=True)
(home / '.local/state/omarchy').mkdir(parents=True)
shutil.copy(real_home / '.config/omarchy/shell.json', home / '.config/omarchy/shell.json')
(home / '.config/omarchy/plugins/io.github.neilgraham.windows-like').symlink_to(REPO)
(home / '.local/state/omarchy/current').symlink_to(real_home / '.local/state/omarchy/current')
for keep in ('.config/fontconfig', '.local/share/fonts', '.local/share/applications', '.local/share/icons'):
  if (real_home / keep).exists():
    (home / keep).parent.mkdir(parents=True, exist_ok=True)
    (home / keep).symlink_to(real_home / keep)
settings = home / '.config/omarchy-windows-like/settings.json'
settings.parent.mkdir(parents=True)
settings.write_text(json.dumps({
  'taskbar': {'style': style, 'position': position, 'pinned': ['org.gnome.Nautilus', 'chromium', 'foot']},
  'start': {'pinned': ['org.gnome.Nautilus', 'chromium', 'foot', 'omacalc', 'omawrite']},
}))
stubs = artifacts / 'stubs'
shutil.rmtree(stubs, ignore_errors=True)
stubs.mkdir()
# (systemctl and the rest too: apply is to touch nothing but the scratch home.)
for name in ('omarchy', 'hyprctl', 'systemctl', 'xdg-mime', 'gsettings', 'busctl'):
  (stubs / name).write_text('#!/bin/sh\nexit 0\n')
  (stubs / name).chmod(0o755)
env = dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'), XDG_DATA_HOME=str(home / '.local/share'), XDG_STATE_HOME=str(home / '.local/state'), PATH=f'{stubs}:{os.environ["PATH"]}')
subprocess.run([str(REPO / 'bin/omarchy-windows-like'), 'apply'], env=env, check=True)

# ---------- The nested session ----------
extra = f'''
hl.plugin.load("{TITLEBARS}")
o = o or {{ bind = function(k, d, a, opts) hl.bind(k, a, opts or {{ description = d }}) end,
            rebind = function(k, d, a, opts) hl.bind(k, a, opts or {{ description = d }}) end }}
dofile("{REPO / 'hypr/windows-like.lua'}")
'''
with Nested(artifacts, extra_config=extra, extra_env={'OMARCHY_WINDOWS_LIKE_NATIVE': str(plugin),
                                                      'OMARCHY_WINDOWS_LIKE_SETTINGS': str(home / '.config/omarchy-windows-like/settings.lua')}) as n:
  # The real shell loads the plugin with its manifest: no setup prompt from it here.
  bus = subprocess.Popen(['dbus-daemon', '--session', '--nofork', '--print-address'], env=dict(n.env, HOME=str(home)), stdout=subprocess.PIPE, text=True)
  n._clients.append(bus)
  shell_env = dict(n.env, DBUS_SESSION_BUS_ADDRESS=bus.stdout.readline().strip(), XDG_CONFIG_HOME=str(home / '.config'),
                   XDG_STATE_HOME=str(home / '.local/state'), HOME=str(home), OMARCHY_PATH='/usr/share/omarchy', OWL_NO_FIRST_RUN='1')
  shell_log = (artifacts / 'omarchy-shell.log').open('w')
  shell = subprocess.Popen(['quickshell', '-n', '-p', '/usr/share/omarchy/shell'], env=shell_env, stdout=shell_log, stderr=shell_log)
  n._clients.append(shell)
  for _ in range(100):
    if json.loads(n.ctl('monitors', '-j'))[0]['reserved'] != [0, 0, 0, 0]:
      break
    time.sleep(.2)
  print('reserved', json.loads(n.ctl('monitors', '-j'))[0]['reserved'], flush=True)
  time.sleep(2)

  state_file = home / '.local/state/omarchy-windows-like/notices.json'
  notices = home / '.local/state/omarchy/notifications'

  def state():
    return json.loads(state_file.read_text()) if state_file.exists() else {}

  def send(app, title, body='', *more):
    subprocess.run(['notify-send', '-a', app, '-t', '1000', *more, title, body], env=shell_env, check=True, timeout=10)
    time.sleep(.15)

  def panels():
    layers = json.loads(n.ctl('layers', '-j'))
    return [l for m in layers.values() for level in m['levels'].values() for l in level if l['namespace'] == 'omarchy-keyboard-panel']

  def wait(what, test):
    for _ in range(60):
      if test():
        print('PASS:', what, flush=True)
        return
      time.sleep(.1)
    n.capture('failed')
    raise AssertionError(what)

  width, height = n.size()

  def click(x, y, button=''):
    n.pointer([f'move {x} {y - 3}', 'wait 80', f'move {x} {y}', 'wait 120', f'{button}down', 'wait 60', f'{button}up', 'wait 600'])

  clock = (width - 50, height - 20)
  time.sleep(2)
  send('Signal', 'Bo', 'Lunch at one?')
  send('Slack', 'Ann in #design', 'The new <b>icons</b> are up, have a look when you can: they are drawn on a finer grid, and each has a filled version.')
  send('Slack', 'Cy', 'Merged.')
  wait('the service wrote them down', lambda: (notices / 'live.json').exists() and len(json.loads((notices / 'live.json').read_text() or '[]')) == 3)
  n.capture('counted')

  click(*clock)
  wait('a click on the clock opens the panel', lambda: len(panels()) == 1 and state().get('seen', 0) > 0)
  n.capture('open')
  # Down to the first row under Slack's heading, and out with it.
  n.shortcut('Down')
  n.shortcut('Delete')
  wait('Delete dismisses the one the keys are on', lambda: len(state()['dismissed']) == 1)
  n.capture('dismissed')
  n.shortcut('Right')
  n.capture('next-month')
  n.shortcut('Escape')
  wait('Esc closes it', lambda: not panels())

  n.ctl('dispatch', 'hl.dsp.event("windows-like-notifications")')
  wait('Super + N\'s event opens it', lambda: len(panels()) == 1)
  time.sleep(.4)
  # Do not disturb: the first stop. (Up from nothing goes to the last.)
  for _ in range(12):
    n.shortcut('Up')
  n.shortcut('Return')
  wait('Do not disturb goes to the service', lambda: json.loads((notices / 'quiet.json').read_text() or '{}').get('dnd') is True)
  send('Mail', 'Quiet one', 'Not shown, but kept')
  time.sleep(.6)
  n.capture('quiet')
  n.shortcut('Down')
  n.shortcut('Return')
  wait('Clear all', lambda: state().get('cleared', 0) > 0 and json.loads((notices / 'live.json').read_text() or '[]') == [])
  time.sleep(.5)
  n.capture('cleared')
  click(300, 300)
  wait('a click outside closes it', lambda: not panels())

  # Enter (or a click) opens what one is about: here, Omarchy's own command.
  opened = artifacts / 'opened'
  opened.unlink(missing_ok=True)
  send('Build', 'Done', 'Open the log', '-h', 'string:omarchy-exec-argv:' + json.dumps(['touch', str(opened)]))
  n.ctl('dispatch', 'hl.dsp.event("windows-like-notifications")')
  wait('it opens again', lambda: len(panels()) == 1)
  time.sleep(.4)
  n.shortcut('Down')
  n.shortcut('Return')
  wait('Enter does what the notification is about', opened.exists)
  wait('and closes the panel', lambda: not panels())

  # Right-click is still the clock's own: the next way to write the time.
  before = (home / '.config/omarchy/shell.json').read_text()
  click(*clock, 'r')
  wait('a right-click is the clock\'s', lambda: (home / '.config/omarchy/shell.json').read_text() != before)

  # Off: the clock opens Omarchy's calendar, and nothing is written here.
  settings.write_text(json.dumps(dict(json.loads(settings.read_text()), taskbar=dict(json.loads(settings.read_text())['taskbar'], notificationCentre=False))))
  time.sleep(1)
  seen = state()
  click(*clock)
  wait('off, a click opens Omarchy\'s calendar', lambda: len(panels()) == 1 and state() == seen)
  n.capture('off')
  shell.terminate()
  shell_log.close()
log = (artifacts / 'omarchy-shell.log').read_text(errors='replace')
said = [l for l in log.splitlines() if 'NotificationCentre' in l or 'Notices.js' in l or 'no notification centre' in l]
assert not said, '\n'.join(said[:20])
print('ALL PASS')
