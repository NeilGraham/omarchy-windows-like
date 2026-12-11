"""The second part of tests/test_compat_e2e.py (run through it, not by
itself): the paths the first part leaves out. See that file's docstring."""
import json
import os
import re
import shutil
import struct
import subprocess
import time
from pathlib import Path

import e2e
from e2e import APPS, DL, ENV, PREFIX, PROGRAMS, ROOT, ask, check, owl, settings, skip

GE = Path.home() / '.local/share/Steam/compatibilitytools.d'
MOUNT = Path('/run/media') / os.environ.get('USER', 'nobody') / 'owltest'
SETTINGS_APP = e2e.REPO / 'app' / 'build' / 'windows-like-settings'


def have(name):
  return name in e2e.LAYERS


def under(name, **compat):
  e2e.set_layer(name)
  settings(layer=name, version='latest', **compat)


def scripts():
  folder = ROOT / 'scripts'
  folder.mkdir(parents=True, exist_ok=True)
  # Says which Windows it is on and what a variable holds, and leaves a file
  # beside itself (so it has a record, and with it an id).
  (folder / 'ver.bat').write_bytes(b'@echo off\r\nver\r\necho var=%OWL_E2E_VAR%\r\necho ran> "%~dp0ran.txt"\r\n')
  return folder


def shortcut(target, arguments):
  """A .lnk to a program with arguments, as Windows writes one."""
  flags = 0x80 | 0x2 | 0x20
  base = target.encode('cp1252') + b'\0'
  info = struct.pack('<7I', 0, 0x1c, 1, 0, 0x1c, 0, 0x1c + len(base)) + base + b'\0'
  body = struct.pack('<I', len(info)) + info[4:] + struct.pack('<H', len(arguments)) + arguments.encode('utf-16-le')
  clsid = bytes.fromhex('0114020000000000c000000000000046')
  head = struct.pack('<I16sII', 0x4C, clsid, flags, 0x20) + b'\0' * 24 + struct.pack('<IiI', 0, 0, 1) + b'\0' * 12
  return head + body + b'\0\0\0\0'


def registry_value(key, name):
  result = owl('run', '--tool', 'cmd', '/c', 'reg', 'query', key, '/v', name)
  words = result.stdout.replace('\r', '').split()
  return words[-1] if result.returncode == 0 and words else ''


def install():
  for name in [l for l in ('proton', 'proton-ge', 'proton-steam', 'wine') if have(l) or l == 'proton-steam'] + ['custom']:
    under(name, customPath='/usr/bin/wine' if name == 'custom' else '')
    status = ask('status')
    if status['missing'] or status['optional']:
      # Never from a test: it would install packages.
      skip(f'compat install --layer {name}', 'packages are missing: ' + ', '.join(status['missing'] + status['optional']))
      continue
    result = owl('compat', 'install', '--layer', name)
    check('compat install: nothing to bring, and says so', result.returncode == 0 and 'Everything needed is installed' in result.stdout,
          result.stdout + result.stderr)


def windows_version_and_variables():
  folder = scripts()
  for name in [l for l in ('proton', 'wine') if have(l)]:
    under(name, windowsVersion='win7')
    first = owl('run', folder / 'ver.bat')
    check('windowsVersion win7: programs are told Windows 6.1', 'Windows 6.1.7601' in first.stdout, first.stdout + first.stderr[-300:])
    program = (ask('origin', str(folder / 'ran.txt')) or {}).get('program', '')
    under(name, windowsVersion='win10', programs={program: {'env': {'OWL_E2E_VAR': 'from the settings'}}})
    second = owl('run', folder / 'ver.bat')
    check('windowsVersion win10: and Windows 10 once it changes', 'Windows 10.0.19' in second.stdout, second.stdout)
    check('compatibility.programs.<id>.env: the program gets its own variable', bool(program) and 'var=from the settings' in second.stdout,
          program + ' ' + second.stdout)
    other = folder / 'other.bat'
    other.write_bytes(b'@echo off\r\necho var=%OWL_E2E_VAR%\r\n')
    check('and another program doesn\'t', 'var=from' not in owl('run', other).stdout)
    under(name, windowsVersion='', programs={})


def winetricks():
  for name in [l for l in ('wine', 'proton') if have(l)]:
    under(name)
    owl('run', '--tool', 'cmd', '/c', 'reg', 'delete', 'HKCU\\Software\\Wine\\WineDbg', '/f')
    result = owl('run', '--tool', 'winetricks', 'nocrashdialog', timeout=900)
    value = registry_value('HKCU\\Software\\Wine\\WineDbg', 'ShowCrashDialog')
    check('winetricks nocrashdialog: ran, and the registry shows it', result.returncode == 0 and value == '0x0',
          f'exit {result.returncode}, ShowCrashDialog={value!r} ' + result.stderr[-300:])


def custom_layer():
  folder = scripts()
  builds = sorted(GE.glob('GE-Proton*-x86_64')) or sorted(GE.glob('GE-Proton*'))
  choices = [('/usr/bin/wine', 'wine')] + ([(str(builds[-1]), 'proton')] if builds else [])
  if not builds:
    skip('custom layer: a Proton folder', 'no Proton-GE is downloaded')
  for path, kind in choices:
    under('custom', customPath=path)
    status = ask('status')
    check(f'custom layer ({path}): resolved as {kind}, ready', status['ready'] and status['resolved']['kind'] == kind
          and status['layer'] == 'custom', json.dumps(status['resolved']) + status['reason'])
    result = owl('run', folder / 'ver.bat')
    check(f'custom layer ({kind}): a program runs under it', result.returncode == 0 and 'Windows' in result.stdout,
          result.stdout + result.stderr[-300:])
    check(f'custom layer ({kind}): the prefix says so', ask('status')['prefix']['layer'] == 'custom')


