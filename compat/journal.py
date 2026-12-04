"""The record of what Windows programs created: a scan of the folders before
and after each run, the difference kept as a journal of that run and merged
into one record per program, and a mark on each file itself."""
import os
import re
import time
from pathlib import Path

from . import dxc, prefix, registry, vulkan
from .config import USER_DIRS, read_json, write_json

MARK = 'user.windows-like.program'
# The user's own: listed, marked, and never removed by uninstall or undo.
PROTECTED = ('saves',) + USER_DIRS
LABELS = {
  'programs': 'Programs', 'data': 'Program data', 'saves': 'Saves', 'desktop': 'Desktop',
  'documents': 'Documents', 'downloads': 'Downloads', 'music': 'Music', 'pictures': 'Pictures',
  'videos': 'Videos', 'folder': 'Beside the program', 'windows': 'Windows system', 'other': 'Elsewhere',
}
# A deep look through a user folder for new files stops here; a run that
# writes more than this into Documents is beyond a journal anyway.
DEEP_LIMIT = 50000
# Wine's own, of no interest to anyone.
WINE_PUBLISHER = 'The Wine Project'


def slug(text):
  s = re.sub(r'[^a-z0-9]+', '-', str(text).lower()).strip('-')
  return s or 'program'


# ---------- Scanning ----------

def roots(cfg, folder=None):
  """What a run is watched in: (group, path, how). The linked folders in
  full; the user's folders one level deep (plus what is newer than the run,
  see newer_in); the prefix's own files; and the folder a program runs in
  when that is none of these."""
  f = cfg.folders
  found = [('programs', f['programs'], 'full'), ('data', f['data'], 'full'), ('saves', f['saves'], 'full')]
  found += [(key, f[key], 'shallow') for key in USER_DIRS]
  found.append(('windows', cfg.drive_c, 'full'))
  if folder:
    real = os.path.realpath(folder)
    inside_full = any(_within(real, os.path.realpath(p)) for _, p, how in found if how == 'full')
    is_broad = real in ('/', os.path.realpath(cfg.home)) or any(real == os.path.realpath(p) for _, p, _ in found)
    if not inside_full and not is_broad:
      found.append(('folder', Path(real), 'full'))
    elif real == os.path.realpath(cfg.home):
      found.append(('folder', Path(real), 'shallow'))
  return found


def _within(path, root):
  return path == root or path.startswith(root.rstrip('/') + '/')


def scan(path, how='full'):
  """{path: (size, mtime in ns, is a folder, is a link)} for everything
  under a folder, links not followed; only its direct children when shallow."""
  seen = {}
  stack = [os.path.realpath(path)]
  while stack:
    try:
      it = os.scandir(stack.pop())
    except OSError:
      continue
    with it:
      for entry in it:
        try:
          st = entry.stat(follow_symlinks=False)
          is_dir = entry.is_dir(follow_symlinks=False)
        except OSError:
          continue
        seen[entry.path] = (0 if is_dir else st.st_size, st.st_mtime_ns, is_dir, entry.is_symlink())
        if is_dir and how == 'full':
          stack.append(entry.path)
  return seen


def scan_all(cfg, watched):
  return {str(path): scan(path, how) for _, path, how in watched}


def newer_in(path, since_ns, known):
  """Below the first level of a user folder: files written since the run
  began, as (added, changed). A file is taken as new when its folder changed
  too (creating a file touches the folder), and as changed otherwise."""
  added, changed, looked = [], [], 0
  stack = [e for e, v in known.items() if v[2] and not os.path.basename(e).startswith('.')]
  while stack and looked < DEEP_LIMIT:
    folder = stack.pop()
    try:
      folder_changed = os.stat(folder).st_mtime_ns >= since_ns
      it = os.scandir(folder)
    except OSError:
      continue
    with it:
      for entry in it:
        looked += 1
        try:
          if entry.is_dir(follow_symlinks=False):
            if not entry.name.startswith('.'):
              stack.append(entry.path)
              if folder_changed and entry.stat(follow_symlinks=False).st_ctime_ns >= since_ns:
                added.append((entry.path, True))
            continue
          st = entry.stat(follow_symlinks=False)
        except OSError:
          continue
        if st.st_ctime_ns >= since_ns and st.st_mtime_ns >= since_ns:
          (added if folder_changed else changed).append((entry.path, False))
  return added, changed


