"""Windows programs, end to end: real installers and programs through
omarchy-windows-like run and compat, under each layer, in a throwaway
Windows system and throwaway folders. The real home is only read (umu's
runtime and Protons are reused, and a missing one is downloaded there).

Opt-in: it downloads programs (7-Zip, Notepad++, Inno Setup; a Proton-GE
when the proton-ge layer is asked for), needs umu-launcher and wine, and
puts a few windows on the screen for a few seconds each.

Usage: python -I tests/test_compat_e2e.py [--layers proton,wine,proton-ge] [--part main|more] [--keep] [--no-windows]

The main part is everything under the first layer and the switches to the
others. The second part ("more") is the rest, each under the layers it
concerns: compat install, winetricks, the custom layer, a program on
another mount (a tmpfs mounted with sudo for the moment, skipped without
passwordless sudo), opening files through the desktop's own associations
(in a throwaway XDG_CONFIG_HOME), the Windows version and per-program
variables, leftovers by group, separate environments, Wayland where the
layer can, the setup window's file, and the DirectX shader compiler.

Everything goes under ~/.cache/owl-compat-e2e (not /tmp: copies should
share data and files should take marks as they do on the real disk);
downloads are kept in its dl/ folder between runs.
"""
import json
import os
import shutil
import subprocess
import sys
import time
import urllib.request
import zipfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
CLI = REPO / 'bin' / 'omarchy-windows-like'
BASE = Path(os.environ.get('OWL_E2E_DIR') or Path.home() / '.cache' / 'owl-compat-e2e')
DL = BASE / 'dl'
ROOT = BASE / 'run'

# Trusted, public, small. Notepad++ comes from its latest GitHub release.
DOWNLOADS = {
  '7z-x64.exe': 'https://www.7-zip.org/a/7z2301-x64.exe',
  '7z-x64.msi': 'https://www.7-zip.org/a/7z2301-x64.msi',
  'innosetup.exe': 'https://github.com/jrsoftware/issrc/releases/download/is-6_7_4/innosetup-6.7.4.exe',
}
NPP = {'npp-installer.exe': '.Installer.x64.exe', 'npp-portable.zip': '.portable.x64.zip'}

args = sys.argv[1:]
LAYERS = args[args.index('--layers') + 1].split(',') if '--layers' in args else ['proton', 'wine', 'proton-ge']
KEEP = '--keep' in args
WINDOWS = '--no-windows' not in args
PARTS = [args[args.index('--part') + 1]] if '--part' in args else ['main', 'more']

passed, failed, skipped = [], [], []
layer = '-'


def skip(name, why):
  skipped.append(name)
  print(f'SKIP: {name} ({why})', flush=True)


def set_layer(name):
  global layer
  layer = name


class Console:
  """Whether the current layer hands a console program's output back."""
  def __bool__(self):
    return layer != 'proton-steam'


CONSOLE = Console()


def check(name, ok, detail=''):
  (passed if ok else failed).append(f'[{layer}] {name}')
  print(f'{"PASS" if ok else "FAIL"}: [{layer}] {name}' + (f'  ({detail})' if detail and not ok else ''), flush=True)
  return ok


def fetch(url, target):
  print(f'downloading {url}', flush=True)
  request = urllib.request.Request(url, headers={'User-Agent': 'omarchy-windows-like-tests'})
  with urllib.request.urlopen(request, timeout=120) as response, open(str(target) + '.part', 'wb') as f:
    shutil.copyfileobj(response, f)
  os.replace(str(target) + '.part', target)


def downloads():
  DL.mkdir(parents=True, exist_ok=True)
  for name, url in DOWNLOADS.items():
    if not (DL / name).exists():
      fetch(url, DL / name)
  if not all((DL / name).exists() for name in NPP):
    api = 'https://api.github.com/repos/notepad-plus-plus/notepad-plus-plus/releases/latest'
    request = urllib.request.Request(api, headers={'User-Agent': 'omarchy-windows-like-tests'})
    release = json.load(urllib.request.urlopen(request, timeout=60))
    for name, ending in NPP.items():
      asset = next(a for a in release['assets'] if a['name'].endswith(ending))
      if not (DL / name).exists():
        fetch(asset['browser_download_url'], DL / name)


