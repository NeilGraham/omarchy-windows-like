"""The one Windows system: the prefix, whose own folders are links to real
folders in the home (config.Config.links), and its snapshots."""
import filecmp
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import time
from pathlib import Path

from . import layers, registry
from .config import PROFILE, read_json, write_json

MARKER = 'windows-like.json'
# The folders the user's own files are in: nothing is ever replaced there.
USERS_OWN = ('desktop', 'documents', 'downloads', 'music', 'pictures', 'videos', 'saves')


def exists(cfg):
  return (cfg.prefix / 'system.reg').is_file()


# ---------- Linked folders ----------

def _unique(path):
  """A name beside path that is free: 'notes (Windows).txt'."""
  n = 1
  while True:
    tag = ' (Windows)' if n == 1 else f' (Windows {n})'
    candidate = path.with_name(path.stem + tag + path.suffix)
    if not os.path.lexists(candidate):
      return candidate
    n += 1


def merge_into(source, target, keep_both=False):
  """Moves what is in source into target, folder by folder. Where both have
  a file of the same name: an identical one is dropped, and otherwise the
  newer one stays under the name; the other is kept beside it when
  keep_both (the user's own folders), and goes when not."""
  target.mkdir(parents=True, exist_ok=True)
  for entry in list(os.scandir(source)):
    src, dst = Path(entry.path), target / entry.name
    if keep_both and _hollow(src):
      # A layer fills a new profile with empty folders (Documents gets
      # Downloads, Music, Pictures…). Nothing of the user's: not brought
      # into their folders.
      shutil.rmtree(src) if entry.is_dir(follow_symlinks=False) else src.unlink()
    elif not os.path.lexists(dst):
      shutil.move(str(src), str(dst))
    elif entry.is_dir(follow_symlinks=False) and dst.is_dir() and not dst.is_symlink():
      merge_into(src, dst, keep_both)
    elif entry.is_dir(follow_symlinks=False) and dst.is_dir():
      # A link in the target stands for the folder (Temp inside Local).
      merge_into(src, dst.resolve(), keep_both)
    elif entry.is_symlink() or entry.is_dir(follow_symlinks=False):
      shutil.rmtree(src) if entry.is_dir(follow_symlinks=False) else src.unlink()
    else:
      same = dst.is_file() and filecmp.cmp(src, dst, shallow=False)
      if same:
        src.unlink()
      elif keep_both:
        shutil.move(str(src), str(_unique(dst)))
      elif src.stat().st_mtime >= dst.lstat().st_mtime:
        os.replace(src, dst)
      else:
        src.unlink()
  source.rmdir()


def _hollow(path):
  """A folder with no file anywhere in it, or a link (the profile's own
  shortcuts to its folders, as My Documents is)."""
  if path.is_symlink():
    return True
  if not path.is_dir():
    return False
  return not any(files for _, _, files in os.walk(path))


def _same_place(link, target):
  try:
    return link.is_symlink() and os.path.realpath(link) == os.path.realpath(target)
  except OSError:
    return False


def ensure_links(cfg):
  """Makes every one of Windows' folders the link it should be. A folder a
  layer made (a new prefix) or put back (an update) is emptied into its real
  home first. Does nothing where the link is already right; returns the
  links it had to make."""
  made = []
  users = cfg.drive_c / 'users'
  if not cfg.drive_c.is_dir():
    return made
  # One profile for every layer: Proton's is steamuser, Wine's the login name.
  login = users / cfg.login
  if cfg.login != PROFILE:
    if login.is_dir() and not login.is_symlink():
      if cfg.profile.is_dir():
        merge_into(login, cfg.profile)
      else:
        login.rename(cfg.profile)
    cfg.profile.mkdir(parents=True, exist_ok=True)
    if not login.is_symlink():
      login.symlink_to(PROFILE)
      made.append(str(login))

  own = {str(cfg.folders[k]) for k in USERS_OWN}
  for link, target in cfg.links():
    if _same_place(link, target):
      continue
    mine = str(target) in own
    games = link.name == 'My Games'
    if games and link.is_dir() and not link.is_symlink() and any(link.iterdir()):
      # Already a folder of the user's in Documents: theirs, left as it is.
      continue
    target.mkdir(parents=True, exist_ok=True)
    if link.is_symlink() or link.is_file():
      link.unlink()
    elif link.is_dir():
      merge_into(link, target, keep_both=mine)
    link.parent.mkdir(parents=True, exist_ok=True)
    link.symlink_to(target)
    made.append(str(link))
  hide_windows_own(cfg)
  return made


