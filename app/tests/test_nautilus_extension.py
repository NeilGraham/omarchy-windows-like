"""The Files extension that says which Windows program created a file
(app/nautilus/windows-like-program.py), loaded the way Nautilus loads it and
given real files: one carrying the mark user.windows-like.program, with the
record of its install beside it, and one without.

Run: python -I app/tests/test_nautilus_extension.py

Nautilus' own typelib is used when it can be imported (it comes with Files;
the extension only runs inside Files where python-nautilus is installed),
else stand-ins for the gi modules. The files live in a temporary folder under
~/.cache, which unlike /tmp keeps extended attributes; nothing else is
touched, and nothing is launched.
"""
import importlib.util
import json
import os
import shutil
import sys
import tempfile
import types
import unittest
from pathlib import Path

# Loading the extension must leave nothing beside it.
sys.dont_write_bytecode = True
EXTENSION = Path(__file__).resolve().parents[1] / 'nautilus' / 'windows-like-program.py'
MARK = 'user.windows-like.program'


def real_nautilus():
  try:
    import gi
    gi.require_version('Nautilus', '4.1')
    from gi.repository import Nautilus  # noqa: F401
    return True
  except (ImportError, ValueError):
    return False


def stub_gi():
  """Just enough of gi for the extension to load and build its menu item."""
  class Object:
    def __init__(self, *args, **kwargs):
      pass

  class MenuItem:
    def __init__(self, name='', label='', tip='', icon=''):
      self.props = types.SimpleNamespace(name=name, label=label, tip=tip)
      self.handlers = []

    def connect(self, signal, handler, *args):
      self.handlers.append((signal, handler, args))

  gi = types.ModuleType('gi')
  gi.require_version = lambda *args: None
  repository = types.ModuleType('gi.repository')
  repository.GObject = types.SimpleNamespace(GObject=Object)
  repository.Gio = types.SimpleNamespace(Subprocess=types.SimpleNamespace(new=lambda *args: None),
                                         SubprocessFlags=types.SimpleNamespace(NONE=0))
  repository.Nautilus = types.SimpleNamespace(MenuProvider=type('MenuProvider', (), {}), MenuItem=MenuItem)
  gi.repository = repository
  sys.modules.update({'gi': gi, 'gi.repository': repository})


class FileInfo:
  """What Nautilus hands a menu provider: a file that knows where it is."""
  def __init__(self, path):
    self.path = str(path)

  def get_location(self):
    return types.SimpleNamespace(get_path=lambda: self.path)


class WindowsProgramMenuTest(unittest.TestCase):
  @classmethod
  def setUpClass(cls):
    cls.real = real_nautilus()
    if not cls.real:
      stub_gi()
    cache = Path(os.environ.get('XDG_CACHE_HOME') or Path.home() / '.cache')
    cache.mkdir(parents=True, exist_ok=True)
    cls.dir = Path(tempfile.mkdtemp(prefix='owl-nautilus-test-', dir=cache))
    # The runner's records, and a PATH with the Settings app on it but no
    # omarchy-windows-like and no uwsm-app: nothing of the real ones is asked.
    cls.saved = {k: os.environ.get(k) for k in ('OWL_STATE_DIR', 'PATH', 'OMARCHY_WINDOWS_LIKE_ROOT', 'HOME')}
    os.environ['OWL_STATE_DIR'] = str(cls.dir / 'state')
    os.environ['HOME'] = str(cls.dir / 'home')
    os.environ.pop('OMARCHY_WINDOWS_LIKE_ROOT', None)
    bin_dir = cls.dir / 'bin'
    bin_dir.mkdir()
    (bin_dir / 'windows-like-settings').write_text('#!/bin/sh\nexit 0\n')
    (bin_dir / 'windows-like-settings').chmod(0o755)
    os.environ['PATH'] = str(bin_dir)
    installs = cls.dir / 'state' / 'compat' / 'installs'
    installs.mkdir(parents=True)
    (installs / '7-zip.json').write_text(json.dumps({'id': '7-zip', 'name': '7-Zip 23.01 (x64)', 'files': []}))

    spec = importlib.util.spec_from_file_location('windows_like_program', EXTENSION)
    cls.module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(cls.module)
    cls.menu = cls.module.WindowsProgramMenu()

  @classmethod
  def tearDownClass(cls):
    for key, value in cls.saved.items():
      if value is None:
        os.environ.pop(key, None)
      else:
        os.environ[key] = value
    shutil.rmtree(cls.dir, ignore_errors=True)

  def marked(self, name, program):
    path = self.dir / name
    path.write_text('made by a Windows program\n')
    try:
      os.setxattr(path, MARK, program.encode())
    except OSError as error:
      self.skipTest(f'{self.dir} keeps no extended attributes: {error}')
    return path

  def test_a_marked_file_names_its_program_and_opens_its_files(self):
    path = self.marked('7z.dll', '7-zip')
    items = self.menu.get_file_items([FileInfo(path)])
    self.assertEqual(len(items), 1)
    self.assertEqual(items[0].props.label, 'Windows program: 7-Zip 23.01 (x64)')
    self.assertEqual(items[0].props.name, 'WindowsLike::Program')
    self.assertEqual(self.module.program_of(str(path)), '7-zip')
    self.assertEqual(self.module.settings_command('7-zip'),
                     ['windows-like-settings', '--page', 'compatibility/files/7-zip'])

  def test_older_nautilus_passes_a_window_first(self):
    path = self.marked('readme.txt', '7-zip')
    items = self.menu.get_file_items(object(), [FileInfo(path)])
    self.assertEqual([item.props.label for item in items], ['Windows program: 7-Zip 23.01 (x64)'])

  def test_a_program_without_a_record_goes_by_its_id(self):
    path = self.marked('save.dat', 'old-game-1a2b')
    items = self.menu.get_file_items([FileInfo(path)])
    self.assertEqual([item.props.label for item in items], ['Windows program: old-game-1a2b'])
    self.assertEqual(self.module.settings_command('old-game-1a2b')[-1], 'compatibility/files/old-game-1a2b')

  def test_a_file_without_the_mark_gets_nothing(self):
    path = self.dir / 'plain.txt'
    path.write_text('yours\n')
    self.assertIsNone(self.module.program_of(str(path)))
    self.assertEqual(self.menu.get_file_items([FileInfo(path)]), [])
    self.assertEqual(self.menu.get_file_items([FileInfo(self.dir / 'gone.txt')]), [])

  def test_several_files_or_no_settings_app_get_nothing(self):
    one, two = self.marked('a.bin', '7-zip'), self.marked('b.bin', '7-zip')
    self.assertEqual(self.menu.get_file_items([FileInfo(one), FileInfo(two)]), [])
    path, os.environ['PATH'] = os.environ['PATH'], str(self.dir / 'nowhere')
    try:
      self.assertEqual(self.menu.get_file_items([FileInfo(one)]), [])
    finally:
      os.environ['PATH'] = path


if __name__ == '__main__':
  print('gi:', 'Nautilus typelib' if real_nautilus() else 'stand-ins')
  unittest.main(verbosity=2)
