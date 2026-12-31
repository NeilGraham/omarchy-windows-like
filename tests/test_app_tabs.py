"""A program's own tabs in the title bar (native/drag-events/apptabs.cpp), as any
program might have them, and what a broken one can't do: a stand-in for one
talks to the socket for a foot window, says nonsense, takes no answers, and goes
in the middle of things. Beside a window that is a tab itself, both are in one
strip.

Usage: python -I tests/test_app_tabs.py native/drag-events/drag-events.so [artifacts-dir]
"""
import json
import socket
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from nested import Nested, TITLEBARS  # noqa: E402

plugin = Path(sys.argv[1]).resolve()
artifacts = Path(sys.argv[2] if len(sys.argv) > 2 else '/tmp/owl-app-tabs').resolve()
CONFIG = f'''hl.config({{ input = {{ follow_mouse = 2 }}, group = {{ auto_group = false, groupbar = {{ enabled = false }} }} }})
hl.window_rule({{ name = "all", match = {{ class = ".*" }}, float = true }})
hl.plugin.load("{TITLEBARS}")
'''


def check(what, ok, got=None):
  assert ok, f'{what}: {got}'
  print(f'PASS: {what}', flush=True)


with Nested(artifacts, extra_config=CONFIG) as n:
  n.load_plugin(plugin)
  time.sleep(1)
  path = Path(n.env['XDG_RUNTIME_DIR']) / 'hypr' / n.env['HYPRLAND_INSTANCE_SIGNATURE'] / '.wl-tabs.sock'

  def connect():
    s = socket.socket(socket.AF_UNIX)
    s.settimeout(3)
    s.connect(str(path))
    return s

  def alive():
    n.ctl('version')
    return n.compositor.poll() is None

  s = connect()
  check('it says hello, and that tabs are shown', s.recv(100) == b'hello\t1\t1\n')
  for nonsense in (b'\n\n\t\t\n', b'tabs\n', b'tabs\t1\n', b'tabs\t1\t0\t0\n', b'tabs\tx\t0\t0\t1\ta\tb\n', b'tabs\t1\t0\t99\t1\ta\tb\n',
                   b'tabs\t1\t0\t0\t1\ta\n', b'tabs\t1\t0\t-1\t1\ta\tb\n', b'tabs\t1\t0\t0\t99999999999999\ta\tb\n', b'none\t77\n', b'\\\n', b'\xff\xfe\x00\n',
                   b'tabs\t4294967295\t0\t0' + b'\t1\ta\tb' * 2000 + b'\n'):
    s.sendall(nonsense)
  time.sleep(.3)
  check('nonsense does nothing', alive() and json.loads(n.ctl('windowslike-tabs')) == [])
  big = connect()
  try:
    for _ in range(40):
      big.sendall(b'x' * 100000)
  except OSError:
    pass
  time.sleep(.3)
  check('a line without end is let go of', alive())
  many = [connect() for _ in range(60)]
  for m in many:
    m.close()
  time.sleep(.3)
  check('many come and go', alive())
  w = n.open_window(title='one', app_id='one')
  s.sendall(b''.join(b'tabs\t%d\t0\t0\t1\ta\tb\n' % i for i in range(1, 60)))
  time.sleep(.3)
  check("another process's window is not its to have tabs for", alive() and not any(t['own'] >= 0 for b in json.loads(n.ctl('windowslike-tabs')) for t in b['tabs']))
  n.ctl('plugin', 'unload', str(plugin))
  time.sleep(.5)
  check('the plugin goes with one connected', alive() and not path.exists())
  n.load_plugin(plugin)
  time.sleep(.5)
  s = connect()
  check('and is back', s.recv(100).startswith(b'hello'))
  print('ALL PASS', flush=True)
