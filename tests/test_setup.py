"""Setup, first-run and refresh, without touching anything real: a clone of
this checkout in a scratch home, the prebuilt parts served from a folder on
a local web server (OWL_PREBUILT_URL), and stubs for what would reach the
desktop or the system (hyprctl, omarchy, pacman, sudo, notify-send, the
terminal). PATH holds the stubs and only the real tools setup needs, so
there is no compiler and no cargo: what isn't prebuilt fails as it would on
a machine without them.

Usage: python -I tests/test_setup.py <folder with the prebuilt files>
  (as a run of the Prebuilt workflow leaves them: gh run download <id>)
The plugin's file is looked for under the Hyprland version it names, which
the stub pacman reports as installed.
"""
import functools
import hashlib
import http.server
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
REAL_TOOLS = ('bash', 'sh', 'env', 'jq', 'curl', 'git', 'sha256sum', 'sha1sum', 'awk', 'sed', 'grep', 'find', 'mktemp',
              'date', 'stat', 'cat', 'mv', 'rm', 'cp', 'mkdir', 'chmod', 'ln', 'install', 'readlink', 'dirname',
              'basename', 'uname', 'tr', 'head', 'tail', 'sort', 'printf', 'sleep', 'touch', 'cut', 'wc', 'id',
              'python3', 'setsid', 'tee', 'ls', 'cmp', 'xargs', 'diff', 'tar', 'zstd', 'uniq', 'true', 'false')

failures = []


def check(what, ok, detail=''):
  print(('ok    ' if ok else 'FAIL  ') + what + (f'\n      {detail}' if detail and not ok else ''))
  if not ok:
    failures.append(what)


class Quiet(http.server.SimpleHTTPRequestHandler):
  served = []

  def log_message(self, *args):
    Quiet.served.append(self.path)


def serve(folder):
  server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), functools.partial(Quiet, directory=str(folder)))
  threading.Thread(target=server.serve_forever, daemon=True).start()
  return server, f'http://127.0.0.1:{server.server_address[1]}'


STUBS = {
  # No Hyprland session: hyprctl fails, as setup sees it outside one.
  'hyprctl': 'exit 1',
  'omarchy': 'echo "omarchy $*" >> "$STUB_LOG"; [ "$1 $2" = "pkg add" ] && exit 0; exit 0',
  'omarchy-shell': 'echo "omarchy-shell $*" >> "$STUB_LOG"; exit 1',
  'sudo': 'echo "sudo $*" >> "$STUB_LOG"; [ "$1" = -v ] && exit 0; exec "$@"',
  'pacman': '''echo "pacman $*" >> "$STUB_LOG"
case "$1" in
  -Q) case "$2" in
        hyprland) echo "hyprland $(cat "$STUB_DIR/hyprland-version")" ;;
        windows-like-settings) [ -f "$STUB_DIR/app-installed" ] && echo "windows-like-settings 0.3.0-1" || exit 1 ;;
        *) exit 1 ;;
      esac ;;
  -Qq) exit 1 ;;
  -U) tar -tf "$3" .PKGINFO >/dev/null 2>&1 || { echo "not a package: $3" >&2; exit 1; }
      cp "$3" "$STUB_DIR/installed.pkg.tar.zst"; touch "$STUB_DIR/app-installed" ;;
esac''',
  'notify-send': 'echo "notify-send $*" >> "$STUB_LOG"; cat "$STUB_DIR/notification-answer" 2>/dev/null; exit 0',
  'xdg-terminal-exec': 'echo "xdg-terminal-exec $*" >> "$STUB_LOG"',
  'xdg-mime': 'exit 0',
}


def wait_for(condition, seconds=5):
  """For what is started detached (the terminal)."""
  import time
  end = time.monotonic() + seconds
  while time.monotonic() < end and not condition():
    time.sleep(0.05)