ENV = dict(os.environ)
ENV.update({
  'OWL_SETTINGS': str(ROOT / 'settings.json'), 'OWL_STATE_DIR': str(ROOT / 'state'), 'OWL_DATA_DIR': str(ROOT / 'share'),
  'OWL_APPLICATIONS_DIR': str(ROOT / 'applications'), 'OWL_ICONS_DIR': str(ROOT / 'icons'),
  'OWL_MIMEAPPS': str(ROOT / 'mimeapps.list'), 'OWL_COMPAT_NOTIFY': '0', 'UMU_ZENITY': '0',
  # No window of the real Settings app unless a test asks for one.
  'OWL_SETTINGS_APP': '',
  # The shader compiler's download, kept from run to run as the installers are.
  'OWL_DXC_DIR': str(DL / 'dxc'),
})
for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME'):
  ENV.pop(name, None)
for folder in ('Desktop', 'Documents', 'Downloads', 'Music', 'Pictures', 'Videos'):
  ENV['OWL_XDG_' + folder.upper()] = str(ROOT / 'home' / folder)
ENV.pop('OWL_COMPAT_SCALE', None)

PROGRAMS, DATA, SAVES = ROOT / 'Programs', ROOT / 'data', ROOT / 'Saves'
PREFIX = ROOT / 'share' / 'windows'
STATE = ROOT / 'state' / 'compat'
APPS = ROOT / 'applications'


def settings(**compat):
  current = json.loads((ROOT / 'settings.json').read_text()) if (ROOT / 'settings.json').exists() else {
    'compatibility': {'folders': {'programs': str(PROGRAMS), 'data': str(DATA), 'saves': str(SAVES),
                                  'temp': str(ROOT / 'temp')}, 'confirm': False}}
  current['compatibility'].update(compat)
  (ROOT / 'settings.json').write_text(json.dumps(current, indent=1))


def owl(*arguments, timeout=600, env=None, background=False):
  command = [str(CLI), *map(str, arguments)]
  if background:
    return subprocess.Popen(command, env=env or ENV, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, text=True)
  return subprocess.run(command, env=env or ENV, stdin=subprocess.DEVNULL, capture_output=True, text=True,
                        timeout=timeout)


def ask(*arguments):
  result = owl('compat', *arguments, '--json')
  try:
    return json.loads(result.stdout)
  except ValueError:
    raise AssertionError(f'compat {" ".join(arguments)} --json printed: {result.stdout!r} {result.stderr!r}')


def z(path):
  """A path outside the prefix as Windows programs name it."""
  return 'Z:' + str(path).replace('/', '\\')


def mark(path):
  try:
    return os.getxattr(path, 'user.windows-like.program').decode()
  except OSError:
    return ''


def program(name):
  return next((p for p in ask('programs') if name.lower() in p['name'].lower()), None)


def clients(pattern, x11=True):
  out = subprocess.run(['hyprctl', 'clients', '-j'], capture_output=True, text=True).stdout
  try:
    # Windows programs' windows only: X11 ones, through XWayland (or, asked
    # for, Wayland ones by their class alone).
    return [c for c in json.loads(out) if (c.get('xwayland') and pattern.lower() in (c.get('class', '') + ' ' + c.get('title', '')).lower())
            or (not x11 and not c.get('xwayland') and pattern.lower() == c.get('class', '').lower())]
  except ValueError:
    return []


def wait_window(pattern, timeout=40, x11=True):
  deadline = time.time() + timeout
  while time.time() < deadline:
    found = [c for c in clients(pattern, x11) if c['size'][0] > 50]
    if found:
      time.sleep(1.5)  # let it take its real size
      return clients(pattern, x11)[0] if clients(pattern, x11) else found[0]
    time.sleep(0.3)
  return None


def close_window(client):
  subprocess.run(['hyprctl', 'dispatch', 'hl.dsp.window.close({ window = "address:%s" })' % client['address']],
                 capture_output=True)