def other_mount():
  if subprocess.run(['sudo', '-n', 'true'], capture_output=True).returncode != 0:
    skip('a program on another mount', 'it takes sudo without a password to mount one')
    return
  if MOUNT.exists():
    skip('a program on another mount', f'{MOUNT} is already there')
    return
  uid, gid = os.getuid(), os.getgid()
  subprocess.run(['sudo', 'mkdir', '-p', str(MOUNT)], check=True)
  mounted = subprocess.run(['sudo', 'mount', '-t', 'tmpfs', '-o', f'uid={uid},gid={gid},size=64m', 'tmpfs', str(MOUNT)]).returncode == 0
  try:
    if not mounted:
      skip('a program on another mount', 'the mount failed')
      return
    game = MOUNT / 'A Game'
    game.mkdir()
    (game / 'data.txt').write_bytes(b'from the other drive\r\n')
    (game / 'play.bat').write_bytes(b'@echo off\r\ntype "%~dp0data.txt" > "%~dp0save.txt"\r\necho cwd=%CD%\r\n')
    shutil.copy(DL / '7z-x64.exe', game / '7z-setup.exe')
    for name in [l for l in ('proton', 'wine') if have(l)]:
      under(name)
      (game / 'save.txt').unlink(missing_ok=True)
      result = owl('run', game / 'play.bat')
      check('another mount: a .bat runs in place, reads its neighbour and writes beside itself',
            result.returncode == 0 and (game / 'save.txt').is_file() and (game / 'save.txt').read_bytes() == b'from the other drive\r\n',
            result.stdout + result.stderr[-300:])
      check('another mount: in its own folder', 'A Game' in result.stdout, result.stdout)
      origin = ask('origin', str(game / 'save.txt'))
      check('another mount: and what it wrote is recorded as its own', bool(origin) and origin['program'].startswith('play-'), str(origin))
      info = owl('run', game / '7z-setup.exe', '/S', '/D=' + 'Z:' + str(game / 'out').replace('/', '\\'))
      check('another mount: an .exe there runs too (7-Zip\'s installer, told to install beside itself)',
            info.returncode == 0 and (game / 'out' / '7z.exe').is_file(), info.stderr[-300:])
      seven = e2e.program('7-Zip')
      if seven:
        owl('compat', 'undo', seven['id'])
      shutil.rmtree(game / 'out', ignore_errors=True)
  finally:
    owl('compat', 'kill')
    if mounted:
      subprocess.run(['sudo', 'umount', str(MOUNT)])
    subprocess.run(['sudo', 'rmdir', str(MOUNT)])
  check('another mount: the mount is gone again', not MOUNT.exists())


def from_files():
  """The desktop's own chain: the association, then gio opening a file."""
  if not have('wine'):
    # With XDG_DATA_HOME elsewhere umu would download its runtime anew.
    skip('opening files through the desktop\'s associations', 'done under the wine layer only')
    return
  # The shortcut is to cmd.exe, which would wait in a console window for a key.
  under('wine', console=False)
  config, data = ROOT / 'xdg-config', ROOT / 'xdg-data'
  env = dict(ENV, XDG_CONFIG_HOME=str(config), XDG_DATA_HOME=str(data), OWL_MIMEAPPS=str(config / 'mimeapps.list'),
             OWL_APPLICATIONS_DIR=str(data / 'applications'), OWL_ICONS_DIR=str(data / 'icons'))
  owl('run', DL / '7z-x64.exe', '/S', env=env)
  result = owl('compat', 'associate', 'on', env=env)
  check('associate on, in a throwaway XDG_CONFIG_HOME', result.returncode == 0 and (config / 'mimeapps.list').is_file()
        and (data / 'applications' / 'windows-like-run.desktop').is_file(), result.stderr)

  def default(kind):
    gio = subprocess.run(['gio', 'mime', kind], env=env, capture_output=True, text=True).stdout
    xdg = subprocess.run(['xdg-mime', 'query', 'default', kind], env=env, capture_output=True, text=True).stdout
    return gio.splitlines()[0] if gio else '', xdg.strip()

  for kind in ('application/x-msi', 'application/vnd.microsoft.portable-executable', 'application/x-ms-shortcut'):
    gio, xdg = default(kind)
    check(f'{kind}: gio and xdg-mime both name windows-like-run.desktop', 'windows-like-run.desktop' in gio and xdg == 'windows-like-run.desktop',
          f'gio: {gio!r} xdg-mime: {xdg!r}')
  kind = subprocess.run(['gio', 'info', '-a', 'standard::content-type', str(DL / '7z-x64.exe')], capture_output=True, text=True).stdout
  check('an .exe is of a type that is associated', any(t in kind for t in ('portable-executable', 'x-ms-dos-executable', 'x-msdownload')), kind)

  proof = ROOT / 'opened.txt'
  link = ROOT / 'Open me.lnk'
  link.write_bytes(shortcut('C:\\windows\\system32\\cmd.exe', '/c echo opened> "Z:' + str(proof).replace('/', '\\') + '"'))
  # Not captured: the program inherits the pipes, and reading them would
  # wait for it to close.
  quiet = {'stdin': subprocess.DEVNULL, 'stdout': subprocess.DEVNULL, 'stderr': subprocess.DEVNULL}
  opened = subprocess.run(['gio', 'open', str(link)], env=env, **quiet)
  deadline = time.time() + 60
  while not proof.exists() and time.time() < deadline:
    time.sleep(0.5)
  check('gio open <file.lnk>: the runner ran it (the file it writes appears)', proof.is_file() and 'opened' in proof.read_text(),
        f'gio open exited {opened.returncode}')

  entry = data / 'applications' / 'windows-like-app-7-zip-file-manager.desktop'
  check('sync wrote 7-Zip\'s entry where the desktop looks', entry.is_file())
  if e2e.WINDOWS and entry.is_file():
    launched = subprocess.run(['gio', 'launch', str(entry)], env=env, **quiet)
    client = e2e.wait_window('7zfm.exe')
    check('gio launch <its entry>: 7-Zip File Manager\'s window appears', bool(client), f'gio launch exited {launched.returncode}')
    if client:
      e2e.close_window(client)
  deadline = time.time() + 60
  while ask('status')['running'] and time.time() < deadline:
    time.sleep(1)
  owl('compat', 'associate', 'off', env=env)
  check('associate off: the defaults are gone again', 'windows-like-run' not in (config / 'mimeapps.list').read_text())
  owl('compat', 'kill')
  owl('compat', 'reset', '--yes')
  shutil.rmtree(PROGRAMS / '7-Zip', ignore_errors=True)


