"""files.fileManager and the portal's file dialogs, without touching anything
real: bin/omarchy-windows-like apply (and uninstall) run in a scratch home,
with stubs for what would reach the session (systemctl, hyprctl, omarchy,
xdg-mime, busctl), and checked on what they leave in
~/.config/xdg-desktop-portal/hyprland-portals.conf, uwsm's env.d and the
systemd environment they asked for.

Usage: python -I tests/test_file_chooser_setting.py
"""
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
REAL_TOOLS = ('bash', 'sh', 'env', 'jq', 'awk', 'sed', 'grep', 'find', 'mktemp', 'date', 'stat', 'cat', 'mv', 'rm', 'cp',
              'mkdir', 'chmod', 'ln', 'readlink', 'dirname', 'basename', 'uname', 'tr', 'head', 'tail', 'sort', 'printf',
              'touch', 'cut', 'wc', 'id', 'tee', 'ls', 'cmp', 'diff', 'uniq', 'true', 'false', 'sleep', 'python3')

STUBS = {
  'hyprctl': 'exit 1',
  'omarchy': 'echo "omarchy $*" >> "$STUB_LOG"; exit 0',
  'omarchy-shell': 'exit 1',
  'busctl': 'echo "busctl $*" >> "$STUB_LOG"',
  'xdg-mime': '''case "$1" in
  query) cat "$STUB_DIR/folders" 2>/dev/null ;;
  default) echo "$2" > "$STUB_DIR/folders" ;;
esac''',
  'systemctl': '''echo "systemctl $*" >> "$STUB_LOG"
env_file="$STUB_DIR/systemd-env"
touch "$env_file"
case "$2" in
  show-environment) cat "$env_file" ;;
  set-environment) shift 2; for kv in "$@"; do grep -v "^${kv%%=*}=" "$env_file" > "$env_file.new"; echo "$kv" >> "$env_file.new"; mv "$env_file.new" "$env_file"; done ;;
  unset-environment) shift 2; for k in "$@"; do grep -v "^$k=" "$env_file" > "$env_file.new"; mv "$env_file.new" "$env_file"; done ;;
esac
exit 0''',
}

failures = []


def check(what, ok, detail=''):
  print(('ok    ' if ok else 'FAIL  ') + what + (f'\n      {detail}' if detail and not ok else ''))
  if not ok:
    failures.append(what)


class Home:
  def __init__(self, root):
    self.root = Path(root)
    self.home = self.root / 'home'
    self.home.mkdir()
    self.stubs = self.root / 'bin'
    self.stubs.mkdir()
    self.log = self.root / 'stub.log'
    self.log.write_text('')
    for tool in REAL_TOOLS:
      found = shutil.which(tool)
      if found:
        (self.stubs / tool).symlink_to(found)
    for name, body in STUBS.items():
      path = self.stubs / name
      path.write_text('#!/bin/bash\n' + body + '\n')
      path.chmod(0o755)
    # What the Settings app's package would have put there.
    self.entry = self.root / 'windows-like-file-explorer.desktop'
    self.entry.write_text('[Desktop Entry]\nName=File Explorer\n')
    self.portal = self.root / 'windowslike.portal'
    self.portal.write_text('[portal]\n')
    self.conf = self.home / '.config/xdg-desktop-portal/hyprland-portals.conf'
    self.env_file = self.home / '.config/uwsm/env.d/50-windows-like-file-chooser'
    self.settings = self.home / '.config/omarchy-windows-like/settings.json'
    # Omarchy's shell settings, which apply lays the taskbar out in.
    (self.home / '.config/omarchy').mkdir(parents=True)
    (self.home / '.config/omarchy/shell.json').write_text('{}\n')

  def run(self, *args):
    env = {'HOME': str(self.home), 'PATH': str(self.stubs), 'STUB_LOG': str(self.log), 'STUB_DIR': str(self.root),
           'OWL_FILE_EXPLORER_ENTRY': str(self.entry), 'OWL_CHOOSER_PORTAL': str(self.portal), 'LANG': 'C.UTF-8'}
    return subprocess.run([str(REPO / 'bin/omarchy-windows-like'), *args], env=env, capture_output=True, text=True, timeout=120)

  def pick(self, manager):
    data = json.loads(self.settings.read_text()) if self.settings.exists() else {}
    data.setdefault('files', {})['fileManager'] = manager
    self.settings.parent.mkdir(parents=True, exist_ok=True)
    self.settings.write_text(json.dumps(data))

  def restarts(self):
    return self.log.read_text().count('try-restart xdg-desktop-portal.service')

  def systemd_env(self):
    path = self.root / 'systemd-env'
    return path.read_text() if path.exists() else ''


