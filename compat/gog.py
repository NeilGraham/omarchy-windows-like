"""GOG games (and Epic's, for their fixes): what their installers leave beside them (goggame-<id>.info:
the game's id and how GOG Galaxy starts it), used for two things.

Per-game fixes, as Steam gets them. umu-launcher applies the fixes known for
a game (protonfixes) when it is told the game's umu id, which Steam games
have by their app id. A GOG game's id is looked up in umu's database, as
Heroic and Lutris do: the copy a Proton here carries, else
umu.openwinecomponents.org by the game's GOG id (the answers are kept). The
program is run with GAMEID=<umu id> and STORE=gog, which brings umu's fixes
for the GOG release (protonfixes/gamefixes-gog). Proton runs them only when
it is started to wait for the prefix (waitforexitandrun), which the shared
Windows can't do while another program is open: the runner says so. compatibility.gameFixes turns it off; a program's own gameId in
compatibility.programs.<id> wins.

Shortcuts through Galaxy. With GOG Galaxy installed, GOG's installers make
the game's Start Menu shortcut start GalaxyClient.exe /command=runGame, so
the game would run inside Galaxy's process: with Galaxy's settings, under
Galaxy's taskbar button, and without its own fixes. Such a shortcut is
followed to the game's primary play task instead."""
import csv
import json
import os
import re
import time
import urllib.parse
from pathlib import Path

from . import lnk, prefix, releases
from .config import read_json, write_json

INFO = re.compile(r'(?i)^goggame-(\d+)\.info$')
API = 'https://umu.openwinecomponents.org/umu_api.php?codename={id}&store={store}'
# How far up from a program its game's folder may be (bin\x64\game.exe).
LEVELS = 4
# A game umu doesn't know is asked about again after this long; a failed
# question after an hour.
UNKNOWN_FOR = 7 * 86400
FAILED_FOR = 3600


def enabled(cfg):
  return bool(cfg.get('gameFixes', True))


def game_info(path, game_id=None):
  """The goggame-<id>.info nearest above a program (or in a folder), with
  'root' (its folder) added; None when there is none."""
  here = Path(path)
  here = here if here.is_dir() else here.parent
  for _ in range(LEVELS):
    try:
      names = os.listdir(here)
    except OSError:
      names = []
    for name in sorted(names):
      m = INFO.match(name)
      if m and (game_id is None or m.group(1) == str(game_id)):
        info = read_json(here / name)
        if isinstance(info, dict) and info.get('gameId'):
          return {**info, 'root': str(here)}
    if here.parent == here:
      break
    here = here.parent
  return None


# ---------- Shortcuts through Galaxy ----------

def through_galaxy(cfg, link):
  """For a shortcut that starts a game through GOG Galaxy: {target, arguments,
  working_dir} of the game's primary play task (Unix paths; arguments as
  Windows writes them); None for any other shortcut."""
  target = (link.get('target') or '').replace('/', '\\')
  if target.rsplit('\\', 1)[-1].lower() != 'galaxyclient.exe':
    return None
  options = {}
  for arg in lnk.split_arguments(link.get('arguments') or ''):
    m = re.match(r'(?i)^/(\w+)=(.*)$', arg)
    if m:
      options[m.group(1).lower()] = m.group(2).strip('"')
  if options.get('command', '').lower() != 'rungame' or not options.get('path'):
    return None
  folder = prefix.to_unix(cfg, options['path'])
  info = game_info(folder, options.get('gameid')) if folder else None
  if not info:
    return None
  tasks = [t for t in info.get('playTasks') or [] if t.get('type') == 'FileTask' and t.get('path')]
  task = next((t for t in tasks if t.get('isPrimary')), tasks[0] if tasks else None)
  if not task:
    return None
  root = Path(info['root'])
  exe = prefix._descend(root, task['path'].replace('/', '\\').split('\\'))
  if not os.path.isfile(exe):
    return None
  workdir = task.get('workingDir')
  workdir = prefix._descend(root, workdir.replace('/', '\\').split('\\')) if workdir else exe.parent
  return {'target': str(exe), 'arguments': task.get('arguments') or '', 'working_dir': str(workdir)}


# ---------- "Run as administrator" ----------

AS_ADMIN = re.compile(r'("runAsAdmin"\s*:\s*)true\b')


def without_admin(cfg):
  """Turns runAsAdmin off in what GOG leaves beside its games. Galaxy starts
  such a game through its Windows service, and under Wine and Proton a game
  started there was seen to find no display and leave at once. There is no
  administrator to become here, so nothing is lost. Galaxy reads the file
  anew when it starts; a repair can put the flag back, and the next run takes
  it off again. Returns the files changed."""
  changed = []
  if not enabled(cfg):
    return changed
  for root in {os.path.realpath(p) for p in (cfg.folders['programs'], cfg.programs_x86, cfg.drive_c / 'GOG Games')}:
    for pattern in ('*/goggame-*.info', 'GOG Galaxy/Games/*/goggame-*.info'):
      for path in Path(root).glob(pattern):
        try:
          text = path.read_bytes().decode('utf-8')
          new = AS_ADMIN.sub(r'\1false', text)
          if new == text:
            continue
          json.loads(new.lstrip('\ufeff'))  # not while it is being written
          fresh = path.with_name(path.name + '.windows-like')
          fresh.write_bytes(new.encode('utf-8'))
          os.chmod(fresh, path.stat().st_mode)
          os.replace(fresh, path)
          changed.append(str(path))
        except (OSError, ValueError):
          continue
  return changed


