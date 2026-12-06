"""The versions of each layer: what is on the machine, what could be
downloaded (Proton-GE and UMU-Proton from their GitHub releases), and
downloading and removing them."""
import fcntl
import hashlib
import json
import os
import shutil
import sys
import tarfile
import time
import urllib.request
from pathlib import Path

from . import layers, prefix
from .config import read_json, write_json

REPOSITORIES = {'proton-ge': 'GloriousEggroll/proton-ge-custom', 'proton': 'Open-Wine-Components/umu-proton'}
AGENT = {'User-Agent': 'omarchy-windows-like', 'Accept': 'application/vnd.github+json'}
# GitHub allows 60 questions an hour to someone who isn't signed in.
CACHE_FOR = 6 * 3600
LISTED = 12
# A release that couldn't be asked for or downloaded keeps runs from trying
# again for this long.
RETRY_AFTER = 3600


def fetch(url, timeout=15):
  with urllib.request.urlopen(urllib.request.Request(url, headers=AGENT), timeout=timeout) as response:
    return response.read()


def remote(cfg, refresh=False, fetcher=fetch):
  """Releases that could be downloaded: {layer: [{name, url, sum, size}]}.
  Kept for a few hours; what was last known is used when GitHub can't be
  reached."""
  cache_file = cfg.shared_state / 'versions.json'
  cache = read_json(cache_file, {}) or {}
  if not refresh and time.time() - cache.get('fetched', 0) < CACHE_FOR:
    return cache.get('releases', {})
  releases = {}
  try:
    for layer, repository in REPOSITORIES.items():
      listed = json.loads(fetcher(f'https://api.github.com/repos/{repository}/releases?per_page={LISTED}'))
      found = []
      for release in listed:
        assets = {a['name']: a for a in release.get('assets', [])}
        # A release can carry a build per kind of machine; the plainest
        # name that suits this one.
        tarballs = sorted((n for n in assets if n.endswith(('.tar.gz', '.tar.xz', '.tar.zst'))
                           and n.startswith(release['tag_name']) and layers.for_this_machine(n)), key=len)
        tarball = assets[tarballs[0]] if tarballs else None
        if not tarball or release.get('prerelease') or not release['tag_name'].startswith(layers.FAMILIES[layer]):
          continue
        stem = tarball['name'].split('.tar.')[0]
        checksum = assets.get(stem + '.sha512sum')
        found.append({'name': release['tag_name'], 'folder': stem, 'url': tarball['browser_download_url'],
                      'sum': checksum['browser_download_url'] if checksum else '', 'size': tarball.get('size', 0)})
      releases[layer] = found
  except (OSError, ValueError, KeyError, TypeError):
    return cache.get('releases', {})
  write_json(cache_file, {'fetched': int(time.time()), 'releases': releases})
  return releases


def listing(cfg, system=None, online=True, refresh=False, fetcher=fetch):
  """Every version of every layer: [{name, layer, kind, path, size, source,
  installed, current}], installed ones first within a layer, newest first."""
  current = layers.resolve(cfg, system=system)
  out = []

  def add(name, layer, kind, path, source, installed, size=None, removable=False):
    out.append({'name': name, 'layer': layer, 'kind': kind, 'path': str(path or ''),
                'size': prefix.size_of(path) if installed and size is None else (size or 0), 'source': source,
                'installed': installed, 'removable': removable,
                'current': bool(installed and current.path and os.path.realpath(current.path) == os.path.realpath(path))})

  available = remote(cfg, refresh, fetcher) if online else {}
  kept = in_use(cfg, system)
  for layer, family in layers.FAMILIES.items():
    have = layers.tools_named(cfg, family)
    for path in have:
      add(path.name, layer, 'proton', path, 'umu' if layer == 'proton' else 'github', True,
          removable=os.path.realpath(path) not in kept)
    for release in available.get(layer, []):
      if not any(layers.same_version(p.name, release['name']) for p in have):
        add(release['name'], layer, 'proton', '', 'github', False, release.get('size', 0))
  for path in layers.steam_protons(cfg):
    add(path.name, 'proton-steam', 'proton', path, 'steam', True)
  system = system or layers.System()
  wine = system.which('wine')
  if wine:
    layer = 'wine-staging' if system.has_package('wine-staging') else 'wine'
    add(system.wine_version(wine) or 'wine', layer, 'wine', wine, 'pacman', True, size=0)
  if current.layer == 'custom' and current.path and not current.reason:
    add(current.name, 'custom', current.kind, current.path, 'custom', True)
  return out


def newer(cfg, layer, fetcher=None):
  """A release of the layer newer than any here, or None. GitHub is asked
  every few hours; when it can't be, not again for RETRY_AFTER."""
  have = layers.tools_named(cfg, layers.FAMILIES[layer])
  failed = read_json(_failure_file(cfg), {}) or {}
  if not have or time.time() - failed.get('time', 0) < RETRY_AFTER:
    return None
  releases = remote(cfg, fetcher=fetcher or (lambda url: fetch(url, timeout=5)))
  if time.time() - (read_json(cfg.shared_state / 'versions.json', {}) or {}).get('fetched', 0) >= CACHE_FOR:
    update_failed(cfg, "GitHub couldn't be asked for new releases.")
    return None
  listed = [r for r in releases.get(layer, []) if r['sum']]
  best = max(listed, key=lambda r: layers.natural(r['folder']), default=None)
  if not best or any(layers.same_version(p.name, best['folder']) for p in have):
    return None
  return best if layers.natural(best['folder']) > layers.natural(have[0].name) else None


