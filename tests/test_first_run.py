"""The shell plugin runs first-run from its own folder a few seconds after the
shell starts (finishing setup after omarchy plugin add, refreshing after an
update), and doesn't when OWL_NO_FIRST_RUN is set, as the other tests set it.
The plugin's folder is a stand-in whose bin/omarchy-windows-like only notes
that it ran.

Usage: python -I tests/test_first_run.py [artifacts-dir]
"""
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from nested import Nested  # noqa: E402

artifacts = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/owl-test-first-run')
QML = HERE.parent / 'WindowsLike.qml'


def stand_in():
  folder = Path(tempfile.mkdtemp(prefix='owl-first-run-'))
  (folder / 'bin').mkdir()
  script = folder / 'bin' / 'omarchy-windows-like'
  script.write_text(f'#!/bin/sh\necho "$@" >> "{folder}/ran"\n')
  script.chmod(0o755)
  return folder


def ran(folder, wait):
  deadline = time.time() + wait
  while time.time() < deadline:
    if (folder / 'ran').exists():
      return (folder / 'ran').read_text().split()
    time.sleep(.2)
  return None


for asked, wait in ((True, 15), (False, 10)):
  folder = stand_in()
  env = {'OWL_TEST_SOURCE_DIR': str(folder)}
  if asked:
    env['OWL_NO_FIRST_RUN'] = ''
  with Nested(artifacts) as n:
    n.start_shell(QML, env=env)
    got = ran(folder, wait)
  if asked:
    assert got == ['first-run'], got
    print('PASS: a few seconds after the shell starts, the plugin runs first-run from its own folder', flush=True)
  else:
    assert got is None, got
    print('PASS: with OWL_NO_FIRST_RUN set, it does not', flush=True)
print('ALL PASS')
