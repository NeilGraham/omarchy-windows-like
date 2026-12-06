"""The compatibility layers: which one the settings choose, what it needs,
and the environment and command that run a program under it."""
import hashlib
import os
import platform
import re
import shutil
import subprocess
from pathlib import Path

from . import vulkan

LAYERS = (
  ('proton', 'Proton (latest stable)', 'proton'),
  ('proton-ge', 'Proton-GE', 'proton'),
  ('proton-steam', 'Proton from Steam', 'proton'),
  ('wine', 'Wine', 'wine'),
  ('wine-staging', 'Wine Staging', 'wine'),
  ('custom', 'Custom', 'custom'),
)
LAYER_IDS = tuple(l[0] for l in LAYERS)
# The names downloaded Protons go by, per layer.
FAMILIES = {'proton': 'UMU-Proton', 'proton-ge': 'GE-Proton'}
ARCH_SUFFIX = re.compile(r'-(x86_64|amd64|aarch64|arm64)$')
# Wine's menu builder writes entries that point at one layer, and under
# Proton only empty folders; shortcuts are ours to write (shortcuts.py).
NO_MENU_BUILDER = 'winemenubuilder.exe=d'
# Chromium's renderer sandbox needs Windows' restricted tokens and job
# objects, which Wine doesn't give it: a Qt WebEngine program's renderer
# exits with code 43 at once, and GOG Galaxy closes after three tries. Under
# Wine the sandbox would isolate nothing anyway: every Windows program runs
# as you, with your files. Set for every program; a value of the user's wins.
NO_WEBENGINE_SANDBOX = {'QTWEBENGINE_DISABLE_SANDBOX': '1'}
# What Proton's container shows of the disk by itself.
CONTAINER_SEES = ('/mnt', '/run/media', '/opt', '/tmp', '/media')
GAMEID_BASE = 3900000000
GAMEID_SPAN = 2 ** 32 - GAMEID_BASE


def natural(name):
  """Sorts GE-Proton11-16 after GE-Proton11-9."""
  return [int(p) if p.isdigit() else p.lower() for p in re.split(r'(\d+)', str(name))]


def game_number(key):
  """A number of a program's own, steady from run to run: Proton names its
  windows steam_app_<number>, which is what keeps Windows programs apart on
  the taskbar."""
  digest = hashlib.sha1(str(key).lower().encode('utf-8', 'surrogateescape')).hexdigest()
  return GAMEID_BASE + int(digest[:12], 16) % GAMEID_SPAN


def installed_packages(names):
  """Which of these packages pacman has; None when there is no pacman."""
  if not shutil.which('pacman'):
    return None
  out = subprocess.run(['pacman', '-Qq', *names], capture_output=True, text=True).stdout
  return set(out.split())


class System:
  """What is on the machine. Tests hand in their own."""

  def which(self, name):
    return shutil.which(name)

  def has_package(self, name):
    have = installed_packages([name])
    if have is not None:
      return name in have
    probe = {'umu-launcher': 'umu-run', 'wine': 'wine', 'wine-staging': 'wine', 'icoutils': 'wrestool',
             'winetricks': 'winetricks'}.get(name)
    if probe:
      return bool(shutil.which(probe))
    return Path('/usr/share/wine', name.replace('wine-', '')).is_dir()

  def wine_version(self, binary):
    try:
      return subprocess.run([binary, '--version'], capture_output=True, text=True, timeout=10).stdout.strip()
    except (OSError, subprocess.SubprocessError):
      return ''


def is_proton(path):
  return (Path(path) / 'proton').is_file()


def for_this_machine(name, machine=None):
  """Whether a build's name suits this machine: ARM builds say so in their
  names, and the rest are for x86."""
  arm = any(tag in name.lower() for tag in ('aarch64', 'arm64'))
  return arm == ((machine or platform.machine()).lower() in ('aarch64', 'arm64'))


def same_version(name, wanted):
  """Whether two names are one release: GE-Proton11-1 is
  GE-Proton11-1-x86_64, and not GE-Proton11-17."""
  return ARCH_SUFFIX.sub('', str(name)) == ARCH_SUFFIX.sub('', str(wanted))


def follows_latest(cfg, layer):
  """Whether the settings leave the version of this layer to the runner."""
  return layer in FAMILIES and str(cfg.get('version', 'latest') or 'latest') == 'latest'


