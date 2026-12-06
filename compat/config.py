"""Where everything is: the settings laid over the defaults, and every path
the runner uses, each one overridable (see the package's docstring)."""
import getpass
import json
import os
import re
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
CLI = REPO / 'bin' / 'omarchy-windows-like'

USER_DIRS = ('desktop', 'documents', 'downloads', 'music', 'pictures', 'videos')
# What xdg-user-dirs calls them, and the folder used when it names none.
XDG_NAMES = {'desktop': ('DESKTOP', 'Desktop'), 'documents': ('DOCUMENTS', 'Documents'),
             'downloads': ('DOWNLOAD', 'Downloads'), 'music': ('MUSIC', 'Music'),
             'pictures': ('PICTURES', 'Pictures'), 'videos': ('VIDEOS', 'Videos')}
# Proton's Windows user. Wine's is the login name, linked to the same folder.
PROFILE = 'steamuser'


def merge(base, over):
  """Lays one settings object over another, as jq's * does."""
  if not isinstance(base, dict) or not isinstance(over, dict):
    return over
  out = dict(base)
  for key, value in over.items():
    out[key] = merge(out[key], value) if key in out else value
  return out


def read_json(path, fallback=None):
  try:
    with open(path, encoding='utf-8') as f:
      return json.load(f)
  except (OSError, ValueError):
    return fallback


def write_json(path, value):
  """Replaces the file in one step, so a reader never sees half of it."""
  path = Path(path)
  path.parent.mkdir(parents=True, exist_ok=True)
  tmp = path.with_name(path.name + '.new')
  with open(tmp, 'w', encoding='utf-8') as f:
    json.dump(value, f, indent=2, ensure_ascii=False)
    f.write('\n')
  os.replace(tmp, path)


def xdg_user_dirs(home, env):
  """The folders ~/.config/user-dirs.dirs names, by our keys."""
  found = {}
  config = Path(env.get('XDG_CONFIG_HOME') or home / '.config') / 'user-dirs.dirs'
  try:
    lines = config.read_text(encoding='utf-8').splitlines()
  except OSError:
    lines = []
  for line in lines:
    line = line.strip()
    if not line.startswith('XDG_') or '=' not in line:
      continue
    name, value = line.split('=', 1)
    value = value.strip().strip('"').replace('$HOME', str(home))
    for key, (xdg, _) in XDG_NAMES.items():
      # A folder set to the home itself means "none"; not one to link.
      if name == f'XDG_{xdg}_DIR' and value.startswith('/') and Path(value) != home:
        found[key] = Path(value)
  return found


def valid_name(name):
  """Whether a separate environment may be called this: a folder's name,
  and part of desktop entries' and programs' ids."""
  return bool(re.fullmatch(r'[a-z0-9][a-z0-9-]{0,40}', str(name or '')))


