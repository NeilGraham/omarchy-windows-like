"""The Folio plugin (app/folio/windows-like), run the way Folio runs it: each
command in the plugin's folder, its JSON read from standard output. Folio
(Files, Omarchy's file manager) loads no code of a plugin's, so this is all
there is to it.

Run: python -I app/tests/test_folio_plugin.py

Everything is in a temporary folder under ~/.cache (which keeps extended
attributes): a home, the runner's records, a stand-in omarchy-windows-like
that answers `compat`, a stand-in windows-like-settings that writes down how
it was started and prints a made-up This PC, and a stand-in udisksctl.
Nothing real is asked, mounted or opened.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

PLUGIN = Path(__file__).resolve().parents[1] / 'folio' / 'windows-like'
MARK = 'user.windows-like.program'


class FolioPluginTest(unittest.TestCase):
  @classmethod
  def setUpClass(cls):
    cache = Path(os.environ.get('XDG_CACHE_HOME') or Path.home() / '.cache')
    cache.mkdir(parents=True, exist_ok=True)
    cls.dir = Path(tempfile.mkdtemp(prefix='owl-folio-test-', dir=cache))
    home, bin_dir = cls.dir / 'home', cls.dir / 'bin'
    (home / 'Programs').mkdir(parents=True)
    (cls.dir / 'windows' / 'drive_c').mkdir(parents=True)
    bin_dir.mkdir()
    installs = cls.dir / 'state' / 'compat' / 'installs'
    installs.mkdir(parents=True)
    (installs / '7-zip.json').write_text(json.dumps({'id': '7-zip', 'name': '7-Zip 23.01 (x64)'}))
    cls.status = cls.dir / 'status.json'
    cls.started = cls.dir / 'started.log'
    cls.this_pc = cls.dir / 'this-pc.json'
    cls.this_pc.write_text('{}\n')
    for name, body in (('windows-like-settings', f'if [ "$1" = --this-pc-json ]; then while IFS= read -r line; do echo "$line"; done < {cls.this_pc}; exit 0; fi\n'
                                                 f'echo "$*" >> {cls.started}'),
                       ('udisksctl', 'case "$*" in "mount -b /dev/sdc1") echo "Mounted /dev/sdc1 at /run/media/you/STICK" ;; '
                                     '*) echo "Error mounting $3: not there" >&2; exit 1 ;; esac'),
                       ('omarchy-windows-like', f'echo "$*" >> {cls.dir}/asked.log\n'
                                                f'case "$*" in "compat status --json") while IFS= read -r line; do echo "$line"; done < {cls.status} ;; '
                                                '"compat origin "*) echo \'{"program": "old", "name": "Old Game", "installed": true}\' ;; esac')):
      (bin_dir / name).write_text('#!/bin/sh\n' + body + '\n')
      (bin_dir / name).chmod(0o755)
    # python3 for the plugin itself, the stand-ins before anything real, and no uwsm-app.
    python = Path(shutil.which('python3')).resolve().parent
    cls.env = {'HOME': str(home), 'PATH': f'{bin_dir}:{python}', 'OWL_STATE_DIR': str(cls.dir / 'state'),
               'FOLIO_PLUGIN_DIR': str(PLUGIN), 'FOLIO_LANGUAGE': 'en', 'PYTHONDONTWRITEBYTECODE': '1'}
    if shutil.which('uwsm-app', path=cls.env['PATH']):
      cls.env['PATH'] = str(bin_dir)
      (bin_dir / 'python3').symlink_to(sys.executable)

  @classmethod
  def tearDownClass(cls):
    shutil.rmtree(cls.dir, ignore_errors=True)

  def run_plugin(self, *arguments):
    done = subprocess.run([str(PLUGIN / 'windows-like'), *arguments], cwd=PLUGIN, env=self.env, capture_output=True,
                          text=True, timeout=15, stdin=subprocess.DEVNULL)
    return done.returncode, json.loads(done.stdout)

  def marked(self, name, program):
    path = self.dir / name
    path.write_text('made by a Windows program\n')
    try:
      os.setxattr(path, MARK, program.encode())
    except OSError as error:
      self.skipTest(f'{self.dir} keeps no extended attributes: {error}')
    return path

  def started_with(self):
    for _ in range(40):
      if self.started.exists():
        lines = self.started.read_text().splitlines()
        self.started.unlink()
        return lines
      time.sleep(.05)
    return []

  def test_the_manifest_is_what_folio_reads(self):
    manifest = json.loads((PLUGIN / 'manifest.json').read_text())
    self.assertEqual(manifest['folio'], 1)
    for command in (manifest['poll']['command'], manifest['details']['command'], manifest['actions'][0]['command']):
      self.assertEqual(command[0], './windows-like')
    # Folio skips a plugin others can write to, and runs only what is executable.
    for path in (PLUGIN, PLUGIN / 'manifest.json', PLUGIN / 'windows-like'):
      self.assertEqual(path.stat().st_mode & 0o022, 0, path)
    self.assertTrue(os.access(PLUGIN / 'windows-like', os.X_OK))
    english = json.loads((PLUGIN / 'i18n' / 'en.json').read_text())
    for text in (manifest['section']['title'], manifest['view']['title'], manifest['view']['empty'],
                 manifest['actions'][0]['label'], 'Windows program'):
      self.assertIn(text, english)
    self.assertTrue((PLUGIN / manifest['view']['icon']).is_file())
    # A section of the opened items needs the view the rest are found in.
    self.assertEqual(manifest['section']['rows'], 'opened')

  THIS_PC = {
    'folders': [{'id': '/home/you/Documents', 'kind': 'folder', 'folder': 'documents', 'name': 'Documents', 'title': 'Documents',
                 'path': '/home/you/Documents', 'mounted': True},
                {'id': '/home/you/Programs', 'kind': 'folder', 'folder': 'programs', 'name': 'Programs', 'title': 'Programs',
                 'path': '/home/you/Programs', 'mounted': True}],
    'drives': [{'id': '/dev/nvme0n1p2', 'kind': 'system', 'name': 'System', 'title': 'System (/)', 'path': '/', 'mounted': True,
                'device': '/dev/nvme0n1p2', 'fstype': 'btrfs', 'model': 'Fast SSD', 'connection': 'nvme', 'hasUsage': True,
                'usedFraction': 0.579, 'sizeText': '931 GB', 'usedText': '539 GB', 'freeText': '392 GB'},
               {'id': 'windows:/home/you/.local/share/windows/drive_c', 'kind': 'windows', 'name': 'Windows (C:)',
                'title': 'Windows (C:)', 'path': '/home/you/.local/share/windows/drive_c', 'mounted': True, 'hasUsage': False,
                'usedFraction': 0, 'sizeText': '2.1 GB', 'usedText': '', 'freeText': ''},
               {'id': '/dev/sdc1', 'kind': 'usb', 'name': 'STICK', 'title': 'STICK', 'path': '', 'mounted': False,
                'device': '/dev/sdc1', 'fstype': 'vfat', 'hasUsage': False, 'usedFraction': 0, 'sizeText': '14.9 GB',
                'usedText': '', 'freeText': ''},
               {'id': '/dev/sdd1', 'kind': 'usb', 'name': 'Secrets', 'title': 'Secrets', 'path': '', 'mounted': False,
                'locked': True, 'device': '/dev/sdd1', 'hasUsage': False, 'usedFraction': 0, 'sizeText': '58 GB'}],
    'network': [{'id': '/mnt/nas', 'kind': 'network', 'name': 'media', 'title': 'media (nas)', 'path': '/mnt/nas', 'mounted': True,
                 'hasUsage': True, 'usedFraction': 0.95, 'sizeText': '3.6 TB', 'usedText': '3.4 TB', 'freeText': '182 GB'}],
  }

  def test_the_view_is_this_pc(self):
    self.this_pc.write_text(json.dumps(self.THIS_PC) + '\n')
    code, answer = self.run_plugin('poll')
    self.assertEqual(code, 0)
    items = {i['id']: i for i in answer['items']}
    # Folders, then devices and drives, then network locations, as on Windows.
    self.assertEqual([i['name'] for i in answer['items']],
                     ['Documents', 'Programs', 'System (/)', 'Windows (C:)', 'STICK', 'Secrets', 'media (nas)'])
    self.assertEqual(items['/home/you/Documents']['icon'], 'documents')
    self.assertEqual(items['/home/you/Documents']['open'], {'path': '/home/you/Documents'})
    system = items['/dev/nvme0n1p2']
    self.assertEqual(system['icon'], 'drive')
    self.assertEqual(system['subtitle'], ['%1  %2 free of %3', '▰▰▰▰▰▰▱▱▱▱', '392 GB', '931 GB'])
    self.assertEqual(system['open'], {'path': '/'})
    self.assertIn(['File system', 'btrfs'], system['details'])
    self.assertIn(['Free space', '392 GB'], system['details'])
    self.assertIn(['Connection', 'NVME'], system['details'])
    # What Windows takes up is known, not a share of a disk of its own.
    self.assertEqual(items['windows:/home/you/.local/share/windows/drive_c']['subtitle'], '2.1 GB')
    # One that isn't mounted is, when opened; a locked one says so.
    self.assertEqual(items['/dev/sdc1']['subtitle'], ['%1, not mounted', '14.9 GB'])
    self.assertEqual(items['/dev/sdc1']['open'], {'run': ['./windows-like', 'mount', '/dev/sdc1']})
    self.assertEqual(items['/dev/sdd1']['subtitle'], ['%1, locked', '58 GB'])
    # Nearly full is never drawn quite full.
    self.assertEqual(items['/mnt/nas']['subtitle'][1], '▰▰▰▰▰▰▰▰▰▱')
    self.assertEqual(items['/mnt/nas']['icon'], 'peer')
    english = json.loads((PLUGIN / 'i18n' / 'en.json').read_text())
    for item in answer['items']:
      subtitle = item.get('subtitle')
      for text in [subtitle[0] if isinstance(subtitle, list) else subtitle] + [row[0] for row in item.get('details', [])]:
        if text and text != '2.1 GB':
          self.assertIn(text, english)

  def test_nothing_to_show_is_no_items(self):
    for answer in ('{}', 'null', 'not json', json.dumps({'drives': 3, 'folders': [4, {'kind': 'folder'}]})):
      self.this_pc.write_text(answer + '\n')
      self.assertEqual(self.run_plugin('poll'), (0, {'items': []}), answer)

  def test_a_drive_is_mounted_when_opened(self):
    self.this_pc.write_text(json.dumps(self.THIS_PC) + '\n')
    self.assertEqual(self.run_plugin('mount', '/dev/sdc1'), (0, {'path': '/run/media/you/STICK'}))
    code, answer = self.run_plugin('mount', '/dev/sdd1')
    self.assertEqual((code, answer['error'][0]), (1, '%1 is locked. Unlock it from Devices in the sidebar.'))
    code, answer = self.run_plugin('mount', '/dev/sdz9')
    self.assertEqual((code, answer), (1, {'error': 'Error mounting /dev/sdz9: not there'}))

  def test_details_name_the_program_that_made_a_file(self):
    self.assertEqual(self.run_plugin('details', str(self.marked('7z.dll', '7-zip'))),
                     (0, [['Windows program', '7-Zip 23.01 (x64)']]))
    # No record of it here: the command is asked.
    self.assertEqual(self.run_plugin('details', str(self.marked('save.dat', 'old')))[1], [['Windows program', 'Old Game']])
    plain = self.dir / 'plain.txt'
    plain.write_text('yours\n')
    self.assertEqual(self.run_plugin('details', str(plain)), (0, []))
    self.assertEqual(self.run_plugin('details', str(self.dir / 'gone.txt')), (0, []))

  def test_the_menu_entry_opens_what_the_program_created(self):
    self.assertEqual(self.run_plugin('program', str(self.marked('readme.txt', '7-zip'))), (0, {}))
    self.assertEqual(self.started_with(), ['--page compatibility/files/7-zip'])
    plain = self.dir / 'other.txt'
    plain.write_text('yours\n')
    code, answer = self.run_plugin('program', str(plain))
    self.assertEqual((code, answer), (1, {'error': 'No Windows program made this file.'}))
    self.assertEqual(self.started_with(), [])


if __name__ == '__main__':
  unittest.main(verbosity=2)
