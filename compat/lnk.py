"""Windows shortcuts (.lnk, the Shell Link format): where one points, with
which arguments, in which folder, and where its icon is."""
import struct
from pathlib import Path

HAS_ID_LIST, HAS_LINK_INFO, HAS_NAME, HAS_RELATIVE_PATH = 0x1, 0x2, 0x4, 0x8
HAS_WORKING_DIR, HAS_ARGUMENTS, HAS_ICON_LOCATION, IS_UNICODE = 0x10, 0x20, 0x40, 0x80
CLSID = bytes.fromhex('0114020000000000c000000000000046')
ENVIRONMENT_BLOCK, ICON_ENVIRONMENT_BLOCK = 0xA0000001, 0xA0000007


class NotAShortcut(ValueError):
  pass


def _cstring(data, at, encoding='cp1252'):
  if encoding == 'utf-16-le':
    end = at
    while end + 1 < len(data) and data[end:end + 2] != b'\0\0':
      end += 2
    return data[at:end].decode('utf-16-le', 'replace')
  end = data.find(b'\0', at)
  return data[at:end if end >= 0 else len(data)].decode(encoding, 'replace')


def _id_list_path(data):
  """The path an item ID list spells out: a drive, then a folder or file per
  item. Used only when the shortcut carries its target no other way."""
  parts, at = [], 0
  while at + 2 <= len(data):
    size = struct.unpack_from('<H', data, at)[0]
    if size < 3:
      break
    item = data[at:at + size]
    kind = item[2]
    if kind & 0x70 == 0x20:
      parts = [_cstring(item, 3).rstrip('\\')]
    elif kind & 0x70 == 0x30 and len(item) > 14:
      name = _cstring(item, 14, 'utf-16-le' if kind & 0x04 else 'cp1252')
      # The long name, when the item has the extension that carries it.
      ext = item.find(b'\x04\x00\xef\xbe')
      if ext >= 4:
        version = struct.unpack_from('<H', item, ext - 2)[0]
        offset = ext - 4 + {True: 46, False: 42}[version >= 9] if version >= 8 else ext - 4 + (38 if version >= 7 else 20)
        long_name = _cstring(item, offset, 'utf-16-le') if offset < len(item) else ''
        name = long_name or name
      if name:
        parts.append(name)
    at += size
  return '\\'.join(parts) if parts and parts[0][1:2] == ':' else ''


def parse(data):
  """A shortcut's fields: target, arguments, working_dir, icon, icon_index,
  name (its description), relative_path."""
  if len(data) < 76 or struct.unpack_from('<I', data, 0)[0] != 0x4C or data[4:20] != CLSID:
    raise NotAShortcut('not a Windows shortcut')
  flags = struct.unpack_from('<I', data, 20)[0]
  out = {'target': '', 'arguments': '', 'working_dir': '', 'icon': '', 'name': '', 'relative_path': '',
         'icon_index': struct.unpack_from('<i', data, 56)[0]}
  at = 76
  from_ids = ''
  if flags & HAS_ID_LIST:
    size = struct.unpack_from('<H', data, at)[0]
    from_ids = _id_list_path(data[at + 2:at + 2 + size])
    at += 2 + size
  if flags & HAS_LINK_INFO:
    size, header, info_flags, _, base, _, suffix = struct.unpack_from('<7I', data, at)
    info = data[at:at + size]
    if info_flags & 0x1:
      if header >= 0x24:
        base_w, suffix_w = struct.unpack_from('<2I', info, 28)
        out['target'] = _cstring(info, base_w, 'utf-16-le') + _cstring(info, suffix_w, 'utf-16-le')
      else:
        out['target'] = _cstring(info, base) + (_cstring(info, suffix) if suffix else '')
    at += size
  for flag, field in ((HAS_NAME, 'name'), (HAS_RELATIVE_PATH, 'relative_path'), (HAS_WORKING_DIR, 'working_dir'),
                      (HAS_ARGUMENTS, 'arguments'), (HAS_ICON_LOCATION, 'icon')):
    if not flags & flag:
      continue
    count = struct.unpack_from('<H', data, at)[0]
    at += 2
    if flags & IS_UNICODE:
      text = data[at:at + count * 2].decode('utf-16-le', 'replace')
      at += count * 2
    else:
      text = data[at:at + count].decode('cp1252', 'replace')
      at += count
    # Some writers count a closing NUL in.
    out[field] = text.split('\0')[0]
  # Extra blocks: a target or icon written with %variables% in it.
  while at + 8 <= len(data):
    size, signature = struct.unpack_from('<2I', data, at)
    if size < 4:
      break
    if signature in (ENVIRONMENT_BLOCK, ICON_ENVIRONMENT_BLOCK) and size >= 0x314:
      text = _cstring(data, at + 8 + 260, 'utf-16-le') or _cstring(data, at + 8)
      field = 'target' if signature == ENVIRONMENT_BLOCK else 'icon'
      if text and not out[field]:
        out[field] = text
    at += size
  if not out['target']:
    out['target'] = from_ids
  return out


def read(path):
  path = Path(path)
  try:
    link = parse(path.read_bytes())
  except (struct.error, IndexError):
    raise NotAShortcut('a damaged Windows shortcut')
  link['path'] = str(path)
  return link


def split_arguments(text):
  """A Windows command line as its arguments: spaces separate, double quotes
  group, and a backslash only escapes a quote."""
  args, current, quoted, started = [], '', False, False
  i = 0
  while i < len(text):
    ch = text[i]
    if ch == '\\':
      run = 0
      while i < len(text) and text[i] == '\\':
        run += 1
        i += 1
      if i < len(text) and text[i] == '"':
        current += '\\' * (run // 2)
        if run % 2:
          current += '"'
          i += 1
      else:
        current += '\\' * run
      started = True
      continue
    if ch == '"':
      quoted = not quoted
      started = True
    elif ch in ' \t' and not quoted:
      if started:
        args.append(current)
      current, started = '', False
    else:
      current += ch
      started = True
    i += 1
  if started:
    args.append(current)
  return args
