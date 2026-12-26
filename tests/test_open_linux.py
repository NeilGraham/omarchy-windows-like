"""Linux programs from Files (bin/windows-like-open): what a double-click runs,
and how, with stand-ins for the dialog, the terminal and the launchers, so
nothing opens on screen. Then the association: on points the types at the
entry, off puts back what opened them before.

Usage: python -I tests/test_open_linux.py
"""
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
OPEN = REPO / 'bin/windows-like-open'

tmp = Path(tempfile.mkdtemp(prefix='owl-open-'))
home = tmp / 'home'
stubs = tmp / 'stubs'
calls = tmp / 'calls.jsonl'
files = home / 'Downloads'
for d in (home / '.config', stubs, files):
  d.mkdir(parents=True)

RECORD = '#!/usr/bin/env python3\nimport json, os, sys\nwith open(os.environ["OWL_CALLS"], "a") as f:\n  f.write(json.dumps([os.path.basename(sys.argv[0])] + sys.argv[1:]) + "\\n")\n'
for name in ('uwsm-app', 'xdg-terminal-exec', 'gtk-launch', 'notify-send'):
  (stubs / name).write_text(RECORD)
(stubs / 'zenity').write_text(RECORD + 'sys.stdout.write(os.environ.get("ZENITY_OUT", ""))\nsys.exit(int(os.environ.get("ZENITY_EXIT", "1")))\n')
for p in stubs.iterdir():
  p.chmod(0o755)

ENV = dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'), XDG_DATA_HOME=str(home / '.local/share'),
           XDG_STATE_HOME=str(home / '.local/state'), PATH=f'{stubs}:{os.environ["PATH"]}', OWL_CALLS=str(calls),
           WAYLAND_DISPLAY='wayland-test')


def run(path, **env):
  calls.write_text('')
  subprocess.run([sys.executable, '-I', str(OPEN), str(path)], env=dict(ENV, **env), check=True, timeout=30)
  time.sleep(.4)  # the launchers are started detached
  return [json.loads(line) for line in calls.read_text().splitlines()]


def made(name, source=None, mode=0o755, text=None):
  path = files / name
  if source:
    shutil.copy(source, path)
  else:
    path.write_text(text)
  path.chmod(mode)
  return path


def names(seen):
  return [c[0] for c in seen]


cli = made('tool', '/usr/bin/true')
seen = run(cli)
assert names(seen) == ['xdg-terminal-exec'], seen
assert seen[0][1] == f'--dir={files}' and seen[0][-1] == str(cli), seen
print('PASS: a program for the terminal runs in a terminal, in its folder', flush=True)

# The terminal's command: the program, then how it ended, until Enter.
hold = subprocess.run(seen[0][3:], input='\n', capture_output=True, text=True, timeout=10)
assert '[tool exited with 0. Press Enter to close.]' in hold.stdout, hold.stdout
print('PASS: the terminal says how it ended and stays until Enter', flush=True)

gui = made('viewer', shutil.which('foot'))
seen = run(gui)
assert seen == [['uwsm-app', '--', str(gui)]], seen
print('PASS: a program with windows starts on its own', flush=True)

image = files / 'Thing.AppImage'
shutil.copy('/usr/bin/true', image)
with open(image, 'r+b') as f:
  f.seek(8)
  f.write(b'AI\x02')
image.chmod(0o644)
seen = run(image, ZENITY_EXIT='1')
assert names(seen) == ['zenity'] and not os.access(image, os.X_OK), seen
print('PASS: an AppImage not marked executable is asked about, and Cancel runs nothing', flush=True)
seen = run(image, ZENITY_EXIT='0')
assert names(seen) == ['zenity', 'uwsm-app'] and os.access(image, os.X_OK), seen
seen = run(image)
assert names(seen) == ['uwsm-app'], seen
print('PASS: Run marks it executable and starts it; it is not asked about again', flush=True)

script = made('setup.sh', text='echo hi\n', mode=0o644)
seen = run(script, ZENITY_EXIT='1', ZENITY_OUT='Open in editor\n')
assert names(seen) == ['zenity', 'gtk-launch'] and seen[1][1:] == ['omarchy-launch-editor.desktop', str(script)], seen
assert 'Open in editor' in seen[0], seen
seen = run(script, ZENITY_EXIT='0')
assert names(seen) == ['zenity', 'xdg-terminal-exec'] and os.access(script, os.X_OK), seen
print('PASS: a .sh is asked about (or opened in the editor), then runs in a terminal', flush=True)

py = made('report.py', text='#!/usr/bin/env python3\nprint(1)\n', mode=0o644)
seen = run(py)
assert seen == [['gtk-launch', 'omarchy-launch-editor.desktop', str(py)]], seen
py.chmod(0o755)
seen = run(py)
assert names(seen) == ['xdg-terminal-exec'], seen
print('PASS: a Python script opens in the editor, and runs once marked executable', flush=True)

lib = made('libz.so.1', '/usr/lib/libz.so.1', mode=0o644)
seen = run(lib)
assert names(seen) == ['notify-send'] and 'library' in seen[0][-1], seen
print('PASS: a library is not run', flush=True)