def difference(before, after):
  """What a run did to one folder: files added, folders added, files changed."""
  files = sorted(p for p, v in after.items() if p not in before and not v[2])
  folders = sorted(p for p, v in after.items() if p not in before and v[2])
  # Not links: Proton lays its own files into the prefix as links, afresh
  # with every run.
  changed = sorted(p for p, v in after.items() if p in before and not v[2] and not v[3] and before[p][:2] != v[:2])
  return files, folders, changed


def run_difference(cfg, watched, before, since_ns):
  """Everything a run added and changed across the watched folders."""
  files, folders, changed = [], [], []
  for _, path, how in watched:
    after = scan(path, how)
    f, d, c = difference(before.get(str(path), {}), after)
    files += f
    folders += d
    changed += c
    if how == 'shallow':
      # New folders at the first level are new all the way down.
      for folder in d:
        for p, v in scan(folder).items():
          (folders if v[2] else files).append(p)
      added, touched = newer_in(path, since_ns, before.get(str(path), {}))
      files += [p for p, is_dir in added if not is_dir]
      folders += [p for p, is_dir in added if is_dir]
      changed += [p for p, _ in touched]
  # Not the temporary folder, and not the cache Proton keeps per program in
  # its stand-in for Steam.
  # Nor the shader compiler's and DXVK's links, put in place beside a run.
  ignored = (os.path.realpath(cfg.folders['temp']), os.path.join(os.path.realpath(cfg.programs_x86), 'Steam', 'appcache'))
  keep = lambda paths: sorted({p for p in paths if not any(_within(p, i) for i in ignored) and not dxc.ours(cfg, p) and not vulkan.ours(cfg, p)})
  return keep(files), keep(folders), keep(changed)


def group_of(cfg, path, folders=()):
  """Which of the watched folders a path is in: (group, that folder)."""
  best = ('other', '')
  candidates = [(key, str(p)) for key, p, _ in roots(cfg)] + [('folder', str(f)) for f in folders]
  real_candidates = [(key, os.path.realpath(p)) for key, p in candidates]
  for key, root in real_candidates:
    if _within(str(path), root) and len(root) > len(best[1]):
      best = (key, root)
  return best


# ---------- Marks ----------

def mark(path, program):
  """Writes the program's id on a file. Filesystems without extended
  attributes (FAT, some network shares) just go without."""
  try:
    os.setxattr(path, MARK, program.encode('utf-8'), follow_symlinks=False)
    return True
  except OSError:
    return False


def read_mark(path):
  try:
    return os.getxattr(path, MARK, follow_symlinks=False).decode('utf-8', 'replace')
  except OSError:
    return ''


# ---------- Records ----------

def record_path(cfg, program):
  return cfg.state / 'installs' / f'{program}.json'


def load(cfg, program):
  return read_json(record_path(cfg, program))


def save(cfg, record):
  write_json(record_path(cfg, record['id']), record)


def records(cfg):
  found = []
  try:
    names = sorted(os.listdir(cfg.state / 'installs'))
  except OSError:
    names = []
  for name in names:
    if name.endswith('.json'):
      record = read_json(cfg.state / 'installs' / name)
      if record and record.get('id'):
        found.append(record)
  return found


def new_record(program, name):
  return {'id': program, 'name': name, 'publisher': '', 'version': '', 'installDir': '', 'uninstallKey': '',
          'exe': '', 'installer': None, 'layer': '', 'layerVersion': '', 'date': int(time.time()),
          'files': [], 'folders': [], 'changed': [], 'registry': [], 'entries': [], 'icons': [], 'inPlace': [],
          'runs': []}


