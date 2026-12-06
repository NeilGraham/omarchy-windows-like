"""Anti-cheat. Easy Anti-Cheat and BattlEye have parts for Linux that a game's
maker can allow; Steam gives them out as two tools, which Proton is pointed
at when they are installed. Nothing here gets around an anti-cheat: a game
whose maker doesn't allow Linux needs real Windows, and that is said."""
import os
import re
from pathlib import Path

from . import layers

RUNTIMES = {
  'Easy Anti-Cheat': ('Proton EasyAntiCheat Runtime', 'PROTON_EAC_RUNTIME', '1826330'),
  'BattlEye': ('Proton BattlEye Runtime', 'PROTON_BATTLEYE_RUNTIME', '1161040'),
}
SIGNS = {'easyanticheat': 'Easy Anti-Cheat', 'easyanticheat_eos': 'Easy Anti-Cheat', 'start_protected_game.exe': 'Easy Anti-Cheat',
         'battleye': 'BattlEye'}
LEVELS = 4
# Known to refuse Linux, whole or online. Such things change, so it is said and
# nothing is stopped.
REFUSES = re.compile(r'(?i)\b(battlefield ?(6|2042)|call of duty.*(black ops (6|7)|warzone|modern warfare ii)|valorant|riot (client|vanguard)|'
                     r'league of legends|fortnite|destiny 2|rainbow ?six siege|apex legends|ea sports fc|faceit)\b')


def runtimes(cfg):
  """{what: folder} for the parts Steam has installed."""
  found = {}
  for library in layers.steam_libraries(cfg):
    for what, (folder, _, _) in RUNTIMES.items():
      path = library / 'steamapps' / 'common' / folder
      if path.is_dir():
        found.setdefault(what, str(path))
  return found


def environment(cfg):
  return {RUNTIMES[what][1]: path for what, path in runtimes(cfg).items()}


def beside(cfg, exe):
  """Which of them a game brings, from what is in its folder and those above
  it (never as far up as a folder every program is in)."""
  shared = {os.path.realpath(p) for p in (cfg.folders['programs'], cfg.programs_x86, cfg.folders['downloads'], cfg.home, '/')}
  here = Path(os.path.realpath(exe)).parent
  for _ in range(LEVELS):
    if str(here) in shared or here.parent == here:
      break
    try:
      names = {n.lower() for n in os.listdir(here)}
    except OSError:
      names = set()
    for sign, what in SIGNS.items():
      if sign in names:
        return what
    here = here.parent
  return ''


def warning(cfg, path, info):
  """What to know before running a file, or ''."""
  named = ' '.join([os.path.splitext(os.path.basename(path))[0].replace('_', ' '), info.get('name', ''), info.get('description', '')])
  if REFUSES.search(named):
    return ('Its anti-cheat is known not to allow Linux, for online play at least. It may install and then refuse to start: '
            'that needs real Windows.')
  what = beside(cfg, path)
  if what and what not in runtimes(cfg):
    return (f'It uses {what}. If its maker allows Linux, Steam\'s "{RUNTIMES[what][0]}" is needed: '
            f'install it with steam://install/{RUNTIMES[what][2]}')
  return ''
