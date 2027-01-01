"""Paths on a network drive, as people write them: the address bar has
sftp://far/srv, goes to one typed (connecting first, and to a file's own
program), and a right-click on it or on a file copies the other ways to write
it; Ctrl + Shift + C the usual one.

Usage: python -I app/tests/network_addresses.py [artifacts-dir]   (after app/bin/build)
"""
import json
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(REPO / 'tests'), str(REPO / 'app/tests')]
os.environ['OWL_HEADLESS'] = '1'
import servers  # noqa: E402
from nested import Nested  # noqa: E402

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-network-addresses').resolve()
APP = REPO / 'app/build/windows-like-settings'
CONFIG = '''
hl.window_rule({ name = "test-float", enabled = false })
hl.config({ input = { follow_mouse = 2 }, misc = { focus_on_activate = true } })
hl.window_rule({ name = "apps", match = { class = "^windows-like-.*$", modal = false }, float = true, size = { 1000, 640 }, move = { 120, 60 } })
'''

with Nested(artifacts, extra_config=CONFIG) as n:
  base, home = n.scratch / 'net', n.scratch / 'home'
  data = base / 'srv'
  (data / 'Photos/My trip').mkdir(parents=True)
  (data / 'notes.txt').write_text('x')
  (home / 'Documents').mkdir(parents=True)
  (home / 'Downloads').mkdir()
  state = home / '.local/state/omarchy'
  state.mkdir(parents=True)
  (state / 'current').symlink_to(Path.home() / '.local/state/omarchy/current')
  server = servers.sshd(base / 'ssh', 2299)
  env = dict(n.env, HOME=str(home), QT_QPA_PLATFORM='wayland', TMPDIR=str(n.scratch), QT_FORCE_STDERR_LOGGING='1')
  for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XDG_CACHE_HOME', 'DISPLAY'):
    env.pop(name, None)
  env = servers.place(base, env, {'far': 2299})
  # The server known already: nothing to ask about.
  (base / 'known').write_text('far.example ' + ' '.join((base / 'ssh/host.pub').read_text().split()[:2]) + '\n')
  config = home / '.config/omarchy-windows-like'
  config.mkdir(parents=True)
  (config / 'network-drives.json').write_text(json.dumps({'version': 1, 'drives': [
    {'id': 'one', 'name': 'far', 'protocol': 'sftp', 'sshHost': 'far', 'folder': str(data)}]}))
  bus = subprocess.Popen(['dbus-daemon', '--session', '--print-address', '--nofork'], env=env, stdout=subprocess.PIPE, text=True)
  env['DBUS_SESSION_BUS_ADDRESS'] = bus.stdout.readline().strip()
  log = (artifacts / 'app.log').open('w')
  app = subprocess.Popen([str(APP), '--file-explorer', 'this-pc'], env=env, stdout=log, stderr=log)
  n._clients.append(app)

  def title():
    return next((c['title'] for c in n.clients() if c['title'].endswith('File Explorer')), '')

  def until(ok, timeout=8):
    end = time.time() + timeout
    while time.time() < end:
      if ok():
        return True
      time.sleep(.05)
    return False

  def expect(what, true, got=''):
    n.capture('last')
    assert true, f'{what}: {got}'
    print('PASS:', what, flush=True)

  def clipboard():
    time.sleep(.25)
    return subprocess.run(['wl-paste', '-n'], env=n.env, capture_output=True, text=True, timeout=5).stdout

  def go(text):
    n.shortcut('Control_L', 'l')
    n.key(text)
    n.shortcut('Return')

  def right(x, y):
    n.pointer([f'move {x - 3} {y}', 'wait 60', f'move {x} {y}', 'wait 60', 'rdown', 'wait 50', 'rup', 'wait 700'])

  try:
    until(title)
    time.sleep(2)
    # A server that takes its time: the window says what it waits for, goes on
    # meanwhile, and can give up.
    os.kill(server.pid, signal.SIGSTOP)
    go('sftp://far' + str(data / 'Photos'))
    time.sleep(.6)
    n.capture('0-connecting')
    expect('connecting opens no window of its own', len(n.clients()) == 1, n.clients())
    go(str(home / 'Documents'))
    expect('and the window goes on', until(lambda: title().startswith('Documents')), title())
    os.kill(server.pid, signal.SIGCONT)
    time.sleep(3)
    expect('one gone somewhere else meanwhile stays there', title().startswith('Documents'), title())
    n.capture('0-connected')
    go('sftp://far' + str(data / 'Photos'))
    expect('an address typed connects to its server and goes there', until(lambda: title().startswith('Photos')), title())
    n.shortcut('Control_L', 'l')
    n.shortcut('Control_L', 'c')
    expect('the address bar has it as it is written', clipboard() == 'sftp://far' + str(data / 'Photos'), clipboard())
    n.shortcut('Escape')
    go('far:' + str(data))
    expect("one written as scp has it is gone to", until(lambda: title().startswith('srv')), title())
    go('"sftp://far' + str(data) + '/Photos/My%20trip/"')
    expect('and one with a space in it', until(lambda: title().startswith('My trip')), title())
    time.sleep(.5)
    n.capture('1-trail')
    n.shortcut('Control_L', 'Shift_L', 'c')
    expect('Ctrl + Shift + C copies the address', clipboard() == f'sftp://far{data}/Photos/My%20trip', clipboard())
    right(760, 171)
    n.capture('2-menu')
    for key in ('Down', 'Down', 'Right'):
      n.shortcut(key)
      time.sleep(.25)
    time.sleep(.5)
    n.capture('3-versions')
    n.shortcut('Down')
    n.shortcut('Return')
    expect('a right-click on it copies it for scp', clipboard() == f"'far:{data}/Photos/My trip'", clipboard())
    right(760, 171)
    n.shortcut('Down')
    n.shortcut('Return')
    expect('or as the address', clipboard() == f'sftp://far{data}/Photos/My%20trip', clipboard())
    go('sftp://far' + str(data) + '/nowhere')
    time.sleep(1)
    expect('one that isn\'t there says so', title().startswith('My trip'), title())
    n.capture('4-nowhere')
    go(str(home / 'Documents'))
    until(lambda: title().startswith('Documents'))
    n.shortcut('Control_L', 'Shift_L', 'c')
    expect('a folder here is copied as ever', clipboard() == f'"{home}/Documents"', clipboard())
    go('sftp://bob@elsewhere.example:2222/srv')
    expect('a server that isn\'t known can be added', until(lambda: any('Add a network' in c['title'] for c in n.clients())), n.clients())
    time.sleep(.6)
    n.capture('5-add')
    print('ALL PASS', flush=True)
  finally:
    app.kill()
    server.terminate()
    bus.terminate()
    time.sleep(1)
    for line in Path('/proc/mounts').read_text().splitlines():
      if str(n.scratch) in line.split()[1]:
        subprocess.run(['fusermount3', '-uz', line.split()[1]])