def install_dir(cfg, entry):
  """Where an Uninstall entry says the program is, as a real path."""
  for text in (entry.get('location'), entry.get('icon'), entry.get('uninstall')):
    text = (text or '').strip()
    if not text:
      continue
    if text.startswith('"'):
      text = text[1:].split('"')[0]
    else:
      text = re.split(r',-?\d+$', text)[0]
      m = re.match(r'(?i)^(.*?\.exe)\b', text)
      text = m.group(1) if m else text
    unix = prefix.to_unix(cfg, text)
    if not unix:
      continue
    unix = Path(os.path.realpath(unix))
    folder = unix if entry.get('location') and text == entry['location'].strip().strip('"') else unix.parent
    # Never a folder shared by everything (Program Files itself, system32).
    if folder.is_dir() and _is_programs_own(cfg, folder):
      return str(folder)
  return ''


def _is_programs_own(cfg, folder):
  folder = os.path.realpath(folder)
  shared = [os.path.realpath(p) for p in (cfg.folders['programs'], cfg.programs_x86, cfg.drive_c,
                                           cfg.drive_c / 'windows', cfg.home, '/')]
  return folder not in shared and not _within(folder, os.path.realpath(cfg.drive_c / 'windows'))


def shown_entries(cfg):
  """The Uninstall entries a person would call programs."""
  return [e for e in registry.uninstall_entries(cfg.prefix)
          if e['name'] and not e['system'] and e['publisher'] != WINE_PUBLISHER]


def tagged(cfg, program):
  """An id with its environment's name on it: programs of a separate
  environment are told from the shared Windows' (and each other's) by it,
  in records, marks and commands alike."""
  return f'{program}@{cfg.environment}' if cfg.environment else program


def environment_of(program):
  """The environment an id names; empty for the shared Windows."""
  return program.rsplit('@', 1)[1] if '@' in program else ''


def id_for_entry(cfg, entry, known):
  """The id of the program an Uninstall entry is: its record's when it has
  one, a name of its own otherwise."""
  for record in known:
    if record.get('uninstallKey', '').lower() == entry['path'].lower():
      return record['id']
  base = slug(entry['name'])
  taken = {r['id'] for r in known}
  return tagged(cfg, base if tagged(cfg, base) not in taken else f'{base}-{slug(entry["key"])[:8]}')


def program_for_file(cfg, path, known=None, entries=None):
  """Which program a file being run belongs to: (id, name). An installed
  one when the file is in its folder or among its files; otherwise one named
  after the file and the folder it is in, so a portable program is itself
  wherever it runs from."""
  known = records(cfg) if known is None else known
  real = os.path.realpath(path)
  for record in known:
    home = record.get('installDir')
    if home and _within(real, os.path.realpath(home)) or real in record.get('files', ()) or real == record.get('exe'):
      return record['id'], record.get('name') or record['id']
  for entry in (shown_entries(cfg) if entries is None else entries):
    home = install_dir(cfg, entry)
    if home and _within(real, home):
      return id_for_entry(cfg, entry, known), entry['name']
  from .layers import game_number
  stem = Path(real).stem
  return tagged(cfg, f'{slug(stem)}-{game_number(os.path.dirname(real)) % 0xffff:04x}'), stem


def _name_words(name):
  return [w for w in re.split(r'[^a-z0-9+]+', str(name).lower()) if len(w) >= 3 and not w.isdigit()]


