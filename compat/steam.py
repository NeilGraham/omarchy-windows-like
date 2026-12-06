"""Steam's games. One started by its .exe from here would be without Steam's
DRM, fixes, controllers and the Windows Steam keeps for it, so it is handed to
Steam. Not everything in a game's folder is the game: mod tools, a decomp or a
recomp unpacked there are to run where they are. So the first time a file is
opened it is asked, and the answer kept (steam.json)."""
import os
import re
import shutil
import subprocess

from . import layers
from .config import read_json, write_json


def game_of(cfg, path):
  """The Steam game whose folder a file is in: {id, name}, or None."""
  real = os.path.realpath(path)
  for library in layers.steam_libraries(cfg):
    common = os.path.realpath(library / 'steamapps' / 'common') + os.sep
    if not real.startswith(common):
      continue
    folder = real[len(common):].split(os.sep)[0]
    for manifest in sorted((library / 'steamapps').glob('appmanifest_*.acf')):
      try:
        text = manifest.read_text(encoding='utf-8', errors='replace')
      except OSError:
        continue
      values = dict(re.findall(r'^\t"(\w+)"\s+"([^"]*)"', text, re.M))
      if values.get('installdir', '').lower() == folder.lower() and values.get('appid', '').isdigit():
        return {'id': values['appid'], 'name': values.get('name') or folder}
  return None


def _file(cfg):
  return cfg.shared_state / 'steam.json'


def chosen(cfg, path):
  """'steam' or 'here', as answered before; '' when not."""
  answer = (read_json(_file(cfg), {}) or {}).get(os.path.realpath(path), '')
  return answer if answer in ('steam', 'here') else ''


def remember(cfg, path, answer):
  write_json(_file(cfg), {**(read_json(_file(cfg), {}) or {}), os.path.realpath(path): answer})


def installed(cfg):
  return shutil.which('steam', path=cfg.env.get('PATH'))


def start(cfg, game):
  subprocess.Popen([installed(cfg), f'steam://rungameid/{game["id"]}'], env=cfg.env, stdin=subprocess.DEVNULL,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