def leftovers():
  first = next((l for l in ('proton', 'wine') if have(l)), e2e.LAYERS[0])
  under(first)
  e2e.install_7zip_exe()
  seven = e2e.program('7-Zip')
  folder = scripts()
  (folder / 'left.bat').write_bytes(b'@echo off\r\nmkdir "%APPDATA%\\7-Zip-left"\r\necho x> "%APPDATA%\\7-Zip-left\\settings.ini"\r\n'
                                    b'echo mine> "%USERPROFILE%\\Documents\\7z-note.txt"\r\n')
  owl('run', '--program', seven['id'], folder / 'left.bat')
  left, note = e2e.DATA / 'roaming' / '7-Zip-left' / 'settings.ini', ROOT / 'home' / 'Documents' / '7z-note.txt'
  owl('compat', 'uninstall', seven['id'], '--silent')
  groups = {g['key']: g for g in ask('leftovers', seven['id'])['groups']}
  check('leftovers: what is still recorded, by group; documents listed but not removable',
        'data' in groups and groups['data']['removable'] and groups['data']['count'] == 1
        and 'documents' in groups and groups['documents']['removable'] is False
        and all(set(g) >= {'key', 'label', 'path', 'count', 'size', 'removable', 'files'} for g in groups.values()), str(list(groups)))
  result = owl('compat', 'leftovers', seven['id'], 'remove', '--groups', 'documents')
  check('leftovers remove --groups documents: nothing goes', note.is_file() and left.is_file())
  result = owl('compat', 'leftovers', seven['id'], 'remove', '--groups', 'data')
  check('leftovers remove --groups data: exactly that group', result.returncode == 0 and not left.exists() and not left.parent.exists()
        and note.is_file(), result.stderr)
  rest = [g['key'] for g in ask('leftovers', seven['id'])['groups'] if g['removable']]
  if rest:
    check('the program is still listed while removable leftovers remain', e2e.program('7-Zip') is not None, str(rest))
    owl('compat', 'leftovers', seven['id'], 'remove', '--groups', ','.join(rest))
  check('once nothing removable is left the program is forgotten; the document stays',
        e2e.program('7-Zip') is None and note.is_file() and ask('leftovers', seven['id']) == {'groups': []})