def entry(name):
  path = APPS / f'{name}.desktop'
  if not path.exists():
    return {}
  return dict(line.split('=', 1) for line in path.read_text().splitlines() if '=' in line)


def tree(path):
  # Not the cache Proton keeps per program in its stand-in for Steam.
  return sorted(str(p.relative_to(path)) for p in Path(path).rglob('*') if 'Steam/appcache' not in str(p))


def round_trip(tag):
  """7z.exe a, then x, on real files outside the prefix: a console program
  that reads and writes where it is pointed, and says so on stdout."""
  work = ROOT / 'work' / tag
  shutil.rmtree(work, ignore_errors=True)
  source = work / 'source'
  (source / 'sub').mkdir(parents=True)
  (source / 'a.txt').write_text('alpha\n' * 500)
  (source / 'sub' / 'b.bin').write_bytes(os.urandom(20000))
  exe = PROGRAMS / '7-Zip' / '7z.exe'
  started = time.time()
  packed = owl('run', exe, 'a', z(work / 'out.7z'), z(source) + '\\*', '-r')
  # Valve's own Proton starts programs through its stand-in for Steam, which
  # doesn't pass a console program's output on.
  check('7z.exe a: exit 0' + (' and "Everything is Ok" on stdout' if CONSOLE else ''),
        packed.returncode == 0 and ('Everything is Ok' in packed.stdout or not CONSOLE) and (work / 'out.7z').is_file(),
        packed.stdout[-200:] + packed.stderr[-300:])
  unpacked = owl('run', exe, 'x', z(work / 'out.7z'), '-o' + z(work / 'back'), '-y')
  same = (work / 'back').is_dir() and tree(work / 'back') == tree(source) and all(
    (work / 'back' / f).read_bytes() == (source / f).read_bytes() for f in ('a.txt', 'sub/b.bin'))
  check('7z.exe x: the files come back identical', unpacked.returncode == 0 and same, unpacked.stderr[-300:])
  bad = owl('run', exe, 'x', z(work / 'missing.7z'))
  check('a failing console program hands back its exit code', bad.returncode == 2, str(bad.returncode))
  return time.time() - started


def window_of_entry(entry_name, what):
  """Starts a program from its desktop entry's shortcut, checks its window
  has the class the entry promises, and closes it."""
  if not WINDOWS:
    return
  e = entry(entry_name)
  shortcut = e.get('X-Windows-Like-Shortcut', '')
  proc = owl('run', '--no-confirm', shortcut, background=True)
  wanted = e.get('StartupWMClass', 'none')
  client = wait_window(wanted)
  check(f'{what}: its window has the class its entry names ({wanted})', bool(client),
        'classes seen: ' + ', '.join(sorted({c['class'] for c in clients('')})))
  if client:
    check(f'{what}: an X11 window through XWayland', client.get('xwayland') is True)
    close_window(client)
  try:
    proc.wait(timeout=90)
  except subprocess.TimeoutExpired:
    owl('compat', 'kill')
    proc.wait(timeout=30)
  check(f'{what}: the runner returns once it is closed', proc.returncode is not None)


def dialog_size(scale):
  """The size of Wine's configuration window at a display scale."""
  env = dict(ENV, OWL_COMPAT_SCALE=str(scale))
  proc = owl('run', '--tool', 'winecfg', env=env, background=True)
  client = wait_window('Wine configuration') or wait_window('winecfg', 5)
  size = client['size'] if client else None
  if client:
    close_window(client)
  try:
    proc.wait(timeout=60)
  except subprocess.TimeoutExpired:
    owl('compat', 'kill')
  return size


def install_7zip_exe():
  result = owl('run', DL / '7z-x64.exe', '/S')
  check('7-Zip installer (.exe, NSIS /S) runs to the end', result.returncode == 0, result.stderr[-400:])
  check('7-Zip is in the linked Programs folder', (PROGRAMS / '7-Zip' / '7z.exe').is_file()
        and (PREFIX / 'drive_c' / 'Program Files').is_symlink())


# ---------- The scenarios ----------