def claim(cfg, program, name, paths, own_folders, others):
  """Of the paths a run saw appear, the ones to put down to this program.
  A path already marked as another program's is theirs. With other programs
  running at the same time it is a best guess: what is in the others'
  folders, or named after them, is left to them."""
  mine = []
  own = [os.path.realpath(f) for f in own_folders if f]
  for path in paths:
    owner = read_mark(path)
    if owner and owner != program:
      continue
    if others and not any(_within(path, f) for f in own):
      theirs = False
      lowered = path.lower()
      for other in others:
        if any(_within(path, os.path.realpath(f)) for f in other.get('folders', ()) if f):
          theirs = True
        elif (any(w in lowered for w in _name_words(other.get('name', '')))
              and not any(w in lowered for w in _name_words(name))):
          theirs = True
      if theirs:
        continue
    mine.append(path)
  return mine


def merge_run(cfg, record, run):
  """Adds a run's journal to the program's record, and marks the files."""
  for key, source in (('files', 'added'), ('folders', 'folders'), ('changed', 'changed'), ('registry', 'registry')):
    have = set(record.get(key, []))
    record[key] = record.get(key, []) + [p for p in run.get(source, []) if p not in have]
  # A file the program made is no longer just one it changed.
  made = set(record['files'])
  record['changed'] = [p for p in record['changed'] if p not in made]
  record.setdefault('runs', []).append(run['id'])
  record['runs'] = record['runs'][-50:]
  for path in run.get('added', []) + run.get('folders', []):
    mark(path, record['id'])
  save(cfg, record)


def write_run(cfg, run):
  write_json(cfg.state / 'runs' / f'{run["id"]}.json', run)


# ---------- What Settings lists ----------

def entries_of(cfg):
  """{program id: [desktop entry id]} from the entries shortcuts.py wrote."""
  found = {}
  try:
    names = sorted(os.listdir(cfg.applications))
  except OSError:
    names = []
  for name in names:
    if not (name.startswith('windows-like-app-') and name.endswith('.desktop')):
      continue
    try:
      text = (cfg.applications / name).read_text(encoding='utf-8', errors='replace')
    except OSError:
      continue
    m = re.search(r'^X-Windows-Like-Program=(.*)$', text, re.M)
    found.setdefault(m.group(1).strip() if m else '', []).append(name)
  return found


def existing_files(record):
  out = []
  for path in record.get('files', []):
    try:
      out.append((path, os.lstat(path).st_size))
    except OSError:
      pass
  return out


def programs(cfg):
  """Installed programs: the registry's Uninstall entries joined with the
  records, and the programs that only have a record (run in place)."""
  known = records(cfg)
  entries = shown_entries(cfg)
  desktop = entries_of(cfg)
  out, seen = [], set()

  def row(program, name, record, entry):
    home = (record or {}).get('installDir') or (install_dir(cfg, entry) if entry else '')
    files = existing_files(record) if record else []
    size = sum(s for p, s in files if not (home and _within(p, home)))
    if home and os.path.isdir(home):
      size += prefix.size_of(home)
    exe = (record or {}).get('exe', '')
    return {
      'id': program, 'name': name,
      'publisher': (entry or {}).get('publisher') or (record or {}).get('publisher', ''),
      'version': (entry or {}).get('version') or (record or {}).get('version', ''),
      'installDir': home, 'size': size,
      'installed': bool(entry) or bool(exe and not (record or {}).get('uninstallKey') and os.path.exists(exe)),
      'entries': desktop.get(program, []),
      'canUninstall': bool(entry and (entry['uninstall'] or entry['quiet'])),
      'files': len(files),
      'environment': cfg.environment,
    }

  for entry in entries:
    program = id_for_entry(cfg, entry, known)
    record = next((r for r in known if r['id'] == program), None)
    seen.add(program)
    out.append(row(program, entry['name'], record, entry))
  for record in known:
    if record['id'] not in seen:
      out.append(row(record['id'], record.get('name') or record['id'], record, None))
  return sorted(out, key=lambda p: p['name'].lower())


