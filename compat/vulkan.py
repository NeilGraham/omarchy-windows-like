"""DirectX through Vulkan under the Wine layers: DXVK (Direct3D 8 to 11) and
VKD3D-Proton (Direct3D 12), the two Proton itself is built with, downloaded
once from their GitHub releases and linked into each Windows system's
system32 and syswow64 in place of Wine's own, with the DLL overrides that
make Wine load them.

Proton brings both and puts them in place itself, so under Proton nothing
here is done. Under plain Wine, Direct3D 8 to 11 would otherwise be drawn
through OpenGL (wined3d) and Direct3D 12 through Wine's vkd3d, which has
neither ray tracing nor most of shader model 6. compatibility.directxVulkan
turns it off; the links go at the next run, and Wine's own are used again."""
import fcntl
import io
import os
import re
import shutil
import tarfile
import time
from contextlib import contextmanager
from pathlib import Path

from . import dxc, pe, releases
from .config import read_json, write_json

COMPONENTS = {
  'dxvk': {'repository': 'doitsujin/dxvk', 'asset': re.compile(r'^dxvk-[\d.]+\.tar\.gz$'),
           'dlls': ('d3d8', 'd3d9', 'd3d10core', 'd3d11', 'dxgi'), 'label': 'DXVK'},
  'vkd3d-proton': {'repository': 'HansKristian-Work/vkd3d-proton', 'asset': re.compile(r'^vkd3d-proton-[\d.]+\.tar\.zst$'),
                   'dlls': ('d3d12', 'd3d12core'), 'label': 'VKD3D-Proton'},
}
# The folders in their archives, by the architecture pe names.
ARCH_FOLDERS = {'x64': ('x64',), 'x86': ('x32', 'x86')}
NAMES = tuple(f'{dll}.dll' for c in COMPONENTS.values() for dll in c['dlls'])
RELEASE = 'release.json'
RETRY_AFTER = 3600
LARGEST = 256 << 20


def folder(cfg):
  """Where the downloads are kept: one copy for every Windows."""
  return Path(cfg.env.get('OWL_VULKAN_DIR') or cfg.data / 'vulkan')


def enabled(cfg):
  return bool(cfg.get('directxVulkan', True))


def installed(cfg, name):
  """What is downloaded of one component, {name, asset, sha256, date}, or
  None when it isn't (all) here."""
  home = folder(cfg) / name
  meta = read_json(home / RELEASE)
  if not isinstance(meta, dict):
    return None
  if not all((home / arch / f'{dll}.dll').is_file() for arch in ARCH_FOLDERS for dll in COMPONENTS[name]['dlls']):
    return None
  return meta


def complete(cfg):
  return all(installed(cfg, name) for name in COMPONENTS)


# ---------- Downloading ----------

def unpack(archive, work, dlls):
  """The DLLs of each architecture out of a release's tar, each checked to be
  a Windows DLL for that architecture."""
  wanted = {}
  for arch, names in ARCH_FOLDERS.items():
    for name in names:
      for dll in dlls:
        wanted[f'{name}/{dll}.dll'] = (arch, dll)
  found = set()
  with tarfile.open(fileobj=archive, mode='r:*') as tar:
    for member in tar:
      parts = member.name.replace('\\', '/').split('/')
      key = '/'.join(parts[-2:]).lower()
      if not member.isfile() or key not in wanted or member.size > LARGEST:
        continue
      arch, dll = wanted[key]
      target = work / arch / f'{dll}.dll'
      target.parent.mkdir(parents=True, exist_ok=True)
      with tar.extractfile(member) as source, open(target, 'wb') as out:
        out.write(source.read())
      if pe.info(target, with_hash=False)['arch'] != arch:
        raise OSError(f'{member.name} is not a {arch} Windows DLL.')
      found.add((arch, dll))
  missing = [f'{arch}/{dll}.dll' for arch in ARCH_FOLDERS for dll in dlls if (arch, dll) not in found]
  if missing:
    raise OSError('The release lacks ' + ', '.join(missing) + '.')


@contextmanager
def _locked(cfg):
  cfg.shared_state.mkdir(parents=True, exist_ok=True)
  with open(cfg.shared_state / 'vulkan.lock', 'w') as f:
    fcntl.flock(f, fcntl.LOCK_EX)
    try:
      yield
    finally:
      fcntl.flock(f, fcntl.LOCK_UN)


def download(cfg, fetcher=releases.fetch, say=lambda text: None):
  """Brings each component to its newest release, unless that is the one
  here already. The links name the files by place, so they lead to the new
  ones at once. Returns {component: release name}."""
  done = {}
  with _locked(cfg):
    for name, component in COMPONENTS.items():
      found = releases.latest(component['repository'], component['asset'], fetcher)
      if not found:
        raise LookupError(f'The latest {component["label"]} release has no Windows build.')
      have = installed(cfg, name)
      if have and have.get('name') == found['name']:
        done[name] = have['name']
        continue
      size = f' ({found["size"] >> 20} MB)' if found.get('size') else ''
      say(f'Downloading {component["label"]} {found["name"]}{size}...')
      body = releases.download(found, fetcher)
      home = folder(cfg) / name
      work, old = home.with_name(name + '.new'), home.with_name(name + '.old')
      shutil.rmtree(work, ignore_errors=True)
      try:
        work.mkdir(parents=True)
        unpack(io.BytesIO(body), work, component['dlls'])
        write_json(work / RELEASE, {'name': found['name'], 'asset': found['asset'], 'sha256': found['sha256'],
                                    'date': int(time.time())})
        shutil.rmtree(old, ignore_errors=True)
        if home.exists():
          home.rename(old)
        work.rename(home)
      finally:
        shutil.rmtree(work, ignore_errors=True)
        shutil.rmtree(old, ignore_errors=True)
      done[name] = found['name']
    _failure_file(cfg).unlink(missing_ok=True)
  return done