def first_layer():
  """Everything, under the first layer."""
  status = ask('status')
  check('status: ready, with nothing made yet', status['ready'] and not status['prefix']['exists'], json.dumps(status)[:300])
  check('layers: every layer described', [l['id'] for l in ask('layers')] ==
        ['proton', 'proton-ge', 'proton-steam', 'wine', 'wine-staging', 'custom'])
  info = ask('info', str(DL / '7z-x64.exe'))
  check('info: name, publisher, version, hash from the PE header',
        info['name'] == '7-Zip' and info['publisher'] == 'Igor Pavlov' and info['version'] and len(info['sha256']) == 64, str(info))

  install_7zip_exe()
  links = {'Program Files': PROGRAMS, 'Program Files (x86)': PROGRAMS / 'x86', 'ProgramData': DATA / 'programdata'}
  profile = PREFIX / 'drive_c' / 'users' / 'steamuser'
  check('the prefix is linked out: Program Files, ProgramData, AppData, Documents, Saved Games, Temp',
        all(os.path.realpath(PREFIX / 'drive_c' / k) == str(v) for k, v in links.items())
        and os.path.realpath(profile / 'AppData' / 'Roaming') == str(DATA / 'roaming')
        and os.path.realpath(profile / 'AppData' / 'Local' / 'Temp') == str(ROOT / 'temp')
        and os.path.realpath(profile / 'Documents') == str(ROOT / 'home' / 'Documents')
        and os.path.realpath(profile / 'Saved Games') == str(SAVES)
        and os.path.realpath(profile / 'Documents' / 'My Games') == str(SAVES)
        and os.path.realpath(PREFIX / 'drive_c' / 'users' / os.environ.get('USER', '')) == str(profile))
  seven = program('7-Zip')
  check('programs: 7-Zip listed, installed, uninstallable, with its folder and size',
        bool(seven) and seven['installed'] and seven['canUninstall'] and seven['installDir'] == str(PROGRAMS / '7-Zip')
        and seven['size'] > 1_000_000 and seven['files'] > 50, str(seven))
  files = ask('files', seven['id'])
  listed = {f['path'] for g in files['groups'] for f in g['files']}
  on_disk = {str(p) for p in (PROGRAMS / '7-Zip').rglob('*') if p.is_file()}
  check('files: the journal lists every file the installer put in Programs', on_disk <= listed and len(on_disk) > 50,
        f'{len(on_disk - listed)} missing of {len(on_disk)}')
  check('files: registry keys recorded, among them its Uninstall entry',
        any('Uninstall\\7-Zip' in k for k in files['registry']) and any(k.startswith('HKLM\\Software\\7-Zip') or 'HKCU\\Software\\7-Zip' in k for k in files['registry']),
        str(files['registry'])[:300])
  check('marks: the files carry the program\'s id', all(mark(p) == seven['id'] for p in on_disk))
  origin = ask('origin', str(PROGRAMS / '7-Zip' / '7z.dll'))
  check('origin: a file says whose it is', origin == {'program': seven['id'], 'name': seven['name'], 'installed': True}, str(origin))
  check('origin: null for a file no Windows program made', ask('origin', str(DL / '7z-x64.exe')) is None)
  fm = entry('windows-like-app-7-zip-file-manager')
  check('shortcut: 7-Zip File Manager became a desktop entry at the top level, hidden from nothing',
        fm.get('Name') == '7-Zip File Manager' and ' run ' in fm.get('Exec', '') and fm.get('X-Windows-Like-Program') == seven['id'], str(fm))
  check('shortcut: with an icon pulled from the exe', fm.get('Icon', '').endswith('.png') and os.path.getsize(fm['Icon']) > 100)
  wm = fm.get('StartupWMClass', '')
  check('shortcut: StartupWMClass is the layer\'s (steam_app_<n> under Proton, the exe under Wine)',
        (wm.startswith('steam_app_') and wm[10:].isdigit() and int(wm[10:]) >= 3900000000) if not layer.startswith('wine') else wm == '7zfm.exe', wm)
  check('shortcut: the help file got no entry', not any('help' in p.name.lower() for p in APPS.glob('*.desktop')))
  check('programs: the entry is listed as the program\'s', 'windows-like-app-7-zip-file-manager' in seven['entries'], str(seven['entries']))
  snaps = ask('snapshots')
  check('a snapshot was taken before the installer ran... of nothing the first time, so none yet', isinstance(snaps, list))

  round_trip('first')

  # A portable program, in an arbitrary folder with a space in its name.
  portable = ROOT / 'Some Folder' / 'npp'
  portable.mkdir(parents=True)
  with zipfile.ZipFile(DL / 'npp-portable.zip') as archive:
    archive.extractall(portable)
  batch = ROOT / 'Some Folder' / 'scripts'
  batch.mkdir()
  (batch / 'in.txt').write_bytes(b'from the sibling\r\n')
  (batch / 'hello.bat').write_bytes(b'@echo off\r\ntype "%~dp0in.txt" > "%~dp0out.txt"\r\necho cwd=%CD%\r\necho arg=%1\r\n')
  result = owl('run', batch / 'hello.bat', 'one')
  check('.bat in place: reads its neighbour, writes beside itself, gets its arguments',
        result.returncode == 0 and (batch / 'out.txt').read_bytes() == b'from the sibling\r\n' and 'arg=one' in result.stdout,
        result.stdout + result.stderr[-300:])
  check('.bat in place: its folder is the working directory', 'scripts' in result.stdout.split('arg=')[0], result.stdout)
  origin = ask('origin', str(batch / 'out.txt'))
  check('.bat in place: what it wrote is journaled and marked as its own',
        bool(origin) and mark(batch / 'out.txt') == origin['program']
        and any(g['key'] == 'folder' and g['path'] == str(batch) for g in ask('files', origin['program'])['groups']), str(origin))
  check('in place: nothing was copied into the Windows system', not list(PROGRAMS.glob('**/hello.bat'))
        and not list((PREFIX / 'drive_c').glob('*/hello.bat')))

  if WINDOWS:
    # Notepad++ portable, run where it is; and a second program meanwhile.
    npp = owl('run', portable / 'notepad++.exe', '-nosession', background=True)
    number = None
    client = wait_window('notepad++')
    check('portable GUI program: its window appears', bool(client), ', '.join(sorted({c['class'] for c in clients('')})))
    if client:
      check('portable GUI program: its window class is its own', client['class'].startswith('steam_app_') or client['class'].lower() == 'notepad++.exe', client['class'])
      number = client['class']
    running = ask('status')['running']
    check('status: lists it as running', any('notepad++.exe' in p['exe'].lower() for p in running), str(running))
    seconds = round_trip('second-at-once')
    check('two at once: a second program runs while the first is open, without waiting for it', seconds < 60 and npp.poll() is None, f'{seconds:.0f}s')
    if client:
      # Every window it has by now: the one first seen may have been a
      # splash that is long gone.
      for window in clients(client['class']) or [client]:
        close_window(window)
    try:
      npp.wait(timeout=90)
    except subprocess.TimeoutExpired:
      owl('compat', 'kill')
      npp.wait(timeout=30)
    check('portable GUI program: wrote its settings beside itself', (portable / 'config.xml').is_file(), str(sorted(p.name for p in portable.iterdir()))[:300])
    origin = ask('origin', str(portable / 'config.xml'))
    check('portable GUI program: and they are recorded as its own', bool(origin) and mark(portable / 'config.xml') == origin['program'], str(origin))
    check('portable GUI program: nothing of it under Programs', not (PROGRAMS / 'Notepad++').exists())

    window_of_entry('windows-like-app-7-zip-file-manager', '7-Zip File Manager from its entry')

    if layer.startswith('wine'):
      # Under Wine a window's class is its exe's name, and Omarchy's floating
      # default gives such windows a size of its own: their size says nothing.
      skip('window size at scale 1 and 2', 'the compositor sizes Wine-layer windows itself')
    else:
      small, large = dialog_size(1), dialog_size(2)
      ratio = (large[0] / small[0]) if small and large else 0
      check(f'scale: a window is about twice the size at scale 2 ({large}) as at scale 1 ({small})', 1.7 <= ratio <= 2.3, f'ratio {ratio:.2f}')
    auto = subprocess.run(['hyprctl', 'monitors', '-j'], capture_output=True, text=True).stdout
    scale = next((m['scale'] for m in json.loads(auto) if m.get('focused')), 1)
    check(f'scale: "auto" is the monitor\'s scale ({scale})', ask('status')['scale'] == scale, str(ask('status')['scale']))

  # The DPI Windows programs are told, read back through the layer itself.
  if CONSOLE:
    told = {}
    for scale in (1, 2):
      result = owl('run', '--tool', 'cmd', '/c', 'reg', 'query', 'HKCU\\Control Panel\\Desktop', '/v', 'LogPixels',
                   env=dict(ENV, OWL_COMPAT_SCALE=str(scale)))
      told[scale] = result.stdout.replace('\r', '').split()[-1] if result.stdout.split() else ''
    check('scale: Windows is told 96 dpi at scale 1 and 192 at scale 2', told == {1: '0x60', 2: '0xc0'}, str(told))

  # Leftovers: a file in AppData and one in Documents, put down to 7-Zip.
  (batch / 'left.bat').write_bytes(b'@echo off\r\nmkdir "%APPDATA%\\7-Zip-left"\r\necho x> "%APPDATA%\\7-Zip-left\\settings.ini"\r\n'
                                   b'echo mine> "%USERPROFILE%\\Documents\\7z-note.txt"\r\necho s> "%USERPROFILE%\\Saved Games\\7z.sav"\r\n')
  result = owl('run', '--program', seven['id'], batch / 'left.bat')
  left, note, save = DATA / 'roaming' / '7-Zip-left' / 'settings.ini', ROOT / 'home' / 'Documents' / '7z-note.txt', SAVES / '7z.sav'
  check('--program: a run is put down to the program named; AppData, Documents and Saved Games are the real folders',
        left.is_file() and note.is_file() and save.is_file() and mark(left) == seven['id'] and mark(note) == seven['id'], result.stderr[-300:])
  groups = {g['key']: g for g in ask('files', seven['id'])['groups']}
  check('files: grouped by folder, saves and documents not removable',
        {'programs', 'data', 'documents', 'saves'} <= set(groups) and groups['documents']['removable'] is False
        and groups['saves']['removable'] is False and groups['data']['removable'] is True, str(list(groups)))

  result = owl('compat', 'uninstall', seven['id'], '--silent')
  check('uninstall: the program\'s own uninstaller ran', result.returncode == 0 and not (PROGRAMS / '7-Zip' / '7z.exe').exists(),
        result.stdout + result.stderr[-300:])
  after = program('7-Zip')
  check('uninstall: still listed, as uninstalled with files left behind', bool(after) and after['installed'] is False and left.is_file(), str(after))
  check('uninstall: its desktop entry is gone', not (APPS / 'windows-like-app-7-zip-file-manager.desktop').exists())
  result = owl('compat', 'uninstall', seven['id'], '--leftovers')
  check('leftovers: what it left in AppData is removed', result.returncode == 0 and not left.exists() and not left.parent.exists(), result.stderr[-300:])
  check('leftovers: the document and the save are untouched', note.is_file() and save.is_file())
  check('leftovers: the program is off the list', program('7-Zip') is None)

  # The .msi, and taking it back.
  before = set(tree(PROGRAMS))
  result = owl('run', DL / '7z-x64.msi', '/qn')
  check('7-Zip installer (.msi, /qn) installs into Programs', result.returncode == 0 and (PROGRAMS / '7-Zip' / '7z.exe').is_file(), result.stderr[-400:])
  msi = program('7-Zip')
  check('msi: listed with files and its entry', bool(msi) and msi['installed'] and msi['files'] > 50
        and (APPS / 'windows-like-app-7-zip-file-manager.desktop').exists(), str(msi))
  if msi:
    result = owl('compat', 'undo', msi['id'])
    check('undo: Programs is as it was before the install', result.returncode == 0 and set(tree(PROGRAMS)) == before,
          str(sorted(set(tree(PROGRAMS)) ^ before))[:300] + result.stderr[-200:])
    check('undo: the program, its registry entry and its desktop entry are gone',
          program('7-Zip') is None and not (APPS / 'windows-like-app-7-zip-file-manager.desktop').exists())

  # Snapshots.
  result = owl('compat', 'snapshot', 'clean')
  snaps = ask('snapshots')
  mine = next((s for s in snaps if s['label'] == 'clean'), None)
  check('snapshot: taken and listed', result.returncode == 0 and bool(mine) and mine['size'] > 1_000_000, result.stderr[-200:])
  check('snapshot: automatic ones were taken before installers, and only compatibility.snapshots (3) are kept',
        1 <= len([s for s in snaps if s.get('automatic')]) <= 3 and any(s['label'].startswith('Before 7z-x64') for s in snaps),
        str([s['label'] for s in snaps]))
  result = owl('run', DL / 'npp-installer.exe', '/S')
  npp = program('Notepad++ (')
  check('Notepad++ installer (NSIS /S): installed, listed, with an entry', result.returncode == 0 and bool(npp) and npp['installed']
        and (PROGRAMS / 'Notepad++' / 'notepad++.exe').is_file() and (APPS / 'windows-like-app-notepad.desktop').exists(),
        str(npp) + str(sorted(p.name for p in APPS.iterdir())))
  if mine:
    result = owl('compat', 'restore', mine['id'])
    npp = program('Notepad++ (')
    check('restore: Windows no longer knows Notepad++; its folder stays', result.returncode == 0 and bool(npp)
          and npp['installed'] is False and (PROGRAMS / 'Notepad++' / 'notepad++.exe').is_file(), result.stderr[-300:] + str(npp))
    if npp:
      owl('compat', 'undo', npp['id'])
      check('undo after restore: Notepad++\'s files are gone too', not (PROGRAMS / 'Notepad++').exists())

  # An Inno Setup installer: a 32-bit program, so Program Files (x86).
  result = owl('run', DL / 'innosetup.exe', '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/ALLUSERS')
  inno = program('Inno Setup')
  check('Inno Setup installer (/VERYSILENT): into Programs/x86, listed', result.returncode == 0 and bool(inno)
        and inno['installed'] and inno['installDir'].startswith(str(PROGRAMS / 'x86')), result.stderr[-300:] + str(inno))
  if inno:
    compiler = next(iter(Path(inno['installDir']).glob('ISCC.exe')), None)
    script = ROOT / 'work' / 'tiny.iss'
    script.parent.mkdir(parents=True, exist_ok=True)
    script.write_bytes(b'[Setup]\r\nAppName=Tiny\r\nAppVersion=1.0\r\nDefaultDirName={autopf}\\Tiny\r\nOutputDir=.\r\n'
                       b'OutputBaseFilename=tiny-setup\r\nPrivilegesRequired=lowest\r\n[Files]\r\nSource: "tiny.iss"; DestDir: "{app}"\r\n')
    built = owl('run', compiler, '/Q', z(script)) if compiler else None
    check('an installed 32-bit console program (the Inno compiler) builds an installer beside its script',
          bool(built) and built.returncode == 0 and (script.parent / 'tiny-setup.exe').is_file(),
          (built.stdout[-300:] + built.stderr[-300:]) if built else 'no ISCC.exe')
    result = owl('compat', 'uninstall', inno['id'], '--silent', '--leftovers')
    check('Inno Setup: uninstalled with its own uninstaller, nothing left', result.returncode == 0 and program('Inno Setup') is None
          and not Path(inno['installDir']).exists(), result.stdout + result.stderr[-300:])

  # File associations, on throwaway files.
  owl('compat', 'associate', 'on')
  text = (ROOT / 'mimeapps.list').read_text() if (ROOT / 'mimeapps.list').exists() else ''
  check('associate on: the entry and the defaults are written', 'application/x-msi=windows-like-run.desktop' in text
        and 'NoDisplay=true' in (APPS / 'windows-like-run.desktop').read_text() and ask('status')['handlesFiles'] is True)
  owl('compat', 'associate', 'off')
  check('associate off: both are gone', not (APPS / 'windows-like-run.desktop').exists()
        and 'windows-like-run' not in (ROOT / 'mimeapps.list').read_text() and ask('status')['handlesFiles'] is False)