def files(cfg, program=None):
  """What is recorded, by folder: {groups, registry}. One program's, or
  everything's (each file then says whose it is)."""
  chosen = [r for r in records(cfg) if program is None or r['id'] == program]
  groups, keys = {}, []
  for record in chosen:
    in_place = record.get('inPlace', [])
    for path, size in existing_files(record):
      key, root = group_of(cfg, path, in_place)
      group = groups.setdefault((key, root), {'key': key, 'label': LABELS[key], 'path': root, 'count': 0,
                                              'size': 0, 'removable': key not in PROTECTED, 'files': []})
      item = {'path': path, 'size': size}
      if program is None:
        item['program'] = record['id']
      group['files'].append(item)
      group['count'] += 1
      group['size'] += size
    keys += [k for k in record.get('registry', []) if k not in keys]
  order = list(LABELS)
  ordered = sorted(groups.values(), key=lambda g: (order.index(g['key']), g['path']))
  return {'groups': ordered, 'registry': keys}


def origin(cfg, path):
  """Whose a file is: from the mark on it (or on the folder it is in, for
  files a program made later), else from the records."""
  real = os.path.realpath(path)
  program = read_mark(real)
  folder = os.path.dirname(real)
  for _ in range(6):
    if program or folder in ('/', ''):
      break
    program = read_mark(folder)
    folder = os.path.dirname(folder)
  known = records(cfg)
  if not program:
    program = next((r['id'] for r in known if real in r.get('files', ()) or real in r.get('folders', ())), '')
  if not program:
    return None
  listed = {p['id']: p for p in programs(cfg)}
  if program in listed:
    return {'program': program, 'name': listed[program]['name'], 'installed': listed[program]['installed']}
  return {'program': program, 'name': program, 'installed': False}


# ---------- Taking things back ----------

def removable(cfg, record, keep_in_place=False):
  """The recorded files and folders that may be removed: never the user's
  own folders (saves, documents), and not what stands beside a program run
  in place when keep_in_place."""
  in_place = record.get('inPlace', [])
  spared = PROTECTED + (('folder',) if keep_in_place else ())

  def ok(path):
    if group_of(cfg, path, in_place)[0] in spared:
      return False
    owner = read_mark(path)
    return not owner or owner == record['id']

  files_ = [p for p in record.get('files', []) if os.path.lexists(p) and ok(p)]
  folders = [p for p in record.get('folders', []) if os.path.isdir(p) and not os.path.islink(p) and ok(p)]
  return files_, folders


def remove_recorded(cfg, record, keep_in_place=False, delete_registry=None):
  """Removes what a record lists and then the record. Folders go only when
  empty. delete_registry(keys) removes registry keys through the layer when
  a wineserver holds the files; without one they are edited directly.
  Returns {files, folders, registry} counts."""
  files_, folders = removable(cfg, record, keep_in_place)
  removed = {'files': 0, 'folders': 0, 'registry': 0}
  for path in files_:
    try:
      os.unlink(path)
      removed['files'] += 1
    except OSError:
      pass
  home = record.get('installDir')
  if home and os.path.isdir(home) and _is_programs_own(cfg, home) and home not in folders:
    folders.append(home)
  for path in sorted(folders, key=len, reverse=True):
    try:
      os.rmdir(path)
      removed['folders'] += 1
    except OSError:
      pass
  keys = list(record.get('registry', []))
  if record.get('uninstallKey') and record['uninstallKey'] not in keys:
    keys.append(record['uninstallKey'])
  if keys:
    if prefix.server_alive(cfg) and delete_registry:
      removed['registry'] = delete_registry(keys)
    elif not prefix.server_alive(cfg):
      for name in ('system.reg', 'user.reg'):
        mine = [registry.split_hive(k)[1] for k in keys if registry.split_hive(k)[0] == name]
        removed['registry'] += registry.delete_keys(cfg.prefix / name, mine)
  for name in record.get('entries', []):
    try:
      (cfg.applications / name).unlink()
    except OSError:
      pass
  for path in record.get('icons', []):
    try:
      os.unlink(path)
    except OSError:
      pass
  try:
    record_path(cfg, record['id']).unlink()
  except OSError:
    pass
  return removed