def tools_named(cfg, family):
  """Downloaded Protons of one family, newest first."""
  try:
    found = [p for p in cfg.tools.iterdir() if p.name.startswith(family) and is_proton(p) and for_this_machine(p.name)]
  except OSError:
    found = []
  return sorted(found, key=lambda p: natural(p.name), reverse=True)


def steam_libraries(cfg):
  """Steam's library folders: its own, and the ones libraryfolders.vdf lists."""
  folders = [cfg.steam]
  try:
    text = (cfg.steam / 'steamapps' / 'libraryfolders.vdf').read_text(encoding='utf-8', errors='replace')
  except OSError:
    text = ''
  for path in re.findall(r'"path"\s+"([^"]+)"', text):
    p = Path(path.replace('\\\\', '\\'))
    if p not in folders:
      folders.append(p)
  return folders


def steam_protons(cfg):
  """The Protons Steam has installed, numbered ones first (newest first),
  then Experimental and the like."""
  found = []
  for library in steam_libraries(cfg):
    try:
      found += [p for p in (library / 'steamapps' / 'common').iterdir() if p.name.startswith('Proton') and is_proton(p)]
    except OSError:
      pass
  numbered = sorted((p for p in found if re.search(r'\d', p.name)), key=lambda p: natural(p.name), reverse=True)
  return numbered + sorted(p for p in found if not re.search(r'\d', p.name))


class Resolved:
  """A layer worked out: what would run, or why it can't."""

  def __init__(self, layer, kind, name='', path='', protonpath=None, wine=None, reason='', missing=()):
    self.layer, self.kind, self.name, self.path = layer, kind, name, str(path or '')
    self.protonpath, self.wine, self.reason, self.missing = protonpath, wine, reason, list(missing)

  @property
  def build(self):
    """What tells one build from another under the same name: Steam updates
    "Proton 11.0" in place, and its version file says so."""
    if self.kind != 'proton':
      return self.name
    try:
      return (Path(self.path) / 'version').read_text(encoding='utf-8', errors='replace').strip() if self.path else ''
    except OSError:
      return ''

  @property
  def available(self):
    return not self.reason and not self.missing

  @property
  def wineserver(self):
    """The layer's own wineserver, for stopping the prefix from outside."""
    if self.kind == 'wine' and self.wine:
      beside = Path(self.wine).resolve().parent / 'wineserver'
      return str(beside) if beside.exists() else shutil.which('wineserver')
    for sub in ('files', 'dist'):
      binary = Path(self.path) / sub / 'bin' / 'wineserver'
      if self.path and binary.exists():
        return str(binary)
    return None

  def as_json(self):
    return {'kind': self.kind, 'name': self.name, 'path': self.path}


def proton_at(layer, folder, missing=()):
  """A layer running the Proton in this folder, and no other: umu picks and
  downloads one itself only when it isn't given a folder."""
  return Resolved(layer, 'proton', Path(folder).name, folder, str(folder), missing=missing)


def packages_for(layer, system=None):
  """The packages a layer can't run without, missing or not."""
  if layer in ('wine', 'wine-staging'):
    return [layer, 'wine-mono', 'wine-gecko']
  if layer == 'custom':
    return []
  return ['umu-launcher']


# Nice to have under any layer: icons out of .exe files, and winetricks.
EXTRAS = ('icoutils', 'winetricks')


def missing_packages(layer, system=None, custom_kind=None):
  system = system or System()
  if layer == 'custom':
    return [] if custom_kind != 'proton' or system.which('umu-run') else ['umu-launcher']
  missing = []
  for name in packages_for(layer):
    if name == 'umu-launcher':
      ok = bool(system.which('umu-run'))
    elif name in ('wine', 'wine-staging'):
      ok = bool(system.which('wine')) and system.has_package(name)
    else:
      ok = system.has_package(name)
    if not ok:
      missing.append(name)
  return missing