# What Windows itself keeps in Program Files. In the Programs folder they'd
# sit among the programs you installed, so Files is told not to show them.
WINDOWS_OWN = ('Common Files', 'Internet Explorer', 'Windows Media Player', 'Windows NT', 'Steam', 'desktop.ini')


def hide_windows_own(cfg):
  """A .hidden file (which Files reads) in each Programs folder that has none
  yet; one that is there is the user's to keep."""
  programs = cfg.folders.get('programs')
  if not programs or cfg.inside:
    return
  for folder in (Path(programs), Path(programs) / 'x86'):
    hidden = folder / '.hidden'
    if folder.is_dir() and not hidden.exists():
      try:
        hidden.write_text(''.join(name + '\n' for name in WINDOWS_OWN))
      except OSError:
        pass


def links_right(cfg):
  return all(_same_place(link, target) or link.name == 'My Games' for link, target in cfg.links())


# ---------- Paths, Windows' and ours ----------

def through_prefix(cfg, path):
  """The same file, reached through the prefix when it is in one of the
  linked folders: handed that path, Wine shows the program its place under
  C: rather than under Z:, the whole disk."""
  real = os.path.realpath(path)
  best = None
  for link, target in cfg.links():
    t = os.path.realpath(target)
    if (real == t or real.startswith(t + os.sep)) and (best is None or len(t) > len(best[1])):
      best = (link, t)
  if best:
    return str(best[0]) + real[len(best[1]):]
  return str(path)


def to_windows(cfg, path, user=PROFILE):
  """A path as Windows names it: under C: when it is in the prefix or a
  linked folder, under Z: (the whole disk) otherwise."""
  p = through_prefix(cfg, path)
  c = str(cfg.drive_c)
  if p == c or p.startswith(c + os.sep):
    rest = p[len(c):].replace('/', '\\')
    profile = '\\users\\' + PROFILE
    if user != PROFILE and rest.lower().startswith(profile.lower()):
      rest = '\\users\\' + user + rest[len(profile):]
    return 'C:' + (rest or '\\')
  return 'Z:' + os.path.abspath(p).replace('/', '\\')


def _descend(base, parts):
  """Follows path parts from base without minding case, as Windows doesn't."""
  current = Path(base)
  for part in parts:
    if part in ('', '.'):
      continue
    exact = current / part
    if os.path.lexists(exact):
      current = exact
      continue
    try:
      match = next((e for e in os.listdir(current) if e.lower() == part.lower()), None)
    except OSError:
      match = None
    current = current / (match or part)
  return current


VARIABLES = {
  'systemroot': 'C:\\windows', 'windir': 'C:\\windows', 'systemdrive': 'C:', 'homedrive': 'C:', 'programfiles': 'C:\\Program Files',
  'programw6432': 'C:\\Program Files', 'programfiles(x86)': 'C:\\Program Files (x86)', 'programdata': 'C:\\ProgramData',
  'allusersprofile': 'C:\\ProgramData', 'public': 'C:\\users\\Public', 'commonprogramfiles': 'C:\\Program Files\\Common Files',
  'userprofile': f'C:\\users\\{PROFILE}', 'homepath': f'\\users\\{PROFILE}', 'appdata': f'C:\\users\\{PROFILE}\\AppData\\Roaming',
  'localappdata': f'C:\\users\\{PROFILE}\\AppData\\Local', 'temp': f'C:\\users\\{PROFILE}\\AppData\\Local\\Temp',
}


