"""Runs a Windows file in place under the chosen layer, in the one prefix,
and keeps the record of what the run created."""
import fcntl
import os
import platform
import re
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import urllib.parse
from contextlib import contextmanager
from pathlib import Path

from . import anticheat, dxc, folders, gog, journal, layers, lnk, pe, prefix, registry, shortcuts, steam, versions, vulkan
from .config import read_json, write_json

# compatibility.windowsVersion, as winecfg names them.
WINDOWS_VERSIONS = ('win11', 'win10', 'win81', 'win7')
TOOLS = ('winecfg', 'regedit', 'control', 'uninstaller', 'taskmgr', 'explorer', 'winetricks', 'cmd')
INSTALLER = re.compile(r'(?i)(setup|install|update|upgrade)')
# Uninstall entries an installer adds for what it brings along, not for the
# program itself.
SUPPORTING = re.compile(r'(?i)(redistributable|runtime|directx|\.net framework|visual c\+\+|vcredist|physx|xna framework|openal)')
LOGS_KEPT = 60
QUIET_WAIT = 45
# A run this new may not have started its program yet.
STARTING = 120
# A program that fails this soon didn't run; later, an exit code is its own
# affair (many games leave one).
FAILED_SOON = 20


class Refused(Exception):
  """Something the user has to know about; the message is for them."""


def say(text):
  print(f'omarchy-windows-like: {text}', file=sys.stderr, flush=True)


def notify(cfg, title, body='', log=None, urgent=False):
  """A desktop notification, with Open log when there is one."""
  if cfg.env.get('OWL_COMPAT_NOTIFY') == '0' or not shutil.which('notify-send'):
    return
  command = ['notify-send', '-a', 'Windows programs', '-u', 'critical' if urgent else 'normal', '--', title, body]
  if log:
    # notify-send waits for the click, so it is left behind to do so.
    script = 'a=$(notify-send -a "Windows programs" -u critical -A "open=Open log" -- "$1" "$2"); [ "$a" = open ] && xdg-open "$3"'
    command = ['sh', '-c', script, 'sh', title, body, str(log)]
  try:
    subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                     start_new_session=True, env=cfg.env)
  except OSError:
    pass


@contextmanager
def locked(cfg):
  """One runner at a time through the steps that reshape the prefix."""
  cfg.state.mkdir(parents=True, exist_ok=True)
  with open(cfg.state / 'lock', 'w') as f:
    fcntl.flock(f, fcntl.LOCK_EX)
    try:
      yield
    finally:
      fcntl.flock(f, fcntl.LOCK_UN)


# ---------- Runs in progress ----------

def active_runs(cfg, but=None):
  """The runs under way, forgetting those whose runner is gone."""
  found = []
  folder = cfg.state / 'active'
  try:
    names = os.listdir(folder)
  except OSError:
    names = []
  for name in names:
    run = read_json(folder / name)
    pid = (run or {}).get('pid')
    if not pid or not os.path.exists(f'/proc/{pid}'):
      try:
        (folder / name).unlink()
      except OSError:
        pass
      continue
    if pid != but:
      found.append(run)
  return found


def starting_runs(cfg):
  """Other runs whose program may not be there to see yet. Older ones prove
  nothing: a runner stays until the whole prefix is quiet, long after its own
  program was closed."""
  return [r for r in active_runs(cfg, os.getpid()) if time.time() - r.get('started', 0) < STARTING]


def in_use(cfg):
  return prefix.server_alive(cfg) or bool(active_runs(cfg, os.getpid()))


# ---------- What to run ----------

class Launch:
  """What to start. opens is something for the Linux desktop instead: a folder
  or a web address a shortcut points at."""

  def __init__(self, args, cwd, target=None, tracked=True, title='', opens=''):
    self.args, self.cwd, self.target, self.tracked, self.opens = list(args), str(cwd), target, tracked, opens
    self.title = title or (os.path.basename(target) if target else args[0])


SCRIPTS = ('.vbs', '.js')
STORE_PACKAGE = 'is a Microsoft Store package, which only Windows can install. Look for an .exe or .msi of the same program.'
PART = 'is a part of a program, not one to run. Open the .exe beside it.'
# Files Windows runs and nothing here can, and what to do instead.
REFUSED = {
  **dict.fromkeys(('.ps1', '.psm1', '.psd1'), 'is a PowerShell script, and PowerShell doesn\'t work under Wine or Proton: it ends at once '
                  'without running anything. Many scripts run under PowerShell for Linux (pwsh).'),
  **dict.fromkeys(('.msix', '.msixbundle', '.appx', '.appxbundle', '.appinstaller'), STORE_PACKAGE),
  **dict.fromkeys(('.dll', '.sys', '.ocx', '.drv'), PART),
  '.mst': 'changes how an .msi installs. Run the .msi with TRANSFORMS=<this file>.',
  '.inf': 'installs a driver or a part of Windows, which Wine and Proton have no use for.',
  '.msu': 'is an update for Windows itself; there is nothing here for it to update.',
  '.msc': 'is a page of Windows\' management console, which Wine and Proton don\'t have.',
  '.hta': 'is a program made of a web page, which Wine and Proton can\'t run.',
  **dict.fromkeys(('.application', '.appref-ms'), 'installs from the web with ClickOnce, which Wine and Proton don\'t have. '
                  'Look for an ordinary installer.'),
  **dict.fromkeys(('.vbe', '.jse', '.wsf', '.wsh'), 'is a kind of script that Wine and Proton can\'t run.'),
  '.jar': 'is a Java program. Run it with Java on Linux: java -jar <file>',
}


def windows_argument(cfg, text, folder=''):
  """An argument as a Windows program understands it. A file or folder named
  as Linux names it becomes its Windows path: many programs take a leading
  / for a switch. Anything else stays as typed, and so does a single word
  after a slash (/S, /home), which is far more often a switch. A file named
  from where the command was typed is found there, as the program starts in
  a folder of its own."""
  if not cfg.get('pathArguments', True):
    return text
  if text.startswith('file://'):
    text = urllib.parse.unquote(urllib.parse.urlsplit(text).path)
  if text.startswith('/'):
    return prefix.to_windows(cfg, text) if text.rstrip('/').count('/') > 1 and os.path.exists(text) else text
  if folder and not text.startswith('-') and re.search(r'[./]', text) and os.path.isfile(text) \
      and os.path.realpath(text) != os.path.realpath(os.path.join(folder, text)):
    return prefix.to_windows(cfg, os.path.abspath(text))
  return text


def plan_link(cfg, path, cwd):
  """An internet shortcut: web pages and Steam's links are the desktop's, the
  rest (a store's "start this game") the Windows program's that took them."""
  try:
    text = Path(path).read_text(encoding='utf-8', errors='replace')
  except OSError as error:
    raise Refused(str(error))
  found = re.search(r'(?im)^\s*URL\s*=\s*(\S.*?)\s*$', text)
  address = found.group(1) if found else ''
  scheme = address.split(':', 1)[0].lower() if ':' in address else ''
  title = os.path.basename(path)
  if scheme in ('http', 'https', 'steam'):
    return Launch([], cwd, None, False, title, opens=address)
  if scheme and scheme != 'file' and registry.opens(cfg.prefix, scheme + ':'):
    return Launch(['start', '/wait', address], cwd, None, False, title)
  raise Refused(f'{title} points at {address or "nothing"}, and no Windows program here opens such links.')