def resolve(cfg, layer=None, version=None, system=None):
  """The layer the settings (or the arguments) choose, worked out."""
  system = system or System()
  layer = layer or cfg.get('layer', 'proton')
  version = str(version or cfg.get('version', 'latest') or 'latest')
  latest = version == 'latest'
  if layer not in LAYER_IDS:
    return Resolved(layer, 'proton', reason=f'There is no compatibility layer called {layer}.')

  if layer in FAMILIES:
    family = FAMILIES[layer]
    missing = missing_packages(layer, system)
    have = tools_named(cfg, family)
    if latest:
      # The newest one here, by its folder. Given only the family's name, umu
      # would fetch and run a newer one under programs that are still open;
      # that is for the very first run, when there is none. The runner
      # brings new releases itself, while the prefix is quiet.
      if have:
        return proton_at(layer, have[0], missing)
      return Resolved(layer, 'proton', family, '', family, missing=missing)
    exact = cfg.tools / version
    match = exact if is_proton(exact) else next((p for p in have if same_version(p.name, version)), None)
    if not match:
      return Resolved(layer, 'proton', version, '', missing=missing, reason=f'{version} is not downloaded.')
    return proton_at(layer, match, missing)

  if layer == 'proton-steam':
    missing = missing_packages(layer, system)
    have = steam_protons(cfg)
    match = (have[0] if have else None) if latest else next((p for p in have if p.name == version), None)
    if not match:
      why = 'Steam has no Proton installed.' if latest or not have else f'Steam has no {version}.'
      return Resolved(layer, 'proton', '' if latest else version, '', missing=missing, reason=why)
    return Resolved(layer, 'proton', match.name, match, str(match), missing=missing)

  if layer in ('wine', 'wine-staging'):
    binary = system.which('wine')
    missing = missing_packages(layer, system)
    name = system.wine_version(binary) if binary and layer not in missing else ''
    return Resolved(layer, 'wine', name or layer, binary or '', wine=binary, missing=missing)

  # Custom: a Proton folder (run through umu) or a wine binary.
  custom = cfg.path(cfg.get('customPath', ''))
  if not custom:
    return Resolved(layer, 'custom', reason='No folder or wine binary is chosen.')
  if is_proton(custom):
    return Resolved(layer, 'proton', custom.name, custom, str(custom), missing=missing_packages(layer, system, 'proton'))
  binary = custom if custom.is_file() else next((b for b in (custom / 'bin' / 'wine', custom / 'wine') if b.is_file()), None)
  if binary and os.access(binary, os.X_OK):
    return Resolved(layer, 'wine', system.wine_version(str(binary)) or custom.name, binary, wine=str(binary))
  return Resolved(layer, 'custom', custom.name, custom, reason=f'{custom} is neither a Proton folder nor a wine binary.')


def describe(cfg, system=None):
  """Every layer, and whether it could run now: for the list in Settings."""
  out = []
  for layer, label, kind in LAYERS:
    r = resolve(cfg, layer, 'latest' if layer != cfg.get('layer') else None, system)
    reason = r.reason
    if not reason and r.missing:
      reason = ', '.join(r.missing) + (' is' if len(r.missing) == 1 else ' are') + ' not installed.'
    out.append({'id': layer, 'label': label, 'kind': kind, 'available': r.available, 'reason': reason})
  return out


def mount_point(path):
  path = Path(path).resolve()
  while not os.path.ismount(path):
    path = path.parent
  return path


def container_paths(cfg, paths):
  """Folders Proton's container has to be shown: it sees the home and a few
  system folders by itself, and nothing else of the disk."""
  shown = []
  for path in paths:
    real = Path(os.path.realpath(path))
    if real.is_relative_to(cfg.home.resolve()) or any(real.is_relative_to(s) for s in CONTAINER_SEES):
      continue
    # The whole drive when the file is on one of its own; never all of /.
    mount = mount_point(real)
    show = str(mount if str(mount) != '/' else (real if real.is_dir() else real.parent))
    if show not in shown:
      shown.append(show)
  return shown


def dll_overrides(existing):
  """The user's overrides, with the menu builder turned off unless they
  already say what it should do."""
  existing = (existing or '').strip().strip(';')
  if 'winemenubuilder' in existing.lower():
    return existing
  return f'{existing};{NO_MENU_BUILDER}' if existing else NO_MENU_BUILDER


def wayland_support(cfg, resolved):
  """(whether the layer can draw through Wayland itself, and why not).
  It takes Wine's Wayland driver, which the system's Wine and Proton-GE are
  built with and Valve's Proton (UMU-Proton and Steam's) is not."""
  if not cfg.env.get('WAYLAND_DISPLAY'):
    return False, 'This is not a Wayland session.'
  if resolved.kind == 'wine' and resolved.wine:
    libraries = [Path(resolved.wine).resolve().parent.parent / 'lib' / 'wine']
  elif resolved.kind == 'proton' and resolved.path:
    libraries = [Path(resolved.path) / sub / 'lib' / 'wine' for sub in ('files', 'dist')]
  else:
    return False, f'{resolved.name or resolved.layer} is not here yet.'
  if any(True for folder in libraries for _ in folder.glob('*-unix/winewayland.so')):
    return True, ''
  return False, f'{resolved.name} is built without Wine\'s Wayland driver; its windows go through XWayland.'


