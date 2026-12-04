"""Windows programs as apps: each shortcut an installer left in the Start
Menu or on the Desktop becomes a desktop entry at the top level of the
applications folder (where Start's Recently installed looks), with the
program's own icon."""
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

from . import gog, journal, layers, lnk, prefix
from .config import CLI

PREFIX = 'windows-like-app-'
GENERIC_ICON = 'application-x-ms-dos-executable'
# Shortcuts nobody wants in Start: uninstallers, manuals, links to websites.
SKIP_NAME = re.compile(r'(?i)\b(uninstall|remove|read ?me|help|manual|documentation|license|licence|changelog|'
                       r'release notes|website|web site|home ?page|on the web|what.?s new|faq)\b')
SKIP_TARGET = re.compile(r'(?i)^(unins.*|uninst.*|uninstall.*)\.exe$')
SIZES = (256, 128, 64, 48, 32, 16)


def shortcut_folders(cfg):
  """Where installers put shortcuts, reached through the prefix so the
  entries survive the real folders being moved."""
  start = Path('Microsoft') / 'Windows' / 'Start Menu'
  return [cfg.drive_c / 'ProgramData' / start, cfg.profile / 'AppData' / 'Roaming' / start,
          cfg.profile / 'Desktop', cfg.drive_c / 'users' / 'Public' / 'Desktop']


def find_shortcuts(cfg):
  """Every shortcut worth an entry: [{path, name, link, target}], one per
  program and arguments (the Start Menu's wins over the Desktop's copy)."""
  found, seen = [], set()
  for folder in shortcut_folders(cfg):
    for base, dirs, names in os.walk(folder, followlinks=True):
      dirs.sort()
      # The Desktop is the user's real one: shortcuts on it, not below it.
      if folder.name == 'Desktop':
        dirs[:] = []
      for name in sorted(names):
        if not name.lower().endswith('.lnk'):
          continue
        path = Path(base) / name
        try:
          link = lnk.read(path)
        except (OSError, ValueError, IndexError):
          continue
        except Exception:  # a damaged shortcut is not worth stopping for
          continue
        target = link['target']
        title = name[:-4]
        if not target.lower().endswith('.exe') or SKIP_NAME.search(title):
          continue
        if SKIP_TARGET.match(target.replace('/', '\\').rsplit('\\', 1)[-1]):
          continue
        # A GOG game's shortcut through Galaxy is the game's (gog.py); the
        # runner follows it there too.
        game = gog.through_galaxy(cfg, link)
        unix = game['target'] if game else prefix.to_unix(cfg, target)
        if not unix or not os.path.isfile(unix):
          continue
        key = (os.path.realpath(unix).lower(), game['arguments'] if game else link['arguments'])
        if key in seen:
          continue
        seen.add(key)
        found.append({'path': str(path), 'name': title, 'link': link, 'target': str(unix)})
  return found


def window_class(cfg, resolved, target):
  """The class Hyprland reports for the program's windows, which is how
  the taskbar pairs them with the entry: Proton names them after the number
  the runner gives each program, Wine after the exe."""
  if resolved.kind == 'proton':
    return f'steam_app_{program_number(cfg, target)}'
  return os.path.basename(target).lower()


def program_number(cfg, target, program=None):
  """The number Proton names the program's windows by: of its own for each
  program (and each environment it is in), or the one its settings give it
  (compatibility.programs.<id>.gameId, when that is umu-<number>)."""
  if program is None:
    program = journal.program_for_file(cfg, target)[0]
  chosen = re.fullmatch(r'umu-(\d+)', str(cfg.program_extras(program).get('gameId', '') or gog.umu_id(cfg, target) or ''))
  if chosen:
    return int(chosen.group(1))
  place = prefix.to_windows(cfg, os.path.realpath(target))
  return layers.game_number(f'{cfg.environment}|{place}' if cfg.environment else place)


def quote_exec(arg):
  """One argument of an Exec line, as the desktop entry specification asks."""
  arg = str(arg).replace('%', '%%')
  if re.fullmatch(r'[A-Za-z0-9_./:@+=-]+', arg):
    return arg
  for ch in ('\\', '"', '`', '$'):
    arg = arg.replace(ch, '\\' + ch)
  return f'"{arg}"'


def entry_text(name, shortcut, icon, wm_class, program, comment='', environment=''):
  lines = ['[Desktop Entry]', 'Type=Application', f'Name={name}']
  if comment:
    lines.append(f'Comment={comment}')
  where = ('--environment', environment) if environment else ()
  lines += [
    'Exec=' + ' '.join(quote_exec(a) for a in (CLI, 'run', '--no-confirm', *where, shortcut)),
    f'Icon={icon}',
    f'StartupWMClass={wm_class}',
    'Terminal=false',
    f'X-Windows-Like-Shortcut={shortcut}',
    f'X-Windows-Like-Program={program}',
    f'X-Windows-Like-Environment={environment}',
  ]
  return '\n'.join(lines) + '\n'


