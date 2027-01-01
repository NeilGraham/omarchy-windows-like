"""Network drives in File Explorer on a real compositor: added from This PC's
right-click menu with an SSH host, the question about an unknown server, its
folders in the tree at the left, a copy down and up in the transfer window, an
FTP server that asks for its password (wrong, then right), and disconnecting.

Usage: python -I app/tests/network_onscreen.py [artifacts-dir]   (after app/bin/build)
"""
import json
import os
import subprocess
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(REPO / 'tests'), str(REPO / 'app/tests')]
os.environ['OWL_HEADLESS'] = '1'
import servers  # noqa: E402
from nested import Nested  # noqa: E402

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-network').resolve()
APP = REPO / 'app/build/windows-like-settings'
CONFIG = '''
hl.window_rule({ name = "test-float", enabled = false })
hl.config({ input = { follow_mouse = 2 }, misc = { focus_on_activate = true }, decoration = { rounding = 8, dim_modal = false } })
hl.window_rule({ name = "explorer", match = { title = ".* - File Explorer" }, float = true, size = { 1040, 700 }, move = { 100, 60 } })
'''

with Nested(artifacts, extra_config=CONFIG) as n:
  base, home = n.scratch / 'net', n.scratch / 'home'
  data = base / 'srv'
  (data / 'Photos/2026/Summer').mkdir(parents=True)
  (data / 'Backups').mkdir()
  (data / 'movie.mkv').write_bytes(os.urandom(60 << 20))
  (home / 'Documents').mkdir(parents=True)
  (home / 'Downloads').mkdir()
  (home / 'Documents/report.bin').write_bytes(os.urandom(50 << 20))
  state = home / '.local/state/omarchy'
  state.mkdir(parents=True)
  (state / 'current').symlink_to(Path.home() / '.local/state/omarchy/current')
  # A login keyring that is there and open, as Omarchy sets one up.
  keyrings = home / '.local/share/keyrings'
  keyrings.mkdir(parents=True)
  keyrings.chmod(0o700)
  (keyrings / 'Default_keyring.keyring').write_text('[keyring]\ndisplay-name=Default keyring\nctime=0\nmtime=0\nlock-on-idle=false\nlock-after=false\n')
  (keyrings / 'default').write_text('Default_keyring')
  server = servers.sshd(base / 'ssh', 2299)
  servers.slow_way(2298, 2299, 15)
  servers.ftp(2297, data, 'bob', 's3cret')
  env = dict(n.env, HOME=str(home), QT_QPA_PLATFORM='wayland', TMPDIR=str(n.scratch), QT_FORCE_STDERR_LOGGING='1')
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XDG_CACHE_HOME', 'DISPLAY'):
    env.pop(name, None)
  env = servers.place(base, env, {'home': 2298})
  log = (artifacts / 'app.log').open('w')
  app = subprocess.Popen(['dbus-run-session', '--', str(APP), '--file-explorer', 'this-pc'], env=env, stdout=log, stderr=log)
  time.sleep(3.5)

  def window(title):
    return next((c for c in n.clients() if title in c['title']), None)

  def wait(title, there=True, timeout=12):
    end = time.time() + timeout
    while time.time() < end:
      if bool(window(title)) == there:
        time.sleep(.5)
        return True
      time.sleep(.05)
    return False

  def click(x, y, button='', times=1):
    n.pointer([f'move {x} {y - 4}', 'wait 60', f'move {x} {y}', 'wait 60'] + [f'{button}down', 'wait 50', f'{button}up', 'wait 90'] * times + ['wait 500'])

  def expect(what, true, detail=''):
    if not true:
      n.capture('failed')
      raise AssertionError(f'{what} {detail}')
    print('PASS:', what, flush=True)

  def add():
    click(178, 333)
    click(900, 640, 'r')
    n.shortcut('Down')
    n.shortcut('Return')
    return wait('Add a network drive')

  def row(name, top=333):
    """Where a drive kept is, under Network at the left (the drives of this PC are above)."""
    local = len([c for c in json.loads(subprocess.check_output([str(APP), '--this-pc-json'], text=True, env=dict(os.environ, QT_QPA_PLATFORM='offscreen')))['drives'] if c['kind'] != 'windows'])
    return top + 32 * (local + 2 + name)

  try:
    expect('This PC has "Add a network drive" in its right-click menu', add())
    expect('with the keyboard in it', window('Add a network')['focusHistoryID'] == 0)
    n.shortcut('Tab')
    n.key(str(data))
    n.capture('editor')
    n.shortcut('Return')
    expect('an unknown server is asked about', wait('Connect to this server?'))
    n.capture('question')
    n.shortcut('Shift_L', 'Tab')
    n.shortcut('Return')
    expect('then its folder opens', wait('srv - File Explorer'), n.clients())
    for _ in range(20):  # (the question's window fades first)
      if len(n.clients()) == 1:
        break
      time.sleep(.1)
    expect('and nothing else is left open', len(n.clients()) == 1)

    click(127, row(0))
    time.sleep(1)
    n.capture('tree')

    click(500, 310)
    n.shortcut('Control_L', 'c')
    n.shortcut('Control_L', 'l')
    n.key(str(home / 'Downloads'))
    n.shortcut('Return')
    time.sleep(.8)
    n.shortcut('Control_L', 'v')
    expect('a copy from it has its window', wait('% complete', timeout=5))
    n.capture('download')
    wait('% complete', False, 40)
    expect('and arrives whole', (home / 'Downloads/movie.mkv').read_bytes() == (data / 'movie.mkv').read_bytes())

    click(178, 288)
    click(500, 246)
    n.shortcut('Control_L', 'c')
    click(184, row(0))
    time.sleep(1)
    click(500, 246, times=2)
    expect('a folder on it opens', wait('Backups - File Explorer'))
    n.shortcut('Control_L', 'v')
    expect('a copy to it has its window too', wait('% complete', timeout=5))
    wait('% complete', False, 40)
    time.sleep(1)
    expect('and arrives whole', os.listdir(data / 'Backups') == ['report.bin']
           and (data / 'Backups/report.bin').read_bytes() == (home / 'Documents/report.bin').read_bytes(), os.listdir(data / 'Backups'))

    # Closed again, its row alone.
    click(127, row(0))
    add()
    n.shortcut('Shift_L', 'Tab')
    n.shortcut('Shift_L', 'Tab')
    n.shortcut('Down')
    n.shortcut('Tab')
    for text in ('127.0.0.1', '2297', 'bob'):
      n.key(text)
      if text != 'bob':
        n.shortcut('Tab')
    n.capture('ftp')
    n.shortcut('Return')
    expect('FTP asks for the password it wasn\'t given', wait('Sign in to 127.0.0.1'), n.clients())
    n.key('wrong')
    n.shortcut('Return')
    time.sleep(1.5)
    expect('and again when it is wrong', wait('Sign in to 127.0.0.1'))
    n.capture('again')
    n.key('s3cret')
    n.shortcut('Return')
    expect('then opens', wait('Sign in to', False) and wait('Add a network drive', False), n.clients())
    time.sleep(1)
    n.capture('ftp-open')
    kept = (home / '.config/omarchy-windows-like/network-drives.json').read_text()
    expect('both are kept, no password among them', len(json.loads(kept)['drives']) == 2 and 's3cret' not in kept and 'wrong' not in kept)

    click(184, row(1), 'r')
    n.capture('menu')
    for _ in range(7):
      n.shortcut('Down')
    n.shortcut('Return')
    expect('Disconnect goes back to This PC', wait('This PC - File Explorer'), n.clients())
    n.capture('disconnected')
    click(184, row(1), times=2)
    expect('and connecting again needs no password: it was saved', wait('127.0.0.1 - File Explorer', timeout=8) or window('/ - File Explorer') or len(n.clients()) == 1 and not window('This PC'), n.clients())
    n.capture('again-saved')
    print('ALL PASS', flush=True)
  finally:
    server.terminate()
    app.terminate()
    time.sleep(1)
    subprocess.run(['pkill', '-f', str(n.scratch) + '/gvfs'], stderr=subprocess.DEVNULL)
    for line in Path('/proc/mounts').read_text().splitlines():
      if str(n.scratch) in line.split()[1]:
        subprocess.run(['fusermount3', '-uz', line.split()[1]])