# ---------- Per-game fixes ----------

def is_tool(info, exe):
  """Whether GOG lists the program as one of the game's tools (an editor, a
  configurator), which is no game and gets no game's fixes."""
  name = os.path.basename(str(exe)).lower()
  for task in info.get('playTasks') or []:
    if os.path.basename(str(task.get('path', '')).replace('\\', '/')).lower() == name:
      return task.get('category') == 'tool'
  return False


def _cache_file(cfg):
  return cfg.shared_state / 'umu-ids.json'


def databases(cfg):
  """The umu-database.csv files the Protons here carry (protonfixes ships one):
  umu's ids for every store's games, without asking anyone."""
  found = []
  for folder in [cfg.tools, cfg.steam / 'steamapps' / 'common']:
    try:
      found += sorted(folder.glob('*/protonfixes/umu-database.csv'), reverse=True)
    except OSError:
      pass
  return found


def epic_game(cfg, exe):
  """The Epic game a program belongs to, from what the Epic Games Launcher
  notes of each one it installed: {code, title}, or None."""
  real = os.path.realpath(exe)
  try:
    notes = sorted((cfg.programdata / 'Epic' / 'EpicGamesLauncher' / 'Data' / 'Manifests').glob('*.item'))
  except OSError:
    notes = []
  for note in notes:
    item = read_json(note)
    if not isinstance(item, dict) or not item.get('InstallLocation') or not item.get('AppName'):
      continue
    home = prefix.to_unix(cfg, item['InstallLocation'])
    if home and real.startswith(os.path.realpath(home) + os.sep):
      return {'code': str(item['AppName']), 'title': str(item.get('DisplayName') or '')}
  return None


def store_game(cfg, exe):
  """(store, the store's id, title) of the game a program is, or None."""
  info = game_info(exe)
  if info:
    return None if is_tool(info, exe) else ('gog', str(info.get('rootGameId') or info['gameId']), info.get('name', ''))
  game = epic_game(cfg, exe)
  return ('egs', game['code'], game['title']) if game else None


def local_umu(cfg, code, store='gog'):
  """umu's id for a store's game from the database a Proton here carries."""
  for path in databases(cfg):
    try:
      with open(path, newline='', encoding='utf-8') as f:
        for row in csv.reader(f):
          if len(row) > 3 and row[1] == store and row[2] == str(code) and row[3].startswith('umu-'):
            return row[3]
    except OSError:
      continue
  return None


def fixes_for(resolved, umu, store='gog'):
  """Whether the layer's Proton has a fix of its own for this store's game
  (protonfixes/gamefixes-gog/<umu id>.py)."""
  return bool(resolved.path and umu and (Path(resolved.path) / 'protonfixes' / f'gamefixes-{store}' / f'{umu}.py').is_file())


def ask_umu(code, fetcher=releases.fetch, store='gog'):
  """umu's id for a store's game: 'umu-<n>', or '' when umu doesn't know it.
  Raises OSError or ValueError when it can't be asked."""
  _, body = fetcher(API.format(id=urllib.parse.quote(str(code)), store=store), timeout=5)
  answer = json.loads(body or b'[]')
  for item in answer if isinstance(answer, list) else []:
    umu = str(item.get('umu_id') or '')
    if re.fullmatch(r'umu-[\w.-]+', umu):
      return umu
  return ''


def umu_id(cfg, exe, fetcher=releases.fetch, ask=True):
  """The umu id of the GOG or Epic game a program belongs to, from the answers
  kept or (ask) from umu's database; None when it has none or is neither."""
  if not enabled(cfg) or not exe:
    return None
  game = store_game(cfg, exe)
  if not game:
    return None
  store, code, title = game
  key = f'{store}:{code}'
  local = local_umu(cfg, code, store)
  if local:
    return local
  cache = read_json(_cache_file(cfg), {}) or {}
  known = cache.get(key)
  now = time.time()
  if known:
    if known.get('id'):
      return known['id']
    wait = FAILED_FOR if known.get('error') else UNKNOWN_FOR
    if now - known.get('time', 0) < wait:
      return None
  if not ask:
    return None
  try:
    found = ask_umu(code, fetcher, store)
    cache[key] = {'id': found, 'title': title, 'time': int(now)}
  except (OSError, ValueError) as error:
    found = ''
    cache[key] = {'id': '', 'error': str(error)[:200], 'time': int(now)}
  write_json(_cache_file(cfg), cache)
  return found or None


def extras(cfg, extras, exe, fetcher=releases.fetch):
  """A program's extras with its game's umu id (and STORE=gog or egs) added, when
  its own settings name none."""
  extras = dict(extras or {})
  if extras.get('gameId'):
    return extras
  found = umu_id(cfg, exe, fetcher)
  if not found:
    return extras
  extras['gameId'] = found
  extras['env'] = {'STORE': store_game(cfg, exe)[0], **(extras.get('env') or {})}
  return extras