def expand(text):
  """%ProgramFiles% and the like, as Windows has them; others stay."""
  return re.sub(r'%([^%]+)%', lambda m: VARIABLES.get(m.group(1).lower(), m.group(0)), text)


def to_unix(cfg, windows_path):
  """Where a Windows path really is, through the prefix's drives."""
  text = expand(str(windows_path).strip().strip('"').replace('/', '\\'))
  if text[1:2] != ':':
    return None
  drive, parts = text[0].lower(), text[2:].split('\\')
  if drive == 'c':
    return _descend(cfg.drive_c, parts)
  device = cfg.prefix / 'dosdevices' / f'{drive}:'
  if device.is_symlink() or device.exists():
    return _descend(os.path.realpath(device), parts)
  return _descend('/', parts) if drive == 'z' else None


# ---------- Who is using it ----------

def server_socket(cfg):
  """The socket of the wineserver that serves this prefix, if one runs:
  Wine names it after the prefix folder's device and inode."""
  try:
    st = os.stat(cfg.prefix)
  except OSError:
    return None
  return Path(f'/tmp/.wine-{os.getuid()}/server-{st.st_dev:x}-{st.st_ino:x}/socket')


def server_alive(cfg):
  path = server_socket(cfg)
  if not path or not path.exists():
    return False
  s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
  try:
    s.settimeout(1)
    s.connect(str(path))
    return True
  except OSError:
    return False
  finally:
    s.close()


def wait_for_server_exit(cfg, timeout=60):
  """Waits for the prefix to fall quiet: the wineserver exits a few seconds
  after the last Windows process, and writes the registry as it goes."""
  deadline = time.monotonic() + timeout
  while server_alive(cfg):
    if time.monotonic() > deadline:
      return False
    time.sleep(0.2)
  return True


# What Wine and Proton keep running beside programs. Anything else counts as a
# program, Windows' own tools too: msiexec may be in the middle of an install.
BACKGROUND = ('services.exe', 'winedevice.exe', 'plugplay.exe', 'svchost.exe', 'lsass.exe', 'rpcss.exe', 'tabtip.exe',
              'conhost.exe', 'winemenubuilder.exe', 'steam.exe')


def _in_prefix(cfg):
  """(pid, its command line) of every process that has this prefix."""
  want = os.path.realpath(cfg.prefix)
  for entry in os.listdir('/proc'):
    if not entry.isdigit():
      continue
    try:
      with open(f'/proc/{entry}/environ', 'rb') as f:
        env = f.read().split(b'\0')
      with open(f'/proc/{entry}/cmdline', 'rb') as f:
        argv = [a.decode('utf-8', 'replace') for a in f.read().rstrip(b'\0').split(b'\0')]
    except OSError:
      continue
    prefix = next((v[11:].decode('utf-8', 'replace') for v in env if v.startswith(b'WINEPREFIX=')), None)
    if prefix and os.path.realpath(prefix) == want:
      yield int(entry), argv


def is_background(argv):
  """Whether a Windows process is one of the layer's own helpers."""
  exe = argv[0].lower().replace('/', '\\')
  folder, _, name = exe.rpartition('\\')
  if name in ('start.exe', 'xalia.exe'):
    return True
  if folder and not folder.startswith('c:\\windows'):
    return False
  # The desktop every session has; without /desktop it is a window of files.
  return name in BACKGROUND or (name == 'explorer.exe' and argv[1:] == ['/desktop'])