# Every group that may be removed, whether or not a program has files in it.
REMOVABLE = tuple(k for k in LABELS if k not in PROTECTED + ('folder',)) + ('registry',)


def leftovers(cfg, record):
  """What is still recorded for a program, as a list to tick from: the
  groups files() gives, and the registry keys as a group of their own. The
  user's folders, and what stands beside a program run in place (saves can
  be there), are listed but not removable."""
  groups = files(cfg, record['id'])['groups']
  for group in groups:
    group['removable'] = group['key'] not in PROTECTED + ('folder',)
  keys = [k for k in record.get('registry', [])]
  if record.get('uninstallKey') and record['uninstallKey'] not in keys:
    keys.append(record['uninstallKey'])
  present = {k.lower() for k in registry.all_keys(cfg.prefix)}
  keys = [k for k in keys if k.lower() in present]
  if keys:
    groups.append({'key': 'registry', 'label': 'Registry', 'path': '', 'count': len(keys), 'size': 0,
                   'removable': True, 'files': [{'path': k, 'size': 0} for k in keys]})
  return groups


def forget(cfg, record):
  """Drops a program's record, with the desktop entries and icons made for it."""
  for name in record.get('entries', []):
    try:
      (cfg.applications / name).unlink()
    except OSError:
      pass
  for path in record.get('icons', []):
    try:
      os.unlink(path)
    except OSError:
      pass
  try:
    record_path(cfg, record['id']).unlink()
  except OSError:
    pass


def remove_groups(cfg, record, keys, delete_registry=None):
  """Removes exactly the named groups of a program's leftovers (only ones
  that are removable), and forgets the program once nothing removable is
  left. Returns {files, folders, registry, forgotten}."""
  listed = leftovers(cfg, record)
  chosen = [g for g in listed if g['key'] in keys and g['removable']]
  removed = {'files': 0, 'folders': 0, 'registry': 0, 'forgotten': False}
  gone = set()
  in_place = record.get('inPlace', [])
  for group in chosen:
    if group['key'] == 'registry':
      names = [f['path'] for f in group['files']]
      if prefix.server_alive(cfg):
        removed['registry'] += delete_registry(names) if delete_registry else 0
      else:
        for name in ('system.reg', 'user.reg'):
          mine = [registry.split_hive(k)[1] for k in names if registry.split_hive(k)[0] == name]
          removed['registry'] += registry.delete_keys(cfg.prefix / name, mine)
      if removed['registry']:
        record['registry'], record['uninstallKey'] = [], ''
      continue
    for item in group['files']:
      owner = read_mark(item['path'])
      if owner and owner != record['id']:
        continue
      try:
        os.unlink(item['path'])
        removed['files'] += 1
        gone.add(item['path'])
      except OSError:
        pass
  # The folders the program made in the named groups, once they are empty:
  # also where no file is left to make a group of.
  spared = PROTECTED + ('folder',)
  folders = [p for p in record.get('folders', []) if group_of(cfg, p, in_place)[0] in keys
             and group_of(cfg, p, in_place)[0] not in spared]
  home = record.get('installDir')
  if home and _is_programs_own(cfg, home) and group_of(cfg, home, in_place)[0] in keys and home not in folders:
    folders.append(home)
  for path in sorted(folders, key=len, reverse=True):
    try:
      os.rmdir(path)
      removed['folders'] += 1
      gone.add(path)
    except OSError:
      pass
  record['files'] = [p for p in record.get('files', []) if p not in gone]
  record['folders'] = [p for p in record.get('folders', []) if p not in gone and os.path.isdir(p)]
  if any(g['removable'] for g in leftovers(cfg, record)):
    save(cfg, record)
  else:
    forget(cfg, record)
    removed['forgotten'] = True
  return removed