def _failure_file(cfg):
  return cfg.shared_state / 'update-failed.json'


def update_failed(cfg, why):
  write_json(_failure_file(cfg), {'time': int(time.time()), 'error': str(why)})


def checksum_ok(path, sums_text):
  """Whether a file's sha512 is the one its .sha512sum names."""
  digest = hashlib.sha512()
  with open(path, 'rb') as f:
    for block in iter(lambda: f.read(1 << 20), b''):
      digest.update(block)
  wanted = sums_text.split()[0].lower() if sums_text.split() else ''
  return bool(wanted) and digest.hexdigest() == wanted


def download(cfg, name, fetcher=fetch, say=lambda text: print(text, file=sys.stderr, flush=True)):
  """Downloads a release into the folder umu and Steam look in, checks it
  against its published sha512, and unpacks it. Returns the folder. One at a
  time, whichever Windows asks."""
  cfg.shared_state.mkdir(parents=True, exist_ok=True)
  with open(cfg.shared_state / 'versions.lock', 'w') as f:
    fcntl.flock(f, fcntl.LOCK_EX)
    return _download(cfg, name, fetcher, say)


def _download(cfg, name, fetcher, say):
  releases = remote(cfg, fetcher=fetcher)
  found = None
  for attempt in (False, True):
    for layer, family in layers.FAMILIES.items():
      listed = releases.get(layer, [])
      if name in (family, 'latest-' + layer) and listed:
        found = listed[0]
      found = found or next((r for r in listed if name in (r['name'], r['folder'])), None)
    if found or attempt:
      break
    releases = remote(cfg, refresh=True, fetcher=fetcher)
  if not found:
    # GitHub answers only so many questions an hour. Asked for "the latest" of
    # a family with no list to look in, the newest one already here will do.
    for layer, family in layers.FAMILIES.items():
      if name in (family, 'latest-' + layer) and not releases.get(layer):
        have = layers.tools_named(cfg, family)
        if have:
          say(f"GitHub couldn't be asked for the latest {family}; {have[0].name} is here already.")
          return have[0]
        raise LookupError(f"GitHub couldn't be asked which {family} is the latest. Try again in a while.")
    raise LookupError(f'There is no version called {name} to download.')
  target = cfg.tools / found['folder']
  if layers.is_proton(target):
    say(f'{found["folder"]} is already here.')
    return target
  if not found['sum']:
    raise LookupError(f'{name} was published without a checksum; not downloading it.')
  work = cfg.tools / '.windows-like-download'
  shutil.rmtree(work, ignore_errors=True)
  work.mkdir(parents=True)
  try:
    archive = work / found['url'].rsplit('/', 1)[-1]
    say(f'Downloading {found["name"]}...')
    request = urllib.request.Request(found['url'], headers={'User-Agent': AGENT['User-Agent']})
    with urllib.request.urlopen(request, timeout=60) as response, open(archive, 'wb') as f:
      total = int(response.headers.get('Content-Length') or 0)
      done, told = 0, -1
      for block in iter(lambda: response.read(1 << 20), b''):
        f.write(block)
        done += len(block)
        tenth = done * 10 // total if total else -1
        if tenth != told:
          told = tenth
          say(f'  {done >> 20} MB' + (f' of {total >> 20} MB' if total else ''))
    say('Checking it...')
    if not checksum_ok(archive, fetcher(found['sum']).decode('utf-8', 'replace')):
      raise OSError(f'{archive.name} does not match its checksum; the download was thrown away.')
    say('Unpacking...')
    unpacked = work / 'unpacked'
    with tarfile.open(archive) as tar:
      tar.extractall(unpacked, filter='tar')
    tops = [p for p in unpacked.iterdir()]
    top = tops[0] if len(tops) == 1 and tops[0].is_dir() else unpacked
    if not layers.is_proton(top):
      raise OSError(f'{archive.name} is not a Proton build.')
    target = cfg.tools / (top.name if top is not unpacked else found['folder'])
    shutil.rmtree(target, ignore_errors=True)
    top.rename(target)
  finally:
    shutil.rmtree(work, ignore_errors=True)
  say(f'{target.name} is ready.')
  return target


def in_use(cfg, system=None):
  """{folder: why it has to stay} for each Proton that programs run on now, in
  any Windows, or that the settings of one name."""
  kept = {}
  for each in cfg.everywhere():
    resolved = layers.resolve(each, system=system)
    path = os.path.realpath(resolved.path) if resolved.kind == 'proton' and resolved.path else ''
    if path and not layers.follows_latest(each, resolved.layer):
      kept.setdefault(path, f'is the version {each.environment} uses; choose another for it first.' if each.environment
                      else 'is the version in use; choose another first.')
    if prefix.server_alive(each):
      live = prefix.live_build(each)
      running = live.root if live else path
      if running:
        kept[running] = 'is running Windows programs now; close them first.'
  return kept


def remove(cfg, name, system=None):
  """Removes a downloaded version. Only ones in the downloads folder: Steam's
  and the system's Wine are theirs to remove."""
  target = cfg.tools / name
  if '/' in name or name in ('', '.', '..') or not layers.is_proton(target):
    raise LookupError(f'{name} is not a downloaded version.')
  why = in_use(cfg, system).get(os.path.realpath(target))
  if why:
    raise PermissionError(f'{name} {why}')
  shutil.rmtree(target)
