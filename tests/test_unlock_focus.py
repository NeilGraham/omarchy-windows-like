"""After the lock screen, the window used last has the keyboard again, wherever
the pointer is; and a click in a window that lost the keyboard gives it back.

Hyprland takes the keyboard from the window as the screen locks but goes on
counting it as the active one. Unlocked with the pointer over the wallpaper or
the taskbar, it gave the keyboard to nobody, and with follow_mouse = 2 (a
Windows workspace) a click in the window did nothing about it, as that window
was "active" already: only its title bar or tab brought the keyboard back.

Usage: python -I tests/test_unlock_focus.py native/drag-events/drag-events.so [artifacts-dir]
"""
import json
import os
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
os.environ['OWL_HEADLESS'] = '1'
from nested import Nested  # noqa: E402

plugin = Path(sys.argv[1]).resolve()
artifacts = Path(sys.argv[2] if len(sys.argv) > 2 else '/tmp/owl-unlock-focus').resolve()

# A wallpaper, as on a real desktop (with none, Hyprland drops the active window
# too and a click does bring it back), and a lock screen.
LOCKER = '''
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
ShellRoot {
  PanelWindow {
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Background
    color: "#204060"
  }
  WlSessionLock {
    id: lock
    WlSessionLockSurface { color: "#101010"; Item { anchors.fill: parent; focus: true } }
  }
  IpcHandler {
    target: "lock"
    function set(on: bool): void { lock.locked = on }
    function secure(): bool { return lock.secure }
  }
}
'''


def locker(*argv):
  return subprocess.run(['qs', '-p', str(qml), 'ipc', 'call', 'lock', *argv], env=n.env, capture_output=True, text=True, timeout=5).stdout.strip()


def wait(what, ok, timeout=8):
  end = time.time() + timeout
  while not ok():
    assert time.time() < end, what
    time.sleep(.1)


def lock_and_unlock():
  locker('set', 'true')
  wait('the screen locks', lambda: locker('secure') == 'true')
  time.sleep(.5)
  locker('set', 'false')
  wait('the screen unlocks', lambda: locker('secure') == 'false')
  time.sleep(.5)


def typed(text):
  """What reaches the window of the letters typed now."""
  before = out.read_text() if out.exists() else ''
  n.key(text + '\n')
  time.sleep(.3)
  return (out.read_text() if out.exists() else '')[len(before):].strip()


failed = []


def check(what, ok):
  print('PASS:' if ok else 'FAIL:', what, flush=True)
  if not ok:
    failed.append(what)


with Nested(artifacts, extra_config='hl.config({ input = { follow_mouse = 2 } })\n') as n:
  n.load_plugin(plugin)
  n.ctl('eval', 'hl.config({ input = { follow_mouse = 2 } })')
  qml = n.scratch / 'locker.qml'
  qml.write_text(LOCKER)
  log = (artifacts / 'locker.log').open('w')
  n._clients.append(subprocess.Popen(['qs', '-p', str(qml)], env=n.env, stdout=log, stderr=log))
  wait('the locker starts', lambda: locker('secure') == 'false')
  out = n.scratch / 'typed'
  w = n.open_window(title='terminal', command=('sh', '-c', f'while read -r line; do echo "$line" >> {out}; done'))
  inside = [w['at'][0] + w['size'][0] // 2, w['at'][1] + w['size'][1] // 2]
  n.pointer([f'move {inside[0]} {inside[1]}', 'wait 50', 'down', 'wait 50', 'up'])
  check('typing reaches the window', typed('first') == 'first')

  lock_and_unlock()
  check('unlocked with the pointer over the window, typing reaches it', typed('over') == 'over')

  n.pointer(['move 20 780', 'wait 50'])
  lock_and_unlock()
  check('unlocked with the pointer over the wallpaper, typing reaches it', typed('away') == 'away')
  n.pointer([f'move {inside[0]} {inside[1]}', 'wait 50', 'down', 'wait 50', 'up'])
  check('and after a click in it', typed('click') == 'click')
  assert json.loads(n.ctl('activewindow', '-j'))['address'] == w['address']
assert not failed, failed
print('ALL PASS', flush=True)