class Config:
  """environment names a separate Windows (a prefix of its own, with its
  own Program Files and AppData inside it); empty is the shared one."""

  def __init__(self, env=None, environment=''):
    self.env = dict(os.environ if env is None else env)
    self.environment = environment or ''
    self.of = ''
    e = self.env
    self.home = Path(e.get('HOME') or Path.home())
    self.settings_file = Path(e.get('OWL_SETTINGS') or self.home / '.config/omarchy-windows-like/settings.json')
    self.defaults_file = Path(e.get('OWL_DEFAULTS') or REPO / 'config/defaults.json')
    self.reload()

  def reload(self):
    e = self.env
    defaults = read_json(self.defaults_file, {}) or {}
    self.settings = merge(defaults, read_json(self.settings_file, {}) or {})
    self.c = dict(self.settings.get('compatibility') or {})
    share = Path(e.get('XDG_DATA_HOME') or self.home / '.local/share')
    # What every environment shares (logs, trusted files, the versions
    # list), and this one's own (records, journals, runs under way, lock).
    self.shared_state = Path(e.get('OWL_STATE_DIR') or Path(e.get('XDG_STATE_HOME') or self.home / '.local/state')
                             / 'omarchy-windows-like') / 'compat'
    self.state = self.shared_state / 'environments' / self.environment if self.environment else self.shared_state
    self.data = Path(e.get('OWL_DATA_DIR') or share / 'omarchy-windows-like')
    self.environments = self.data / 'environments'
    self.prefix = self.path(self.c.get('prefix')) or self.data / 'windows'
    self.snapshots = self.data / 'snapshots'
    self.applications = Path(e.get('OWL_APPLICATIONS_DIR') or share / 'applications')
    self.icons = Path(e.get('OWL_ICONS_DIR') or share / 'icons')
    self.mimeapps = Path(e.get('OWL_MIMEAPPS') or Path(e.get('XDG_CONFIG_HOME') or self.home / '.config') / 'mimeapps.list')
    self.steam = Path(e.get('OWL_STEAM_DIR') or self.home / '.local/share/Steam')
    self.tools = Path(e.get('OWL_TOOLS_DIR') or self.steam / 'compatibilitytools.d')
    self.login = e.get('OWL_COMPAT_LOGIN') or e.get('USER') or getpass.getuser()

    f = self.c.get('folders') or {}
    programs = self.path(f.get('programs')) or self.home / 'Programs'
    data = self.path(f.get('data')) or self.home / '.local/share/windows'
    self.folders = {
      'programs': programs,
      'data': data,
      'saves': self.path(f.get('saves')) or self.home / 'Games/Saves',
      'temp': self.path(f.get('temp')) or self.home / '.cache/windows/temp',
    }
    named = xdg_user_dirs(self.home, e)
    for key in USER_DIRS:
      self.folders[key] = (self.path(e.get('OWL_XDG_' + key.upper())) or self.path(f.get(key))
                           or named.get(key) or self.home / XDG_NAMES[key][1])
    if self.environment:
      self._separate()

  def _separate(self):
    """A separate environment keeps Windows' own folders inside its prefix;
    only the user's folders and the saves are the shared, linked ones. Its
    layer, version and variables are its own."""
    home = self.environments / self.environment
    self.prefix = home / 'windows'
    self.snapshots = home / 'snapshots'
    own = read_json(home / 'environment.json', {}) or {}
    # One game's own copy of the shared Windows (own.py) keeps its folders.
    self.of = str(own.get('of') or '')
    if self.inside:
      appdata = self.profile / 'AppData'
      self.folders.update(programs=self.drive_c / 'Program Files', data=appdata, temp=appdata / 'Local' / 'Temp')
    for key in ('layer', 'version', 'customPath'):
      if own.get(key):
        self.c[key] = own[key]
    self.c['env'] = {**(self.c.get('env') or {}), **(own.get('env') or {})}

  def for_environment(self, name):
    return Config(self.env, name)

  def environment_names(self):
    try:
      return sorted(p.name for p in self.environments.iterdir() if (p / 'environment.json').is_file())
    except OSError:
      return []

  def everywhere(self):
    """The shared Windows and every separate one."""
    return [self.for_environment('')] + [self.for_environment(name) for name in self.environment_names()]

  def path(self, text):
    """A path from the settings: ~ is the home; empty is none."""
    text = str(text or '').strip()
    if not text:
      return None
    if text == '~' or text.startswith('~/'):
      return self.home / text[2:]
    return Path(text)

  def get(self, key, fallback=None):
    value = self.c.get(key, fallback)
    return fallback if value is None else value

  @property
  def inside(self):
    """Whether Program Files, AppData and ProgramData are inside the prefix."""
    return bool(self.environment) and not self.of

  def shown_folders(self):
    """compatibility.showFolders: folders Proton's container is shown besides
    the ones it has anyway."""
    chosen = self.c.get('showFolders') or []
    paths = [self.path(p) for p in (chosen if isinstance(chosen, list) else [chosen])]
    return [p for p in paths if p and p.is_absolute() and p.is_dir()]

  # The parts of the data folder Windows' own folders link to.
  @property
  def roaming(self):
    return self.folders['data'] / ('Roaming' if self.inside else 'roaming')

  @property
  def local(self):
    return self.folders['data'] / ('Local' if self.inside else 'local')

  @property
  def locallow(self):
    return self.folders['data'] / ('LocalLow' if self.inside else 'locallow')

  @property
  def programdata(self):
    return self.drive_c / 'ProgramData' if self.inside else self.folders['data'] / 'programdata'

  @property
  def programs_x86(self):
    return self.drive_c / 'Program Files (x86)' if self.inside else self.folders['programs'] / 'x86'

  @property
  def drive_c(self):
    return self.prefix / 'drive_c'

  @property
  def profile(self):
    return self.drive_c / 'users' / PROFILE

  def links(self):
    """Each of Windows' folders and the real folder it is a link to, in the
    order they have to be made (Temp is inside Local, My Games inside
    Documents)."""
    c, u, f = self.drive_c, self.profile, self.folders
    if self.inside:
      return [(u / name, f[key]) for name, key in (
        ('Desktop', 'desktop'), ('Documents', 'documents'), ('Downloads', 'downloads'), ('Music', 'music'),
        ('Pictures', 'pictures'), ('Videos', 'videos'), ('Saved Games', 'saves'))] + [
        (u / 'Documents' / 'My Games', f['saves'])]
    return [
      (c / 'Program Files', f['programs']),
      (c / 'Program Files (x86)', self.programs_x86),
      (c / 'ProgramData', self.programdata),
      (u / 'Desktop', f['desktop']),
      (u / 'Documents', f['documents']),
      (u / 'Downloads', f['downloads']),
      (u / 'Music', f['music']),
      (u / 'Pictures', f['pictures']),
      (u / 'Videos', f['videos']),
      (u / 'Saved Games', f['saves']),
      (u / 'AppData' / 'Roaming', self.roaming),
      (u / 'AppData' / 'Local', self.local),
      (u / 'AppData' / 'LocalLow', self.locallow),
      (u / 'AppData' / 'Local' / 'Temp', f['temp']),
      (u / 'Documents' / 'My Games', f['saves']),
    ]

  def set_setting(self, dotted, value):
    """Writes one setting to the user's settings file and rereads."""
    settings = read_json(self.settings_file, {}) or {}
    node = settings
    keys = dotted.split('.')
    for key in keys[:-1]:
      if not isinstance(node.get(key), dict):
        node[key] = {}
      node = node[key]
    node[keys[-1]] = value
    write_json(self.settings_file, settings)
    self.reload()

  def program_extras(self, program):
    """compatibility.programs.<id>: {env: {...}, gameId: "umu-..."}, a
    program's own additions on the shared Windows."""
    extras = (self.c.get('programs') or {}).get(program) or {}
    return extras if isinstance(extras, dict) else {}

  def set_program(self, program, **values):
    """Changes a program's own settings; None takes one out."""
    programs = dict(self.c.get('programs') or {})
    mine = {**(programs.get(program) or {}), **values}
    mine = {k: v for k, v in mine.items() if v is not None}
    programs.pop(program, None)
    if mine:
      programs[program] = mine
    self.set_setting('compatibility.programs', programs)

  # ---------- A separate environment's own settings ----------

  def environment_file(self):
    return self.environments / self.environment / 'environment.json'

  def environment_settings(self):
    return read_json(self.environment_file(), {}) or {}

  def set_environment(self, **values):
    own = self.environment_settings()
    own.update(values)
    write_json(self.environment_file(), own)
    self.reload()
