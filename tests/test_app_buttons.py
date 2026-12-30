"""Apps that draw their own title bar (general.appButtons): no bar of Omarchy's
over it, and the minimize, maximize and close in it work, as on Windows. A
browser asking to be maximized as it opens or leaves fullscreen isn't taken
for a click. Apps without one keep Omarchy's title bar.

Runs Omarchy's workspace modes in the nested Hyprland with Chrome (skipped
without it) in a profile of its own, and small GTK 4 windows; no shell.

Usage: python -I tests/test_app_buttons.py [artifacts-dir]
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-app-buttons').resolve()
home = artifacts / 'home'
shutil.rmtree(home, ignore_errors=True)
state = home / '.local/state'
(state / 'omarchy/workspace-layouts').mkdir(parents=True)
(state / 'omarchy-windows-like').mkdir(parents=True)
(state / 'omarchy/workspace-layouts/default.lua').write_text('o.workspace_mode({ default = "floating" })\n')
(home / '.local/bin').mkdir(parents=True)
(home / '.local/bin/omarchy-windows-like').symlink_to(REPO / 'bin/omarchy-windows-like')
settings = home / '.config/omarchy-windows-like/settings.json'
settings.parent.mkdir(parents=True)
settings.write_text(json.dumps({'taskbar': {'pinned': []}, 'general': {'defaultLayout': 'windows'}}))
keyfile = home / '.config/glib-2.0/settings/keyfile'
keyfile.parent.mkdir(parents=True)
keyfile.write_text("[org/gnome/desktop/wm/preferences]\nbutton-layout=':minimize,maximize,close'\n")

CONFIG = f'''
package.path = "{state}/?.lua;/usr/share/omarchy/?.lua;" .. package.path
require("default.hypr.helpers")
o.window(".*", {{ suppress_event = "maximize" }})
require("default.hypr.workspace-layouts")
dofile("{REPO / 'hypr/windows-like.lua'}")
'''
GTK4 = '''
import gi
gi.require_version('Gtk', '4.0')
from gi.repository import Gtk
app = Gtk.Application(application_id='test.gtk4', flags=1 << 5)
def go(app):
  w = Gtk.ApplicationWindow(application=app, title='gtk4', default_width=600, default_height=400)
  w.set_titlebar(Gtk.HeaderBar())
  w.present()
app.connect('activate', go)
app.run([])
'''


def start(argv, extra_env=None):
  before = {c['address'] for c in n.clients()}
  env = dict(n.env, **(extra_env or {}))
  env.pop('DBUS_SESSION_BUS_ADDRESS', None)
  n._clients.append(subprocess.Popen(argv, env=env, stdout=n.log, stderr=n.log))
  for _ in range(150):
    new = [c for c in n.clients() if c['address'] not in before]
    if new:
      time.sleep(3)  # it has drawn itself, and its opening is over
      return new[0]['address']
    time.sleep(.1)
  raise RuntimeError(f'{argv[0]} did not open a window')


def x11_display():
  """The nested Hyprland's own X display, never the real session's."""
  out = artifacts / 'display'
  out.unlink(missing_ok=True)
  n.ctl('dispatch', f'hl.dsp.exec_cmd("echo $DISPLAY > {out}")')
  time.sleep(.5)
  display = out.read_text().strip()
  assert display and display != os.environ.get('DISPLAY'), display
  return display


def bar(address):
  return json.loads(n.ctl('windowslike-frames'))[address]


def click(address, from_right, from_top):
  c = n.client(address)
  k = len(n.events)
  n.pointer([f'move {c["at"][0] + c["size"][0] - from_right} {c["at"][1] + from_top}', 'wait 250', 'down', 'wait 60', 'up', 'wait 1200'])
  return n.events[k:]


def asked_maximize(events, address):
  return any(e.endswith('windows-like-maximize:' + address) for e in events)


def there(address):
  return any(c['address'] == address for c in n.clients())


def drags(name, address, left, top):
  """Dragged by its own title bar, and let go of after."""
  at = n.client(address)['at']
  x, y = at[0] + left, at[1] + top
  n.drag((x, y), (x - 100, y - 60))
  time.sleep(.4)
  now = n.client(address)['at']
  assert now[0] < at[0] - 60 and now[1] < at[1] - 30, f'{name}: its title bar drags it ({at} -> {now})'
  n.pointer([f'move {x + 60} {y + 90}', 'wait 300'])
  assert n.client(address)['at'] == now, f'{name}: and lets go of it'


def buttons_work(name, address, minimize, maximize, close, top, grab=150):
  assert bar(address) == 0, f'{name}: no title bar of Omarchy\'s ({bar(address)})'
  n.capture(name)
  drags(name, address, grab, top)
  events = click(address, maximize, top)
  assert asked_maximize(events, address), f'{name}: its maximize button maximizes: {events}'
  assert n.client(address)['fullscreen'] == 0
  assert asked_maximize(click(address, maximize, top), address), f'{name}: and again, to go back'
  click(address, minimize, top)
  c = n.client(address)
  assert c['workspace']['name'] == 'special:minimized', f'{name}: its minimize button minimizes: {c["workspace"]}'
  assert 'omarchy-minimized-from-1' in c['tags'], c['tags']
  # Back, as the taskbar brings it, and its buttons still work.
  n.ctl('eval', f"local w = hl.get_window('address:{address}'); hl.dispatch(hl.dsp.window.move({{ workspace = '1', window = w }})); hl.dispatch(hl.dsp.focus({{ window = w }}))")
  time.sleep(1)
  n.capture(name + '-back')
  assert asked_maximize(click(address, maximize, top), address), f'{name}: back from minimized, its buttons work'
  click(address, close, top)
  time.sleep(1)
  assert not there(address), f'{name}: its close button closes'
  print(f'PASS: {name}: only its own title bar, whose buttons work', flush=True)


env = {'HOME': str(home), 'XDG_CONFIG_HOME': str(home / '.config'), 'XDG_STATE_HOME': str(state), 'GSETTINGS_BACKEND': 'keyfile',
       'GTK_USE_PORTAL': '0', 'GTK_A11Y': 'none', 'PULSE_SERVER': 'none',
       'OMARCHY_WINDOWS_LIKE_NATIVE': str(REPO / 'native/drag-events/drag-events.so')}
with Nested(artifacts, extra_config=CONFIG, extra_env=env) as n:
  assert not n.ctl('configerrors').strip(), n.ctl('configerrors')
  plain = n.open_window(title='plain', app_id='plain')
  assert bar(plain['address']) > 0, 'an app without a title bar of its own has Omarchy\'s'
  print('PASS: an app without its own title bar keeps Omarchy\'s', flush=True)

  gtk = start([sys.executable, '-I', '-c', GTK4], {'GDK_BACKEND': 'wayland'})
  buttons_work('gtk4', gtk, 115, 69, 23, 23)
  gtk = start([sys.executable, '-I', '-c', GTK4], {'GDK_BACKEND': 'x11', 'DISPLAY': x11_display()})
  assert n.client(gtk)['xwayland']
  n.capture('gtk4-x11')
  # As Amazon WorkSpaces; twice the size, as Omarchy has X11 GTK apps here.
  double = 2 if os.environ.get('GDK_SCALE') == '2' else 1
  buttons_work('gtk4-x11', gtk, *(p * double for p in (115, 69, 23, 23)))

  # GTK 3 on X11 says whether it draws its own.
  gtk3 = GTK4.replace("'4.0'", "'3.0'").replace('w.present()', 'w.show_all()')
  own = gtk3.replace('Gtk.HeaderBar()', 'Gtk.HeaderBar(show_close_button=True)')
  for name, code, wanted in (('header bar', own, True), ('none', gtk3.replace('  w.set_titlebar(Gtk.HeaderBar())\n', ''), False)):
    gtk = start([sys.executable, '-I', '-c', code], {'GDK_BACKEND': 'x11', 'DISPLAY': x11_display()})
    n.capture('gtk3-x11-' + name.replace(' ', '-'))
    assert (bar(gtk) == 0) == wanted, f'GTK 3 on X11, {name}: {bar(gtk)}'
    n.ctl('dispatch', f'hl.dsp.window.close({{ window = "address:{gtk}" }})')
    time.sleep(1)
  print('PASS: gtk3 on X11 keeps Omarchy\'s title bar unless it draws its own', flush=True)

  # And on Wayland: a window with a header bar draws its own, a plain one asks
  # for the system's.
  for name, code, wanted in (('header bar', own, True), ('none', gtk3.replace('  w.set_titlebar(Gtk.HeaderBar())\n', ''), False)):
    gtk = start([sys.executable, '-I', '-c', code], {'GDK_BACKEND': 'wayland'})
    n.capture('gtk3-wayland-' + name.replace(' ', '-'))
    assert (bar(gtk) == 0) == wanted, f'GTK 3 on Wayland, {name}: {bar(gtk)}'
    n.ctl('dispatch', f'hl.dsp.window.close({{ window = "address:{gtk}" }})')
    time.sleep(1)
  print('PASS: gtk3 on Wayland keeps Omarchy\'s title bar unless it draws its own', flush=True)
  if shutil.which('filezilla'):
    filezilla = start(['filezilla'], {'GDK_BACKEND': 'wayland', 'XDG_DATA_HOME': str(home / '.local/share'), 'XDG_CACHE_HOME': str(home / '.cache')})
    n.capture('filezilla')
    assert bar(filezilla) > 0, 'FileZilla has no title bar of its own'
    # One marked wrongly before (an older version) is put right by a reload.
    n.ctl('dispatch', f'hl.dsp.window.tag({{ tag = "+windows-like-own-frame", window = "address:{filezilla}" }})')
    time.sleep(1)
    assert bar(filezilla) == 0, 'marked as drawing its own'
    n.ctl('reload')
    time.sleep(2)
    assert bar(filezilla) > 0, 'and put right'
    for c in n.clients():
      if c['class'].lower() == 'filezilla':
        n.ctl('dispatch', f'hl.dsp.window.close({{ window = "address:{c["address"]}" }})')
    time.sleep(1.5)
    print('PASS: filezilla has Omarchy\'s title bar', flush=True)

  # Electron apps known to have the three buttons, in profiles of their own.
  if shutil.which('obsidian'):
    buttons_work('obsidian', start(['obsidian', f'--user-data-dir={artifacts}/obsidian']), 110, 66, 22, 15)
  if shutil.which('code'):
    for style in ('custom', 'native'):
      profile = artifacts / f'code-{style}'
      shutil.rmtree(profile, ignore_errors=True)
      (profile / 'User').mkdir(parents=True)
      (profile / 'User/settings.json').write_text(json.dumps({'window.titleBarStyle': style, 'workbench.startupEditor': 'none', 'window.commandCenter': False, 'window.menuBarVisibility': 'compact'}))
      code = start(['code', '--new-window', '--disable-extensions', '--skip-welcome', f'--user-data-dir={profile}', f'--extensions-dir={artifacts}/code-extensions'])
      time.sleep(4)
      if style == 'custom':
        buttons_work('code', code, 80, 48, 16, 18, grab=250)
      else:
        n.capture('code-native')
        assert bar(code) > 0, 'VS Code set to the system title bar has Omarchy\'s'
        n.ctl('dispatch', f'hl.dsp.window.close({{ window = "address:{code}" }})')
        time.sleep(1)
        print('PASS: code: Omarchy\'s title bar when set to the system\'s', flush=True)

  # The plugin unloaded and loaded again with a window open, as an update does.
  gtk = start([sys.executable, '-I', '-c', GTK4], {'GDK_BACKEND': 'wayland'})
  n.ctl('plugin', 'unload', env['OMARCHY_WINDOWS_LIKE_NATIVE'])
  time.sleep(1)
  n.ctl('plugin', 'load', env['OMARCHY_WINDOWS_LIKE_NATIVE'])
  time.sleep(2)
  buttons_work('gtk4-reloaded', gtk, 115, 69, 23, 23)

  if shutil.which('google-chrome-stable'):
    profile = artifacts / 'chrome'
    shutil.rmtree(profile, ignore_errors=True)
    (profile / 'Default').mkdir(parents=True)
    (profile / 'Default/Preferences').write_text(json.dumps({'browser': {'custom_chrome_frame': True, 'window_placement': {
      'maximized': True, 'left': 0, 'top': 0, 'right': 1000, 'bottom': 700, 'work_area_left': 0, 'work_area_top': 0, 'work_area_right': 1280, 'work_area_bottom': 800}}}))
    (profile / 'First Run').write_text('')
    k = len(n.events)
    chrome = start(['google-chrome-stable', '--ozone-platform=wayland', '--no-first-run', '--no-default-browser-check',
                    '--disable-extensions', '--password-store=basic', f'--user-data-dir={profile}', 'about:blank'])
    assert not asked_maximize(n.events[k:], chrome), 'opening is no click on maximize'
    k = len(n.events)
    n.shortcut('F11')
    time.sleep(1.5)
    assert n.client(chrome)['fullscreen'] >= 2, 'F11 is fullscreen'
    n.shortcut('F11')
    time.sleep(1.5)
    assert n.client(chrome)['fullscreen'] == 0, 'and back'
    assert not asked_maximize(n.events[k:], chrome), 'leaving fullscreen is no click on maximize'
    print('PASS: chrome opening and leaving fullscreen maximize nothing', flush=True)
    buttons_work('chrome', chrome, 83, 51, 18, 20, grab=500)
print('ALL PASS', flush=True)
