"""The newest release of a project on GitHub, and the sha256 GitHub publishes
for one of its files: from the API, or from the release's own pages when
the API won't answer (it answers 60 questions an hour to someone not signed
in) or names no checksum. What is downloaded is checked against it."""
import hashlib
import json
import re
import urllib.parse
import urllib.request

AGENT = 'omarchy-windows-like'


def fetch(url, timeout=15):
  """(the address it ended at, after redirects, and what it said)."""
  request = urllib.request.Request(url, headers={'User-Agent': AGENT})
  with urllib.request.urlopen(request, timeout=timeout) as response:
    return response.geturl(), response.read()


def _from_api(repository, asset, fetcher):
  _, body = fetcher(f'https://api.github.com/repos/{repository}/releases/latest')
  release = json.loads(body)
  for item in release.get('assets', []):
    if asset.match(item.get('name', '')):
      digest = str(item.get('digest') or '')
      return {'name': release['tag_name'], 'asset': item['name'], 'url': item['browser_download_url'],
              'sha256': digest[7:].lower() if digest.startswith('sha256:') else '', 'size': item.get('size', 0)}
  return None


def _from_web(repository, asset, fetcher):
  """/releases/latest leads to the release, and its list of files gives each
  one's sha256."""
  where, _ = fetcher(f'https://github.com/{repository}/releases/latest')
  if '/releases/tag/' not in where:
    raise LookupError(f"GitHub didn't say which {repository} release is the latest.")
  tag = urllib.parse.unquote(where.split('/releases/tag/', 1)[1].strip('/'))
  _, page = fetcher(f'https://github.com/{repository}/releases/expanded_assets/{urllib.parse.quote(tag)}')
  parts = re.split(r'href="(/[^"]+/releases/download/[^"]+)"', page.decode('utf-8', 'replace'))
  # Each file's link, then what is shown for it up to the next one.
  for href, after in zip(parts[1::2], parts[2::2]):
    name = urllib.parse.unquote(href.rsplit('/', 1)[-1])
    if asset.match(name):
      digest = re.search(r'sha256:([0-9a-f]{64})', after)
      return {'name': tag, 'asset': name, 'url': 'https://github.com' + href,
              'sha256': digest.group(1) if digest else '', 'size': 0}
  return None


def latest(repository, asset, fetcher=fetch):
  """The newest release's file whose name matches asset (a compiled
  pattern): {name, asset, url, sha256, size}, or None when it has none."""
  try:
    found = _from_api(repository, asset, fetcher)
  except (OSError, ValueError, KeyError, TypeError):
    found = None
  if not found or not found['sha256']:
    try:
      found = _from_web(repository, asset, fetcher) or found
    except OSError:
      if not found:
        raise
  return found


def download(found, fetcher=fetch):
  """The file's bytes, once they match the published sha256."""
  if not found.get('sha256'):
    raise LookupError(f'{found["name"]} was published without a checksum; not downloading it.')
  _, body = fetcher(found['url'], timeout=120)
  if hashlib.sha256(body).hexdigest() != found['sha256']:
    raise OSError(f'{found["asset"]} does not match its checksum; the download was thrown away.')
  return body