def plan(cfg, path, args=()):
  """How a file is run, by its kind: the program itself for an .exe, the
  installer service for an .msi, the command interpreter for a script, the
  program a shortcut points at for a .lnk."""
  path = os.path.abspath(path)
  kind = os.path.splitext(path)[1].lower()
  inside = prefix.through_prefix(cfg, path)
  cwd = os.path.dirname(inside)
  if kind == '.lnk':
    try:
      link = lnk.read(path)
    except (OSError, ValueError):
      raise Refused(f'{os.path.basename(path)} is not a shortcut that can be read.')
    game = gog.through_galaxy(cfg, link)
    if game:
      # Started by GOG Galaxy, the game would be Galaxy's: run it itself.
      launch = plan(cfg, game['target'], lnk.split_arguments(game['arguments']) + list(args))
      launch.cwd = game['working_dir']
      return launch
    target = prefix.to_unix(cfg, link['target']) if link['target'] else None
    if target and os.path.isdir(target):
      return Launch([], cwd, None, False, os.path.basename(path), opens=os.path.realpath(target))
    if target and os.path.isfile(target) and os.path.splitext(target)[1].lower() != '.lnk':
      launch = plan(cfg, str(target), lnk.split_arguments(link['arguments']) + list(args))
      folder = prefix.to_unix(cfg, link['working_dir']) if link['working_dir'] else None
      if folder and os.path.isdir(folder):
        launch.cwd = str(folder)
      return launch
    if link['target'] and not link['target'].lower().startswith(('http:', 'https:')):
      raise Refused(f'{os.path.basename(path)} points at {link["target"]}, which is not there.')
    return Launch(['start', '/wait', '/unix', path, *args], cwd, None, False, os.path.basename(path))
  if kind == '.msi':
    return Launch(['msiexec', '/i', prefix.to_windows(cfg, path), *args], cwd, path)
  if kind == '.msp':
    return Launch(['msiexec', '/p', prefix.to_windows(cfg, path), *args], cwd, path)
  if kind in ('.bat', '.cmd'):
    # call: without it cmd takes the quotes off a path and an argument that
    # both have them, and looks for the whole line as one file.
    return Launch(['cmd', '/c', 'call', prefix.to_windows(cfg, path), *args], cwd, path)
  if kind in ('.exe', '.com', '.scr', ''):
    # By its Windows name: handed a Unix path, Proton starts the program
    # detached, which loses a console program's output and, with another
    # program already running, never returns.
    return Launch([prefix.to_windows(cfg, path), *args], cwd, path)
  if kind in SCRIPTS:
    return Launch(['cscript' if sys.stdout.isatty() else 'wscript', prefix.to_windows(cfg, path), *args], cwd, path)
  if kind == '.reg':
    return Launch(['regedit', prefix.to_windows(cfg, path)], cwd, None, False, os.path.basename(path))
  if kind == '.cpl':
    return Launch(['control', prefix.to_windows(cfg, path)], cwd, None, False, os.path.basename(path))
  if kind == '.url':
    return plan_link(cfg, path, cwd)
  if kind in REFUSED:
    raise Refused(f'{os.path.basename(path)} {REFUSED[kind]}')
  # Anything else: whatever Windows program is registered for it.
  if prefix.exists(cfg) and not registry.opens(cfg.prefix, kind):
    raise Refused(f'{os.path.basename(path)} can\'t be opened: no Windows program here opens {kind} files.')
  return Launch(['start', '/wait', '/unix', path, *args], cwd, None, False, os.path.basename(path))


def check_program(resolved, target):
  """Refuses a program no layer here can run, whatever is tried."""
  if os.path.splitext(target)[1].lower() not in ('.exe', '.com', '.scr', ''):
    return pe.program_kind('/dev/null')
  kind, name = pe.program_kind(target), os.path.basename(target)
  if kind['format'] == 'dos':
    raise Refused(f'{name} is a DOS program. DOSBox runs those.')
  if kind['format'] == 'ne':
    wine = Path(resolved.wine).resolve().parent.parent if resolved.kind == 'wine' and resolved.wine else None
    if not wine or not any((wine / 'lib' / 'wine').glob('*/winevdm.exe*')):
      raise Refused(f'{name} is a 16-bit program, for Windows 3.1 or 95. {resolved.name} can\'t run those.')
  if kind['arch'].startswith('arm') and platform.machine().lower() not in ('aarch64', 'arm64'):
    raise Refused(f'{name} is for Windows on ARM, and this PC\'s processor isn\'t. Get the x64 version.')
  return kind


def in_console(cfg, launch):
  """The launch in a console window of its own, as Windows opens one for a
  console program started from its desktop, which stays until a key is
  pressed. Returns the batch file that does it, to be removed afterwards."""
  args = launch.args[3:] if launch.args[:3] == ['cmd', '/c', 'call'] else launch.args
  # Twice over: a batch file's line is expanded once, and by call once more.
  line = ' '.join(f'"{a}"' if re.search(r'[&|<>^()]', a) and not re.search(r'[\s"]', a) else subprocess.list2cmdline([a])
                  for a in args).replace('%', '%%%%')
  folder = Path(cfg.folders['temp'])
  folder.mkdir(parents=True, exist_ok=True)
  script = folder / f'windows-like-console-{os.getpid()}.bat'
  script.write_text('\r\n'.join(['@echo off', 'chcp 65001 >nul', f'call {line}', 'set windowslikecode=%errorlevel%', 'echo.', 'pause',
                                 'exit /b %windowslikecode%', '']), encoding='utf-8', newline='')
  launch.args = ['wineconsole', 'cmd', '/c', prefix.to_windows(cfg, script)]
  return script


def plan_tool(cfg, resolved, tool, args):
  if tool not in TOOLS:
    raise Refused(f'There is no tool called {tool}. The tools are: {", ".join(TOOLS)}.')
  if tool == 'cmd' and not args and not sys.stdin.isatty():
    # Without a terminal to talk in, a console window of its own.
    return Launch(['wineconsole', 'cmd'], cfg.home, None, False, 'cmd')
  return Launch([tool, *args], cfg.home, None, False, tool)


def installer_like(path, info=None):
  """Whether running this file is likely to install something: worth a
  snapshot of the prefix first."""
  if str(path).lower().endswith('.msi'):
    return True
  info = info or {}
  return bool(INSTALLER.search(os.path.basename(path)) or INSTALLER.search(info.get('description', ''))
              or INSTALLER.search(info.get('name', '')))


# ---------- Asking first ----------

def trusted(cfg):
  return read_json(cfg.shared_state / 'trusted.json', {}) or {}


def needs_confirm(cfg, path, digest, no_confirm=False, interactive=False):
  """Whether to ask before running: a file from outside the Programs folder
  and the Windows system that hasn't been allowed for good. Typing the
  command in a terminal is itself the asking."""
  if no_confirm or interactive or not cfg.get('confirm', True):
    return False
  real = os.path.realpath(path)
  for inside in (cfg.folders['programs'], cfg.prefix):
    root = os.path.realpath(inside)
    if real == root or real.startswith(root + os.sep):
      return False
  return digest not in trusted(cfg)


def remember(cfg, path, digest):
  known = trusted(cfg)
  known[digest] = {'path': str(path), 'date': int(time.time())}
  write_json(cfg.shared_state / 'trusted.json', known)


def confirm_text(path, info, warning=''):
  lines = [f'<b>{_markup(os.path.basename(path))}</b>', '']
  if info.get('name') and info['name'] != Path(path).stem:
    lines.append(f'Program: {_markup(info["name"])}' + (f' {_markup(info["version"])}' if info.get('version') else ''))
  lines.append(f'Publisher: {_markup(info.get("publisher") or "not stated")}')
  lines.append(f'From: {_markup(os.path.dirname(os.path.abspath(path)))}')
  if warning:
    lines += ['', f'<b>{_markup(warning)}</b>']
  if str(path).lower().endswith('.reg'):
    lines += ['', 'It changes the settings of every Windows program here. Add it only if you trust where it came from.']
    return '\n'.join(lines)
  lines += ['', 'Windows programs can read and change the files in your home folder. Run it only if you trust where it came from.']
  return '\n'.join(lines)