def separate():
  if not (have('wine') and have('proton')):
    skip('separate environments under two layers at once', 'needs the wine and proton layers')
    return
  # The shared Windows: Proton, with 7-Zip. The separate one: made while
  # Wine is the layer in use, so Wine is its own.
  under('proton')
  e2e.install_7zip_exe()
  under('wine')
  result = owl('run', '--separate', DL / 'npp-installer.exe', '/S')
  listed = ask('environments')
  mine = next((e for e in listed if e['programs']), None)
  check('run --separate: the installer made a Windows of its own, named after the program',
        result.returncode == 0 and bool(mine) and mine['name'].startswith('notepad') and mine['layer'] == 'wine'
        and set(mine) >= {'name', 'path', 'size', 'layer', 'version', 'programs', 'running'}, str(listed) + result.stderr[-300:])
  if not mine:
    return
  name = mine['name']
  inside = Path(mine['path']) / 'drive_c'
  check('its Program Files and AppData are inside it; Documents and Saved Games are the shared ones',
        (inside / 'Program Files' / 'Notepad++' / 'notepad++.exe').is_file() and not (inside / 'Program Files').is_symlink()
        and not (inside / 'users/steamuser/AppData/Roaming').is_symlink() and not (PROGRAMS / 'Notepad++').exists()
        and os.path.realpath(inside / 'users/steamuser/Documents') == str(ROOT / 'home' / 'Documents')
        and os.path.realpath(inside / 'users/steamuser/Saved Games') == str(e2e.SAVES))
  under('proton')
  rows = ask('programs')
  npp = next((p for p in rows if p['environment'] == name), None)
  seven = next((p for p in rows if p['name'].startswith('7-Zip')), None)
  check('programs: its program says which environment; the shared ones say none',
        bool(npp) and npp['id'].endswith('@' + name) and npp['installed'] and bool(seven) and seven['environment'] == '', str(rows)[:400])
  entry = next(iter(APPS.glob(f'windows-like-app-notepad*--{name}.desktop')), None)
  text = entry.read_text() if entry else ''
  check('its desktop entry runs it in that environment', f' --environment {name} ' in text and 'StartupWMClass=notepad++.exe' in text
        and f'X-Windows-Like-Environment={name}' in text, text)
  check('files and origin find it by its id', bool(npp) and ask('files', npp['id'])['groups']
        and (ask('origin', str(inside / 'Program Files/Notepad++/notepad++.exe')) or {}).get('program') == npp['id'])
  told = owl('run', '--environment', name, '--tool', 'cmd', '/c', 'echo', 'in', 'there')
  check('run --environment <name> --tool: tools run in it', told.returncode == 0 and 'in there' in told.stdout, told.stderr[-300:])
  check('run --environment with a name that isn\'t one is refused', owl('run', '--environment', 'nope', DL / '7z-x64.exe').returncode == 1)

  if e2e.WINDOWS and entry:
    shortcut_path = next(l.split('=', 1)[1] for l in text.splitlines() if l.startswith('X-Windows-Like-Shortcut='))
    proc = owl('run', '--no-confirm', '--environment', name, shortcut_path, '-nosession', background=True)
    client = e2e.wait_window('notepad++.exe')
    check('Notepad++ runs in its environment under Wine', bool(client))
    running = ask('status')['running']
    check('status: its process is listed with its environment', any(p.get('environment') == name for p in running), str(running))
    check('environments: says it is running', next(e for e in ask('environments') if e['name'] == name)['running'] is True)
    seconds = e2e.round_trip('shared-meanwhile')
    check('meanwhile 7-Zip runs in the shared Windows under Proton', seconds < 60 and proc.poll() is None
          and ask('status')['prefix']['layer'] == 'proton')
    refused = owl('compat', 'environment', 'remove', name, '--yes')
    check('environment remove: refused while it runs', refused.returncode == 1 and Path(mine['path']).is_dir(), refused.stderr)
    if client:
      e2e.close_window(client)
    try:
      proc.wait(timeout=90)
    except subprocess.TimeoutExpired:
      owl('compat', 'kill')
      proc.wait(timeout=30)

  owl('compat', 'environment', 'set', name, 'version', 'latest')
  result = owl('compat', 'environment', 'set', name, 'layer', 'proton')
  check('environment set <name> layer: its layer is its own to change',
        result.returncode == 0 and next(e for e in ask('environments') if e['name'] == name)['layer'] == 'proton'
        and ask('status')['layer'] == 'proton', result.stderr)
  check('environment remove without --yes is refused', owl('compat', 'environment', 'remove', name).returncode == 1)
  result = owl('compat', 'environment', 'remove', name, '--yes')
  check('environment remove --yes: its Windows, its programs and its entries are gone; the shared ones stay',
        result.returncode == 0 and not Path(mine['path']).exists() and ask('environments') == []
        and not list(APPS.glob(f'*--{name}.desktop')) and (APPS / 'windows-like-app-7-zip-file-manager.desktop').is_file()
        and not any(p['environment'] for p in ask('programs')), result.stderr)


def wayland():
  """compatibility.wayland, where the layer has Wine's Wayland driver."""
  for name in [l for l in ('wine', 'proton-ge', 'proton') if have(l)]:
    under(name, wayland=True)
    if not (PROGRAMS / '7-Zip' / '7zFM.exe').is_file() or not e2e.program('7-Zip'):
      e2e.install_7zip_exe()
    support = ask('status')['wayland']
    if name == 'proton':
      check('wayland: UMU-Proton says it can\'t, and why', support['supported'] is False and 'Wayland driver' in support['reason'], str(support))
    else:
      check('wayland: the layer says it can', support['supported'] is True, str(support))
    if not e2e.WINDOWS:
      continue
    # As apply does after the layer is changed in Settings.
    owl('compat', 'sync')
    entry = e2e.entry('windows-like-app-7-zip-file-manager')
    wanted = entry.get('StartupWMClass', 'none')
    proc = owl('run', '--no-confirm', entry.get('X-Windows-Like-Shortcut', ''), background=True)
    client = e2e.wait_window(wanted, x11=False)
    if name == 'proton':
      check('wayland: its window still comes, through XWayland', bool(client) and client['xwayland'] is True)
    else:
      check(f'wayland: the window is a Wayland one, with the class its entry names ({wanted})',
            bool(client) and client['xwayland'] is False, str(client)[:200])
    if client:
      e2e.close_window(client)
    try:
      proc.wait(timeout=90)
    except subprocess.TimeoutExpired:
      owl('compat', 'kill')
      proc.wait(timeout=30)
    settings(wayland=False)


