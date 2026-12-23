"""The taskbar keeps its windows when the workspace shown is renumbered. As a
monitor drops off and comes back, Omarchy gives its workspaces other numbers
and then their own again (monitor-workspaces.lua). Quickshell can be left with
a workspace of the wrong number for what the display shows, where no window
is: only pins showed, as if nothing was open. Omarchy's real shell in a nested
Hyprland, as test_moved_windows.py runs it.

Usage: python -I tests/test_renumbered_workspace.py [artifacts-dir]
"""
import json
import os
import resource
import shutil
import socket
import subprocess
import sys
import threading
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
sys.path.insert(0, str(HERE))
os.environ['OWL_HEADLESS'] = '1'  # an output hyprctl can remove
from nested import Nested  # noqa: E402

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-renumbered-workspace').resolve()
real_home = Path(os.environ['HOME'])
home = artifacts / 'home'
shutil.rmtree(home, ignore_errors=True)
(home / '.config/omarchy/plugins').mkdir(parents=True)
(home / '.local/state/omarchy').mkdir(parents=True)
shutil.copy(real_home / '.config/omarchy/shell.json', home / '.config/omarchy/shell.json')
(home / '.config/omarchy/plugins/io.github.neilgraham.windows-like').symlink_to(REPO)
(home / '.local/state/omarchy/current').symlink_to(real_home / '.local/state/omarchy/current')
settings = home / '.config/omarchy-windows-like/settings.json'
settings.parent.mkdir(parents=True)
settings.write_text(json.dumps({'taskbar': {'style': 'classic', 'position': 'bottom', 'pinned': []}}))
stubs = artifacts / 'stubs'
shutil.rmtree(stubs, ignore_errors=True)
stubs.mkdir()
for name in ('omarchy', 'hyprctl', 'gsettings'):
  (stubs / name).write_text('#!/bin/sh\nexit 0\n')
  (stubs / name).chmod(0o755)