def extract_icon(cfg, source, index, name):
  """Pulls a program's icon out of its .exe (or an .ico) into the icon theme
  folders, one PNG per size it has. Returns the largest one's path, or None
  when icoutils isn't installed or the file has no icon."""
  wrestool, icotool = shutil.which('wrestool'), shutil.which('icotool')
  if not icotool or not os.path.isfile(source):
    return None
  with tempfile.TemporaryDirectory(prefix='owl-icon-') as work:
    work = Path(work)
    if str(source).lower().endswith('.ico'):
      icos = [Path(source)]
    else:
      if not wrestool:
        return None
      subprocess.run([wrestool, '-x', '-t', '14', '-o', str(work), str(source)],
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
      icos = sorted(work.glob('*.ico'), key=lambda p: layers.natural(p.name))
    if not icos:
      return None
    # A positive index counts icons; a negative one names a resource.
    ico = icos[index] if 0 <= index < len(icos) else next(
      (i for i in icos if index < 0 and f'_14_{-index}' in i.name), icos[0])
    out = work / 'png'
    out.mkdir()
    subprocess.run([icotool, '-x', '-o', str(out), str(ico)],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
    best = {}
    for png in out.glob('*.png'):
      m = re.search(r'_(\d+)x(\d+)x(\d+)\.png$', png.name)
      if not m or m.group(1) != m.group(2):
        continue
      size, depth = int(m.group(1)), int(m.group(3))
      if size not in best or depth > best[size][0]:
        best[size] = (depth, png)
    largest = None
    for size in sorted(best, reverse=True):
      if size not in SIZES:
        continue
      target = cfg.icons / 'hicolor' / f'{size}x{size}' / 'apps' / f'{name}.png'
      target.parent.mkdir(parents=True, exist_ok=True)
      shutil.copyfile(best[size][1], target)
      largest = largest or str(target)
    return largest


def environment_of_entry(path):
  """The environment a desktop entry of ours belongs to; empty is the
  shared Windows (and entries written before there were environments)."""
  try:
    text = Path(path).read_text(encoding='utf-8', errors='replace')
  except OSError:
    return ''
  m = re.search(r'^X-Windows-Like-Environment=(.*)$', text, re.M)
  return m.group(1).strip() if m else ''


def remove_entries(cfg):
  """Removes every desktop entry and icon of this environment."""
  for path in sorted(cfg.applications.glob(PREFIX + '*.desktop')):
    if environment_of_entry(path) == cfg.environment:
      path.unlink()
      for icon in icons_of(cfg, path.stem):
        os.unlink(icon)


def icons_of(cfg, name):
  return [str(p) for p in (cfg.icons / 'hicolor').glob(f'*/apps/{name}.png')]


def sync(cfg, resolved):
  """Brings the desktop entries in line with the shortcuts: writes the new
  and changed ones, removes those whose shortcut is gone. Returns
  {written, removed, entries: {entry name: program id}}."""
  result = {'written': [], 'removed': [], 'entries': {}}
  if not cfg.get('shortcuts', True) or not prefix.exists(cfg):
    return result
  cfg.applications.mkdir(parents=True, exist_ok=True)
  known = journal.records(cfg)
  uninstall = journal.shown_entries(cfg)
  wanted = {}
  for shortcut in find_shortcuts(cfg):
    base = PREFIX + journal.slug(shortcut['name']) + (f'--{cfg.environment}' if cfg.environment else '')
    name = base
    if name in wanted:
      name = f'{base}-{layers.game_number(shortcut["target"]) % 0xffff:04x}'
    wanted[name] = shortcut

  for name, shortcut in wanted.items():
    link, target = shortcut['link'], shortcut['target']
    program, _ = journal.program_for_file(cfg, target, known, uninstall)
    icon = None
    have = icons_of(cfg, name)
    if have:
      icon = max(have, key=lambda p: int(re.search(r'/(\d+)x', p).group(1)))
    else:
      source = prefix.to_unix(cfg, link['icon']) if link['icon'] else None
      icon = extract_icon(cfg, str(source) if source and os.path.isfile(source) else target, link['icon_index'], name)
    wm_class = (f'steam_app_{program_number(cfg, target, program)}' if resolved.kind == 'proton'
                else os.path.basename(target).lower())
    text = entry_text(shortcut['name'], shortcut['path'], icon or GENERIC_ICON, wm_class, program, link['name'],
                      cfg.environment)
    path = cfg.applications / f'{name}.desktop'
    try:
      same = path.read_text(encoding='utf-8') == text
    except OSError:
      same = False
    if not same:
      path.write_text(text, encoding='utf-8')
      result['written'].append(path.name)
    result['entries'][path.name] = program

  for path in sorted(cfg.applications.glob(PREFIX + '*.desktop')):
    if path.stem in wanted or environment_of_entry(path) != cfg.environment:
      continue
    path.unlink()
    for icon in icons_of(cfg, path.stem):
      os.unlink(icon)
    result['removed'].append(path.name)

  # Each record knows its entries and icons, so undo can take them along.
  for record in known:
    mine = sorted(n for n, p in result['entries'].items() if p == record['id'])
    icons = sorted(i for n in mine for i in icons_of(cfg, n[:-8]))
    if mine != record.get('entries') or icons != record.get('icons'):
      record['entries'], record['icons'] = mine, icons
      journal.save(cfg, record)
  return result