def setup_window():
  """The file the Settings app's "Setting up Windows" window is drawn from."""
  under(next((l for l in ('proton', 'wine') if have(l)), e2e.LAYERS[0]))
  folder = scripts()
  seen = ROOT / 'setup-seen.txt'
  fake = ROOT / 'fake-settings-app'
  # Stands in for the app: writes down what the file says until it is done.
  fake.write_text('#!/bin/sh\n[ "$1" = --setup-progress ] || exit 2\nwhile :; do\n  cat "$2" >> "' + str(seen) + '" 2>/dev/null || exit 0\n'
                  '  echo >> "' + str(seen) + '"\n  grep -q \'"stage": "done"\\|"stage": "failed"\' "$2" 2>/dev/null && exit 0\n  sleep 0.1\ndone\n')
  fake.chmod(0o755)
  result = owl('run', '--separate=setup-test', folder / 'ver.bat', env=dict(ENV, OWL_SETTINGS_APP=str(fake)))
  time.sleep(0.5)
  states = [json.loads(line) for line in (seen.read_text() if seen.exists() else '').splitlines() if line.strip().startswith('{') and line.strip().endswith('}')]
  whole = []
  text = seen.read_text() if seen.exists() else ''
  for block in text.split('}\n'):
    try:
      whole.append(json.loads(block + '}'))
    except ValueError:
      pass
  stages = [s['stage'] for s in whole]
  check('setup file: the app is started with --setup-progress and a file that goes creating, then done',
        result.returncode == 0 and 'creating' in stages and stages[-1] == 'done' and stages.index('creating') < stages.index('done'),
        str(stages) + result.stderr[-200:])
  check('setup file: each state has text for the user, the runner\'s pid and the log',
        bool(whole) and all(s['text'] and isinstance(s['pid'], int) and s['log'].endswith('.log') for s in whole)
        and os.path.isfile(whole[0]['log']), str(whole[:1]))
  check('setup file: gone once it has said done', not list((ROOT / 'state' / 'compat').glob('setup-*.json')))
  owl('compat', 'environment', 'remove', 'setup-test', '--yes')

  if not e2e.WINDOWS:
    return
  if not SETTINGS_APP.is_file():
    skip('the real "Setting up Windows" window', 'app/build/windows-like-settings is not built')
    return
  proc = owl('run', '--separate=setup-window', folder / 'ver.bat', env=dict(ENV, OWL_SETTINGS_APP=str(SETTINGS_APP)), background=True)
  window, deadline = None, time.time() + 30
  while not window and time.time() < deadline and proc.poll() is None:
    out = subprocess.run(['hyprctl', 'clients', '-j'], capture_output=True, text=True).stdout
    window = next((c for c in json.loads(out or '[]') if 'Setting up Windows' in c.get('title', '')), None)
    time.sleep(0.2)
  check('the real window: "Setting up Windows" appears while a first setup runs', bool(window))
  proc.wait(timeout=300)
  deadline = time.time() + 15
  still = True
  while still and time.time() < deadline:
    out = subprocess.run(['hyprctl', 'clients', '-j'], capture_output=True, text=True).stdout
    still = any('Setting up Windows' in c.get('title', '') for c in json.loads(out or '[]'))
    time.sleep(0.3)
  check('the real window: closes by itself when the setup is done', not still)
  owl('compat', 'environment', 'remove', 'setup-window', '--yes')


def protonfix():
  """compatibility.programs.<id>.gameId: umu's own fixes for a game, by its
  id. umu-2620 (Call of Duty) is a cheap one: it only sets a variable."""
  if not have('proton'):
    skip('a real protonfixes id', 'needs the proton layer')
    return
  under('proton')
  folder = scripts()
  bat = folder / 'gl.bat'
  bat.write_bytes(b'@echo off\r\necho gl=%PROTON_OLD_GL_STRING%\r\necho ran> "%~dp0gl-ran.txt"\r\n')
  plain = owl('run', bat)
  program = (ask('origin', str(folder / 'gl-ran.txt')) or {}).get('program', '')
  check('without a gameId the fix\'s variable is not set', 'gl=1' not in plain.stdout and bool(program), plain.stdout)
  settings(programs={program: {'gameId': 'umu-2620'}})
  fixed = owl('run', bat)
  logs = sorted((ROOT / 'state' / 'compat' / 'logs').glob('*gl-bat.log'))
  log = logs[-1].read_text(errors='replace') if logs else ''
  found = [line for line in log.splitlines() if 'umu-2620' in line and 'protonfix' in line.lower()]
  check('gameId umu-2620: the log shows umu found and used that game\'s fix', any('Using' in l and 'No ' not in l for l in found),
        '\n'.join(found)[-400:] or log[-400:])
  check('gameId umu-2620: and its effect reached the program (PROTON_OLD_GL_STRING=1)', 'gl=1' in fixed.stdout, fixed.stdout)
  print('  log: ' + ' | '.join(l.split('INFO: ')[-1] for l in found[:4]), flush=True)
  settings(programs={})