def sha(path):
  return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def main(prebuilt_dir):
  files = {p.name: p for p in Path(prebuilt_dir).rglob('*') if p.is_file()}
  runner = next((p for n, p in files.items() if n.startswith('windows-like-compat-') and not n.endswith('.sha256')), None)
  app = next((p for n, p in files.items() if n.startswith('windows-like-settings-') and n.endswith('.pkg.tar.zst')), None)
  plugin = next((p for n, p in files.items() if n.startswith('drag-events-') and n.endswith('.so')), None)
  if not (runner and app and plugin):
    sys.exit(f'{prebuilt_dir} lacks one of the runner, the app and the plugin')
  hyprland = plugin.name.split('-hyprland-', 1)[1][:-3]

  scratch = Path(tempfile.mkdtemp(prefix='owl-setup-test-'))
  try:
    served = scratch / 'served'
    served.mkdir()
    for p in files.values():
      shutil.copy(p, served / p.name)
    server, url = serve(served)

    # This checkout as a clean clone (committed state), as omarchy plugin add makes one.
    clone = scratch / 'plugin'
    subprocess.run(['git', 'clone', '-q', str(REPO), str(clone)], check=True)
    stub_dir = scratch / 'stubs'
    bin_dir = scratch / 'bin'
    stub_dir.mkdir()
    bin_dir.mkdir()
    for name, body in STUBS.items():
      (bin_dir / name).write_text('#!/bin/sh\n' + body + '\n')
      (bin_dir / name).chmod(0o755)
    for tool in REAL_TOOLS:
      found = shutil.which(tool)
      if found and not (bin_dir / tool).exists():
        (bin_dir / tool).symlink_to(found)
    (stub_dir / 'hyprland-version').write_text(hyprland + '\n')
    log = scratch / 'stubs.log'
    home = scratch / 'home'
    (home / '.config/hypr').mkdir(parents=True)
    (home / '.config/hypr/hyprland.lua').write_text('-- a test config\n')
    (home / '.bashrc').write_text('')
    # As Omarchy 4 has it (the shell's own settings).
    (home / '.config/omarchy').mkdir(parents=True)
    (home / '.config/omarchy/shell.json').write_text('{"bar": {"layout": {"left": [], "center": [], "right": []}}, "dock": {}}')
    env = {'HOME': str(home), 'PATH': str(bin_dir), 'OWL_PREBUILT_URL': url, 'STUB_LOG': str(log), 'STUB_DIR': str(stub_dir),
           'LANG': 'C.UTF-8', 'OWL_COMPAT_NOTIFY': '0', 'TMPDIR': str(scratch)}
    cli = clone / 'bin/omarchy-windows-like'
    lib = home / '.local/lib/omarchy-windows-like'
    state = home / '.local/state/omarchy-windows-like'
    compat_bin = clone / 'compat/target/release/windows-like-compat'

    def run(*args, **more):
      return subprocess.run([str(a) for a in args], env={**env, **more}, capture_output=True, text=True, timeout=300,
                            stdin=subprocess.DEVNULL)

    def logged():
      return log.read_text() if log.exists() else ''

    names = {p: run(clone / 'bin/prebuilt', 'name', p).stdout.strip() for p in ('runner', 'app', 'plugin')}
    check('the clone names the prebuilt files served', names['runner'] == runner.name and names['app'] == app.name
          and names['plugin'] == plugin.name, f'{names} vs {runner.name}, {app.name}, {plugin.name}')

    # ---------- setup --yes, everything prebuilt ----------
    result = run(cli, 'setup', '--yes')
    out = result.stdout + result.stderr
    check('setup --yes succeeds without a compiler or cargo', result.returncode == 0, out[-2000:])
    check('the plugin is the prebuilt one', (lib / 'drag-events.so').is_file() and sha(lib / 'drag-events.so') == sha(plugin))
    check('it is kept for the exact Hyprland package', (lib / 'built-for').read_text().strip() == hyprland
          if (lib / 'built-for').exists() else False)
    check('the runner is the prebuilt one', compat_bin.is_file() and sha(compat_bin) == sha(runner))
    check('the Settings app was installed from its prebuilt package',
          (stub_dir / 'installed.pkg.tar.zst').exists() and sha(stub_dir / 'installed.pkg.tar.zst') == sha(app), out[-800:])
    check('the password was asked for once, before installing', logged().count('sudo -v') == 1, logged())
    check('what runs Windows programs was installed', 'omarchy pkg add' in logged() and 'umu-launcher' in logged(), logged())
    record = json.loads((state / 'setup.json').read_text()) if (state / 'setup.json').exists() else {}
    check('setup keeps a record, with the app it installed', record.get('app') == app.name and record.get('version'), record)
    check('Hyprland is hooked up', 'require("hypr.windows-like")' in (home / '.config/hypr/hyprland.lua').read_text())
    hook = home / '.config/omarchy/hooks/post-update.d/omarchy-windows-like-rebuild'
    check('the post-update hook is in place', hook.is_file())
    check('nothing was built', 'Building' not in out, out)

    # ---------- the runner's launcher ----------
    result = run(clone / 'bin/windows-like-compat', 'compat', 'layers', '--json')
    check('the runner runs through its launcher', result.returncode == 0 and '"proton"' in result.stdout, result.stderr)
    # A new version (sources newer than the build), with no build of it published.
    (clone / 'compat/src/lib.rs').write_text((clone / 'compat/src/lib.rs').read_text() + '\n// changed\n')
    before = len(Quiet.served)
    result = run(clone / 'bin/windows-like-compat', 'compat', 'layers', '--json')
    check('changed sources, no prebuilt and no cargo: the build there is runs on', result.returncode == 0, result.stderr)
    asked = len(Quiet.served) - before
    run(clone / 'bin/windows-like-compat', 'compat', 'layers', '--json')
    check('and the server is not asked again right away', len(Quiet.served) - before == asked, Quiet.served[before:])
    subprocess.run(['git', '-C', str(clone), 'checkout', '-q', '--', 'compat/src/lib.rs'], check=True)

    # A download that doesn't match its checksum is not used.
    compat_bin.unlink(missing_ok=True)
    (served / (runner.name + '.sha256')).write_text('0' * 64 + '  x\n')
    (clone / 'compat/target/release/.prebuilt-failed').unlink(missing_ok=True)
    result = run(clone / 'bin/windows-like-compat', 'compat', 'help')
    check('a download that fails its checksum is thrown away', not compat_bin.exists() and result.returncode != 0
          and 'checksum' in result.stderr and 'omarchy pkg add rust' in result.stderr, result.stderr)
    shutil.copy(files[runner.name + '.sha256'], served / (runner.name + '.sha256'))
    (clone / 'compat/target/release/.prebuilt-failed').unlink(missing_ok=True)
    result = run(clone / 'bin/windows-like-compat', 'compat', 'help')
    check('and fetched again once it checks out', result.returncode == 0 and compat_bin.is_file(), result.stderr)

    # ---------- after an omarchy update: the hook ----------
    (lib / 'built-for').write_text('0.0.1-1\n')
    result = run(hook)
    check('the hook gets the plugin for the Hyprland now installed', result.returncode == 0
          and (lib / 'built-for').read_text().strip() == hyprland, result.stdout + result.stderr)
    (stub_dir / 'hyprland-version').write_text('9.9.9-1\n')
    log.write_text('')
    result = run(hook)
    check('a Hyprland with no build yet and no compiler: said, not failed', result.returncode == 0
          and 'Windows-like snapping is off for now' in logged(), result.stdout + result.stderr + logged())
    (stub_dir / 'hyprland-version').write_text(hyprland + '\n')

    # ---------- refresh (the shell runs first-run at each start) ----------
    (lib / 'built-for').write_text('0.0.1-1\n')
    log.write_text('')
    result = run(cli, 'first-run')
    check('first-run when set up refreshes: the plugin for this Hyprland', result.returncode == 0
          and (lib / 'built-for').read_text().strip() == hyprland, result.stderr)
    check('and asks nothing', 'notify-send' not in logged(), logged())
    # A newer app than the one installed, published.
    record = json.loads((state / 'setup.json').read_text())
    record['app'] = 'windows-like-settings-older-x86_64.pkg.tar.zst'
    (state / 'setup.json').write_text(json.dumps(record))
    (stub_dir / 'notification-answer').write_text('install\n')
    log.write_text('')
    run(cli, 'refresh')
    wait_for(lambda: 'install-app' in logged())
    check('a newer Settings app is offered', 'Settings has an update' in logged() and 'install-app' in logged(), logged())
    log.write_text('')
    run(cli, 'refresh')
    check('once', 'notify-send' not in logged(), logged())

    # ---------- first-run before setup ----------
    home2 = scratch / 'home2'
    (home2 / '.config/hypr').mkdir(parents=True)
    (home2 / '.config/hypr/hyprland.lua').write_text('')
    (stub_dir / 'notification-answer').write_text('setup\n')
    log.write_text('')
    result = run(cli, 'first-run', HOME=str(home2))
    wait_for(lambda: 'xdg-terminal-exec' in logged())
    check('not set up: a notification offers setup', 'Windows-like is almost ready' in logged(), logged())
    check('whose button runs setup in a terminal', 'xdg-terminal-exec' in logged() and ' setup' in logged(), logged())
    log.write_text('')
    run(cli, 'first-run', HOME=str(home2))
    check('asked once a day at most', 'notify-send' not in logged(), logged())

    # An install from before setup kept a record: noted, nothing asked.
    home3 = scratch / 'home3'
    (home3 / '.local/lib/omarchy-windows-like').mkdir(parents=True)
    shutil.copy(plugin, home3 / '.local/lib/omarchy-windows-like/drag-events.so')
    (home3 / '.local/lib/omarchy-windows-like/built-for').write_text(hyprland + '\n')
    log.write_text('')
    run(cli, 'first-run', HOME=str(home3))
    check('set up before records were kept: recorded, nothing asked', (home3 / '.local/state/omarchy-windows-like/setup.json').is_file()
          and 'notify-send' not in logged(), logged())

    # ---------- setup with nothing prebuilt for it ----------
    home4 = scratch / 'home4'
    (home4 / '.config/hypr').mkdir(parents=True)
    (home4 / '.config/hypr/hyprland.lua').write_text('')
    result = run(cli, 'setup', '--yes', HOME=str(home4), OWL_PREBUILT_URL=url + '/nothing-here')
    check('no prebuilt plugin and no compiler: setup says what to do', result.returncode != 0
          and 'base-devel' in result.stderr, result.stdout + result.stderr)

    # ---------- uninstall ----------
    result = run(cli, 'uninstall')
    check('uninstall removes setup\'s record', result.returncode == 0 and not (state / 'setup.json').exists(), result.stderr)
    server.shutdown()
  finally:
    shutil.rmtree(scratch, ignore_errors=True)

  print(f'\n{len(failures)} failed' if failures else '\nall passed')
  sys.exit(1 if failures else 0)


if __name__ == '__main__':
  if len(sys.argv) != 2:
    sys.exit(__doc__)
  main(sys.argv[1])
