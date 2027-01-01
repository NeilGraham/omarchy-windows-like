"""A network drive that stops answering must not take the programs with it. An
SFTP drive is connected in File Explorer, then gvfs's folder is frozen (the
process that answers for it is stopped, as when a server hangs): the window
goes on, shows that it waits, and closes; Task Manager, Settings, the desktop
and a new File Explorer open.

Usage: python -I app/tests/frozen_drive.py [artifacts-dir]   (after app/bin/build)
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

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-frozen').resolve()
APP = REPO / 'app/build/windows-like-settings'
CONFIG = '''
hl.window_rule({ name = "test-float", enabled = false })
hl.config({ input = { follow_mouse = 2 }, misc = { focus_on_activate = true } })
hl.window_rule({ name = "apps", match = { class = "^windows-like-.*$", modal = false }, float = true, size = { 1000, 640 }, move = { 120, 60 } })
'''

with Nested(artifacts, extra_config=CONFIG) as n:
  base, home = n.scratch / 'net', n.scratch / 'home'
  data = base / 'srv'
  (data / 'Photos').mkdir(parents=True)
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
  procs, frozen, logins = [], [], []

  def start(*args):
    proc = subprocess.Popen([str(APP), *args], env=env, stdout=log, stderr=log)
    procs.append(proc)
    return proc

  def window(proc):
    return next((c for c in n.clients() if c['pid'] == proc.pid), None)

  def until(ok, timeout=8):
    end = time.time() + timeout
    while time.time() < end:
      if ok():
        return True
      time.sleep(.1)
    return False

  def where(proc):
    """What a stuck one is waiting in."""
    out = subprocess.run(['gdb', '-p', str(proc.pid), '-batch', '-ex', 'bt 14'], capture_output=True, text=True, timeout=60).stdout if os.environ.get('OWL_BT') else ''
    return Path(f'/proc/{proc.pid}/wchan').read_text() + '\n' + '\n'.join(l for l in out.splitlines() if l.startswith('#'))

  failed = []
  def expect(what, true, proc=None):
    print('PASS:' if true else 'FAIL:', what, where(proc) if proc and not true and proc.poll() is None else '', flush=True)
    if not true:
      n.capture('failed-' + str(len(failed)))
      failed.append(what)

  try:
    explorer = start('--file-explorer', 'this-pc')
    until(lambda: window(explorer))
    time.sleep(2)
    row = 333 + 32 * (len([c for c in json.loads(subprocess.check_output([str(APP), '--this-pc-json'], text=True, env=dict(os.environ, QT_QPA_PLATFORM='offscreen')))['drives'] if c['kind'] != 'windows']) + 2)
    n.pointer([f'move 210 {row - 3}', 'wait 60', f'move 210 {row}', 'wait 60', 'down', 'wait 50', 'up', 'wait 300'])
    expect('the drive opens', until(lambda: 'srv' in window(explorer)['title']), explorer)
    time.sleep(1)
    for p in Path('/proc').glob('[0-9]*/cmdline'):
      try:
        if b'gvfsd-fuse' in p.read_bytes() and str(n.scratch).encode() in p.read_bytes() or b'gvfsd-sftp' in p.read_bytes() and str(n.scratch).encode() in (p.parent / 'environ').read_bytes():
          (logins if b'/gvfsd-sftp/' in p.read_bytes() else frozen).append(int(p.parent.name))
      except OSError:
        pass
    assert len(frozen) >= 2, frozen
    # Another program with a folder there open: Task Manager looks at what
    # each has open.
    drive = Path(env['XDG_RUNTIME_DIR']) / 'gvfs/sftp:host=far'
    procs.append(subprocess.Popen(['sleep', '600'], stdin=os.open(str(drive) + str(data), os.O_RDONLY)))
    for pid in frozen:
      os.kill(pid, signal.SIGSTOP)
    time.sleep(12)  # the drives are looked at again meanwhile, twice

    n.capture('frozen')
    # gvfs is stuck, as a search of the whole computer leaves it. File
    # Explorer has its own connection: the drive goes on as ever.
    (data / 'Photos/Summer').mkdir()
    n.shortcut('F5')
    time.sleep(1)
    n.capture('refreshed')
    n.shortcut('Control_L', 'l')
    n.key(str(drive) + str(data / 'Photos'))
    n.shortcut('Return')
    expect('a folder on the drive opens', until(lambda: 'Photos' in window(explorer)['title'], 4), explorer)
    time.sleep(1)
    n.capture('on-the-drive')
    n.shortcut('Control_L', 'Shift_L', 'n')
    expect('a new folder is made there', until(lambda: len(list((data / 'Photos').iterdir())) == 2, 5), explorer)
    time.sleep(.5)
    n.shortcut('Escape')
    time.sleep(.5)
    n.capture('made')
    # The server silent as well: ssh's processes too, File Explorer's own among them.
    for p in Path('/proc').glob('[0-9]*/cmdline'):
      try:
        if b'/gvfsd-sftp/' in p.read_bytes() and str(n.scratch).encode() in (p.parent / 'environ').read_bytes():
          frozen.append(int(p.parent.name))
          os.kill(frozen[-1], signal.SIGSTOP)
      except OSError:
        pass
    os.kill(server.pid, signal.SIGSTOP)
    n.shortcut('F5')
    time.sleep(2)
    n.capture('waiting')
    n.shortcut('Control_L', 'f')
    n.key('photo')
    time.sleep(3)
    n.shortcut('Escape')
    n.shortcut('Control_L', 'l')
    n.key(str(home / 'Documents'))
    n.shortcut('Return')
    expect('File Explorer goes on to another folder', until(lambda: 'Documents' in window(explorer)['title']), explorer)
    # (In the same program, whose windows are all there are.)
    other = start('--file-explorer', 'this-pc')
    titled = lambda name: next((c for c in n.clients() if c['title'].startswith(name)), None)
    expect('another File Explorer opens', until(lambda: titled('This PC')), explorer)
    expect('in the program that is there', until(lambda: other.poll() == 0), other)
    time.sleep(6)
    n.capture('another')
    n.ctl('dispatch', f'hl.dsp.window.close({{ window = "address:{titled("This PC")["address"]}" }})') if titled('This PC') else None
    expect('and closes', until(lambda: not titled('This PC')), explorer)
    time.sleep(1)
    n.shortcut('Alt_L', 'Up')
    expect('and the first one goes on', until(lambda: titled('home')), explorer)
    n.ctl('dispatch', f'hl.dsp.window.close({{ window = "address:{window(explorer)["address"]}" }})')
    expect('the first one closes', until(lambda: explorer.poll() is not None), explorer)
    for name, args in (('Task Manager', ['--task-manager']), ('Settings', ['--page', 'system/storage'])):
      proc = start(*args)
      expect(f'{name} opens', until(lambda: window(proc)), proc)
      time.sleep(3)
      if window(proc):
        n.capture(name.replace(' ', '-'))
        n.ctl('dispatch', f'hl.dsp.window.close({{ window = "address:{window(proc)["address"]}" }})')
      expect(f'{name} closes', until(lambda: proc.poll() is not None), proc)
    desktop = start('--desktop')
    expect('the desktop is there', until(lambda: 'windows-like-desktop' in n.ctl('layers')), desktop)
    time.sleep(6)
    desktop.terminate()
    expect('and ends when asked', until(lambda: desktop.poll() is not None), desktop)
    print('ALL PASS' if not failed else f'{len(failed)} FAILED', flush=True)
  finally:
    for pid in frozen:
      try:
        os.kill(pid, signal.SIGCONT)
      except ProcessLookupError:
        pass
    os.kill(server.pid, signal.SIGCONT)
    time.sleep(1)
    for proc in procs:
      proc.kill()
    server.terminate()
    bus.terminate()
    time.sleep(1)
    for line in Path('/proc/mounts').read_text().splitlines():
      if str(n.scratch) in line.split()[1]:
        subprocess.run(['fusermount3', '-uz', line.split()[1]])
sys.exit(bool(failed))