def processes(cfg, everything=False):
  """The Windows programs running in the prefix, as [{pid, exe}]; every
  process that has the prefix, the layer's own too, when everything."""
  found = []
  for pid, argv in _in_prefix(cfg):
    windows = argv[0][1:3] == ':\\' or argv[0].lower().endswith('.exe')
    if everything or (windows and not is_background(argv)):
      found.append({'pid': pid, 'exe': argv[0]})
  return found


def open_programs(cfg):
  """The names of what is open in the prefix, each once. Winetricks counts,
  though between its steps no Windows program runs."""
  names = [p['exe'].replace('/', '\\').rsplit('\\', 1)[-1] for p in processes(cfg)]
  if any(os.path.basename(a) == 'winetricks' for _, argv in _in_prefix(cfg) for a in argv[:3]):
    names.append('winetricks')
  return list(dict.fromkeys(names))


class Live:
  """The build whose wineserver serves the prefix now. Only programs of that
  build can join it."""

  def __init__(self, server, replaced=False):
    self.server = os.path.realpath(server)
    home = Path(self.server).parent.parent
    # A Proton's is in files/bin (dist/bin in older ones); Wine's is in bin.
    proton = home.name in ('files', 'dist') and (layers.is_proton(home.parent) or not os.path.isfile(self.server))
    self.root = str(home.parent) if proton else ''
    self.name = os.path.basename(self.root) if self.root else 'Wine'
    # Its files were removed, or others put in their place, since it started.
    self.replaced = replaced
    self.here = not replaced and os.path.isfile(self.server) and (not self.root or layers.is_proton(self.root))

  def as_layer(self, layer):
    """The layer that runs programs with this very build."""
    if self.root:
      return layers.proton_at(layer, self.root)
    wine = str(Path(self.server).parent / 'wine')
    return layers.Resolved(layer, 'wine', self.name, wine, wine=wine)


def live_build(cfg):
  """The build that serves the prefix, from the wineserver itself: what the
  marker says can be wrong. None when there is none to be found."""
  for pid, argv in _in_prefix(cfg):
    # With -w or -k it isn't serving but waiting for, or stopping, the one that is.
    if os.path.basename(argv[0]) != 'wineserver' or any(a.startswith(('-w', '-k', '--wait', '--kill')) for a in argv[1:]):
      continue
    try:
      exe = os.readlink(f'/proc/{pid}/exe')
    except OSError:
      exe = ''
    replaced = exe.endswith(' (deleted)')
    path = argv[0] if argv[0].startswith('/') else exe.removesuffix(' (deleted)')
    if path:
      return Live(path, replaced)
  return None


def serves(cfg, live, resolved):
  """Whether programs of this layer can join the wineserver that runs."""
  if not resolved.wineserver or os.path.realpath(resolved.wineserver) != live.server:
    return False
  return not live.replaced or bool(resolved.build) and marker(cfg).get('build') == resolved.build


def kill(cfg, resolved=None):
  """Stops every Windows program in the prefix."""
  live = live_build(cfg)
  server = live.server if live and live.here else resolved.wineserver if resolved else None
  if server and server_alive(cfg):
    try:
      subprocess.run([server, '-k'], env={**cfg.env, 'WINEPREFIX': str(cfg.prefix)},
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30, check=False)
    except (OSError, subprocess.TimeoutExpired):
      pass
  if wait_for_server_exit(cfg, 5):
    return True
  # A layer that is gone, or a wineserver that won't listen: by hand.
  for sig in (signal.SIGTERM, signal.SIGKILL):
    for p in processes(cfg, everything=True):
      try:
        os.kill(p['pid'], sig)
      except OSError:
        pass
    if wait_for_server_exit(cfg, 5):
      return True
  return not server_alive(cfg)


# ---------- Which layer used it last ----------

def marker(cfg):
  return read_json(cfg.prefix / MARKER, {}) or {}


def layer_changed(mark, resolved):
  """Whether the prefix was last used by another layer, version or build."""
  if not mark:
    return False
  return ((mark.get('layer'), mark.get('name')) != (resolved.layer, resolved.name)
          or bool(mark.get('build') and resolved.build and mark['build'] != resolved.build))