def _markup(text):
  return str(text).replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')


ALWAYS = "Don't ask for this file again"


def can_ask(cfg):
  return bool((cfg.env.get('WAYLAND_DISPLAY') or cfg.env.get('DISPLAY')) and shutil.which('zenity', path=cfg.env.get('PATH')))


def through_steam(cfg, path, interactive):
  """Whether a file in a Steam game's folder was handed to Steam: True, or
  False to run it here, or None when the question was cancelled."""
  if not cfg.get('steamGames', True) or not steam.installed(cfg):
    return False
  game = steam.game_of(cfg, path)
  if not game:
    return False
  answer = steam.chosen(cfg, path)
  if not answer and interactive:
    say(f'This is in the folder of {game["name"]}, from Steam. Running it here; run --steam starts the game through Steam.')
    return False
  if not answer:
    if not can_ask(cfg):
      return False
    name = os.path.basename(path)
    result = subprocess.run(
      ['zenity', '--question', '--title', 'Start through Steam?', '--width', '460', '--ok-label', 'Start through Steam',
       '--cancel-label', 'Cancel', '--extra-button', 'Run it here', '--text',
       f'<b>{_markup(name)}</b> is in the folder of {_markup(game["name"])}, from Steam.\n\nIf it is the game, Steam starts it with its '
       'own fixes, controllers and saves. A mod tool, a decomp or a recomp runs here.\n\nThis is remembered for this file.'],
      capture_output=True, text=True, env=cfg.env, check=False)
    answer = 'here' if result.stdout.strip() == 'Run it here' else 'steam' if result.returncode == 0 else ''
    if not answer:
      return None
    steam.remember(cfg, path, answer)
  if answer == 'steam':
    steam.start(cfg, game)
  return answer == 'steam'


def ask(cfg, path, info, warning=''):
  """'run', 'always' or 'cancel'. With no way to ask, it runs: nobody is
  there to be protected."""
  if not can_ask(cfg):
    return 'run'
  result = subprocess.run(
    ['zenity', '--question', '--title', 'Run this Windows program?', '--icon', 'dialog-warning', '--width', '460',
     '--text', confirm_text(path, info, warning), '--ok-label', 'Run', '--cancel-label', 'Cancel', '--extra-button', ALWAYS],
    capture_output=True, text=True, env=cfg.env, check=False)
  if result.stdout.strip() == ALWAYS:
    return 'always'
  return 'run' if result.returncode == 0 else 'cancel'


# ---------- Getting the prefix ready ----------

def open_log(cfg, title):
  logs = cfg.shared_state / 'logs'
  logs.mkdir(parents=True, exist_ok=True)
  old = sorted(logs.glob('*.log'))
  for path in old[:-LOGS_KEPT]:
    try:
      path.unlink()
    except OSError:
      pass
  path = logs / f'{time.strftime("%Y%m%d-%H%M%S")}-{os.getpid()}-{journal.slug(title)[:40]}.log'
  return path, open(path, 'ab', buffering=0)


def unread_output(log):
  """Where a program's output goes: the log when it is started from Files or
  Start, where nobody would read it; None (wherever ours goes) in a terminal
  or when something collects it."""
  try:
    mode = os.fstat(1).st_mode
  except OSError:
    return log
  return None if os.isatty(1) or stat.S_ISFIFO(mode) or stat.S_ISREG(mode) else log


def spawn(cfg, resolved, args, cwd, log, number=layers.GAMEID_BASE, busy=None, show=(), stdout=None, stdin=None,
          extras=None, progress=None, unseen=False):
  """Runs Windows arguments under the layer and waits. Returns the exit code."""
  busy = in_use(cfg) if busy is None else busy
  env = layers.build_env(cfg, resolved, number=number, in_use=busy, extras=extras,
                         show=[*show, cwd, cfg.prefix, *cfg.folders.values(), dxc.folder(cfg), vulkan.folder(cfg)])
  umu_progress(env, bool(progress and progress.shown), sys.stdout.isatty())
  if unseen and resolved.kind == 'wine':
    # Wine shows a dialog of its own while it makes or updates a prefix. With
    # no display to put it on it works the same, and ours is the one window.
    env.pop('DISPLAY', None)
    env.pop('WAYLAND_DISPLAY', None)
  env['PWD'] = str(cwd)
  command = layers.command(resolved, args)
  log.write(('\n$ ' + ' '.join(command) + '\n').encode())
  try:
    process = subprocess.Popen(command, cwd=cwd, env=env, stdin=stdin, stdout=stdout, stderr=log)
  except OSError as error:
    log.write(f'{error}\n'.encode())
    return 127
  while True:
    try:
      return process.wait(timeout=0.5 if progress else None)
    except subprocess.TimeoutExpired:
      progress.follow()
    except KeyboardInterrupt:
      process.wait()
      raise


def knows_setup_window(app):
  """Whether this Settings app has the setup window. One installed before it
  existed takes --setup-progress for nothing and opens Settings itself, so
  the app is asked nothing: its own file says whether it knows the word."""
  try:
    with open(app, 'rb') as f:
      return b'--setup-progress' in f.read()
  except OSError:
    return False


def umu_progress(env, own_window, terminal):
  """Whether umu shows its own (zenity) progress for a download: not beside
  our window, and otherwise when there is no terminal to print it in.
  Off is the variable unset: umu 1.4.4 downloads nothing at all when it is
  set to anything but 1, and then fails on the file it didn't fetch."""
  if own_window or env.get('UMU_ZENITY') not in (None, '1'):
    env.pop('UMU_ZENITY', None)
  elif not terminal:
    env.setdefault('UMU_ZENITY', '1')


class Progress:
  """The window that says Windows is being set up, for a run that wasn't
  started from a terminal: the Settings app shows it from a small file this
  keeps current, {stage, text, detail, pid, log}. stage is "downloading",
  "creating", "updating", then "done" (the window closes) or "failed" (it
  stays, with Open log). Closing the window stops nothing."""

  def __init__(self, cfg, log_path, interactive=None):
    self.cfg, self.log_path = cfg, str(log_path)
    self.file = cfg.shared_state / f'setup-{os.getpid()}.json'
    self.shown = False
    self.stage, self.after_download, self.read_to = '', None, 0
    interactive = sys.stdin.isatty() or sys.stdout.isatty() if interactive is None else interactive
    # OWL_SETTINGS_APP names the app; set to nothing, there is no window.
    self.app = None if interactive else (cfg.env['OWL_SETTINGS_APP'] if 'OWL_SETTINGS_APP' in cfg.env
                                         else shutil.which('windows-like-settings', path=cfg.env.get('PATH')))
    if self.app and not knows_setup_window(self.app):
      self.app = None

  def write(self, stage, text, detail=''):
    self.stage = stage
    if self.app:
      write_json(self.file, {'stage': stage, 'text': text, 'detail': detail, 'pid': os.getpid(), 'log': self.log_path})

  def begin(self, stage, text, detail='', after_download=None):
    """Shows the window (once). after_download is the (stage, text) that
    follows a download, which umu does inside the same command."""
    self.after_download = after_download
    self.write(stage, text, detail)
    if self.app and not self.shown:
      # Files of runners that are gone are nobody's any more.
      for old in self.cfg.shared_state.glob('setup-*.json'):
        pid = (read_json(old) or {}).get('pid')
        if old != self.file and not (pid and os.path.exists(f'/proc/{pid}')):
          old.unlink(missing_ok=True)
      try:
        subprocess.Popen([self.app, '--setup-progress', str(self.file)], stdin=subprocess.DEVNULL,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, env=self.cfg.env)
        self.shown = True
      except OSError:
        self.app = None

  def follow(self):
    """Called while the layer works: once umu says it is running Proton,
    the download is over."""
    if self.stage != 'downloading' or not self.after_download:
      return
    try:
      with open(self.log_path, 'rb') as f:
        f.seek(self.read_to)
        new = f.read()
        self.read_to += len(new)
    except OSError:
      return
    if b"INFO: Running '" in new or b'Proton: ' in new:
      self.write(*self.after_download)

  def done(self):
    if self.stage and self.stage not in ('done', 'failed'):
      self.write('done', 'Windows is ready.')

  def failed(self, text, detail=''):
    self.write('failed', text, detail)

  def close(self):
    """The runner is leaving: a file that says done has done its work, one
    that says failed is what the window still shows."""
    if self.stage == 'done':
      self.file.unlink(missing_ok=True)