def later_layer(previous):
  """The same prefix under another layer: the installed program still
  runs, and the entries follow."""
  status = ask('status')
  check(f'status: resolved to {status["resolved"]["name"]}, ready', status['ready'] and status['layer'] == layer, json.dumps(status['resolved']) + str(status['missing']) + status['reason'])
  round_trip(f'under-{layer}')
  status = ask('status')
  check('the prefix remembers the layer that used it last', status['prefix']['layer'] == layer, str(status['prefix']))
  check(f'a snapshot was taken before the switch from {previous}',
        any(s['label'].startswith('Before switching to') and s['layer'] == previous for s in ask('snapshots')),
        str([(s['label'], s['layer']) for s in ask('snapshots')]))
  wm = entry('windows-like-app-7-zip-file-manager').get('StartupWMClass', '')
  check('the desktop entry was rewritten for this layer', wm == '7zfm.exe' if layer.startswith('wine') else wm.startswith('steam_app_'), wm)
  check('the links survived the layer\'s update of the prefix', (PREFIX / 'drive_c' / 'Program Files').is_symlink()
        and (PREFIX / 'drive_c' / 'users' / 'steamuser' / 'AppData' / 'Roaming').is_symlink()
        and (PREFIX / 'drive_c' / 'users' / 'steamuser' / 'Documents').is_symlink())
  window_of_entry('windows-like-app-7-zip-file-manager', '7-Zip File Manager')
  seven = program('7-Zip')
  check('the program is still installed as far as Windows knows', bool(seven) and seven['installed'], str(seven))


