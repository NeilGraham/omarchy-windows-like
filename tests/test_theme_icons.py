"""Settings' icon on the taskbar keeps up with the theme: Omarchy's real shell
in a nested Hyprland and a scratch home gets themes one right after another,
and the icons must end up in the last one's accent, with none of an earlier
theme's left. Nothing touches the real session.

Usage: python -I tests/test_theme_icons.py native/drag-events/drag-events.so [artifacts-dir] [plugin-checkout]
"""
import base64
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from nested import Nested, TITLEBARS  # noqa: E402

plugin = Path(sys.argv[1]).resolve()
artifacts = Path(sys.argv[2] if len(sys.argv) > 2 else '/tmp/owl-theme-icons').resolve()
repo = Path(sys.argv[3] if len(sys.argv) > 3 else HERE.parent).resolve()
home = artifacts / 'home'
shutil.rmtree(home, ignore_errors=True)
real = Path(os.environ['HOME'])
(home / '.config/omarchy/plugins').mkdir(parents=True)
(home / '.local/share').mkdir(parents=True)
(home / '.local/state/omarchy').mkdir(parents=True)
shutil.copy(real / '.config/omarchy/shell.json', home / '.config/omarchy/shell.json')
shutil.copytree(real / '.local/state/omarchy/current', home / '.local/state/omarchy/current', symlinks=True)
(home / '.config/omarchy/plugins/io.github.neilgraham.windows-like').symlink_to(repo)
settings = home / '.config/omarchy-windows-like/settings.json'
settings.parent.mkdir(parents=True)
APPS = ['windows-like-settings', 'windows-like-file-explorer', 'windows-like-task-manager']
settings.write_text(json.dumps({'taskbar': {'pinned': APPS}}))
stubs = artifacts / 'stubs'
shutil.rmtree(stubs, ignore_errors=True)
stubs.mkdir()
for name in ('omarchy', 'hyprctl', 'systemctl', 'gsettings', 'xdg-mime'):
  (stubs / name).write_text('#!/bin/sh\nexit 0\n')
  (stubs / name).chmod(0o755)
env = dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'), XDG_DATA_HOME=str(home / '.local/share'),
           XDG_STATE_HOME=str(home / '.local/state'), PATH=f'{stubs}:{os.environ["PATH"]}')
subprocess.run([str(repo / 'bin/omarchy-windows-like'), 'apply'], env=env, check=True, capture_output=True)

colors = (home / '.local/state/omarchy/current/theme/colors.toml').read_text()
BURST = ['#c02020', '#20c020', '#2020c0', '#c0c020', '#20c0c0', '#c020c0']
BURSTS = 24
# Where each icon is on the taskbar (1280x800, three pins), and its size.
ICONS = {'Settings': 625, 'File Explorer': 668, 'Task Manager': 712}


def themed(accent):
  # A theme changes its accent and its text at once, as two changes to the shell.
  text = '#' + accent[5:7] + accent[1:5]
  lines = []
  for line in colors.splitlines():
    key = line.split('=')[0].strip()
    lines.append(f'{key} = "{accent}"' if key == 'accent' else f'{key} = "{text}"' if key in ('foreground', 'bright_foreground') else line)
  return base64.b64encode('\n'.join(lines).encode()).decode()


def lit(accent):
  """The icons' upper half: the accent, 0.3 of the way to white (Glyphs.js)."""
  return tuple(round(v + (255 - v) * .3) for v in bytes.fromhex(accent[1:]))


def behind(image, accent):
  """The icons not in this accent."""
  out = []
  for name, x in ICONS.items():
    raw = subprocess.run(['magick', str(image), '-crop', f'26x26+{x}+764', '+repage', '-depth', '8', 'rgb:-'], capture_output=True, check=True).stdout
    want = lit(accent)
    if sum(all(abs(raw[i + c] - want[c]) <= 3 for c in range(3)) for i in range(0, len(raw), 3)) < 15:
      out.append(name)
  return out


extra = f'''
hl.plugin.load("{TITLEBARS}")
o = o or {{ window = function() end, bind = function(k, d, a, opts) hl.bind(k, a, opts or {{ description = d }}) end,
            rebind = function(k, d, a, opts) hl.bind(k, a, opts or {{ description = d }}) end }}
dofile("{repo / 'hypr/windows-like.lua'}")
'''
wrong = []
with Nested(artifacts, extra_config=extra, extra_env={'OMARCHY_WINDOWS_LIKE_NATIVE': str(plugin),
                                                      'OMARCHY_WINDOWS_LIKE_SETTINGS': str(home / '.config/omarchy-windows-like/settings.lua')}) as n:
  shell_env = dict(n.env, HOME=str(home), XDG_DATA_HOME=str(home / '.local/share'), XDG_STATE_HOME=str(home / '.local/state'),
                   OMARCHY_PATH='/usr/share/omarchy', OWL_NO_FIRST_RUN='1')
  log = (artifacts / 'omarchy-shell.log').open('w')
  shell = subprocess.Popen(['quickshell', '-n', '-p', '/usr/share/omarchy/shell'], env=shell_env, stdout=log, stderr=log)
  n._clients.append(shell)
  for _ in range(100):
    if json.loads(n.ctl('monitors', '-j'))[0]['reserved'] != [0, 0, 0, 0]:
      break
    time.sleep(.2)
  time.sleep(2)
  for attempt in range(BURSTS):
    at = attempt % len(BURST)
    burst = BURST[at:] + BURST[:at]
    for accent in burst:
      subprocess.run(['quickshell', 'ipc', '--pid', str(shell.pid), 'call', 'shell', 'applyTheme', themed(accent), ''],
                     env=shell_env, capture_output=True, timeout=10)
    # Right as soon as they're drawn; an icon left behind stays behind.
    until = time.monotonic() + 3
    while True:
      n.capture('burst')
      late = behind(artifacts / 'burst.png', burst[-1])
      if not late or time.monotonic() > until:
        break
      time.sleep(.1)
    if late:
      shutil.copy(artifacts / 'burst.png', artifacts / f'behind-{attempt}.png')
      wrong.append((attempt, burst[-1], ', '.join(late)))
  shell.terminate()
  log.close()
for attempt, accent, late in wrong:
  print(f'burst {attempt}, ending in {accent}: left behind: {late}')
print(f'FAIL  icons left behind after {len(wrong)} of {BURSTS} bursts' if wrong else f'ok    every icon ends in the last theme, {BURSTS} bursts of {len(BURST)}')
sys.exit(bool(wrong))
