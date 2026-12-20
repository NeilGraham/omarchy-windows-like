"""personalization.mode in a scratch home: apps told light or dark over the
theme's own, told again by the theme-set hook, and given back.

Usage: python -I tests/test_mode_setting.py
"""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_file_chooser_setting as base  # noqa: E402

check = base.check
base.STUBS['gsettings'] = 'echo "gsettings $*" >> "$STUB_LOG"'
base.STUBS['omarchy-theme-set-gnome'] = 'echo "theme-gnome" >> "$STUB_LOG"'


def main():
  with tempfile.TemporaryDirectory() as d:
    h = base.Home(d)
    hook = h.home / '.config/omarchy/hooks/theme-set.d/omarchy-windows-like-mode'

    def pick(mode):
      data = json.loads(h.settings.read_text()) if h.settings.exists() else {}
      data['personalization'] = {'mode': mode}
      h.settings.parent.mkdir(parents=True, exist_ok=True)
      h.settings.write_text(json.dumps(data))
      h.log.write_text('')
      result = h.run('apply')
      return result.stderr + h.log.read_text()

    said = pick('theme')
    check("the theme's mode: nothing touched", not hook.exists() and 'gsettings' not in said and 'theme-gnome' not in said, said)
    said = pick('light')
    check('light: apps are told', 'color-scheme prefer-light' in said and 'gtk-theme Adwaita\n' in said, said)
    check('light: a hook keeps it', hook.exists())
    h.log.write_text('')
    env = {'HOME': str(h.home), 'PATH': str(h.stubs), 'STUB_LOG': str(h.log), 'STUB_DIR': str(h.root)}
    subprocess.run(['bash', str(hook), 'nord'], env=env, check=True, timeout=30)
    check('a theme change: told again', 'color-scheme prefer-light' in h.log.read_text(), h.log.read_text())
    said = pick('dark')
    check('dark: apps are told', 'color-scheme prefer-dark' in said and 'gtk-theme Adwaita-dark' in said, said)
    said = pick('theme')
    check("back to the theme's", not hook.exists() and 'theme-gnome' in said, said)
    pick('light')
    h.log.write_text('')
    h.run('uninstall')
    check('uninstall gives it back', not hook.exists() and 'theme-gnome' in h.log.read_text(), h.log.read_text())
  print('FAILED: ' + ', '.join(base.failures) if base.failures else 'all passed')
  return 1 if base.failures else 0


if __name__ == '__main__':
  sys.exit(main())
