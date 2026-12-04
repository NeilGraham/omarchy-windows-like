"""Microsoft's DirectX Shader Compiler for Windows programs: dxcompiler.dll
and dxil.dll from microsoft/DirectXShaderCompiler's GitHub releases,
downloaded once and linked into each Windows system's own system32 (64-bit)
and syswow64 (32-bit).

DirectX 12 programs that compile shaders as they run load these two by name,
and neither Wine nor Proton has them: without them such a program opens its
window and draws nothing in it. Windows looks beside a program before it
looks in system32, so one that brings its own copy keeps using it, and
nothing is put in any program's folder. compatibility.shaderCompiler turns
it off; the links go at the next run."""
import fcntl
import io
import os
import re
import shutil
import time
import zipfile
from contextlib import contextmanager
from pathlib import Path

from . import pe, releases
from .config import read_json, write_json

REPOSITORY = 'microsoft/DirectXShaderCompiler'
NAMES = ('dxcompiler.dll', 'dxil.dll')
# The release's bin folders, named as pe names a DLL's architecture.
ARCHES = ('x64', 'x86', 'arm64')
LICENSES = ('LICENSE-MS.txt', 'LICENSE-LLVM.txt', 'LICENCE-MIT.txt')
# The Windows build (dxc_2026_11_26.zip), not linux_dxc_... or pdb_...
ASSET = re.compile(r'(?i)^dxc_[\d_]+\.zip$')
RELEASE = 'release.json'
# A download that failed is tried again by the first run after this long;
# the runs in between go ahead without it.
RETRY_AFTER = 3600
# Far more than either DLL will ever be: a member larger is no DLL of theirs.
LARGEST = 256 << 20


def folder(cfg):
  """Where the download is kept: one copy for every Windows."""
  return Path(cfg.env.get('OWL_DXC_DIR') or cfg.data / 'dxc')


def enabled(cfg):
  return bool(cfg.get('shaderCompiler', True))


def installed(cfg):
  """What is downloaded, {name, asset, sha256, arches, date}, or None when it
  isn't (all) here."""
  home = folder(cfg)
  meta = read_json(home / RELEASE)
  if not isinstance(meta, dict) or not meta.get('arches'):
    return None
  if not all((home / arch / name).is_file() for arch in meta['arches'] for name in NAMES):
    return None
  return meta


# ---------- Downloading ----------

fetch = releases.fetch


def latest(fetcher=fetch):
  """The newest release's Windows build: {name, asset, url, sha256, size}."""
  found = releases.latest(REPOSITORY, ASSET, fetcher)
  if not found:
    raise LookupError('The latest DirectX Shader Compiler release has no Windows build.')
  return found


def unpack(archive, work):
  """Takes the two DLLs of each architecture (and the licences) out of the
  release's zip, each checked to be a Windows DLL for the architecture its
  folder names. Returns the architectures."""
  arches = []
  work.mkdir(parents=True, exist_ok=True)
  with zipfile.ZipFile(archive) as z:
    # Made on Windows: the names may say bin\x64\dxil.dll.
    members = {m.filename.replace('\\', '/').lower(): m for m in z.infolist() if not m.is_dir()}
    for arch in ARCHES:
      wanted = [members.get(f'bin/{arch}/{name}') for name in NAMES]
      if not all(wanted):
        continue
      (work / arch).mkdir()
      for name, member in zip(NAMES, wanted):
        if member.file_size > LARGEST:
          raise OSError(f'{member.filename} is far larger than a DLL of the shader compiler.')
        target = work / arch / name
        with z.open(member) as source, open(target, 'wb') as out:
          shutil.copyfileobj(source, out)
        if pe.info(target, with_hash=False)['arch'] != arch:
          raise OSError(f'{member.filename} is not a {arch} Windows DLL.')
      arches.append(arch)
    for name in LICENSES:
      member = members.get(name.lower())
      if member and member.file_size < LARGEST:
        with z.open(member) as source, open(work / name, 'wb') as out:
          shutil.copyfileobj(source, out)
  if not {'x64', 'x86'} <= set(arches):
    raise OSError('The release has no 64-bit and 32-bit dxcompiler.dll and dxil.dll.')
  return arches


@contextmanager
def _locked(cfg):
  """One download at a time, whichever Windows asks for it."""
  cfg.shared_state.mkdir(parents=True, exist_ok=True)
  with open(cfg.shared_state / 'dxc.lock', 'w') as f:
    fcntl.flock(f, fcntl.LOCK_EX)
    try:
      yield
    finally:
      fcntl.flock(f, fcntl.LOCK_UN)


def download(cfg, fetcher=fetch, say=lambda text: None):
  """Downloads the newest release, unless it is the one here already, checks
  it against the sha256 GitHub published for it, and keeps its DLLs. The
  links in each Windows name the files by place, so they lead to the new
  ones at once. Returns what is here now."""
  home = folder(cfg)
  with _locked(cfg):
    found = latest(fetcher)
    have = installed(cfg)
    if have and have.get('name') == found['name']:
      return have
    size = f' ({found["size"] >> 20} MB)' if found.get('size') else ''
    say(f'Downloading the DirectX shader compiler {found["name"]}{size}...')
    body = releases.download(found, fetcher)
    work, old = home.with_name(home.name + '.new'), home.with_name(home.name + '.old')
    shutil.rmtree(work, ignore_errors=True)
    try:
      arches = unpack(io.BytesIO(body), work)
      write_json(work / RELEASE, {'name': found['name'], 'asset': found['asset'], 'sha256': found['sha256'],
                                  'arches': arches, 'date': int(time.time())})
      shutil.rmtree(old, ignore_errors=True)
      if home.exists():
        home.rename(old)
      work.rename(home)
    finally:
      shutil.rmtree(work, ignore_errors=True)
      shutil.rmtree(old, ignore_errors=True)
    _failure_file(cfg).unlink(missing_ok=True)
  return installed(cfg)