def needs_download(cfg, resolved):
  """Whether the layer's first run will fetch something first: umu's
  runtime, or a Proton that isn't here yet."""
  if resolved.kind != 'proton':
    return False
  runtime = any((cfg.home / '.local' / 'share' / 'umu').glob('steamrt*'))
  return not runtime or not resolved.path or not os.path.isdir(resolved.path)


def settle(cfg, timeout=QUIET_WAIT):
  """Waits for the prefix to fall quiet when this was the only run in it,
  so the registry is on disk and helpers a program left behind are done."""
  if active_runs(cfg, os.getpid()):
    return False
  return prefix.wait_for_server_exit(cfg, timeout)


def set_scale(cfg, resolved, log, live):
  """Windows' DPI follows the display's scale, set before each launch."""
  dpi = prefix.log_pixels(prefix.display_scale(cfg))
  if prefix.current_log_pixels(cfg) == dpi:
    return dpi
  if not live:
    prefix.set_log_pixels(cfg, dpi)
    return dpi
  for key in (r'HKCU\Control Panel\Desktop', r'HKCU\Software\Wine\Fonts'):
    spawn(cfg, resolved, ['reg', 'add', key, '/v', 'LogPixels', '/t', 'REG_DWORD', '/d', str(dpi), '/f'],
          cfg.home, log, busy=True, stdout=subprocess.DEVNULL, stdin=subprocess.DEVNULL)
  return dpi


def set_theme(cfg, resolved, log, live):
  """Windows programs light or dark as the desktop is, set before each
  launch (a program that is open already sees it at its next start)."""
  mode = prefix.theme_mode(cfg)
  if not mode or prefix.current_theme(cfg) == mode:
    return mode
  if not live:
    prefix.set_theme(cfg, mode)
    return mode
  for name, value in prefix.light_values(mode).items():
    spawn(cfg, resolved, ['reg', 'add', 'HKCU\\' + prefix.PERSONALIZE, '/v', name, '/t', 'REG_DWORD', '/d', str(value), '/f'],
          cfg.home, log, busy=True, stdout=subprocess.DEVNULL, stdin=subprocess.DEVNULL)
  return mode


def set_windows_version(cfg, resolved, log, live, again=False):
  """compatibility.windowsVersion: the Windows the programs are told they
  run on, set through winecfg when it differs from what was set last (and
  again after a layer updated the prefix, which can put its own back).
  Empty leaves it as the layer sets it."""
  want = str(cfg.get('windowsVersion', '') or '')
  if want not in WINDOWS_VERSIONS:
    return
  if prefix.marker(cfg).get('windowsVersion') == want and not again:
    return
  code = spawn(cfg, resolved, ['winecfg', '/v', want], cfg.home, log, busy=live or None,
               stdout=subprocess.DEVNULL, stdin=subprocess.DEVNULL)
  if code == 0:
    if not live:
      prefix.wait_for_server_exit(cfg, 30)
    prefix.write_marker(cfg, resolved, windowsVersion=want)


def several(names):
  """'a.exe', 'a.exe and b.exe', 'a.exe, b.exe and 3 more'."""
  if len(names) > 3:
    return f'{", ".join(names[:2])} and {len(names) - 2} more'
  return ' and '.join([', '.join(names[:-1]), names[-1]] if len(names) > 1 else names)


def join_running(cfg, resolved):
  """(the layer to run with, whether a wineserver runs). Programs can only join
  the prefix with the build that is running it. Following the latest version,
  that build goes on being used until everything is closed. Otherwise a
  wineserver nobody uses is stopped, and one in use means no."""
  if not prefix.server_alive(cfg):
    return resolved, False
  live, mark = prefix.live_build(cfg), prefix.marker(cfg)
  if live:
    if prefix.serves(cfg, live, resolved):
      return resolved, True
    family = layers.FAMILIES.get(resolved.layer)
    if live.here and layers.follows_latest(cfg, resolved.layer) and any(
        os.path.realpath(p) == live.root for p in layers.tools_named(cfg, family)):
      return live.as_layer(resolved.layer), True
    if not prefix.open_programs(cfg) and not starting_runs(cfg):
      # It may be about to leave by itself.
      if prefix.wait_for_server_exit(cfg, 5):
        return resolved, False
      if not prefix.open_programs(cfg) and not starting_runs(cfg) and prefix.kill(cfg, resolved):
        return resolved, False
  elif not prefix.layer_changed(mark, resolved):
    return resolved, True
  names = prefix.open_programs(cfg)
  under = live.name if live and live.root else mark.get('name') or 'another version'
  who = f'{several(names)} {"is" if len(names) == 1 else "are"}' if names else 'Windows programs are'
  raise Refused(f'{who} still running under {under}, which can\'t be mixed with {resolved.name}. Close '
                f'{"it" if len(names) == 1 else "them"} first, or close every Windows program with: omarchy-windows-like compat kill')


def update_latest(cfg, resolved, log, progress):
  """Following the latest version: brings a newer release, when there is one.
  Only while the prefix is quiet. One that can't be had is noted, and the
  program runs with what is here."""
  found = versions.newer(cfg, resolved.layer)
  if not found:
    return resolved
  if progress:
    progress.begin('downloading', f'Downloading {found["name"]}…', 'A new version of what runs Windows programs.')
  try:
    return layers.proton_at(resolved.layer, versions.download(cfg, found['folder'], say=say))
  except (OSError, LookupError, ValueError, EOFError, tarfile.TarError) as error:
    versions.update_failed(cfg, error)
    say(f'{found["name"]} could not be downloaded ({error}); running with {resolved.name}.')
    log.write(f'{found["name"]}: {error}\n'.encode())
    return resolved


def take_snapshot(cfg, label):
  try:
    prefix.snapshot(cfg, label, automatic=True)
  except OSError as error:
    raise Refused(f'The copy of Windows that is kept before a change could not be made, so nothing was run: {error}')


def fetched(cfg, resolved):
  """The layer by its folder, once umu has fetched the first one."""
  if resolved.path or resolved.layer not in layers.FAMILIES:
    return resolved
  have = layers.tools_named(cfg, layers.FAMILIES[resolved.layer])
  return layers.proton_at(resolved.layer, have[0]) if have else resolved


def prepare(cfg, resolved, log, snapshot_label=None, progress=None):
  """Everything before a launch, one runner at a time: a snapshot when the
  layer changed (or one was asked for), the prefix made on first use, the
  linked folders checked, the scale and Windows version set, the shader
  compiler in place. Returns the layer to run the program with: the one the
  settings choose, or the build that is running the prefix already."""
  try:
    return _prepare(cfg, resolved, log, snapshot_label, progress)
  except Exception as error:
    if progress and progress.stage:
      progress.failed(str(error), log_tail(progress.log_path, 1))
    raise


