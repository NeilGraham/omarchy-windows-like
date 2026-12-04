"""The Folio plugin (app/folio/windows-like), run the way Folio runs it: each
command in the plugin's folder, its JSON read from standard output. Folio
(Files, Omarchy's file manager) loads no code of a plugin's, so this is all
there is to it.

Run: python -I app/tests/test_folio_plugin.py

Everything is in a temporary folder under ~/.cache (which keeps extended
attributes): a home, the runner's records, a stand-in omarchy-windows-like
that answers `compat status`, and a stand-in windows-like-settings that
writes down how it was started. Nothing real is asked or opened.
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
    for name, body in (('windows-like-settings', f'echo "$*" >> {cls.started}'),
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
    self.assertTrue((PLUGIN / manifest_icon(self.run_plugin('poll')[1])).is_file())
    english = json.loads((PLUGIN / 'i18n' / 'en.json').read_text())
    for text in (manifest['section']['title'], manifest['actions'][0]['label'], 'Windows program'):
      self.assertIn(text, english)

  def test_the_section_lists_this_pc_and_where_windows_programs_are(self):
    self.status.write_text(json.dumps({'folders': {'programs': {'path': self.env['HOME'] + '/Programs', 'exists': True}},
                                       'prefix': {'path': str(self.dir / 'windows'), 'exists': True}}) + '\n')
    code, answer = self.run_plugin('poll')
    self.assertEqual(code, 0)
    self.assertEqual([(i['id'], i['name']) for i in answer['items']],
                     [('this-pc', 'This PC'), ('programs', 'Programs'), ('windows-c', 'Windows (C:)')])
    self.assertEqual(answer['items'][0]['open'], {'run': ['./windows-like', 'this-pc']})
    self.assertEqual(answer['items'][1]['open'], {'path': self.env['HOME'] + '/Programs'})
    self.assertEqual(answer['items'][2]['open'], {'path': str(self.dir / 'windows' / 'drive_c')})

  def test_without_windows_programs_it_is_this_pc_alone(self):
    for status in ('{}', 'null', 'not json', json.dumps({'folders': {'programs': {'path': '/nowhere/at/all'}}, 'prefix': 3})):
      self.status.write_text(status + '\n')
      self.assertEqual([i['id'] for i in self.run_plugin('poll')[1]['items']], ['this-pc'], status)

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

  def test_this_pc_opens_this_pc(self):
    self.assertEqual(self.run_plugin('this-pc'), (0, {}))
    self.assertEqual(self.started_with(), ['--this-pc'])


def manifest_icon(answer):
  return answer['items'][0]['icon']


if __name__ == '__main__':
  unittest.main(verbosity=2)