def _failure_file(cfg):
  return cfg.shared_state / 'vulkan-failed.json'


def failure(cfg):
  failed = read_json(_failure_file(cfg), {}) or {}
  return failed.get('error', '') if time.time() - failed.get('time', 0) < RETRY_AFTER else ''


# ---------- In each Windows ----------

def source_for(cfg, dll, arch):
  for name, component in COMPONENTS.items():
    if dll in component['dlls']:
      return folder(cfg) / name / arch / f'{dll}.dll'
  return None


def ours(cfg, path):
  """Whether a file in Windows' folders is one of these links: one into the
  downloads, or one left pointing at nothing."""
  path = str(path)
  if os.path.basename(path).lower() not in NAMES or not os.path.islink(path):
    return False
  try:
    target = os.path.join(os.path.dirname(path), os.readlink(path))
  except OSError:
    return False
  home = os.path.realpath(folder(cfg))
  return os.path.realpath(target).startswith(home + os.sep) or not os.path.exists(path)


def _kept(directory, name):
  """Where what a link took the place of is kept, to be put back."""
  return directory / f'.{name}.windows-like-original'


def link(cfg):
  """Links the DLLs into Windows' system folders in place of what is there:
  Wine's placeholders for its own (kept aside: without them Wine finds its
  own DLLs no more), or the copies a Proton left (Proton removes a link
  before it copies its own back). Returns the links made."""
  made = []
  for directory, arch in dxc.targets(cfg):
    names = dxc._names(directory)
    if names is None:
      continue
    for name in NAMES:
      dll = name[:-4]
      source = source_for(cfg, dll, arch)
      if not source or not source.is_file():
        continue
      there = directory / names[name] if name in names else None
      if there and there.name == name and os.path.islink(there) and os.readlink(there) == str(source):
        continue
      try:
        if there and not ours(cfg, there) and not os.path.lexists(_kept(directory, name)):
          os.replace(there, _kept(directory, name))
        elif there and there.name != name:
          there.unlink()
        fresh = directory / f'.{name}.windows-like'
        fresh.unlink(missing_ok=True)
        fresh.symlink_to(source)
        os.replace(fresh, directory / name)
        made.append(str(directory / name))
      except OSError:
        pass
  return made


def withdraw(cfg):
  """Removes the links and puts back what they took the place of."""
  removed = []
  for directory, _ in dxc.targets(cfg):
    for lower, name in (dxc._names(directory) or {}).items():
      if lower in NAMES and ours(cfg, directory / name):
        try:
          (directory / name).unlink()
          kept = _kept(directory, lower)
          if os.path.lexists(kept):
            os.replace(kept, directory / lower)
          removed.append(str(directory / name))
        except OSError:
          pass
  return removed


def linked(cfg):
  found = []
  for directory, _ in dxc.targets(cfg):
    for lower, name in (dxc._names(directory) or {}).items():
      if lower in NAMES and ours(cfg, directory / name) and (directory / name).exists():
        found.append(str(directory / name))
  return sorted(found)


def overrides(cfg, resolved):
  """The WINEDLLOVERRIDES entry that makes Wine load these (native first),
  for a Wine layer when they are on and downloaded; '' otherwise."""
  if resolved.kind != 'wine' or not enabled(cfg) or not complete(cfg):
    return ''
  return ','.join(name[:-4] for name in NAMES) + '=n,b'


def provide(cfg, resolved, progress=None, log=None, say=lambda text: None, fetcher=releases.fetch):
  """Before a launch under a Wine layer: the links in place when the setting
  is on (downloading the first time), gone when it is off. Under Proton
  nothing: it puts its own in place. A failed download is noted and the
  program runs on Wine's own; the next try is RETRY_AFTER on."""
  if resolved.kind != 'wine':
    return False
  if not enabled(cfg):
    withdraw(cfg)
    return False
  if not complete(cfg):
    if failure(cfg):
      return False
    if progress:
      progress.begin('downloading', 'Downloading DXVK and VKD3D-Proton…', 'Once only: about 25 MB.')
    try:
      download(cfg, fetcher, say)
    except (OSError, LookupError, ValueError, tarfile.TarError) as error:
      write_json(_failure_file(cfg), {'time': int(time.time()), 'error': str(error)})
      say(f'DXVK and VKD3D-Proton could not be downloaded ({error}); running on Wine\'s own Direct3D.')
      if log:
        log.write(f'DXVK and VKD3D-Proton: {error}\n'.encode())
      return False
  link(cfg)
  return bool(linked(cfg))


def status(cfg):
  versions = {name: (installed(cfg, name) or {}).get('name', '') for name in COMPONENTS}
  return {'enabled': enabled(cfg), 'versions': versions, 'folder': str(folder(cfg)), 'linked': linked(cfg),
          'error': '' if complete(cfg) else failure(cfg)}