def _prepare(cfg, resolved, log, snapshot_label, progress):
  resolved, live = join_running(cfg, resolved)
  starting = [] if live else starting_runs(cfg)
  if not live and layers.follows_latest(cfg, resolved.layer) and resolved.path:
    # One that is just starting has chosen its build already.
    chosen = next((r['path'] for r in starting if r.get('layer') == resolved.layer and layers.is_proton(r.get('path') or '/')), None)
    if chosen:
      resolved = layers.proton_at(resolved.layer, chosen)
    elif not starting:
      resolved = update_latest(cfg, resolved, log, progress)
  # While programs run, the build is the one they have.
  changed = not live and prefix.exists(cfg) and prefix.layer_changed(prefix.marker(cfg), resolved)
  if changed and starting:
    raise Refused(f'Another Windows program is just starting or closing. Try again in a moment to run this one under {resolved.name}.')
  keep = int(cfg.get('snapshots', 3) or 0) > 0
  if changed and keep:
    take_snapshot(cfg, f'Before switching to {resolved.name}')
  elif snapshot_label and keep and not live and prefix.exists(cfg):
    take_snapshot(cfg, snapshot_label)
  download = needs_download(cfg, resolved)
  fetching = ('downloading', 'Downloading what Windows programs need…', 'Once only: about 2 GB.')
  if not prefix.exists(cfg):
    say('Setting up Windows (the first time takes a little while)...')
    creating = ('creating', 'Setting up Windows…', 'This takes a moment the first time.')
    if progress:
      progress.begin(*(fetching if download else creating), after_download=creating)
    cfg.prefix.mkdir(parents=True, exist_ok=True)
    code = spawn(cfg, resolved, ['wineboot', '-u'], cfg.home, log, busy=False,
                 stdout=subprocess.DEVNULL, stdin=subprocess.DEVNULL, progress=progress, unseen=True)
    if not prefix.wait_for_server_exit(cfg, 120):
      prefix.kill(cfg, resolved)
    if not prefix.exists(cfg):
      raise Refused(explain(log.name) or f'Windows could not be set up (exit code {code}).')
    live = False
    resolved = fetched(cfg, resolved)
    if cfg.environment and layers.follows_latest(cfg, resolved.layer) and resolved.path:
      # A separate Windows keeps the version it was made with.
      cfg.set_environment(version=resolved.name)
  elif changed:
    # The new layer updates the prefix on its first run in it. That run is
    # given to nothing, so the program's own first run is an ordinary one
    # (during the update a console program's output goes missing).
    say(f'Updating Windows for {resolved.name}...')
    updating = ('updating', f'Updating Windows for {resolved.name}…', '')
    if progress:
      progress.begin(*(fetching if download else updating), after_download=updating)
    spawn(cfg, resolved, ['wineboot', '-u'], cfg.home, log, busy=False, stdout=subprocess.DEVNULL,
          stdin=subprocess.DEVNULL, progress=progress, unseen=True)
    if not prefix.wait_for_server_exit(cfg, 120):
      prefix.kill(cfg, resolved)
    if MISMATCH.search(log_end(log.name)):
      # Not this build's prefix yet: the marker stays as it was.
      raise Refused(explain(log.name))
    resolved = fetched(cfg, resolved)
  if not live:
    prefix.ensure_links(cfg)
  set_scale(cfg, resolved, log, live)
  set_theme(cfg, resolved, log, live)
  set_windows_version(cfg, resolved, log, live, again=bool(changed))
  # DirectX 12 programs that compile shaders as they run (dxc.py), and under
  # Wine, Direct3D through Vulkan as Proton has it (vulkan.py).
  dxc.provide(cfg, progress, log, say)
  vulkan.provide(cfg, resolved, progress, log, say)
  gog.without_admin(cfg)
  prefix.write_marker(cfg, resolved)
  if progress:
    progress.done()
  if changed:
    # Each layer names windows its own way, and the taskbar pairs a window with
    # its entry by that name: bring the entries in line before the window opens.
    shortcuts.sync(cfg, resolved)
  return resolved


# ---------- The run ----------

def warn_once(cfg, target):
  """What to know of a game's anti-cheat, the first time it runs."""
  told = cfg.shared_state / 'anticheat-told.json'
  known = read_json(told, []) or []
  real = os.path.realpath(target)
  if real in known:
    return
  warning = anticheat.warning(cfg, target, pe.info(target, with_hash=False))
  if warning:
    notify(cfg, os.path.basename(target), warning)
    write_json(told, [*known, real])


def check_layer(cfg, resolved):
  if resolved.missing:
    raise Refused(f'Running Windows programs needs {", ".join(resolved.missing)}. '
                  'Install from Settings > Compatibility, or run: omarchy-windows-like compat install')
  if resolved.reason:
    raise Refused(resolved.reason)