def write_marker(cfg, resolved, **more):
  """Notes which layer used the prefix last; what else was noted in it
  (the Windows version set) stays unless given anew."""
  kept = {k: v for k, v in marker(cfg).items() if k in ('windowsVersion',)}
  write_json(cfg.prefix / MARKER, {**kept, 'layer': resolved.layer, 'kind': resolved.kind, 'name': resolved.name,
                                   'build': resolved.build,
                                   'version': str(cfg.get('version', 'latest')), 'used': int(time.time()), **more})


# ---------- Scale ----------

def display_scale(cfg):
  """How much larger Windows programs should draw. X11 programs get real
  pixels when Hyprland runs XWayland unscaled, so they draw at the monitor's
  scale themselves; when XWayland is scaled Hyprland enlarges them and they
  stay at 1."""
  setting = cfg.env.get('OWL_COMPAT_SCALE') or cfg.get('scale', 'auto')
  try:
    return max(0.5, min(5.0, float(setting)))
  except (TypeError, ValueError):
    pass

  def hyprctl(*args):
    try:
      out = subprocess.run(['hyprctl', *args, '-j'], capture_output=True, text=True, timeout=3, env=cfg.env).stdout
      return json.loads(out)
    except (OSError, ValueError, subprocess.SubprocessError):
      return None

  option = hyprctl('getoption', 'xwayland:force_zero_scaling') or {}
  if not (option.get('bool') or option.get('int')):
    return 1.0
  monitors = hyprctl('monitors') or []
  focused = next((m for m in monitors if m.get('focused')), monitors[0] if monitors else None)
  try:
    return float(focused['scale']) if focused else 1.0
  except (KeyError, TypeError, ValueError):
    return 1.0


def log_pixels(scale):
  """Windows' DPI for a scale: 96 is 100%."""
  return int(round(96 * scale))


def current_log_pixels(cfg):
  return registry.get_value(cfg.prefix / 'user.reg', r'Control Panel\Desktop', 'LogPixels')


def set_log_pixels(cfg, dpi):
  """Writes the DPI into the registry file; for when no wineserver runs."""
  user = cfg.prefix / 'user.reg'
  registry.set_values(user, r'Control Panel\Desktop', {'LogPixels': dpi})
  # Where Wine's own programs and older ones look.
  registry.set_values(user, r'Software\Wine\Fonts', {'LogPixels': dpi})


# ---------- Light or dark ----------

PERSONALIZE = r'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'


def theme_mode(cfg):
  """'light' or 'dark' for Windows programs: compatibility.theme when it says
  which, otherwise the desktop's (Omarchy's theme sets GNOME's color-scheme);
  None when nothing says."""
  setting = str(cfg.env.get('OWL_COMPAT_THEME') or cfg.get('theme', 'auto') or 'auto')
  if setting in ('light', 'dark'):
    return setting
  try:
    out = subprocess.run(['gsettings', 'get', 'org.gnome.desktop.interface', 'color-scheme'],
                         capture_output=True, text=True, timeout=3, env=cfg.env).stdout
  except (OSError, subprocess.SubprocessError):
    return None
  return {'prefer-dark': 'dark', 'prefer-light': 'light'}.get(out.strip().strip("'"))


def light_values(mode):
  """What Windows programs read to choose their colors (WinSCP among them)."""
  light = 1 if mode == 'light' else 0
  return {'AppsUseLightTheme': light, 'SystemUsesLightTheme': light}


def current_theme(cfg):
  value = registry.get_value(cfg.prefix / 'user.reg', PERSONALIZE, 'AppsUseLightTheme')
  return None if value is None else ('light' if value else 'dark')


def set_theme(cfg, mode):
  """Writes the mode into the registry file; for when no wineserver runs."""
  registry.set_values(cfg.prefix / 'user.reg', PERSONALIZE, light_values(mode))


