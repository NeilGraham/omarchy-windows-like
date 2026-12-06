"""What a Windows program says about itself: the version resource of a PE
file (name, publisher, version), its architecture, and its hash."""
import hashlib
import struct
from pathlib import Path

MACHINES = {0x14c: 'x86', 0x8664: 'x64', 0xaa64: 'arm64', 0x1c0: 'arm', 0x1c4: 'arm'}
RT_VERSION = 16
# Enough for any resource directory and version block; icons can be far larger
# but are never read here.
MOST = 32 * 1024 * 1024


def sha256(path):
  digest = hashlib.sha256()
  with open(path, 'rb') as f:
    for block in iter(lambda: f.read(1 << 20), b''):
      digest.update(block)
  return digest.hexdigest()


def _headers(f):
  """(machine, [(virtual address, virtual size, file offset, file size)],
  resource rva) of a PE file, or None when it isn't one."""
  head = f.read(4096)
  if len(head) < 64 or head[:2] != b'MZ':
    return None
  pe = struct.unpack_from('<I', head, 0x3c)[0]
  f.seek(pe)
  head = f.read(4096)
  if head[:4] != b'PE\0\0' or len(head) < 24:
    return None
  machine, count = struct.unpack_from('<HH', head, 4)
  optional_size = struct.unpack_from('<H', head, 20)[0]
  optional = 24
  magic = struct.unpack_from('<H', head, optional)[0] if optional_size >= 2 else 0
  directories = optional + (112 if magic == 0x20b else 96)
  resource = 0
  if optional_size >= directories - optional + 24:
    resource = struct.unpack_from('<I', head, directories + 2 * 8)[0]
  table = optional + optional_size
  need = table + count * 40
  if need > len(head):
    f.seek(pe)
    head = f.read(need)
  sections = []
  for i in range(count):
    at = table + i * 40
    if at + 40 > len(head):
      break
    vsize, vaddr, rsize, raw = struct.unpack_from('<4I', head, at + 8)
    sections.append((vaddr, max(vsize, rsize), raw, rsize))
  return machine, sections, resource


def program_kind(path):
  """{format, arch, console}: format is 'pe', or 'ne' (16-bit Windows) or 'dos'
  for programs from before it, or '' for a file that is no program."""
  out = {'format': '', 'arch': '', 'console': False}
  try:
    with open(path, 'rb') as f:
      head = f.read(64)
      if len(head) < 2 or head[:2] != b'MZ':
        return out
      out['format'] = 'dos'
      if len(head) < 64:
        return out
      f.seek(struct.unpack_from('<I', head, 0x3c)[0])
      new = f.read(96)
  except (OSError, struct.error):
    return out
  if new[:2] == b'NE':
    out['format'] = 'ne'
  elif new[:4] == b'PE\0\0' and len(new) >= 96:
    out.update(format='pe', arch=MACHINES.get(struct.unpack_from('<H', new, 4)[0], ''),
               console=struct.unpack_from('<H', new, 24 + 68)[0] == 3)
  return out


def _version_block(f, sections, resource):
  """The bytes of the first version resource."""
  home = next((s for s in sections if s[0] <= resource < s[0] + s[1]), None)
  if not home:
    return b''
  f.seek(home[2])
  data = f.read(min(home[3], MOST))
  base = resource - home[0]

  def entries(at):
    if at + 16 > len(data):
      return []
    named, by_id = struct.unpack_from('<HH', data, at + 12)
    return [struct.unpack_from('<II', data, at + 16 + i * 8) for i in range(named + by_id)
            if at + 24 + i * 8 <= len(data)]

  for kind, offset in entries(base):
    if kind != RT_VERSION or not offset & 0x80000000:
      continue
    # Type, then name, then language; the first of each will do.
    for _ in range(2):
      below = entries(base + (offset & 0x7fffffff))
      if not below:
        return b''
      offset = below[0][1]
      if not offset & 0x80000000:
        break
    if offset & 0x80000000:
      return b''
    if base + offset + 8 > len(data):
      return b''
    rva, size = struct.unpack_from('<II', data, base + offset)
    start = rva - home[0]
    return data[start:start + size] if 0 <= start < len(data) else b''
  return b''


def _strings(block):
  """Every name and value in a version block's string tables."""
  found = {}

  def walk(at, end, depth):
    while at + 6 <= end:
      length, value_length, kind = struct.unpack_from('<HHH', block, at)
      if length < 6 or at + length > end:
        return
      key_end = at + 6
      while key_end + 1 < at + length and block[key_end:key_end + 2] != b'\0\0':
        key_end += 2
      key = block[at + 6:key_end].decode('utf-16-le', 'replace')
      value = (key_end + 2 + 3) & ~3
      if depth >= 2 and kind == 1 and value_length:
        text = block[value:at + length].decode('utf-16-le', 'replace')
        found.setdefault(key, text.split('\0')[0].strip())
      elif depth == 0:
        # The root holds a fixed-size binary value before its children.
        walk((value + value_length + 3) & ~3, at + length, 1)
      elif key in ('StringFileInfo',) or depth >= 1 and key != 'VarFileInfo':
        walk(value, at + length, depth + 1)
      at = (at + length + 3) & ~3

  walk(0, len(block), 0)
  return found


def info(path, with_hash=True):
  """{name, publisher, version, description, arch, sha256}; what the file
  doesn't say stays empty, and the name falls back to the file's."""
  path = Path(path)
  out = {'name': path.stem, 'publisher': '', 'version': '', 'description': '', 'arch': '',
         'sha256': sha256(path) if with_hash else ''}
  try:
    with open(path, 'rb') as f:
      headers = _headers(f)
      if not headers:
        return out
      machine, sections, resource = headers
      out['arch'] = MACHINES.get(machine, '')
      strings = _strings(_version_block(f, sections, resource)) if resource else {}
  except (OSError, struct.error):
    return out
  out['name'] = strings.get('ProductName') or strings.get('FileDescription') or path.stem
  out['publisher'] = strings.get('CompanyName', '')
  out['version'] = strings.get('ProductVersion') or strings.get('FileVersion') or ''
  out['description'] = strings.get('FileDescription', '')
  return out