def run(cfg, path=None, args=(), tool=None, program=None, no_confirm=False, system=None, quiet_exit=True, here=False,
        in_place=False, console=False):
  """Runs a file (or a tool) and returns its exit code. here: in the folder the
  command was typed in, not the program's own. in_place: also when it is a
  Steam game's. console: in a console window."""
  if not cfg.get('enabled', True):
    raise Refused('Running Windows programs is turned off in Settings > Compatibility.')
  resolved = layers.resolve(cfg, system=system)
  check_layer(cfg, resolved)
  info, digest = {}, ''
  if tool:
    if tool == 'winetricks' and (resolved.kind == 'wine' or not args):
      return winetricks(cfg, resolved, args)
    launch = plan_tool(cfg, resolved, tool, args)
  else:
    if not os.path.isfile(path):
      raise Refused(f'{path} is not a file.')
    interactive = sys.stdin.isatty()
    args = [windows_argument(cfg, a, os.path.dirname(os.path.realpath(path)) if interactive and not here else '') for a in args]
    launch = plan(cfg, path, args)
    if launch.opens:
      return subprocess.run(['xdg-open', launch.opens], env=cfg.env, stdin=subprocess.DEVNULL, check=False).returncode
    if launch.target:
      kind = check_program(resolved, launch.target)
      own = own_windows(cfg, launch.target, program)
      if own:
        # This game has a Windows of its own (own_on).
        return run(own, path, args, program=own.of, no_confirm=no_confirm, quiet_exit=quiet_exit, here=here,
                   in_place=in_place, console=console)
      if not in_place:
        handed = through_steam(cfg, launch.target, interactive)
        if handed is not False:
          return 0 if handed else 130
      from_desktop = not interactive and unread_output(1) is not None and bool(cfg.env.get('DISPLAY') or cfg.env.get('WAYLAND_DISPLAY'))
      console = console or (from_desktop and bool(cfg.get('console', True))
                            and (kind['console'] or os.path.splitext(launch.target)[1].lower() in ('.bat', '.cmd')))
    if here:
      launch.cwd = os.getcwd()
    warning = ''
    if os.path.splitext(path)[1].lower() != '.lnk' or not launch.target:
      digest = pe.sha256(path)
      if needs_confirm(cfg, path, digest, no_confirm, sys.stdin.isatty()):
        info = pe.info(path, with_hash=False)
        warning = anticheat.warning(cfg, path, info)
        answer = ask(cfg, path, info, warning)
        if answer == 'cancel':
          return 130
        if answer == 'always':
          remember(cfg, path, digest)
    if launch.target and not warning and not interactive:
      warn_once(cfg, launch.target)

  target = launch.target
  # A game's own copy of Windows shares the programs' folders, whose records
  # are the shared Windows'.
  tracked = launch.tracked and bool(cfg.get('track', True)) and not cfg.of
  script = in_console(cfg, launch) if console and target else None
  log_path, log = open_log(cfg, launch.title)
  progress = Progress(cfg, log_path)
  started = time.time()
  me = cfg.state / 'active' / f'{os.getpid()}.json'
  try:
    with locked(cfg):
      label = None
      if target and tracked:
        info = info or pe.info(target, with_hash=False)
        if installer_like(target, info):
          label = f'Before {os.path.basename(target)}'
      resolved = prepare(cfg, resolved, log, label, progress)
      before_ids = journal.program_for_file(cfg, target) if target else (program or '', '')
      # The program's own additions: variables, and an id of its choosing.
      extras = cfg.program_extras(program or before_ids[0])
      if target and resolved.kind == 'proton':
        # A GOG game's fixes, as Steam's copy of it would get them (gog.py).
        extras = gog.extras(cfg, extras, target)
      if tool == 'explorer':
        # Asked for by name, it is Wine's window that is wanted (folders.py).
        extras = {**extras, 'env': {**(extras.get('env') or {}), folders.OWN: '1'}}
      number = shortcuts.program_number(cfg, target, program or before_ids[0]) if target else layers.GAMEID_BASE
      path_folders = [os.path.dirname(str(p)) for p in (prefix.to_unix(cfg, a) for a in args) if p and os.path.exists(p)] if path else []
      watched = journal.roots(cfg, os.path.dirname(os.path.realpath(target)) if target else None)
      others_before = active_runs(cfg, os.getpid())
      own_folders = [str(p) for key, p, _ in watched if key == 'folder']
      write_json(me, {'pid': os.getpid(), 'program': program or before_ids[0], 'name': before_ids[1],
                      'folders': own_folders, 'started': time.time(), 'layer': resolved.layer, 'path': resolved.path})
      busy = prefix.server_alive(cfg) or bool(others_before)
      if busy and target and resolved.kind == 'proton' and gog.fixes_for(
          resolved, extras.get('gameId'), (extras.get('env') or {}).get('STORE', 'gog')):
        # Proton runs a game's fixes only when it may wait for the prefix.
        note = (f'{launch.title} has fixes from umu ({extras["gameId"]}), which run only when no other Windows '
                'program is open. Close them and start it again to have them, or give it a Windows of its own in Settings > '
                'Compatibility > Installed programs.')
        say(note)
        log.write(f'{note}\n'.encode())
        notify(cfg, f'{launch.title} runs without its fixes', note)
      if tracked:
        before = journal.scan_all(cfg, watched)
        keys_before = registry.all_keys(cfg.prefix)
        since = time.time_ns() - 50_000_000
    if target and not os.access(os.path.dirname(os.path.realpath(target)), os.W_OK):
      # A mounted disc image, a write-protected drive: said, not left to fail in silence.
      notify(cfg, f'{launch.title} is in a folder that can\'t be written to',
             'If it saves beside itself, that will fail. Copy its folder somewhere in your home first.')
    # Timed by itself: getting ready can take a download, and settling a while.
    launched = time.monotonic()
    with folders.Watcher(cfg), NewShortcuts(cfg, resolved):
      code = spawn(cfg, resolved, launch.args, launch.cwd, log, number=number, busy=busy,
                   show=[*([target] if target else []), *path_folders], extras=extras, stdout=unread_output(log))
      lasted = time.monotonic() - launched
      if tracked or quiet_exit:
        settle(cfg)
    with locked(cfg):
      if tracked:
        others = {r['pid']: r for r in others_before + active_runs(cfg, os.getpid())}
        record_run(cfg, resolved, launch, program, before_ids, watched, before, keys_before, since,
                   list(others.values()), own_folders, digest, info, started, code)
      # The marker was written before the run and isn't now: by the time a
      # long run ends, another may have moved the prefix on. The entries
      # follow what the settings say today.
      shortcuts.sync(cfg, layers.resolve(cfg, system=system))
  finally:
    try:
      me.unlink()
    except OSError:
      pass
    if script:
      script.unlink(missing_ok=True)
    progress.close()
    log.close()
  if code != 0 and not script:
    say(f'{launch.title} ended with exit code {code}. Log: {log_path}')
    reason = failure(resolved, log_path, lasted)
    if reason is not None and explain(log_path):
      say(reason)
    if reason is not None and not sys.stdout.isatty():
      notify(cfg, f'{launch.title} didn\'t run', reason, log_path, urgent=True)
  return code


MISMATCH = re.compile(r'wine client error:\w+: version mismatch')
NO_HANDLER = re.compile(r'no application associated with the specified file|no Windows program configured to open this type')


def log_end(path, most=1 << 16):
  try:
    with open(path, 'rb') as f:
      f.seek(max(0, os.fstat(f.fileno()).st_size - most))
      return f.read().decode('utf-8', 'replace')
  except OSError:
    return ''


def explain(path):
  """What went wrong, in words, when the log's end shows something known."""
  text = log_end(path)
  if MISMATCH.search(text):
    return ('Windows is still running under another version of Proton or Wine. Close every Windows program and try again, '
            'or close them all with: omarchy-windows-like compat kill')
  if NO_HANDLER.search(text):
    return 'Windows has no program that opens this kind of file.'
  return ''


def failure(resolved, log_path, lasted):
  """What to tell about a run that ended with an error, or None when there is
  nothing to tell: the program ran, and later left with a code of its own."""
  known = explain(log_path)
  if known:
    return known
  never_began = False
  if resolved.kind == 'proton' and lasted >= FAILED_SOON:
    # umu can spend minutes on its runtime before it fails.
    try:
      with open(log_path, 'rb') as f:
        never_began = not any(b"INFO: Running '" in line or b'Proton: ' in line for line in f)
    except OSError:
      pass
  if lasted >= FAILED_SOON and not never_began:
    return None
  return log_tail(log_path)[-400:]


def log_tail(path, lines=8):
  try:
    text = Path(path).read_text(encoding='utf-8', errors='replace')
  except OSError:
    return ''
  return '\n'.join(text.strip().splitlines()[-lines:])


class NewShortcuts:
  """Start's entries while a program runs, not only after: an installer can
  leave something open when it is done (a launcher, the game itself), and
  the run lasts as long as that does."""
  EVERY = 3

  def __init__(self, cfg, resolved):
    self.cfg, self.resolved, self.over = cfg, resolved, threading.Event()

  def __enter__(self):
    if not self.cfg.of:
      threading.Thread(target=self.watch, daemon=True).start()
    return self

  def __exit__(self, *_):
    self.over.set()

  def there(self):
    return sorted((s['path'], s['target']) for s in shortcuts.find_shortcuts(self.cfg))

  def watch(self):
    try:
      synced = last = self.there()
      while not self.over.wait(self.EVERY):
        # Before an installer's Launch button hands the game to Galaxy.
        gog.without_admin(self.cfg)
        if not self.cfg.get('shortcuts', True):
          continue
        now = self.there()
        # Once they have stopped changing: an installer makes them one by one.
        if now != synced and now == last:
          with locked(self.cfg):
            if self.over.is_set():
              return
            shortcuts.sync(self.cfg, self.resolved)
          synced = now
        last = now
    except Exception as error:  # the sync after the run makes up for it
      say(f"Start's entries could not be updated yet ({error}).")