subprocess.run([str(REPO / 'bin/omarchy-windows-like'), 'apply'], check=True,
               env=dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'), XDG_DATA_HOME=str(home / '.local/share'), XDG_STATE_HOME=str(home / '.local/state'), PATH=f'{stubs}:{os.environ["PATH"]}'))


def no_core():
  resource.setrlimit(resource.RLIMIT_CORE, (0, 0))


def bar_there():
  monitors = json.loads(n.ctl('monitors', '-j'))
  return any(m['name'] == 'OWL' and m['reserved'] != [0, 0, 0, 0] for m in monitors)


def wait(what, ok, timeout=10):
  end = time.time() + timeout
  while not ok():
    assert shell.poll() is None, f'{what}: the shell died ({shell.returncode})'
    assert time.time() < end, what
    time.sleep(.05)


def button_seen():
  """Whether an app's button follows Start and the desktops: the taskbar is one flat color without."""
  shot = subprocess.run(['grim', '-g', f'92,{n.height - 38} 32x32', '-t', 'ppm', '-'], env=n.env, capture_output=True, check=True).stdout
  pixels = shot[-32 * 32 * 3:]
  return len({pixels[i:i + 3] for i in range(0, len(pixels), 3)}) > 10


def renumber(old, new):
  n.ctl('dispatch', 'hl.dsp.workspace.change_id({ workspace = "%d", id = %d })' % (old, new))


def shown():
  return [(m['name'], m['activeWorkspace']['id']) for m in json.loads(n.ctl('monitors', '-j'))]


class HeldBack:
  """Hyprland's socket as the shell sees it, whose lists of windows can be held back."""

  def __init__(self, n):
    real = n.scratch / 'hypr' / n.env['HYPRLAND_INSTANCE_SIGNATURE']
    self.real = str(real / '.socket.sock')
    self.signature = 'held'
    mine = n.scratch / 'hypr' / self.signature
    mine.mkdir()
    (mine / '.socket2.sock').symlink_to(real / '.socket2.sock')
    self.caught = threading.Event()
    self.free = threading.Event()
    self.free.set()
    self.server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    self.server.bind(str(mine / '.socket.sock'))
    self.server.listen(64)
    threading.Thread(target=self.serve, daemon=True).start()

  def hold(self):
    self.caught.clear()
    self.free.clear()

  def release(self):
    self.free.set()

  def serve(self):
    while True:
      asker, _ = self.server.accept()
      threading.Thread(target=self.pass_on, args=(asker,), daemon=True).start()

  def pass_on(self, asker):
    try:
      with asker, socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as hyprland:
        request = asker.recv(65536)
        hyprland.connect(self.real)
        hyprland.sendall(request)
        reply = b''
        while chunk := hyprland.recv(65536):
          reply += chunk
        if request == b'j/clients' and not self.free.is_set():
          self.caught.set()
          self.free.wait(10)
        asker.sendall(reply)
    except OSError:
      pass  # the shell went away


with Nested(artifacts) as n:
  held = HeldBack(n)
  shell_log = (artifacts / 'omarchy-shell.log').open('w')
  shell = subprocess.Popen(['quickshell', '-n', '-p', '/usr/share/omarchy/shell'], env=dict(n.env, HOME=str(home), OMARCHY_PATH='/usr/share/omarchy', HYPRLAND_INSTANCE_SIGNATURE=held.signature,
                                    QT_LOGGING_RULES='quickshell.hyprland.ipc.debug=true'),
                           stdout=shell_log, stderr=shell_log, preexec_fn=no_core)
  n._clients.append(shell)
  wait('the bar is there', bar_there, 20)
  time.sleep(2)
  window = n.open_window('app', app_id='omacalc')
  time.sleep(1)
  wait('a window has its button', button_seen)
  print('ok: a window has its button', flush=True)
  first = shown()[0][1]

  # Renumbered where it is, and back, at once and with time in between.
  for i, pause in enumerate((0, .02, .1, 1)):
    renumber(first, 12)
    time.sleep(pause)
    renumber(12, first)
    time.sleep(1.2)
    n.capture(f'renumbered-{i}')
    assert button_seen(), f'after {pause}s as workspace 12, the window has its button ({shown()})'
  renumber(first, 12)
  time.sleep(1.2)
  n.capture('renumbered-stays')
  assert button_seen(), f'on a workspace that stays renumbered, the window has its button ({shown()})'
  renumber(12, first)
  time.sleep(1.2)
  print('ok: a renumbered workspace keeps its buttons', flush=True)

  # The display drops off and comes back, its workspace renumbered meanwhile.
  for i, pause in enumerate((.05, .3, 1, 2.5)):
    n.ctl('output', 'create', 'headless', 'SPARE')
    time.sleep(.3)
    n.ctl('output', 'remove', 'OWL')
    renumber(first, 12)
    time.sleep(pause)
    n.ctl('output', 'create', 'headless', 'OWL')
    n.ctl('dispatch', 'hl.dsp.workspace.move({ workspace = "12", monitor = "OWL" })')
    renumber(12, first)
    n.ctl('dispatch', 'hl.dsp.focus({ workspace = "%d" })' % first)
    n.ctl('output', 'remove', 'SPARE')
    wait('the bar is back', bar_there)
    time.sleep(2)
    n.capture(f'display-back-{i}')
    assert shown() == [('OWL', first)], shown()
    assert n.client(window['address'])['workspace']['id'] == first
    assert button_seen(), f'after the display was gone {pause}s, the window has its button ({shown()})'
  print('ok: a display that comes back to a renumbered workspace keeps its buttons', flush=True)
  # As the shell is busy making its bars again, it reads a list of windows
  # Hyprland wrote before the renumbering after hearing of that: Quickshell
  # then makes up a workspace with the old name, and takes that for the one
  # shown. The list is held back on its way to the shell to have it so.
  n.ctl('output', 'create', 'headless', 'SPARE')
  n.ctl('eval', 'hl.monitor({ output = "SPARE", mode = "1280x800@60", position = "1280x0", scale = 1 })')
  time.sleep(1.5)
  n.ctl('dispatch', 'hl.dsp.focus({ monitor = "OWL" })')
  time.sleep(1)
  held.hold()
  n.ctl('dispatch', 'hl.dsp.focus({ monitor = "SPARE" })')
  n.ctl('dispatch', 'hl.dsp.focus({ monitor = "OWL" })')
  assert held.caught.wait(5), 'the shell asks for the windows'
  renumber(first, 12)
  time.sleep(.3)
  held.release()
  time.sleep(.3)
  renumber(12, first)
  n.ctl('dispatch', 'hl.dsp.focus({ monitor = "SPARE" })')
  time.sleep(.3)
  n.ctl('dispatch', 'hl.dsp.focus({ monitor = "OWL" })')
  time.sleep(1.5)
  n.capture('made-up-workspace')
  assert 'early init with address ""' in (artifacts / 'omarchy-shell.log').read_text(errors='replace'), 'Quickshell made up a workspace'
  assert ('OWL', first) in shown(), shown()
  assert button_seen(), f'with a workspace Quickshell made up, the window has its button ({shown()})'
  print('ok: a workspace Quickshell made up leaves the buttons there', flush=True)
  assert shell.poll() is None, 'the shell is still there'
  shell.terminate()
  shell_log.close()
print('all passed', flush=True)