# ---------- Sizes ----------

def size_of(path):
  """Bytes under a folder (or of a file), links not followed."""
  total = 0
  try:
    st = os.lstat(path)
  except OSError:
    return 0
  if not os.path.isdir(path) or os.path.islink(path):
    return st.st_size
  stack = [str(path)]
  while stack:
    try:
      with os.scandir(stack.pop()) as it:
        for entry in it:
          try:
            if entry.is_dir(follow_symlinks=False):
              stack.append(entry.path)
            else:
              total += entry.stat(follow_symlinks=False).st_size
          except OSError:
            pass
    except OSError:
      pass
  return total


# ---------- Snapshots ----------

def snapshots(cfg):
  """The snapshots there are, newest first."""
  found = []
  try:
    entries = list(cfg.snapshots.iterdir())
  except OSError:
    entries = []
  for folder in entries:
    meta = read_json(folder / 'snapshot.json')
    if meta and (folder / 'windows').is_dir():
      found.append(meta)
  return sorted(found, key=lambda m: (m.get('made', 0), m.get('date', 0), m.get('id', '')), reverse=True)


def snapshot(cfg, label='', automatic=False):
  """A copy of the prefix as it is now. On btrfs the copy shares its data
  with the original, so it takes a moment and next to no room. Returns its
  description, or None when there is no prefix to copy."""
  if not exists(cfg):
    return None
  stamp = time.strftime('%Y%m%d-%H%M%S')
  identity, n = stamp, 1
  while (cfg.snapshots / identity).exists():
    n += 1
    identity = f'{stamp}-{n}'
  folder = cfg.snapshots / identity
  folder.mkdir(parents=True)
  result = subprocess.run(['cp', '-a', '--reflink=auto', str(cfg.prefix), str(folder / 'windows')],
                          capture_output=True, text=True)
  if result.returncode != 0:
    shutil.rmtree(folder, ignore_errors=True)
    raise OSError(result.stderr.strip() or 'the copy failed')
  mark = marker(cfg)
  meta = {'id': identity, 'label': label, 'date': int(time.time()), 'made': time.time_ns(), 'automatic': bool(automatic),
          'layer': mark.get('layer', ''), 'version': mark.get('name', ''), 'size': size_of(folder / 'windows')}
  write_json(folder / 'snapshot.json', meta)
  if automatic:
    prune(cfg)
  return meta


def prune(cfg):
  """Keeps the newest compatibility.snapshots of the automatic ones; the
  ones taken by hand stay until removed."""
  keep = max(0, int(cfg.get('snapshots', 3) or 0))
  automatic = [m for m in snapshots(cfg) if m.get('automatic')]
  for meta in automatic[keep:]:
    shutil.rmtree(cfg.snapshots / meta['id'], ignore_errors=True)


def restore(cfg, identity):
  """Puts a snapshot back as the prefix. What programs wrote to the linked
  folders since is not undone: those are outside the prefix."""
  folder = cfg.snapshots / identity / 'windows'
  if not folder.is_dir():
    raise FileNotFoundError(f'There is no snapshot {identity}.')
  aside = cfg.prefix.with_name(cfg.prefix.name + '.replaced')
  shutil.rmtree(aside, ignore_errors=True)
  if os.path.lexists(cfg.prefix):
    cfg.prefix.rename(aside)
  result = subprocess.run(['cp', '-a', '--reflink=auto', str(folder), str(cfg.prefix)], capture_output=True, text=True)
  if result.returncode != 0:
    shutil.rmtree(cfg.prefix, ignore_errors=True)
    if aside.exists():
      aside.rename(cfg.prefix)
    raise OSError(result.stderr.strip() or 'the copy failed')
  shutil.rmtree(aside, ignore_errors=True)
  ensure_links(cfg)


def remove(cfg):
  shutil.rmtree(cfg.prefix, ignore_errors=True)