def record_run(cfg, resolved, launch, program, before_ids, watched, before, keys_before, since, others,
               own_folders, digest, info, started, code):
  """Works out what the run created and whose it is, writes the run's
  journal, and merges it into the program's record."""
  target = launch.target
  files, folders, changed = journal.run_difference(cfg, watched, before, since)
  keys_after = registry.all_keys(cfg.prefix)
  lowered = {k.lower() for k in keys_before}
  new_keys = registry.topmost(k for k in keys_after if k.lower() not in lowered)
  known = journal.records(cfg)
  entries = journal.shown_entries(cfg)
  installed = [e for e in entries if e['path'].lower() not in lowered]
  entry = None
  if program:
    name = next((r.get('name') for r in known if r['id'] == program), program)
    entry = next((e for e in entries if journal.id_for_entry(cfg, e, known) == program), None)
  elif installed:
    entry = main_entry(cfg, installed, files, info)
    program, name = journal.id_for_entry(cfg, entry, known), entry['name']
  else:
    program, name = before_ids
    # An installer run again over a program already there: its files change
    # in that program's folder.
    touched = files + changed
    for record in known:
      home = record.get('installDir')
      if home and installer_like(target or '', info) and any(journal._within(p, home) for p in touched):
        program, name = record['id'], record.get('name') or record['id']
    entry = next((e for e in entries if journal.id_for_entry(cfg, e, known) == program), None)

  record = journal.load(cfg, program)
  home = (record or {}).get('installDir') or (journal.install_dir(cfg, entry) if entry else '')
  mine = [f for f in own_folders + [home] if f]
  claimed = set(journal.claim(cfg, program, name, files + folders, mine, others))
  files = [p for p in files if p in claimed]
  folders = [p for p in folders if p in claimed]
  run = {
    'id': f'{time.strftime("%Y%m%d-%H%M%S", time.localtime(started))}-{os.getpid()}', 'program': program,
    'file': target or '', 'sha256': digest, 'arguments': launch.args[1:], 'layer': resolved.layer,
    'layerVersion': resolved.name, 'started': int(started), 'ended': int(time.time()), 'exit': code,
    'added': files, 'folders': folders, 'changed': changed, 'registry': new_keys,
  }
  journal.write_run(cfg, run)
  if not record and not files and not folders and not installed:
    return run
  if not record:
    # A program run in place is known by what it calls itself, when it says.
    record = journal.new_record(program, name if entry else info.get('name') or name)
    record.update(publisher=info.get('publisher', ''), version=info.get('version', ''))
  if entry:
    record.update(name=entry['name'], uninstallKey=entry['path'], installDir=home or record.get('installDir', ''),
                  publisher=entry['publisher'] or record.get('publisher', ''),
                  version=entry['version'] or record.get('version', ''))
    if installed and target:
      record['installer'] = {'path': target, 'sha256': digest or pe.sha256(target)}
  elif target and not record.get('uninstallKey'):
    record['exe'] = os.path.realpath(target)
  if not record.get('installDir'):
    record['installDir'] = guess_install_dir(cfg, files)
  for folder in own_folders:
    if folder not in record['inPlace']:
      record['inPlace'].append(folder)
  record.update(layer=resolved.layer, layerVersion=resolved.name)
  journal.merge_run(cfg, record, run)
  return run


def main_entry(cfg, installed, files, info):
  """Of the Uninstall entries a run added, the program's own: not one of the
  runtimes an installer brings along (Visual C++, DirectX, .NET), then the
  one whose folder took most of the run's new files, then the one named
  like the installer. A GOG installer adds the game and two Visual C++ 2005
  entries, in no particular order."""
  words = set(journal._name_words((info or {}).get('name', '')))

  def score(entry):
    home = journal.install_dir(cfg, entry)
    inside = sum(1 for p in files if home and journal._within(p, home))
    return (not SUPPORTING.search(entry['name']), inside, len(words & set(journal._name_words(entry['name']))))

  return max(installed, key=score)


def guess_install_dir(cfg, files):
  """The folder under Programs most of a run's new files went into."""
  counts = {}
  for root in (os.path.realpath(cfg.programs_x86), os.path.realpath(cfg.folders['programs'])):
    for path in files:
      if path.startswith(root + os.sep):
        top = path[len(root) + 1:].split(os.sep)[0]
        if os.path.join(root, top) != os.path.realpath(cfg.programs_x86) and os.path.isdir(os.path.join(root, top)):
          counts[os.path.join(root, top)] = counts.get(os.path.join(root, top), 0) + 1
    if counts:
      break
  return max(counts, key=counts.get) if counts else ''


def winetricks(cfg, resolved, args):
  """Winetricks: umu's own for Proton when given verbs, the system's
  otherwise (pointed at the layer's Wine)."""
  log_path, log = open_log(cfg, 'winetricks')
  try:
    with locked(cfg):
      resolved = prepare(cfg, resolved, log)
    if resolved.kind == 'proton' and args:
      code = spawn(cfg, resolved, ['winetricks', *args], cfg.home, log, stdout=unread_output(log))
      return winetricks_ended(cfg, code, args, log_path)
    binary = shutil.which('winetricks')
    if not binary:
      raise Refused('winetricks is not installed. Run: omarchy-windows-like compat install')
    env = layers.build_env(cfg, resolved, in_use=in_use(cfg))
    wine = resolved.wine or next((str(p) for p in (Path(resolved.path) / 'files' / 'bin' / 'wine',
                                                   Path(resolved.path) / 'dist' / 'bin' / 'wine') if p.exists()), None)
    if wine:
      env['WINE'] = wine
    if resolved.wineserver:
      env['WINESERVER'] = resolved.wineserver
    code = subprocess.run([binary, *args], env=env, stdout=unread_output(log), stderr=log, check=False).returncode
    return winetricks_ended(cfg, code, args, log_path)
  finally:
    log.close()


def winetricks_ended(cfg, code, args, log_path):
  # Without verbs it is a window, which says what went wrong itself.
  if code != 0 and args:
    say(f'winetricks ended with exit code {code}. Log: {log_path}')
    if not sys.stdout.isatty():
      notify(cfg, f'winetricks {" ".join(args)} failed', explain(log_path) or log_tail(log_path)[-400:], log_path, urgent=True)
  return code


# ---------- Uninstalling ----------

def uninstall_command(entry, silent=False):
  """An Uninstall entry's command as Windows arguments. Silent picks the
  quiet form when the entry has one, and otherwise the switch its kind of
  installer takes."""
  line = (entry['quiet'] if silent and entry['quiet'] else entry['uninstall'] or entry['quiet']).strip()
  if not line.startswith('"'):
    # Unquoted, the program is everything up to .exe, spaces and all.
    m = re.match(r'(?i)^(.*?\.exe)(\s+.*)?$', line)
    args = ([m.group(1)] + lnk.split_arguments(m.group(2) or '')) if m else lnk.split_arguments(line)
  else:
    args = lnk.split_arguments(line)
  if not args:
    return []
  name = args[0].replace('/', '\\').rsplit('\\', 1)[-1].lower()
  if name in ('msiexec.exe', 'msiexec'):
    # Entries often say /I (change); removing is /X.
    args = ['msiexec'] + [re.sub(r'(?i)^/i(?=\{)', '/x', a) for a in args[1:]]
    if silent and not any(a.lower().startswith('/q') for a in args):
      args.append('/qn')
  elif silent and not (entry['quiet'] and line == entry['quiet'].strip()):
    args += ['/VERYSILENT', '/NORESTART'] if re.match(r'unins\d+\.exe$', name) else ['/S']
  return args


def registry_file(keys):
  """A .reg file that deletes keys, for regedit to apply."""
  names = {'HKLM': 'HKEY_LOCAL_MACHINE', 'HKCU': 'HKEY_CURRENT_USER'}
  lines = ['REGEDIT4', '']
  for key in keys:
    hive, _, rest = key.partition('\\')
    lines += [f'[-{names.get(hive.upper(), hive)}\\{rest}]', '']
  return '\r\n'.join(lines)


def delete_registry(cfg, resolved, keys):
  """Deletes keys through the layer, for when a wineserver holds the files."""
  live = prefix.live_build(cfg)
  if live and live.here and not prefix.serves(cfg, live, resolved):
    # Only the build that is running can talk to it.
    resolved = live.as_layer(resolved.layer)
  log_path, log = open_log(cfg, 'registry')
  Path(cfg.folders['temp']).mkdir(parents=True, exist_ok=True)
  with tempfile.NamedTemporaryFile('w', suffix='.reg', dir=cfg.folders['temp'], delete=False) as f:
    f.write(registry_file(keys))
  try:
    code = spawn(cfg, resolved, ['regedit', '/S', prefix.to_windows(cfg, f.name)], cfg.home, log,
                 stdout=subprocess.DEVNULL, stdin=subprocess.DEVNULL)
  finally:
    os.unlink(f.name)
    log.close()
  return len(keys) if code == 0 else 0