def _failure_file(cfg):
  return cfg.shared_state / 'dxc-failed.json'


def failure(cfg):
  """Why the last download failed, while it still keeps runs from trying."""
  failed = read_json(_failure_file(cfg), {}) or {}
  return failed.get('error', '') if time.time() - failed.get('time', 0) < RETRY_AFTER else ''


# ---------- In each Windows ----------

def prefix_arch(cfg):
  """What Wine notes the prefix as at the top of system.reg: win64, win32 or
  arm64, or '' before there is one."""
  try:
    with open(cfg.prefix / 'system.reg', encoding='utf-8', errors='replace') as f:
      head = f.read(4096)
  except OSError:
    return ''
  found = re.search(r'^#arch=(\w+)', head, re.M)
  return found.group(1).lower() if found else ''


def targets(cfg):
  """[(one of Windows' system folders, the architecture it holds)]: system32
  is the system's own kind (64-bit, but 32-bit in a 32-bit Windows), and
  syswow64 holds what 32-bit programs load."""
  windows = cfg.drive_c / 'windows'
  arch = prefix_arch(cfg)
  if arch == 'win32':
    return [(windows / 'system32', 'x86')]
  return [(windows / 'system32', 'arm64' if arch == 'arm64' else 'x64'), (windows / 'syswow64', 'x86')]


def _names(directory):
  """{name in lower case: the name as it is}: Windows doesn't mind case, so a
  program's DXCompiler.dll is the same file as dxcompiler.dll."""
  try:
    return {name.lower(): name for name in os.listdir(directory)}
  except OSError:
    return None


def ours(cfg, path):
  """Whether a file in Windows' folders is one of these links: one into the
  download, or one of theirs left pointing at nothing."""
  path = str(path)
  if os.path.basename(path).lower() not in NAMES or not os.path.islink(path):
    return False
  try:
    target = os.path.join(os.path.dirname(path), os.readlink(path))
  except OSError:
    return False
  home = os.path.realpath(folder(cfg))
  return os.path.realpath(target).startswith(home + os.sep) or not os.path.exists(path)


def link(cfg):
  """Links the downloaded DLLs into Windows' system folders where there is
  no file of the name yet: one a program or the user put there stays. Returns
  the links made or changed."""
  home = folder(cfg)
  made = []
  for directory, arch in targets(cfg):
    names = _names(directory)
    if names is None:
      continue
    for name in NAMES:
      source = home / arch / name
      if not source.is_file():
        continue
      there = directory / names[name] if name in names else None
      if there and not ours(cfg, there):
        continue
      if there and there.name == name and os.readlink(there) == str(source):
        continue
      try:
        if there and there.name != name:
          there.unlink()
        # A new link takes the old one's place in one step.
        fresh = directory / f'.{name}.windows-like'
        fresh.unlink(missing_ok=True)
        fresh.symlink_to(source)
        os.replace(fresh, directory / name)
        made.append(str(directory / name))
      except OSError:
        pass
  return made


def withdraw(cfg):
  """Removes the links from this Windows. Returns the ones removed."""
  removed = []
  for directory, _ in targets(cfg):
    for lower, name in (_names(directory) or {}).items():
      if lower in NAMES and ours(cfg, directory / name):
        try:
          (directory / name).unlink()
          removed.append(str(directory / name))
        except OSError:
          pass
  return removed


def linked(cfg):
  """The links this Windows has that lead to the download."""
  found = []
  for directory, _ in targets(cfg):
    for lower, name in (_names(directory) or {}).items():
      path = directory / name
      if lower in NAMES and ours(cfg, path) and path.exists():
        found.append(str(path))
  return sorted(found)


def provide(cfg, progress=None, log=None, say=lambda text: None, fetcher=fetch):
  """Before a launch: the links in this Windows when the setting is on
  (downloading the first time), and gone when it is off. A download that
  fails is noted in the log and the program runs without; the next try is
  RETRY_AFTER on. Returns whether the links are there."""
  if not enabled(cfg):
    withdraw(cfg)
    return False
  if not installed(cfg):
    if failure(cfg):
      return False
    if progress:
      progress.begin('downloading', 'Downloading the DirectX shader compiler…', 'Once only: about 30 MB.')
    try:
      download(cfg, fetcher, say)
    except (OSError, LookupError, ValueError, zipfile.BadZipFile) as error:
      write_json(_failure_file(cfg), {'time': int(time.time()), 'error': str(error)})
      say(f'The DirectX shader compiler could not be downloaded ({error}); running without it.')
      if log:
        log.write(f'DirectX shader compiler: {error}\n'.encode())
      return False
  link(cfg)
  return bool(linked(cfg))


def status(cfg):
  """{enabled, version, folder, linked, error} for this Windows."""
  have = installed(cfg) or {}
  return {'enabled': enabled(cfg), 'version': have.get('name', ''), 'folder': str(folder(cfg)),
          'linked': linked(cfg), 'error': '' if have else failure(cfg)}
