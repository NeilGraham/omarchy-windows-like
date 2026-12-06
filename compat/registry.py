"""Wine's registry files (system.reg, user.reg), read and edited as text.

The wineserver owns them while it runs and writes them when it exits, so
reading is always safe but may be a little behind, and editing is only for
when no wineserver is running on the prefix.
"""
import re
import time
from pathlib import Path

HIVES = (('HKLM', 'system.reg'), ('HKCU', 'user.reg'))
UNINSTALL = (r'Software\Microsoft\Windows\CurrentVersion\Uninstall',
             r'Software\Wow6432Node\Microsoft\Windows\CurrentVersion\Uninstall')

_HEADER = re.compile(r'^\[(.*)\](?: \d+)?\s*$')
_ESCAPE = re.compile(r'\\(x[0-9a-fA-F]{1,4}|.)')


def unescape(text):
  def one(m):
    s = m.group(1)
    if s[0] == 'x':
      return chr(int(s[1:], 16))
    return {'n': '\n', 'r': '\r', 't': '\t', '0': '\0'}.get(s, s)
  return _ESCAPE.sub(one, text)


def escape(text):
  out = []
  for ch in text:
    if ch in '\\"':
      out.append('\\' + ch)
    elif ch == '\n':
      out.append('\\n')
    elif ord(ch) > 126 or ord(ch) < 32:
      out.append('\\x%04x' % ord(ch))
    else:
      out.append(ch)
  return ''.join(out)


def read(path):
  try:
    return Path(path).read_text(encoding='utf-8', errors='surrogateescape')
  except OSError:
    return ''


def header_key(line):
  """The key a line opens, or None when it isn't a [key] line."""
  if not line.startswith('['):
    return None
  m = _HEADER.match(line)
  return unescape(m.group(1)) if m else None


def keys(path):
  """Every key in a registry file."""
  found = set()
  for line in read(path).splitlines():
    key = header_key(line)
    if key is not None:
      found.add(key)
  return found


def all_keys(prefix):
  """Every key of the prefix, each under its hive's name (HKLM, HKCU)."""
  found = set()
  for hive, name in HIVES:
    found.update(hive + '\\' + key for key in keys(Path(prefix) / name))
  return found


def parse_value(raw):
  """A value as text: strings unescaped, dwords as numbers, the rest raw."""
  raw = raw.strip()
  if raw.startswith('"'):
    end = len(raw) - 1 if raw.endswith('"') and len(raw) > 1 else len(raw)
    return unescape(raw[1:end])
  if raw.startswith('dword:'):
    try:
      return int(raw[6:], 16)
    except ValueError:
      return 0
  if raw.startswith('str(2):"'):
    return unescape(raw[8:].rstrip('"'))
  return raw


_VALUE = re.compile(r'^(@|"((?:[^"\\]|\\.)*)")=(.*)$')


def sections(path, under=None):
  """(key, {value name: value}) for each key, or only for the keys below the
  ones in under (compared without case, as Windows does)."""
  wanted = [u.lower() + '\\' for u in under] if under else None
  key, values = None, None
  for line in read(path).splitlines():
    k = header_key(line)
    if k is not None:
      if key is not None:
        yield key, values
      key, values = None, None
      if wanted is None or any((k.lower() + '\\').startswith(w) for w in wanted):
        key, values = k, {}
      continue
    if key is None:
      continue
    m = _VALUE.match(line)
    if m:
      values['' if m.group(1) == '@' else unescape(m.group(2))] = parse_value(m.group(3))
  if key is not None:
    yield key, values


def uninstall_entries(prefix):
  """What Windows' Add or remove programs would list: one dict per key under
  Uninstall, in either hive and either bitness."""
  entries = []
  for hive, name in HIVES:
    for key, values in sections(Path(prefix) / name, UNINSTALL):
      for base in UNINSTALL:
        if key.lower().startswith(base.lower() + '\\') and '\\' not in key[len(base) + 1:]:
          entries.append({
            'key': key[len(base) + 1:],
            'path': hive + '\\' + key,
            'name': str(values.get('DisplayName') or ''),
            'publisher': str(values.get('Publisher') or ''),
            'version': str(values.get('DisplayVersion') or ''),
            'location': str(values.get('InstallLocation') or ''),
            'uninstall': str(values.get('UninstallString') or ''),
            'quiet': str(values.get('QuietUninstallString') or ''),
            'icon': str(values.get('DisplayIcon') or ''),
            'system': values.get('SystemComponent') == 1,
            'msi': values.get('WindowsInstaller') == 1,
          })
  return entries


CLASSES = r'Software\Classes'