other = made('blob.AppImage', '/usr/bin/true', mode=0o644)
seen = run(other, WAYLAND_DISPLAY='', DISPLAY='')
assert seen == [] and not os.access(other, os.X_OK), seen
print('PASS: with no display to ask on, nothing runs', flush=True)

# ---------- The association ----------
mimeapps = home / '.config/mimeapps.list'
mimeapps.write_text('[Default Applications]\napplication/x-shellscript=omarchy-launch-editor.desktop\ntext/html=firefox.desktop\n')
subprocess.run([sys.executable, '-I', str(OPEN), 'associate', 'on'], env=ENV, check=True)
text = mimeapps.read_text()
assert 'application/x-shellscript=windows-like-open.desktop' in text and 'application/vnd.appimage=windows-like-open.desktop' in text, text
assert 'text/html=firefox.desktop' in text and 'omarchy-launch-editor' not in text, text
entry = home / '.local/share/applications/windows-like-open.desktop'
assert f'Exec={REPO / "bin/omarchy-windows-like"} open %f' in entry.read_text() and 'NoDisplay=true' in entry.read_text()
assert subprocess.run(['xdg-mime', 'query', 'default', 'application/x-pie-executable'], env=ENV, capture_output=True,
                      text=True).stdout.strip() == 'windows-like-open.desktop'
# xdg-open and xdg-mime pass over a command in quotes, for the system's default.
assert subprocess.run(['xdg-mime', 'query', 'default', 'application/x-shellscript'], env=ENV, capture_output=True,
                      text=True).stdout.strip() == 'windows-like-open.desktop'
print('PASS: on, the entry opens programs and scripts; other types are left alone', flush=True)

# ---------- From File Explorer, which opens files with gio ----------
runner = stubs / 'windows-run'
runner.write_text(RECORD)
runner.chmod(0o755)
types = re.search(r'pub const TYPES.*?\];', (REPO / 'compat/src/associate.rs').read_text(), re.S).group(0)
types = re.findall(r'"([^"]+)"', types)
(entry.parent / 'windows-like-run.desktop').write_text(
  f'[Desktop Entry]\nType=Application\nName=Windows program\nExec={runner} run %f\nNoDisplay=true\nMimeType={";".join(types)};\n')
mimeapps.write_text(text + ''.join(f'{t}=windows-like-run.desktop\n' for t in types))


def opened(path, *command, **env):
  calls.write_text('')
  subprocess.run([*command, str(path)], env=dict(ENV, **env), check=True, timeout=30)
  for _ in range(50):
    time.sleep(.1)
    if calls.read_text():
      break
  time.sleep(.3)
  return [json.loads(line) for line in calls.read_text().splitlines()]


pe = bytearray(b'MZ' + bytes(510))
pe[60:64] = (128).to_bytes(4, 'little')
pe[128:134] = b'PE\0\0\x64\x86'
for name, data in (('set up.exe', bytes(pe)), ('old.exe', b'MZ' + bytes(4096)), ('setup.msi', b'x'), ('go.bat', b'echo hi\r\n'),
                   ('Game.lnk', b'x'), ('keys.reg', b'x')):
  (files / name).write_bytes(data)
  assert opened(files / name, 'gio', 'open') == [['windows-run', 'run', str(files / name)]], (name, calls.read_text())
print('PASS: gio open gives Windows programs, installers, batch files and shortcuts to the runner', flush=True)
assert names(opened(cli, 'gio', 'open')) == ['xdg-terminal-exec']
assert opened(gui, 'gio', 'open') == [['uwsm-app', '--', str(gui)]]
assert names(opened(image, 'gio', 'open')) == ['uwsm-app']
assert names(opened(script, 'gio', 'open')) == ['xdg-terminal-exec']
print('PASS: gio open runs Linux programs, AppImages and scripts', flush=True)
mimeapps.write_text(text)

subprocess.run([sys.executable, '-I', str(OPEN), 'associate', 'on'], env=ENV, check=True)
assert mimeapps.read_text() == text, 'on twice is on once'
before = json.loads((home / '.local/state/omarchy-windows-like/open-before.json').read_text())
assert before['lines'] == {'application/x-shellscript': 'omarchy-launch-editor.desktop'}, before
subprocess.run([sys.executable, '-I', str(OPEN), 'associate', 'off'], env=ENV, check=True)
text = mimeapps.read_text()
assert 'windows-like-open' not in text and 'application/x-shellscript=omarchy-launch-editor.desktop' in text, text
assert 'text/html=firefox.desktop' in text and not entry.exists(), text
print('PASS: off puts back what opened them before', flush=True)

(home / '.config/omarchy-windows-like').mkdir()
(home / '.config/omarchy-windows-like/settings.json').write_text(json.dumps({'files': {'runPrograms': False}}))
subprocess.run([sys.executable, '-I', str(OPEN), 'associate', 'auto'], env=ENV, check=True)
assert 'windows-like-open' not in mimeapps.read_text()
print('PASS: files.runPrograms false keeps it off', flush=True)

shutil.rmtree(tmp)
print('ALL PASS', flush=True)