def build_env(cfg, resolved, base=None, number=GAMEID_BASE, in_use=False, show=(), extras=None):
  """The environment a program runs in under this layer. extras is the
  program's own compatibility.programs.<id>: {env, gameId}."""
  from . import anticheat  # which looks through Steam's folders with this module
  env = dict(cfg.env if base is None else base)
  extras = extras or {}
  settings_env = {str(k): str(v) for k, v in (cfg.get('env', {}) or {}).items()}
  settings_env.update({str(k): str(v) for k, v in (extras.get('env') or {}).items()})
  hdr = bool(extras.get('hdr'))
  # A program's own choice wins; HDR needs the Wayland driver.
  wayland = hdr or bool(extras['wayland'] if isinstance(extras.get('wayland'), bool) else cfg.get('wayland', False))
  wayland = wayland and wayland_support(cfg, resolved)[0]
  env['WINEPREFIX'] = str(cfg.prefix)
  env['WINEDLLOVERRIDES'] = dll_overrides(settings_env.pop('WINEDLLOVERRIDES', None) or env.get('WINEDLLOVERRIDES'))
  # Under Wine, DXVK and VKD3D-Proton in place of Wine's Direct3D (vulkan.py),
  # unless the user's overrides already say what those DLLs should be.
  vk = vulkan.overrides(cfg, resolved)
  if vk and not any(re.search(rf'(?i)\b{name[:-4]}\b', env['WINEDLLOVERRIDES']) for name in vulkan.NAMES):
    env['WINEDLLOVERRIDES'] += ';' + vk
  if not cfg.get('log', False):
    # Wine's "fixme" chatter buries what went wrong; errors stay.
    env.setdefault('WINEDEBUG', 'fixme-all')
  for name, value in NO_WEBENGINE_SANDBOX.items():
    env.setdefault(name, value)
  if resolved.kind == 'proton':
    # A program's own id (which brings umu's fixes for that game) when its
    # settings name one.
    env['GAMEID'] = str(extras.get('gameId') or f'umu-{number}')
    if resolved.protonpath:
      env['PROTONPATH'] = resolved.protonpath
    else:
      env.pop('PROTONPATH', None)
    if in_use:
      # Proton otherwise waits for the prefix's wineserver to exit, and with
      # one shared prefix that is the program already running.
      env['PROTON_VERB'] = 'run'
    else:
      env.pop('PROTON_VERB', None)
    if wayland:
      env['PROTON_ENABLE_WAYLAND'] = '1'
      if hdr:
        env['PROTON_ENABLE_HDR'] = '1'
    if extras.get('dlss'):
      env['PROTON_DLSS_UPGRADE'] = '1'
    for name, value in anticheat.environment(cfg).items():
      env.setdefault(name, value)
    if cfg.get('log', False):
      env.setdefault('PROTON_LOG', '1')
      env.setdefault('PROTON_LOG_DIR', str(cfg.shared_state / 'logs'))
    shown = container_paths(cfg, [*show, *cfg.shown_folders()])
    if shown:
      already = [p for p in env.get('PRESSURE_VESSEL_FILESYSTEMS_RW', '').split(':') if p]
      env['PRESSURE_VESSEL_FILESYSTEMS_RW'] = ':'.join(already + [p for p in shown if p not in already])
  else:
    for name in ('GAMEID', 'PROTONPATH', 'PROTON_VERB'):
      env.pop(name, None)
    if wayland:
      # Wine picks its X11 driver whenever there is an X display to pick.
      env.pop('DISPLAY', None)
    if resolved.wine and resolved.layer == 'custom':
      server = resolved.wineserver
      if server:
        env['WINESERVER'] = server
  if extras.get('overlay'):
    # MangoHud where it is installed, else DXVK's own (not for Direct3D 12).
    env.update({'MANGOHUD': '1'} if shutil.which('mangohud') else {'DXVK_HUD': 'fps,frametimes,gpuload'})
  env.update(settings_env)
  return env


def command(resolved, args):
  """The command that runs these Windows arguments under the layer."""
  if resolved.kind == 'proton':
    return ['umu-run', *args]
  return [resolved.wine, *args]