def classes(prefix):
  """{class or .ext in lower case: {'': default, 'protocol': bool, 'commands':
  [command lines], 'types': [.ext its program says it opens]}}, both hives;
  the user's win."""
  found = {}
  for _, name in HIVES:
    for key, values in sections(Path(prefix) / name, [CLASSES]):
      parts = key[len(CLASSES) + 1:].split('\\')
      if not parts[0]:
        continue
      # Applications\app.exe is a class by the name of its program.
      size = 2 if parts[0].lower() == 'applications' and len(parts) > 1 else 1
      entry = found.setdefault('\\'.join(parts[:size]).lower(), {'': '', 'protocol': False, 'commands': [], 'types': []})
      rest = [p.lower() for p in parts[size:]]
      if not rest:
        entry[''] = str(values.get('') or entry[''])
        entry['protocol'] = entry['protocol'] or any(v.lower() == 'url protocol' for v in values)
      elif rest[0] == 'shell' and rest[-1] == 'command' and values.get(''):
        entry['commands'].append(str(values['']))
      elif rest == ['supportedtypes']:
        entry['types'] += [v.lower() for v in values if v.startswith('.')]
  return found


def opens(prefix, kind):
  """Whether a program in this Windows opens files of an extension (.txt), or
  links of a scheme (with the colon: nxm:)."""
  known = classes(prefix)
  if kind.endswith(':'):
    entry = known.get(kind[:-1].lower())
    return bool(entry and entry['protocol'] and entry['commands'])
  entry = known.get(kind.lower())
  return bool(entry and (entry['commands'] or known.get(entry[''].lower(), {}).get('commands')))


def opened_by(prefix, exe):
  """(extensions, link schemes) a program, by its file's name, registered."""
  known = classes(prefix)
  name = re.compile(r'(?i)(?:^|[\\/"])' + re.escape(exe) + r'(?:["\s]|$)')
  mine = {c for c, entry in known.items() if any(name.search(line) for line in entry['commands'])}
  extensions = {c for c, entry in known.items() if c.startswith('.') and (c in mine or entry[''].lower() in mine)}
  extensions.update(known.get(f'applications\\{exe.lower()}', {}).get('types', []))
  return sorted(extensions), sorted(c for c in mine if known[c]['protocol'])


def get_value(path, key, name):
  for k, values in sections(path, [key]):
    if k.lower() == key.lower():
      return values.get(name)
  return None


def _format(value):
  if isinstance(value, int):
    return 'dword:%08x' % value
  return '"' + escape(str(value)) + '"'


def set_values(path, key, values):
  """Sets values under a key of a registry file, adding the key when it
  isn't there. Only for when no wineserver runs on the prefix."""
  path = Path(path)
  lines = read(path).splitlines()
  start = None
  for i, line in enumerate(lines):
    k = header_key(line)
    if k is not None and k.lower() == key.lower():
      start = i
      break
  if start is None:
    if lines and lines[-1] != '':
      lines.append('')
    lines.append('[' + escape(key) + '] %d' % int(time.time()))
    lines += ['"%s"=%s' % (escape(n), _format(v)) for n, v in values.items()]
    lines.append('')
  else:
    end = start + 1
    while end < len(lines) and lines[end].strip() != '' and not lines[end].startswith('['):
      end += 1
    left = dict(values)
    for i in range(start + 1, end):
      m = _VALUE.match(lines[i])
      if not m or m.group(1) == '@':
        continue
      for n in list(left):
        if unescape(m.group(2)).lower() == n.lower():
          lines[i] = '"%s"=%s' % (escape(n), _format(left.pop(n)))
    lines[end:end] = ['"%s"=%s' % (escape(n), _format(v)) for n, v in left.items()]
  _write(path, lines)


def delete_keys(path, doomed):
  """Removes keys, and every key below them, from a registry file. Returns
  how many went. Only for when no wineserver runs on the prefix."""
  path = Path(path)
  gone = [d.lower() + '\\' for d in doomed]
  if not gone:
    return 0
  out, skipping, removed = [], False, 0
  for line in read(path).splitlines():
    k = header_key(line)
    if k is not None:
      skipping = any((k.lower() + '\\').startswith(g) for g in gone)
      removed += skipping
    if not skipping:
      out.append(line)
  if removed:
    _write(path, out)
  return removed


def _write(path, lines):
  tmp = path.with_name(path.name + '.new')
  tmp.write_text('\n'.join(lines) + '\n', encoding='utf-8', errors='surrogateescape')
  tmp.replace(path)


def split_hive(full):
  """A key under HKLM or HKCU as (the file that holds it, the key in it)."""
  hive, _, key = full.partition('\\')
  for h, name in HIVES:
    if h == hive.upper():
      return name, key
  return None, key


def topmost(added):
  """Of a set of keys, the ones none of the others contain: a new key's
  subkeys go with it and need no listing of their own."""
  out, last = [], None
  for key in sorted(added, key=str.lower):
    if last is not None and key.lower().startswith(last):
      continue
    out.append(key)
    last = key.lower() + '\\'
  return out
