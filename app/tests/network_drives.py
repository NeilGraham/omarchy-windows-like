"""Network drives against real servers: runs network_tests with an SFTP server
(right here, and as if 30 ms away) and an FTP one with a password, on a session
bus and a gvfs of their own. Your keys, known hosts and keyring aren't touched.

Usage: python -I app/tests/network_drives.py [test name...]
"""
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import servers  # noqa: E402

build = HERE.parent / 'build/network-tests'
build.mkdir(parents=True, exist_ok=True)
subprocess.run(['qmake6', str(HERE / 'network_tests.pro')], cwd=build, check=True, stdout=subprocess.DEVNULL)
made = subprocess.run(['make', f'-j{os.cpu_count()}'], cwd=build, capture_output=True, text=True)
if made.returncode:
  sys.exit('\n'.join(l for l in made.stderr.splitlines() if 'error' in l) or made.stderr)

base = Path(tempfile.mkdtemp(prefix='owl-net-'))
server = None
runtime = base / 'run'
try:
  data, ftproot = base / 'data', base / 'ftp'
  (data / 'many').mkdir(parents=True)
  ftproot.mkdir()
  for i in range(1000):
    (data / 'many' / f'{i}.txt').write_text('x')
  (data / 'way').symlink_to('many')
  runtime.mkdir(mode=0o700)
  (base / 'home').mkdir()
  server = servers.sshd(base / 'ssh', 2299)
  servers.slow_way(2298, 2299, 15)
  servers.ftp(2297, ftproot, 'bob', 's3cret', rate=30 << 20)
  env = {k: v for k, v in os.environ.items() if not k.startswith(('XDG_', 'WAYLAND', 'HYPR'))}
  env.pop('DISPLAY', None)
  env |= {'HOME': str(base / 'home'), 'XDG_RUNTIME_DIR': str(runtime), 'OWL_NET_DATA': str(data), 'OWL_NET_FTP': '2297', 'OWL_NET_FTPROOT': str(ftproot)}
  env = servers.place(base, env, {'near': 2299, 'far': 2298})
  code = subprocess.run(['dbus-run-session', '--', str(build / 'network_tests'), *sys.argv[1:]], env=env, timeout=500).returncode
finally:
  if server:
    server.terminate()
  subprocess.run(['fusermount3', '-uz', str(runtime / 'gvfs')], stderr=subprocess.DEVNULL)
  shutil.rmtree(base, ignore_errors=True)
sys.exit(code)