def drift():
  """A new Proton arriving while a program is open, with the two newest GE
  builds here. Console programs only: nothing shows on the screen."""
  builds = sorted(GE.glob('GE-Proton*-x86_64'), key=lambda p: [int(n) for n in re.findall(r'\d+', p.name)])[-2:]
  if len(builds) < 2:
    skip('a new Proton while a program is open', 'needs two Proton-GE builds')
    return
  old, new = builds
  tools = ROOT / 'tools'
  tools.mkdir(parents=True, exist_ok=True)
  (tools / old.name).symlink_to(old)
  env = dict(ENV, OWL_TOOLS_DIR=str(tools))
  env.pop('DISPLAY', None)
  env.pop('WAYLAND_DISPLAY', None)
  state = ROOT / 'state' / 'compat'
  state.mkdir(parents=True, exist_ok=True)
  # GitHub was just asked and had nothing: the new build arrives by hand.
  (state / 'versions.json').write_text(json.dumps({'fetched': int(time.time()), 'releases': {}}))

  def status():
    return json.loads(owl('compat', 'status', '--json', env=env).stdout)

  under('proton-ge')
  owl('compat', 'kill', env=env)
  folder = scripts()
  up, stop = folder / 'up.txt', folder / 'stop.txt'
  for file in (up, stop):
    file.unlink(missing_ok=True)
  (folder / 'stay.bat').write_bytes(b'@echo off\r\necho up> "%~dp0up.txt"\r\n:again\r\nping -n 2 127.0.0.1 >nul\r\n'
                                    b'if not exist "%~dp0stop.txt" goto again\r\n')
  quiet = {'stdin': subprocess.DEVNULL, 'stdout': subprocess.DEVNULL, 'stderr': subprocess.DEVNULL}
  first = subprocess.Popen([str(e2e.CLI), 'run', str(folder / 'stay.bat')], env=env, **quiet)
  deadline = time.time() + 180
  while not up.exists() and time.time() < deadline:
    time.sleep(0.5)
  (tools / new.name).symlink_to(new)
  second = owl('run', folder / 'ver.bat', env=env)
  now = status()
  check('drift: with a new Proton here, the next program still runs beside the open one',
        up.exists() and second.returncode == 0 and 'Windows' in second.stdout and first.poll() is None, second.stdout + second.stderr[-400:])
  check('drift: under the build that is running', now['runningUnder'] == old.name and now['prefix']['version'] == old.name,
        f'{now["runningUnder"]} {now["prefix"]}')
  kept = owl('compat', 'versions', 'remove', old.name, env=env)
  check('drift: which can\'t be removed meanwhile', kept.returncode == 1 and 'running Windows programs' in kept.stderr, kept.stderr)
  settings(version=new.name)
  refused = owl('run', folder / 'ver.bat', env=env)
  check('drift: a version chosen by name is refused, naming what is open', refused.returncode == 1 and 'cmd.exe' in refused.stderr
        and old.name in refused.stderr and first.poll() is None, refused.stderr)
  settings(version='latest')
  stop.write_text('x')
  first.wait(timeout=120)
  after = owl('run', folder / 'ver.bat', env=env)
  check('drift: once everything is closed, the new one', after.returncode == 0 and status()['prefix']['version'] == new.name, after.stderr[-400:])
  snapshots = json.loads(owl('compat', 'snapshots', '--json', env=env).stdout)
  check('drift: with a snapshot first', any(s['label'] == f'Before switching to {new.name}' for s in snapshots), str(snapshots))

  # A wineserver of the old build that nobody uses.
  subprocess.run([str(old / 'files/bin/wineserver'), '-p'], env=dict(env, WINEPREFIX=str(PREFIX)), **quiet)
  settings(version=new.name)
  idle = owl('run', folder / 'ver.bat', env=env)
  check('drift: an idle wineserver of another build is stopped', idle.returncode == 0 and 'Windows' in idle.stdout, idle.stderr[-400:])

  # As Files starts it: no terminal, and only a notification to read.
  fake, seen = ROOT / 'fake-bin', ROOT / 'notified.txt'
  fake.mkdir(exist_ok=True)
  (fake / 'notify-send').write_text(f'#!/bin/sh\nprintf "%s\\n" "$@" >> "{seen}"\n')
  (fake / 'notify-send').chmod(0o755)
  (folder / 'what.xyz').write_text('x')
  told = dict(env, PATH=f'{fake}:{env["PATH"]}')
  told.pop('OWL_COMPAT_NOTIFY')
  subprocess.run([str(e2e.CLI), 'run', str(folder / 'what.xyz')], env=told, timeout=180, **quiet)
  time.sleep(1)
  check('a file Windows can\'t open, from Files: the notification says why',
        seen.exists() and 'no Windows program here opens .xyz files' in seen.read_text(), seen.read_text() if seen.exists() else 'nothing')
  owl('compat', 'kill', env=env)
  settings(version='latest')


