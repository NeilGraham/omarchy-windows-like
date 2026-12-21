"""Looks at Settings and at Files on a real screen: runs the built app, and
Files (Folio) with this package's plugin, inside a disposable nested Hyprland
(tests/nested.py) and takes screenshots with grim. This is how the pages are
checked by eye; bin/test checks what they do.

Usage: python -I app/tests/onscreen.py [pages|files|taskmanager|explorer|all] [output-folder]

  pages   the Compatibility page (top and further down), Installed programs,
          the list of what a program left behind, Separate Windows, a
          program's options, and the Setting up Windows window, against
          tests/data/fake-compat.sh
  files   Files with the plugin: a file a Windows program made (the details
          column and the right-click entry, which is then chosen), the This PC
          section, and a .bat opened from Files with Enter, which goes through
          the real runner (the Wine layer; needs wine) into a throwaway
          Windows
  explorer  File Explorer in a made-up home: Home, This PC (the real
          drives), a folder in Details and Large icons, a search, the
          right-click menu, Properties and the shortcuts
  taskmanager  Task Manager on what is really running: Processes (and a group
          opened, and a search), Performance (the processor both ways, memory,
          a disk, the network, a graphics card), Details and Services

Screenshots go to the output folder (~/.cache/owl-verify/onscreen unless
given). Needs app/bin/build to have run, and Hyprland, grim and wtype. Nothing
real is touched: the home is a temporary folder under ~/.cache, Files runs on
a session bus of its own (dbus-run-session), Settings is a stand-in that
writes down how it was started, and no X display is passed on, so nothing
opens on the real screen.

The nested compositor runs headless: it opens no window on the real session,
and what it shows is on an output of its own that only grim sees. (With
OWL_ONSCREEN_VISIBLE=1 it is a window on the real screen instead, which
flickers as the windows inside are moved about.) An output is only drawn when
something on it changes, so each screenshot shifts the window a few pixels
until a frame is drawn.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.dont_write_bytecode = True
APP = Path(__file__).resolve().parents[1]
REPO = APP.parent
sys.path.insert(0, str(REPO / 'tests'))
from nested import Nested  # noqa: E402

what = sys.argv[1] if len(sys.argv) > 1 else 'all'
out = Path(sys.argv[2]) if len(sys.argv) > 2 else Path.home() / '.cache/owl-verify/onscreen'
out.mkdir(parents=True, exist_ok=True)
settings_app = APP / 'build/windows-like-settings'
if not settings_app.exists():
  sys.exit('run app/bin/build first')
real_home = Path.home()
work = Path(tempfile.mkdtemp(prefix='owl-onscreen-', dir=real_home / '.cache'))
OUTPUT = 'owl-shots'
# Where the output is among the nested session's (OWL_OUTPUT_AT=0x2000: not at x 0).
OUTPUT_AT = os.environ.get('OWL_OUTPUT_AT', '1280x0')

EXTRA = f'''
hl.monitor({{ output = "{OUTPUT}", mode = "1280x800@60", position = "{OUTPUT_AT}", scale = 1 }})
hl.window_rule({{ name = "settings-size", match = {{ class = "windows-like-settings", title = "Settings" }}, float = true, size = {{ 1040, 720 }}, center = true }})
hl.window_rule({{ name = "setup-size", match = {{ class = "windows-like-settings", title = "Setting up Windows" }}, float = true, size = {{ 460, 260 }}, center = true }})
hl.window_rule({{ name = "task-manager-size", match = {{ class = "windows-like-task-manager" }}, float = true, size = {{ 1120, 740 }}, center = true }})
hl.window_rule({{ name = "files-size", match = {{ class = "folio" }}, float = true, size = {{ 1100, 720 }}, center = true }})
hl.window_rule({{ name = "explorer-size", match = {{ class = "windows-like-file-explorer" }}, float = true, size = {{ 1180, 760 }}, center = true }})
hl.window_rule({{ name = "explorer-info", match = {{ class = "windows-like-file-explorer", title = "^.* Info$" }}, float = true, size = {{ 400, 560 }}, center = true }})
'''


def scratch_home(name):
  """A home with the theme and fonts of the real one and nothing else."""
  home = work / name
  (home / '.local/state/omarchy').mkdir(parents=True)
  (home / '.local/state/omarchy/current').symlink_to(real_home / '.local/state/omarchy/current')
  for keep in ('.config/fontconfig', '.local/share/fonts'):
    if (real_home / keep).exists():
      (home / keep).parent.mkdir(parents=True, exist_ok=True)
      (home / keep).symlink_to(real_home / keep)
  return home


class Screen:
  """The windows started in the nested compositor, and screenshots of them."""
  def __init__(self, n):
    self.n = n
    self.address = None
    self.log = (out / 'apps.log').open('w')
    n.ctl('output', 'create', 'headless', OUTPUT)
    time.sleep(1)

  def start(self, argv, env, settle=2.5):
    self.n.ctl('dispatch', f'hl.dsp.focus({{ monitor = "{OUTPUT}" }})')
    time.sleep(.3)
    before = {c['address'] for c in self.n.clients()}
    proc = subprocess.Popen(argv, env=env, stdout=self.log, stderr=self.log)
    self.n._clients.append(proc)
    for _ in range(100):
      new = [c for c in self.n.clients() if c['address'] not in before]
      if new:
        time.sleep(settle)
        self.address = new[0]['address']
        return proc
      time.sleep(.1)
    raise RuntimeError(f'no window from {argv[0]}; see {out}/apps.log')

  def stop(self, proc):
    proc.terminate()
    try:
      proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
      proc.kill()
    self.n._clients.remove(proc)
    time.sleep(.5)

  def titles(self):
    return [(c['class'], c['title']) for c in self.n.clients()]

  def capture(self, name):
    target = out / f'{name}.png'
    target.unlink(missing_ok=True)
    grim = subprocess.Popen(['grim', '-o', OUTPUT, str(target)], env=self.n.env)
    window = next((c for c in self.n.clients() if c['address'] == self.address), None)
    for attempt in range(120):
      if grim.poll() is not None:
        print('captured', target, flush=True)
        return
      if window:
        x, y = window['at']
        self.n.ctl('dispatch', 'hl.dsp.window.move({ x = %d, y = %d, window = "address:%s" })'
                   % (x + 3 * ((attempt + 1) % 2), y, window['address']))
      time.sleep(.25)
    grim.kill()
    print('NOT CAPTURED', name, flush=True)

  def key(self, *keys, wait=.5):
    """key('Down'), key('alt', 'Return'): the last one tapped with the others held."""
    *mods, last = keys
    argv = ['wtype']
    for m in mods:
      argv += ['-M', m]
    argv += ['-k', last]
    for m in reversed(mods):
      argv += ['-m', m]
    subprocess.run(argv, env=self.n.env, check=True, timeout=10)
    time.sleep(wait)

  def type(self, text, wait=.5):
    subprocess.run(['wtype', text], env=self.n.env, check=True, timeout=10)
    time.sleep(wait)


def pages(screen):
  """Settings > Compatibility against the stand-in command."""
  state, root, home = work / 'state', work / 'root', scratch_home('settings-home')
  (root / 'bin').mkdir(parents=True)
  (root / 'config').mkdir()
  (state / 'Programs').mkdir(parents=True)
  (state / 'windows/drive_c').mkdir(parents=True)
  shutil.copy(REPO / 'config/defaults.json', root / 'config/defaults.json')
  fake = root / 'bin/omarchy-windows-like'
  fake.write_text('#!/bin/sh\n' + (APP / 'tests/data/fake-compat.sh').read_text().replace('@DIR@', str(state)))
  fake.chmod(0o755)
  (state / 'status.json').write_text(json.dumps({
    'ready': True, 'layer': 'proton', 'version': 'latest',
    'resolved': {'kind': 'proton', 'name': 'UMU-Proton-11.0-2e', 'path': '/x'}, 'missing': [],
    'prefix': {'path': str(state / 'windows'), 'exists': True, 'size': 269484032, 'layer': 'proton'},
    'folders': {'programs': {'path': '/home/me/Programs', 'size': 5242880, 'exists': True},
                'data': {'path': '/home/me/.local/share/windows', 'size': 1536, 'exists': True},
                'saves': {'path': '/home/me/Games/Saves', 'size': 0, 'exists': False},
                'temp': {'path': '/home/me/.cache/windows/temp', 'size': 0, 'exists': True}},
    'running': [], 'handlesFiles': True, 'wayland': {'supported': True, 'reason': ''}}))
  env = dict(screen.n.env, HOME=str(home), XDG_CACHE_HOME=str(work / 'cache'), OMARCHY_WINDOWS_LIKE_ROOT=str(root),
             QT_QPA_PLATFORM='wayland')
  for name in ('OWL_STATE_DIR', 'XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'DISPLAY'):
    env.pop(name, None)
  app = str(settings_app)

  proc = screen.start([app, '--page', 'compatibility'], env)
  screen.capture('compatibility-1')
  # Further down: find a card by name, as a person would (Ctrl+F, its name, Enter).
  for shot, query in (('compatibility-2', 'Snapshots kept'), ('compatibility-3', 'Tools'), ('compatibility-4', 'Open logs')):
    screen.key('ctrl', 'f')
    screen.type(query)
    screen.key('Return', wait=1.8)
    screen.capture(shot)
  screen.stop(proc)

  proc = screen.start([app, '--page', 'compatibility/programs'], env)
  screen.capture('installed-programs')
  # Tab to Notepad++'s Remove leftovers (the search field, then each button), and press it.
  for _ in range(7):
    screen.key('Tab', wait=.15)
  screen.key('space', wait=1.5)
  screen.capture('leftovers-dialog')
  screen.stop(proc)

  for page, shot in (('compatibility/environments', 'separate-windows'), ('compatibility/program/oldgame', 'program-options')):
    proc = screen.start([app, '--page', page], env)
    screen.capture(shot)
    screen.stop(proc)

  progress = work / 'progress.json'
  progress.write_text(json.dumps({'stage': 'downloading', 'text': 'Downloading Proton (1.4 GB)…',
                                  'detail': 'UMU-Proton-11.0-2e, 38 %', 'pid': os.getpid(), 'log': str(work / 'run.log')}))
  proc = screen.start([app, '--setup-progress', str(progress)], env)
  screen.capture('setup-progress')
  progress.write_text(json.dumps({'stage': 'failed', 'text': 'The download stopped: the connection was lost.',
                                  'detail': 'UMU-Proton-11.0-2e', 'pid': os.getpid(), 'log': str(work / 'run.log')}))
  time.sleep(1.2)
  screen.capture('setup-failed')
  screen.stop(proc)


def task_manager(screen):
  """Task Manager, page by page, on the processes and devices there really are."""
  home = scratch_home('task-manager-home')
  env = dict(screen.n.env, HOME=str(home), QT_QPA_PLATFORM='wayland')
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'DISPLAY'):
    env.pop(name, None)
  # Something with a window and something under it, for Apps.
  screen.n.open_window(title='A terminal', app_id='foot', command=('sh', '-c', 'sleep 300 & sleep 300'))
  proc = screen.start([str(settings_app), '--task-manager'], env, settle=5)
  screen.capture('task-manager-processes')
  # Onto the first app, and open it.
  screen.key('Down')
  screen.key('Right', wait=1)
  screen.capture('task-manager-group-open')
  screen.key('ctrl', 'f')
  screen.type('sleep', wait=1.5)
  screen.capture('task-manager-search')
  screen.key('Escape')
  # The menu on a row (the Menu key), and the commands' View drop-down.
  screen.key('Down', wait=.5)
  screen.key('shift', 'F10', wait=1)
  screen.capture('task-manager-row-menu')
  screen.key('Escape')
  screen.key('ctrl', '2', wait=4)
  screen.capture('task-manager-cpu')
  # Down the devices: memory, then each disk, connection and graphics card.
  screen.key('Tab')
  for shot in range(1, int(os.environ.get('OWL_DEVICES', '10'))):
    screen.key('Down', wait=1.5)
    screen.capture(f'task-manager-device-{shot}')
  screen.key('ctrl', '3', wait=2)
  screen.capture('task-manager-startup')
  screen.key('ctrl', '4', wait=1.5)
  screen.capture('task-manager-users')
  screen.key('ctrl', '5', wait=1.5)
  screen.capture('task-manager-details')
  screen.key('ctrl', '6', wait=2.5)
  screen.capture('task-manager-services')
  screen.key('ctrl', '7', wait=1)
  screen.capture('task-manager-settings')
  screen.key('ctrl', 'n', wait=1)
  screen.capture('task-manager-run')
  screen.key('Escape')
  screen.key('question', wait=1)
  screen.capture('task-manager-shortcuts')
  screen.stop(proc)


def file_explorer(screen):
  """File Explorer around a home with folders, pictures and documents in it."""
  home = scratch_home('explorer-home')
  for folder in ('Desktop', 'Documents/Taxes 2025', 'Documents/Recipes', 'Downloads', 'Music', 'Pictures/Holiday', 'Videos', 'Projects/site'):
    (home / folder).mkdir(parents=True, exist_ok=True)
  pictures = sorted(Path('/usr/share/icons/hicolor/256x256/apps').glob('*.png'))[:9]
  for i, picture in enumerate(pictures):
    shutil.copy(picture, home / 'Pictures' / f'IMG_{2040 + i}.png')
  (home / 'Documents/Budget.csv').write_text('month,amount\njan,10\n' * 200)
  (home / 'Documents/Letter to the council.md').write_text('# Dear council\n\nThe bins.\n')
  (home / 'Documents/notes.txt').write_text('remember the milk\n')
  manual = Path('/usr/share/doc/speex/manual.pdf')
  if manual.exists():
    shutil.copy(manual, home / 'Documents/Manual.pdf')
  (home / 'Downloads/setup.exe').write_bytes(b'MZ' + bytes(4096))
  (home / 'Downloads/archive.tar.gz').write_bytes(bytes(20000))
  (home / 'Projects/site/index.html').write_text('<html></html>\n')
  (home / '.bashrc').write_text('# hidden\n')
  # A short video, for Get Info's preview and length.
  if shutil.which('ffmpeg'):
    subprocess.run(['ffmpeg', '-v', 'quiet', '-f', 'lavfi', '-i', 'testsrc=duration=8:size=640x360:rate=30', '-f', 'lavfi',
                    '-i', 'sine=frequency=440:duration=8', '-shortest', '-metadata', 'title=Test pattern',
                    str(home / 'Videos/clip.mp4')], check=False)
  recent = home / '.local/share/recently-used.xbel'
  recent.parent.mkdir(parents=True, exist_ok=True)
  marks = ''.join(f'<bookmark href="file://{home}/{p}" added="2026-12-0{i + 1}T10:00:00Z" modified="2026-12-0{i + 1}T10:00:00Z" visited="2026-12-0{i + 1}T10:00:00Z"/>'
                  for i, p in enumerate(('Documents/notes.txt', 'Pictures/IMG_2041.png', 'Documents/Budget.csv')))
  recent.write_text(f'<?xml version="1.0"?><xbel version="1.0">{marks}</xbel>')
  # Its warnings go to apps.log rather than the journal.
  env = dict(screen.n.env, HOME=str(home), QT_QPA_PLATFORM='wayland', QT_FORCE_STDERR_LOGGING='1')
  if os.environ.get('OWL_POPUP_DEBUG'):
    env['OWL_POPUP_DEBUG'] = '1'
  if os.environ.get('QT_LOGGING_RULES'):
    env['QT_LOGGING_RULES'] = os.environ['QT_LOGGING_RULES']
  if os.environ.get('WAYLAND_DEBUG'):
    env['WAYLAND_DEBUG'] = os.environ['WAYLAND_DEBUG']
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XDG_CACHE_HOME', 'DISPLAY'):
    env.pop(name, None)

  proc = screen.start([str(settings_app), '--file-explorer'], env, settle=3)
  screen.capture('explorer-home')
  for shot, address in (('explorer-this-pc', 'This PC'), ('explorer-details', str(home / 'Documents'))):
    screen.key('ctrl', 'l')
    screen.type(address)
    screen.key('Return', wait=1.5)
    screen.capture(shot)
  screen.key('Down', wait=.3)
  screen.key('Down', wait=.3)
  screen.key('Down', wait=.6)
  screen.capture('explorer-selected')
  screen.key('Menu', wait=1)
  screen.key('Down', wait=.6)
  screen.capture('explorer-menu')
  screen.key('Escape', wait=.5)
  # Open with: a submenu beside its line (keys first: a screenshot moves the
  # window, which takes the keys back from the menu).
  screen.key('Menu', wait=1)
  screen.key('Down', wait=.3)
  screen.key('Down', wait=.3)
  screen.key('Right', wait=1)
  screen.capture('explorer-submenu')
  screen.key('Escape', wait=.3)
  screen.key('Escape', wait=.3)
  screen.key('Escape')
  # Windows' full menu: Shift + F10 opens it at once.
  screen.key('shift', 'F10', wait=1)
  screen.capture('explorer-menu-full')
  screen.key('Escape')
  # A folder's menu, and Open with Code where VS Code is installed.
  screen.key('Home', wait=.5)
  screen.key('Menu', wait=1)
  screen.capture('explorer-folder-menu')
  screen.key('Escape')
  screen.key('Down', wait=.3)
  screen.key('Down', wait=.3)
  screen.key('Down', wait=.6)
  def info_window():
    """The Info window just opened, brought to the output the shots are of
    (it opens on the monitor under the pointer, here the hidden one)."""
    time.sleep(1)
    window = next((c for c in screen.n.clients() if c['title'].endswith(' Info')), None)
    if not window:
      return explorer
    screen.n.ctl('dispatch', 'hl.dsp.window.move({ monitor = "%s", window = "address:%s" })' % (OUTPUT, window['address']))
    screen.n.ctl('dispatch', 'hl.dsp.focus({ window = "address:%s" })' % window['address'])
    time.sleep(1)
    return window['address']

  # Get Info: a window of its own, over the explorer.
  explorer = screen.address
  screen.key('alt', 'Return', wait=2.5)
  screen.address = info_window()
  screen.capture('explorer-info-text')
  # Renaming from the name at the top (F2 does what a click on it does).
  screen.key('F2', wait=.8)
  screen.type('Letter to the mayor', wait=.8)
  screen.capture('explorer-info-rename')
  screen.key('Escape', wait=.5)
  screen.key('Escape', wait=1)
  screen.address = explorer
  # A PDF: its first page, on paper.
  screen.n.ctl('dispatch', 'hl.dsp.focus({ window = "address:%s" })' % explorer)
  screen.key('Down', wait=.3)
  screen.key('ctrl', 'i', wait=2.5)
  screen.address = info_window()
  screen.capture('explorer-info-pdf')
  screen.key('Escape', wait=1)
  screen.address = explorer
  screen.n.ctl('dispatch', 'hl.dsp.focus({ window = "address:%s" })' % explorer)
  screen.key('ctrl', 'l')
  screen.type(str(home / 'Videos'))
  screen.key('Return', wait=1.5)
  screen.key('Down', wait=.5)
  screen.key('ctrl', 'i', wait=4)
  screen.address = info_window()
  screen.capture('explorer-info-video')
  # Sections open and close (Tab to one, Space), and the window stays as it is.
  for _ in range(5):
    screen.key('Tab', wait=.15)
  screen.key('space', wait=1)
  screen.capture('explorer-info-section')
  screen.key('Escape', wait=1)
  screen.n.ctl('dispatch', 'hl.dsp.focus({ window = "address:%s" })' % explorer)
  screen.address = explorer
  screen.key('ctrl', 'l')
  screen.type(str(home / 'Pictures'))
  screen.key('Return', wait=1)
  screen.key('ctrl', 'shift', '2', wait=2.5)
  screen.capture('explorer-large-icons')
  screen.key('ctrl', 'shift', '7', wait=1.5)
  screen.capture('explorer-tiles')
  screen.key('ctrl', 'shift', '6', wait=.5)
  screen.key('alt', 'Up', wait=1)
  screen.key('ctrl', 'f')
  screen.type('t', wait=2)
  screen.capture('explorer-search')
  screen.key('Escape', wait=.5)
  screen.key('ctrl', 'h', wait=1)
  screen.capture('explorer-hidden')
  screen.key('F1', wait=1)
  screen.capture('explorer-shortcuts')
  screen.stop(proc)


def desktop(screen):
  """The desktop: the desktop folder's icons over the wallpaper, and its menus
  (opened by themselves, OWL_DESKTOP_DEMO: nothing here can click)."""
  home = scratch_home('desktop-home')
  d = home / 'Desktop'
  d.mkdir(parents=True, exist_ok=True)
  for name in ('Taxes 2025', 'Photos'):
    (d / name).mkdir(exist_ok=True)
  (d / 'Report.pdf').write_bytes(b'%PDF-1.4\n%%EOF\n')
  (d / 'notes.txt').write_text('remember the milk\n')
  (d / 'budget.csv').write_text('a,b\n1,2\n')
  (d / 'setup.exe').write_bytes(b'MZ' + bytes(2048))
  # The icons on the output the screenshots are of.
  conf = home / '.config/omarchy-windows-like'
  conf.mkdir(parents=True, exist_ok=True)
  (conf / 'file-explorer.ini').write_text(f'[desktop]\nscreen={OUTPUT}\n')
  env = dict(screen.n.env, HOME=str(home), QT_QPA_PLATFORM='wayland', QT_FORCE_STDERR_LOGGING='1')
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XDG_CACHE_HOME', 'DISPLAY'):
    env.pop(name, None)
  # A small window out of the way: the screenshots move one to make the
  # output draw a frame, and the desktop is a layer, not a window.
  screen.n.ctl('dispatch', f'hl.dsp.focus({{ monitor = "{OUTPUT}" }})')
  nudge = screen.n.open_window(title='nudge', app_id='owl-nudge')
  screen.n.ctl('dispatch', 'hl.dsp.window.float({ action = "enable", window = "address:%s" })' % nudge['address'])
  screen.n.ctl('dispatch', 'hl.dsp.window.resize({ x = 160, y = 90, window = "address:%s" })' % nudge['address'])
  x, y = (int(v) for v in OUTPUT_AT.split('x'))
  screen.n.ctl('dispatch', 'hl.dsp.window.move({ x = %d, y = %d, window = "address:%s" })' % (x + 1100, y + 690, nudge['address']))
  screen.address = nudge['address']
  demos = os.environ.get('OWL_DESKTOP_DEMOS', ',menu,classic,item,new,view').split(',')
  for demo in demos:
    proc = subprocess.Popen([str(settings_app), '--desktop'], env=dict(env, OWL_DESKTOP_DEMO=demo), stdout=screen.log, stderr=screen.log)
    screen.n._clients.append(proc)
    time.sleep(4)
    if os.environ.get('OWL_DESKTOP_DEBUG'):
      (out / f'layers-{demo or "plain"}.json').write_text(str(screen.n.ctl('-j', 'layers')) + '\n' + str(screen.n.ctl('-j', 'monitors')))
    screen.capture('desktop' + ('-' + demo if demo else ''))
    screen.stop(proc)


def files(screen):
  """Files (Folio) with the plugin, and a Windows program opened from it."""
  if not shutil.which('folio'):
    print('SKIPPED files: folio is not installed', flush=True)
    return
  home, stubs = scratch_home('files-home'), work / 'stubs'
  stubs.mkdir()
  started = work / 'started.log'
  # Settings is a stand-in that writes down how it was started; the window
  # the runner shows while Windows is set up is the real one.
  (stubs / 'windows-like-settings').write_text(
    f'#!/bin/sh\ncase "$1" in --setup-progress) exec {settings_app} "$@" ;; esac\necho "$*" >> {started}\n')
  (stubs / 'windows-like-settings').chmod(0o755)
  # uwsm-app would start it in the real session: here it just runs what it is given.
  (stubs / 'uwsm-app').write_text('#!/bin/sh\n[ "$1" = "--" ] && shift\nexec "$@"\n')
  (stubs / 'uwsm-app').chmod(0o755)

  # A file 7-Zip made, with its mark and the record of the install.
  made = home / 'Programs/7-Zip/7z.dll'
  made.parent.mkdir(parents=True)
  made.write_text('made by a Windows program\n')
  (made.parent / 'readme.txt').write_text('no mark on this one\n')
  os.setxattr(made, 'user.windows-like.program', b'7-zip')
  record = home / '.local/state/omarchy-windows-like/compat/installs/7-zip.json'
  record.parent.mkdir(parents=True)
  record.write_text(json.dumps({'id': '7-zip', 'name': '7-Zip 23.01 (x64)'}))
  # A Windows program to open: any small .exe with a window (PuTTY, here).
  program = Path(os.environ.get('OWL_EXE') or real_home / '.cache/owl-compat-phase0/dl/putty.exe')
  downloads = home / 'Downloads'
  downloads.mkdir()
  if program.exists():
    shutil.copy(program, downloads / program.name)
  settings = home / '.config/omarchy-windows-like/settings.json'
  settings.parent.mkdir(parents=True)

  env = dict(screen.n.env, HOME=str(home), PATH=f'{stubs}:{os.environ["PATH"]}', OMARCHY_WINDOWS_LIKE_ROOT=str(REPO),
             FOLIO_PLUGINS_PATH=str(APP / 'folio'), OWL_COMPAT_NOTIFY='0', OWL_SETTINGS_APP=str(stubs / 'windows-like-settings'),
             QT_QPA_PLATFORM='wayland', GDK_BACKEND='wayland')
  for name in list(env):
    if name.startswith(('OWL_XDG_', 'XDG_CONFIG', 'XDG_DATA_HOME', 'XDG_STATE', 'XDG_CACHE')) or name in (
        'DISPLAY', 'OWL_STATE_DIR', 'OWL_DATA_DIR', 'OWL_SETTINGS', 'OWL_APPLICATIONS_DIR', 'OWL_MIMEAPPS', 'DBUS_SESSION_BUS_ADDRESS'):
      del env[name]
  cli = str(REPO / 'bin/omarchy-windows-like')
  # The Wine layer that is installed: with the home moved, Proton and its
  # runtime would be downloaded again.
  layers = json.loads(subprocess.run([cli, 'compat', 'layers', '--json'], env=env, capture_output=True, text=True).stdout or '[]')
  layer = os.environ.get('OWL_LAYER') or next((l['id'] for l in layers if l.get('kind') == 'wine' and l.get('available')), 'wine')
  # Wine's own Wayland driver: the nested compositor has no XWayland, and no X
  # display is passed on, so that nothing opens on the real screen.
  settings.write_text(json.dumps({'compatibility': {'layer': layer, 'wayland': True}}))
  print('layer:', layer, flush=True)
  done = subprocess.run([cli, 'compat', 'associate', 'on'], env=env, capture_output=True, text=True)
  print('associate on:', done.returncode, done.stdout.strip(), done.stderr.strip(), flush=True)
  print('mimeapps:', (home / '.config/mimeapps.list').read_text() if (home / '.config/mimeapps.list').exists() else 'none', flush=True)

  proc = screen.start(['dbus-run-session', '--', 'folio', str(made.parent)], env, settle=4)
  print('windows:', screen.titles(), flush=True)
  screen.capture('files-folder')
  # The columns layout has the details column; the first file is the marked one.
  screen.key('ctrl', '1', wait=1)
  screen.key('Home')
  screen.key('Down', wait=.3)
  screen.key('Up', wait=1.5)
  screen.capture('files-details')
  screen.key('alt', 'Return', wait=1.2)
  screen.capture('files-menu')
  # Down to Windows Program, the tenth entry for a file in Folio 0.8 (the
  # screenshot shows which one is lit), and choose it.
  for _ in range(int(os.environ.get('OWL_MENU_DOWN', '10'))):
    screen.key('Down', wait=.15)
  screen.capture('files-menu-entry')
  screen.key('Return', wait=2)
  print('Settings started with:', started.read_text().strip() if started.exists() else 'NOTHING', flush=True)
  screen.key('Escape')

  # The Windows program: go to Downloads, select it, Enter (what a double click does).
  if not program.exists():
    print('SKIPPED opening a Windows program: no', program, '(set OWL_EXE to an .exe)', flush=True)
  else:
    screen.key('ctrl', 'l')
    screen.type(str(downloads))
    screen.key('Return', wait=2)
    screen.key('Home')
    screen.key('Down', wait=.3)
    screen.key('Up', wait=1)
    screen.capture('files-downloads')
    known = {c['address'] for c in screen.n.clients()}
    screen.key('Return', wait=1)
    folio, prompted, setting_up, opened = screen.address, False, False, None
    for second in range(300):
      clients = screen.n.clients()
      new = [c for c in clients if c['address'] not in known]
      if second % 10 == 0 or new:
        print(second, 's:', [(c['class'], c['title']) for c in new], flush=True)
      for c in new:
        known.add(c['address'])
        screen.address = c['address']
        # Wherever it opened, bring it to the output the screenshots are of.
        screen.n.ctl('dispatch', 'hl.dsp.window.move({ monitor = "%s", window = "address:%s" })' % (OUTPUT, c['address']))
        time.sleep(1.5)
        if c['class'] == 'wineboot.exe':
          # Wine saying it is making the Windows system; the program comes after.
          setting_up = True
          screen.capture('files-wine-setting-up')
        elif 'Run this Windows program' in c['title']:
          prompted = True
          screen.capture('files-run-prompt')
          screen.n.ctl('dispatch', 'hl.dsp.focus({ window = "address:%s" })' % c['address'])
          time.sleep(.3)
          screen.key('Return')
        elif c['title'] == 'Setting up Windows':
          setting_up = True
          screen.capture('files-setting-up')
        else:
          opened = c
          screen.capture('files-program-window')
        screen.address = folio
      if opened:
        break
      time.sleep(1)
    print('prompted:', prompted, '| setup window:', setting_up, '| the program:',
          (opened['class'], opened['title'], opened['size']) if opened else 'NO WINDOW', flush=True)
    status = subprocess.run([cli, 'compat', 'status', '--json'], env=env, capture_output=True, text=True, timeout=60)
    try:
      answer = json.loads(status.stdout)
      print('runner says running:', answer.get('running'), '| prefix:', answer.get('prefix'), flush=True)
    except ValueError:
      print('status:', status.stdout[-300:], status.stderr[-300:], flush=True)
    if not opened:
      for log in sorted((home / '.local/state/omarchy-windows-like').glob('**/*.log'))[-2:]:
        print(log, log.read_text(errors='replace')[-1500:], flush=True)
  # Close what Wine left running in the throwaway Windows.
  subprocess.run([cli, 'compat', 'kill'], env=env, capture_output=True, text=True, timeout=60)
  screen.stop(proc)
  # Files' session bus brought up the document portal and gvfs, which mount
  # themselves in the nested session's runtime folder; let go of them so it can be removed.
  time.sleep(1)
  for mount in ('doc', 'gvfs'):
    subprocess.run(['fusermount3', '-u', '-z', str(screen.n.scratch / mount)], capture_output=True)


try:
  # Headless: the nested compositor opens no window on the real session, so
  # nothing shows (or flickers) on the screen in use. tests/nested.py asks
  # for a window there, so Hyprland is started through a stand-in of the
  # same name that asks for the headless backend instead.
  # OWL_ONSCREEN_VISIBLE=1 leaves it a window, to watch it work.
  if not os.environ.get('OWL_ONSCREEN_VISIBLE'):
    shim = work / 'headless'
    shim.mkdir()
    (shim / 'Hyprland').write_text(f'#!/bin/sh\nAQ_BACKEND=headless exec {shutil.which("Hyprland")} "$@"\n')
    (shim / 'Hyprland').chmod(0o755)
    os.environ['PATH'] = f'{shim}:{os.environ["PATH"]}'
  with Nested(out, extra_config=EXTRA) as n:
    screen = Screen(n)
    if what in ('pages', 'all'):
      pages(screen)
    if what in ('taskmanager', 'all'):
      task_manager(screen)
    if what in ('explorer', 'all'):
      file_explorer(screen)
    if what in ('desktop', 'all'):
      desktop(screen)
    if what in ('files', 'all'):
      files(screen)
    screen.log.close()
finally:
  # Wine may still be writing as it shuts down: give it a moment, then again.
  for _ in range(5):
    shutil.rmtree(work, ignore_errors=True)
    if not work.exists():
      break
    time.sleep(2)
  if work.exists():
    print('left behind:', work, flush=True)
print('screenshots in', out, flush=True)