ORIGINAL = ('# my portals\n[preferred]\ndefault=hyprland;gtk\norg.freedesktop.impl.portal.FileChooser=folio;gtk\n'
            'org.freedesktop.impl.portal.Secret=gnome-keyring\n\n[other]\norg.freedesktop.impl.portal.FileChooser=keep\n')


def main():
  with tempfile.TemporaryDirectory() as scratch:
    h = Home(scratch)
    h.conf.parent.mkdir(parents=True)
    h.conf.write_text(ORIGINAL)
    h.pick('explorer')
    result = h.run('apply')
    text = h.conf.read_text()
    check('apply: File Explorer first, Files and GTK after it',
          'org.freedesktop.impl.portal.FileChooser=windowslike;folio;gtk\n' in text, text + result.stderr)
    check('apply: the rest of the file as it was',
          text == ORIGINAL.replace('FileChooser=folio;gtk', 'FileChooser=windowslike;folio;gtk'), text)
    check('apply: the portal restarted to read it', h.restarts() == 1, h.log.read_text())
    check('apply: GTK apps ask the portal from now', 'GTK_USE_PORTAL=1' in h.systemd_env() and 'GDK_DEBUG=portals' in h.systemd_env(),
          h.systemd_env())
    check('apply: and from the next login (uwsm env.d)', h.env_file.exists() and 'export GTK_USE_PORTAL=1' in h.env_file.read_text())

    h.run('apply')
    check('apply again: nothing changed, no restart', h.restarts() == 1 and h.conf.read_text() == text, h.log.read_text())

    h.pick('files')
    h.run('apply')
    check('Files picked: the file put back byte for byte', h.conf.read_text() == ORIGINAL, h.conf.read_text())
    check('Files picked: the portal restarted again', h.restarts() == 2)
    check('Files picked: the variables gone', 'GTK_USE_PORTAL' not in h.systemd_env() and 'GDK_DEBUG' not in h.systemd_env()
          and not h.env_file.exists(), h.systemd_env())

    # A GDK_DEBUG of the user's own stays.
    (h.root / 'systemd-env').write_text('GDK_DEBUG=events\n')
    h.pick('explorer')
    h.run('apply')
    check('a GDK_DEBUG of your own is kept beside portals', 'GDK_DEBUG=events,portals' in h.systemd_env(), h.systemd_env())
    h.pick('files')
    h.run('apply')
    check('and left as it was after', h.systemd_env().strip() == 'GDK_DEBUG=events', h.systemd_env())

  with tempfile.TemporaryDirectory() as scratch:
    h = Home(scratch)
    h.pick('explorer')
    h.run('apply')
    check('no file: made with the defaults and File Explorer',
          h.conf.exists() and h.conf.read_text() == '[preferred]\ndefault=hyprland;gtk\norg.freedesktop.impl.portal.FileChooser=windowslike\n',
          h.conf.read_text() if h.conf.exists() else 'missing')
    result = h.run('uninstall')
    check('uninstall: the preference taken out again', h.conf.exists() and 'FileChooser' not in h.conf.read_text(),
          (h.conf.read_text() if h.conf.exists() else 'missing') + result.stderr)
    check('uninstall: the variables gone', not h.env_file.exists() and 'GTK_USE_PORTAL' not in h.systemd_env())

  with tempfile.TemporaryDirectory() as scratch:
    # Without the portal file (an older Settings app), nothing changes.
    h = Home(scratch)
    h.portal.unlink()
    h.conf.parent.mkdir(parents=True)
    h.conf.write_text(ORIGINAL)
    h.pick('explorer')
    h.run('apply')
    check('no backend installed: the file untouched', h.conf.read_text() == ORIGINAL and h.restarts() == 0)

  # xdg-desktop-portal finds a backend by its file's name (less .portal), so
  # the name apply writes must be the packaged file's: windows-like.portal
  # once made the preference name nothing, and Folio answered instead.
  packaged = [p.stem for p in (REPO / 'app/pkgbuild').glob('*.portal')]
  script = (REPO / 'bin/omarchy-windows-like').read_text()
  check('the preference names the packaged portal file', packaged == ['windowslike'] and 'want="windowslike' in script
        and 'portals/windowslike.portal}' in script, str(packaged))
  print('FAILED: ' + ', '.join(failures) if failures else 'all passed')
  return 1 if failures else 0


if __name__ == '__main__':
  sys.exit(main())