def like_windows():
  """What Windows does with files, folders and consoles, on a display of its
  own (Xvfb), so nothing shows: scripts by kind, Linux paths as arguments,
  folders opened by a program, a console window to read and type in, and a
  game's own copy of Windows."""
  if not all(shutil.which(tool) for tool in ('Xvfb', 'xdotool')):
    skip('files, folders and consoles as on Windows', 'needs Xvfb and xdotool')
    return
  folder = ROOT / 'like windows' / 'in here'
  folder.mkdir(parents=True, exist_ok=True)
  fake, seen, made = ROOT / 'desktop-bin', ROOT / 'desktop-seen.txt', ROOT / 'made.txt'
  fake.mkdir(exist_ok=True)
  for name in ('xdg-open', 'busctl'):
    (fake / name).write_text(f'#!/bin/sh\necho "{name} $*" >> "{seen}"\n')
    (fake / name).chmod(0o755)
  display = ':97'
  server = subprocess.Popen(['Xvfb', display, '-screen', '0', '1280x800x24'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
  env = dict(ENV, DISPLAY=display, PATH=f'{fake}:{ENV["PATH"]}')
  env.pop('WAYLAND_DISPLAY', None)
  quiet = {'stdin': subprocess.DEVNULL, 'stdout': subprocess.DEVNULL, 'stderr': subprocess.DEVNULL}
  try:
    time.sleep(1)
    (folder / 'a b.txt').write_text('x')
    (folder / 'args.bat').write_bytes(b'@echo off\r\necho [%~1] [%~2]\r\ntype "%~1"\r\n')
    (folder / 'show.bat').write_bytes(('@echo off\r\nstart "" explorer.exe /select,"%s\\a b.txt"\r\nping -n 4 127.0.0.1 >nul\r\n'
                                       'start "" explorer.exe "C:\\Program Files"\r\nping -n 4 127.0.0.1 >nul\r\n' % e2e.z(folder)).encode())
    (folder / 'ask.bat').write_bytes(b'@echo off\r\nset /p x=Name? \r\necho %x%> "%~dp0got.txt"\r\n')
    (folder / 'a.vbs').write_text('CreateObject("Scripting.FileSystemObject").CreateTextFile("%s").Write "vbs"' % e2e.z(made))
    for name in [l for l in ('proton', 'wine') if have(l)]:
      under(name)
      owl('run', '--tool', 'cmd', '/c', 'ver', env=env)
      result = owl('run', folder / 'args.bat', folder / 'a b.txt', 'one two', env=env)
      check('a batch file with spaces in its path and its arguments, one of them a Linux path',
            f'[{e2e.z(folder / "a b.txt")}] [one two]' in result.stdout, result.stdout + result.stderr[-200:])
      made.unlink(missing_ok=True)
      owl('run', folder / 'a.vbs', env=env)
      check('a .vbs runs', made.is_file() and made.read_text() == 'vbs')
      seen.unlink(missing_ok=True)
      owl('run', folder / 'show.bat', env=env)
      told = seen.read_text() if seen.exists() else ''
      check('Show in folder and Open folder: the real ones, in the desktop\'s file manager',
            'ShowItems ass 1 ' + (folder / 'a b.txt').as_uri() in told and f'xdg-open {PROGRAMS}\n' in told, told)
      (folder / 'got.txt').unlink(missing_ok=True)
      asked = subprocess.Popen([str(e2e.CLI), 'run', str(folder / 'ask.bat')], env=env, **quiet)

      def keys(*arguments):
        return subprocess.run(['xdotool', *arguments], env=env, capture_output=True, text=True).stdout.split()

      deadline, windows = time.time() + 40, []
      while not windows and time.time() < deadline:
        time.sleep(0.5)
        windows = keys('search', '--onlyvisible', '--name', 'cmd')
      time.sleep(2)
      for window in windows:
        keys('windowfocus', window)
      keys('type', 'bob')
      keys('key', 'Return')
      time.sleep(2)
      waits = asked.poll() is None
      keys('key', 'space')
      try:
        asked.wait(timeout=60)
      except subprocess.TimeoutExpired:
        pass
      check('a console program started from Files: a window to type in, which waits for a key at the end',
            waits and asked.poll() is not None and (folder / 'got.txt').is_file() and (folder / 'got.txt').read_text().strip() == 'bob')
      owl('compat', 'kill', env=env)
    e2e.install_7zip_exe()
    seven = e2e.program('7-Zip')['id']
    owl('compat', 'kill', env=env)
    result = owl('compat', 'own', seven, 'on', env=env)
    listed = ask('environments')
    ran = owl('run', PROGRAMS / '7-Zip' / '7z.exe', 'i', env=env)
    check('compat own on: the program runs in a copy of Windows, with the same files',
          result.returncode == 0 and [e['of'] for e in listed] == [seven] and '7-Zip' in ran.stdout, result.stderr + str(listed))
    owl('compat', 'kill', env=env)
    result = owl('compat', 'own', seven, 'off', env=env)
    check('compat own off: back, and its files are still there', result.returncode == 0 and ask('environments') == []
          and (PROGRAMS / '7-Zip' / '7z.exe').is_file(), result.stderr)
  finally:
    owl('compat', 'kill', env=env)
    server.terminate()


def shader_compiler():
  """dxc.exe from Microsoft's release, alone in a folder: it starts only
  when it finds dxcompiler.dll in system32 (64-bit) or syswow64 (32-bit),
  which is the runner's doing, and stops starting when it is turned off."""
  archive = DL / 'dxc-release.zip'
  if not archive.exists():
    try:
      # The Windows build of the newest release, as the runner picks it (dxc.rs).
      import re
      import urllib.request
      request = urllib.request.Request('https://api.github.com/repos/microsoft/DirectXShaderCompiler/releases/latest',
                                       headers={'User-Agent': 'omarchy-windows-like'})
      with urllib.request.urlopen(request, timeout=15) as response:
        release = json.loads(response.read())
      url = next(a['browser_download_url'] for a in release.get('assets', [])
                 if re.fullmatch(r'(?i)dxc_[\d_]+\.zip', a.get('name', '')))
      e2e.fetch(url, archive)
    except (OSError, ValueError, StopIteration) as error:
      skip('shader compiler', f'the release could not be downloaded: {error}')
      return
  import zipfile
  folder = ROOT / 'dxc-test'
  with zipfile.ZipFile(archive) as z:
    for arch in ('x64', 'x86'):
      (folder / arch).mkdir(parents=True, exist_ok=True)
      (folder / arch / 'dxc.exe').write_bytes(z.read(f'bin\\{arch}\\dxc.exe'))
  for name in [l for l in ('proton', 'wine') if have(l)]:
    under(name, shaderCompiler=True)
    for arch in ('x64', 'x86'):
      result = owl('run', folder / arch / 'dxc.exe', '--version')
      check(f'shader compiler: {arch} dxc.exe finds dxcompiler.dll in Windows', 'dxcompiler.dll: 1.' in result.stdout,
            result.stdout + result.stderr[-300:])
    linked = ask('shader-compiler')['windows'][0]['linked']
    check('shader compiler: linked into system32 and syswow64', {Path(p).parent.name for p in linked} == {'system32', 'syswow64'}, str(linked))
    check('shader compiler: and the runs that found it own none of it', not any('dxcompiler' in f['path'] or 'dxil' in f['path']
                                                                                for g in ask('files')['groups'] for f in g['files']))
    owl('compat', 'shader-compiler', 'off')
    result = owl('run', folder / 'x64' / 'dxc.exe', '--version')
    check('shader compiler: turned off, dxc.exe has nothing to load', result.returncode != 0 and 'dxcompiler.dll: 1.' not in result.stdout,
          result.stdout)
    owl('compat', 'shader-compiler', 'on')
    settings(shaderCompiler=True)


def directx_vulkan():
  """Under the Wine layer, Direct3D 11 and 12 go through DXVK and VKD3D-Proton
  (vulkan.rs): the probe sees the real GPU, shader model 6 and a ray tracing
  tier; with compatibility.directxVulkan off, Wine's own, which has no
  Direct3D 12 device to give at feature level 12."""
  compiler = shutil.which('x86_64-w64-mingw32-gcc')
  if not have('wine') or not compiler:
    skip('DirectX through Vulkan', 'needs the wine layer and x86_64-w64-mingw32-gcc')
    return
  probe = ROOT / 'd3dprobe' / 'd3dprobe.exe'
  probe.parent.mkdir(parents=True, exist_ok=True)
  built = subprocess.run([compiler, '-O1', '-o', str(probe), str(e2e.REPO / 'tests' / 'data' / 'd3dprobe.c'),
                          '-ld3d11', '-ld3d12', '-ldxgi', '-ldxguid'], capture_output=True, text=True)
  if built.returncode != 0:
    skip('DirectX through Vulkan', 'the probe did not build: ' + built.stderr[-200:])
    return
  under('wine', directxVulkan=True)
  on = owl('run', probe)
  check('DirectX through Vulkan: Direct3D 12 with shader model 6 and ray tracing under Wine',
        'd3d12: shader model 6.' in on.stdout and 'raytracing tier 0,' not in on.stdout, on.stdout + on.stderr[-300:])
  linked = ask('dxvk')['windows'][0]['linked']
  check('DirectX through Vulkan: DXVK and VKD3D-Proton linked into system32 and syswow64', len(linked) == 14, str(linked))
  under('wine', directxVulkan=False)
  off = owl('run', probe)
  check("DirectX through Vulkan: off, Wine's own Direct3D again", 'shader model 6.' not in off.stdout and off.returncode == 0,
        off.stdout + off.stderr[-300:])
  under('wine', directxVulkan=True)


def download_stage():
  """The setup window while umu really downloads: only when asked for
  (--only download_stage), since it fetches UMU-Proton again (about 500 MB
  packed). The Proton that is here is moved aside first, not deleted; when
  the new download is in, the old copy goes to ~/.cache/owl-trash, and when
  it isn't, back where it was."""
  tools = Path.home() / '.local/share/Steam/compatibilitytools.d'
  here = sorted(tools.glob('UMU-Proton-*'))
  if not SETTINGS_APP.is_file() or not here:
    skip('the downloading stage', 'needs app/build/windows-like-settings and a UMU-Proton to move aside')
    return
  aside = tools.parent / 'owl-aside'
  aside.mkdir(exist_ok=True)
  for folder in here:
    folder.rename(aside / folder.name)
  under('proton')
  folder = scripts()
  began = time.time()
  seen, window_seen, window_gone = [], False, False
  try:
    proc = owl('run', '--separate=download-test', folder / 'ver.bat',
               env=dict(ENV, OWL_SETTINGS_APP=str(SETTINGS_APP)), background=True)
    state_dir = ROOT / 'state' / 'compat'
    while proc.poll() is None:
      for file in state_dir.glob('setup-*.json'):
        try:
          stage = json.loads(file.read_text())
        except (OSError, ValueError):
          continue
        if not seen or seen[-1][1] != stage['stage']:
          seen.append((round(time.time() - began, 1), stage['stage'], stage['text']))
          print(f'  {seen[-1][0]:>6}s  {stage["stage"]}: {stage["text"]}', flush=True)
      out = subprocess.run(['hyprctl', 'clients', '-j'], capture_output=True, text=True).stdout
      there = any('Setting up Windows' in c.get('title', '') for c in json.loads(out or '[]'))
      if there and not window_seen:
        print(f'  {time.time() - began:>6.1f}s  the window is there', flush=True)
      window_seen = window_seen or there
      time.sleep(0.2)
    out, err = proc.communicate()
    time.sleep(2)
    print(f'  {time.time() - began:>6.1f}s  the runner is back', flush=True)
    listing = subprocess.run(['hyprctl', 'clients', '-j'], capture_output=True, text=True).stdout
    window_gone = not any('Setting up Windows' in c.get('title', '') for c in json.loads(listing or '[]'))
    stages = [s[1] for s in seen]
    order = [s for s in stages if s in ('downloading', 'creating', 'done')]
    # The shader compiler's own download (dxc.rs) may follow, the first time.
    check('downloading stage: the file went downloading, then creating, then done',
          order[:2] == ['downloading', 'creating'] and order[-1:] == ['done'] and set(order[2:-1]) <= {'downloading'},
          str(seen))
    check('downloading stage: the window was there, and closed by itself', window_seen and window_gone)
    check('downloading stage: and the program ran once Windows was ready', proc.returncode == 0 and 'Windows' in out, err[-300:])
    check('downloading stage: umu brought a UMU-Proton back', bool(list(tools.glob('UMU-Proton-*'))))
  finally:
    owl('compat', 'kill')
    owl('compat', 'environment', 'remove', 'download-test', '--yes')
    trash = Path.home() / '.cache' / 'owl-trash'
    for old in aside.iterdir():
      if (tools / old.name).exists() or list(tools.glob('UMU-Proton-*')):
        trash.mkdir(parents=True, exist_ok=True)
        old.rename(trash / f'{old.name}-{int(began)}')
      else:
        old.rename(tools / old.name)
    aside.rmdir()


def run():
  import sys
  if '--only' in sys.argv:
    for name in sys.argv[sys.argv.index('--only') + 1].split(','):
      globals()[name]()
    return
  install()
  protonfix()
  windows_version_and_variables()
  winetricks()
  custom_layer()
  other_mount()
  from_files()
  leftovers()
  separate()
  drift()
  like_windows()
  wayland()
  setup_window()
  shader_compiler()
  directx_vulkan()