def fresh():
  if ROOT.exists():
    if (ROOT / 'settings.json').exists():
      subprocess.run([str(CLI), 'compat', 'kill'], env=ENV, capture_output=True)
    shutil.rmtree(ROOT)
  ROOT.mkdir(parents=True)


def main():
  global layer
  downloads()
  try:
    if 'main' in PARTS:
      fresh()
      main_part()
    if 'more' in PARTS:
      fresh()
      more.run()
  finally:
    owl('compat', 'kill')
    for client in clients('steam_app_') + clients('7zfm.exe') + clients('notepad++.exe') + clients('winecfg'):
      close_window(client)
  print(f'\n{len(passed)} passed, {len(failed)} failed' + (f', {len(skipped)} skipped' if skipped else ''))
  for name in failed:
    print(f'  FAILED: {name}')
  if not KEEP and not failed:
    shutil.rmtree(ROOT, ignore_errors=True)
  return 1 if failed else 0


def main_part():
  global layer
  previous = None
  if True:
    for layer in LAYERS:
      settings(layer=layer, version='latest')
      if layer == 'proton-ge':
        result = owl('compat', 'versions', 'download', 'GE-Proton', timeout=1800)
        check('versions download: the latest Proton-GE, checked against its sha512', result.returncode == 0, result.stderr[-400:])
        listed = [v for v in ask('versions') if v['layer'] == 'proton-ge' and v['installed']]
        check('versions: it is listed as installed and in use', bool(listed) and any(v['current'] for v in listed), str(listed)[:300])
      if previous is None:
        first_layer()
        install_7zip_exe()
      else:
        later_layer(previous)
      previous = layer
    if len(LAYERS) > 1:
      layer = LAYERS[0]
      settings(layer=layer)
      round_trip('back-again')
      check(f'back under {layer}: the prefix took every switch', ask('status')['prefix']['layer'] == layer)
    result = owl('compat', 'reset', '--yes')
    check('reset: the Windows system is gone, the programs\' folder stays',
          result.returncode == 0 and not PREFIX.exists() and (PROGRAMS / '7-Zip' / '7z.exe').is_file(), result.stderr[-200:])


if __name__ == '__main__':
  sys.modules['e2e'] = sys.modules['__main__']
  sys.path.insert(0, str(Path(__file__).resolve().parent))
  import compat_e2e_more as more  # noqa: E402
  sys.exit(main())