def find_entry(cfg, program):
  known = journal.records(cfg)
  return next((e for e in journal.shown_entries(cfg) if journal.id_for_entry(cfg, e, known) == program), None)


def uninstall(cfg, program, leftovers=False, silent=False, system=None):
  """Runs the program's own uninstaller, then (asked for) removes what it
  left of what was recorded. Returns {uninstalled, removed}."""
  resolved = layers.resolve(cfg, system=system)
  entry = find_entry(cfg, program)
  record = journal.load(cfg, program)
  if not entry and not record:
    raise Refused(f'There is no program {program}.')
  result = {'uninstalled': not entry, 'removed': None}
  if entry:
    check_layer(cfg, resolved)
    args = uninstall_command(entry, silent)
    if not args:
      raise Refused(f'{entry["name"]} has no uninstaller.')
    exe = prefix.to_unix(cfg, args[0]) if args[0][1:2] == ':' else None
    log_path, log = open_log(cfg, f'uninstall-{program}')
    try:
      with locked(cfg):
        resolved = prepare(cfg, resolved, log, f'Before uninstalling {entry["name"]}')
      me = cfg.state / 'active' / f'{os.getpid()}.json'
      write_json(me, {'pid': os.getpid(), 'program': program, 'name': entry['name'], 'folders': [], 'started': time.time(),
                      'layer': resolved.layer, 'path': resolved.path})
      try:
        if exe and os.path.isfile(exe):
          cwd = os.path.dirname(str(exe))
        else:
          cwd = str(cfg.home)
        spawn(cfg, resolved, args, cwd, log,
              number=shortcuts.program_number(cfg, exe, program) if exe else layers.GAMEID_BASE)
        # Uninstallers hand over to a copy of themselves and return at once:
        # done is when the prefix is quiet, or the entry is gone.
        deadline = time.monotonic() + 120
        while not settle(cfg, 2) and time.monotonic() < deadline and find_entry(cfg, program):
          pass
      finally:
        try:
          me.unlink()
        except OSError:
          pass
      with locked(cfg):
        shortcuts.sync(cfg, resolved)
    finally:
      log.close()
    result['uninstalled'] = find_entry(cfg, program) is None
  record = journal.load(cfg, program)
  if result['uninstalled'] and not cfg.environment and cfg.program_extras(program).get('environment'):
    try:
      own_off(cfg, program)
    except Refused as refusal:
      say(str(refusal))
  if leftovers and record and result['uninstalled']:
    # Everything that may go: each removable group of what is left.
    result['removed'] = remove_leftovers(cfg, program, journal.REMOVABLE, system)
  return result


def remove_leftovers(cfg, program, keys, system=None):
  """Removes the named groups of what a program left behind."""
  record = journal.load(cfg, program)
  if not record:
    raise Refused(f'Nothing is recorded for {program}.')
  resolved = layers.resolve(cfg, system=system)
  removed = journal.remove_groups(cfg, record, keys, delete_registry=lambda names: delete_registry(cfg, resolved, names))
  with locked(cfg):
    shortcuts.sync(cfg, resolved)
  return removed


def environment_name(text):
  """A name an environment can have, made from a program's."""
  name = journal.slug(text)[:32].strip('-')
  return name if name and name != 'program' else 'windows'


def create_environment(cfg, name, of=''):
  """A separate Windows of this name (or the one there already), starting
  from the layer and version in use now. Returns its configuration."""
  from .config import valid_name
  if not valid_name(name):
    raise Refused(f'"{name}" can\'t be an environment\'s name: small letters, digits and dashes only.')
  separate = cfg.for_environment(name)
  if not separate.environment_file().is_file():
    version = str(cfg.get('version', 'latest') or 'latest')
    if version == 'latest':
      # The one that is the latest now, by name. Wine has only the one, and
      # with none downloaded yet the first run says which (see _prepare).
      now = layers.resolve(cfg)
      version = now.name if now.layer in (*layers.FAMILIES, 'proton-steam') and now.path else version
    separate.set_environment(layer=cfg.get('layer', 'proton'), version=version,
                             customPath=cfg.get('customPath', ''), created=int(time.time()), **({'of': of} if of else {}))
  return separate


def remove_environment(cfg, name):
  """Removes a separate Windows: its prefix, its programs' records and
  their entries. What its programs put in your own folders stays."""
  separate = cfg.for_environment(name)
  if not separate.environment_file().is_file():
    raise Refused(f'There is no environment called {name}.')
  if in_use(separate):
    raise Refused(f'Programs are running in {name}. Close them first.')
  shortcuts.remove_entries(separate)
  shutil.rmtree(separate.state, ignore_errors=True)
  shutil.rmtree(cfg.environments / name, ignore_errors=True)
  shared = cfg.for_environment('')
  if separate.of and shared.program_extras(separate.of).get('environment') == name:
    shared.set_program(separate.of, environment=None)


# ---------- A game's own Windows ----------

def own_windows(cfg, target, program=None):
  """The Windows of its own a program of the shared Windows was given."""
  if cfg.environment or not any((p or {}).get('environment') for p in (cfg.c.get('programs') or {}).values()):
    return None
  program = program or journal.program_for_file(cfg, target)[0]
  name = cfg.program_extras(program).get('environment')
  own = cfg.for_environment(name) if name in cfg.environment_names() else None
  return own if own and own.of == program else None


def own_on(cfg, program):
  """Gives a program of the shared Windows a Windows of its own: a copy of the
  shared one as it is now. The registry is copied; Program Files, AppData
  and the rest stay the same folders, so it finds its files, its settings,
  its saves and other games as before. It can then have its own Proton, and
  Proton's fixes whatever else is open."""
  listed = next((p for p in journal.programs(cfg) if p['id'] == program), None) if not cfg.environment else None
  if not listed or not prefix.exists(cfg):
    raise Refused(f'There is no program {program} in the shared Windows.')
  if cfg.program_extras(program).get('environment') in cfg.environment_names():
    raise Refused(f'{listed["name"]} has a Windows of its own already.')
  if in_use(cfg):
    raise Refused('Windows programs are running. Close them first: what is copied has to be at rest.')
  base = environment_name(listed['name'])
  name, n = base, 1
  while name in cfg.environment_names() or (cfg.environments / name).exists():
    n += 1
    name = f'{base}-{n}'
  with locked(cfg):
    own = create_environment(cfg, name, of=program)
    copied = subprocess.run(['cp', '-a', '--reflink=auto', str(cfg.prefix), str(own.prefix)], capture_output=True, text=True, check=False)
    if copied.returncode != 0:
      shutil.rmtree(cfg.environments / name, ignore_errors=True)
      raise Refused('Windows could not be copied: ' + (copied.stderr.strip().splitlines() or ['the copy failed'])[-1])
    # umu's way in from the prefix's own folder names the folder it was made in.
    pfx = own.prefix / 'pfx'
    if pfx.is_symlink():
      pfx.unlink()
    cfg.set_program(program, environment=name)
  return name


def own_off(cfg, program):
  """Back to the shared Windows. The copy goes; files and saves are shared."""
  name = cfg.program_extras(program).get('environment')
  if not name:
    raise Refused(f'{program} is in the shared Windows already.')
  if name in cfg.environment_names():
    remove_environment(cfg, name)
  cfg.set_program(program, environment=None)


def undo(cfg, program, system=None):
  """Takes an install back from its record, without its uninstaller."""
  record = journal.load(cfg, program)
  if not record:
    raise Refused(f'Nothing is recorded for {program}.')
  resolved = layers.resolve(cfg, system=system)
  removed = journal.remove_recorded(cfg, record, delete_registry=lambda keys: delete_registry(cfg, resolved, keys))
  with locked(cfg):
    shortcuts.sync(cfg, resolved)
  return removed
