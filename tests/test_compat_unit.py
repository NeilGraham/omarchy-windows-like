"""The runner for Windows programs, without Wine: the environment built for
each layer, the link layout of a new prefix, tree diffs and journals against
fake folders, marks, .lnk and PE parsing, desktop entries, shortcut sync
against a fake prefix, Uninstall keys from a sample system.reg, the lock,
file associations, and the command line's JSON.

Usage: python -I tests/test_compat_unit.py
"""
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO))
sys.dont_write_bytecode = True

from compat import anticheat, associate, dxc, folders, gog, journal, layers, lnk, pe, prefix, registry, runner, shortcuts, steam, versions, vulkan  # noqa: E402
from compat.config import Config, merge  # noqa: E402

SYSTEM_REG = r'''WINE REGISTRY Version 2
;; All keys relative to \\Machine

#arch=win64

[Software\\7-Zip] 1796382370
#time=1dc65c1b2a3c4d0
"Path"="C:\\Program Files\\7-Zip\\"

[Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\7-Zip] 1796382370
#time=1dc65c1b2a3c4d0
"DisplayIcon"="C:\\Program Files\\7-Zip\\7zFM.exe"
"DisplayName"="7-Zip 23.01 (x64)"
"DisplayVersion"="23.01"
"InstallLocation"="C:\\Program Files\\7-Zip\\"
"NoModify"=dword:00000001
"Publisher"="Igor Pavlov"
"QuietUninstallString"="\"C:\\Program Files\\7-Zip\\Uninstall.exe\" /S"
"UninstallString"="\"C:\\Program Files\\7-Zip\\Uninstall.exe\""

[Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\7-Zip\\Sub] 1796382370
"x"="y"

[Software\\Wow6432Node\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\{D535B019-7406-58F2-8408-EA9A188713EF}] 1796382370
"DisplayName"="Wine Mono Windows Support"
"Publisher"="The Wine Project"
"UninstallString"="MsiExec.exe /I{D535B019-7406-58F2-8408-EA9A188713EF}"
"WindowsInstaller"=dword:00000001

[Software\\Wow6432Node\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\Caf\x00e9_is1] 1796382370
"DisplayName"="Caf\x00e9 \"Deluxe\""
"UninstallString"="C:\\Program Files (x86)\\Cafe\\unins000.exe"
"SystemComponent"=dword:00000000
'''

USER_REG = r'''WINE REGISTRY Version 2
;; All keys relative to \\User\\S-1-5-21-0-0-0-1000

[Control Panel\\Desktop] 1796382370
"FontSmoothing"="2"
"LogPixels"=dword:00000060

[Software\\Wine\\Drivers] 1796382370
"Graphics"="x11"
'''


class FakeSystem(layers.System):
  def __init__(self, commands=('umu-run', 'wine'), packages=('umu-launcher', 'wine', 'wine-mono', 'wine-gecko')):
    self.commands, self.packages = set(commands), set(packages)

  def which(self, name):
    return f'/usr/bin/{name}' if name in self.commands else None

  def has_package(self, name):
    return name in self.packages

  def wine_version(self, binary):
    return 'wine-11.23'


class Sandbox(unittest.TestCase):
  """A throwaway home with a fake prefix in it."""

  def setUp(self):
    self.tmp = tempfile.TemporaryDirectory(prefix='owl-compat-')
    self.home = Path(os.path.realpath(self.tmp.name)) / 'home'
    self.home.mkdir()
    self.env = {'HOME': str(self.home), 'USER': 'ada', 'OWL_SETTINGS': str(self.home / 'settings.json'),
                'OWL_COMPAT_NOTIFY': '0', 'OWL_COMPAT_SCALE': '2'}
    self.cfg = Config(self.env)

  def tearDown(self):
    self.tmp.cleanup()

  def settings(self, **compat):
    self.cfg.settings_file.write_text(json.dumps({'compatibility': compat}))
    self.cfg.reload()

  def fake_prefix(self, login_folder=True):
    """What a layer leaves behind: real folders where the links will be."""
    c = self.cfg.drive_c
    for folder in ('Program Files/Common Files', 'Program Files (x86)', 'ProgramData/Microsoft/Windows/Start Menu/Programs',
                   'windows/system32', 'users/Public/Desktop'):
      (c / folder).mkdir(parents=True)
    user = c / 'users' / ('ada' if login_folder else 'steamuser')
    for folder in ('Desktop', 'Documents', 'Downloads', 'Music', 'Pictures', 'Videos', 'Saved Games',
                   'AppData/Roaming/Microsoft', 'AppData/Local/Temp', 'AppData/LocalLow'):
      (user / folder).mkdir(parents=True)
    (user / 'AppData/Local/Temp/junk.tmp').write_text('t')
    (user / 'AppData/Roaming/Microsoft/keep.ini').write_text('k')
    (user / 'Documents/letter.txt').write_text('from windows')
    (self.cfg.prefix / 'system.reg').write_text(SYSTEM_REG)
    (self.cfg.prefix / 'user.reg').write_text(USER_REG)
    (self.cfg.prefix / 'dosdevices').mkdir()
    (self.cfg.prefix / 'dosdevices' / 'c:').symlink_to('../drive_c')
    (self.cfg.prefix / 'dosdevices' / 'z:').symlink_to('/')


class ConfigTest(Sandbox):
  def test_defaults_put_everything_in_the_home(self):
    c = self.cfg
    self.assertEqual(c.prefix, self.home / '.local/share/omarchy-windows-like/windows')
    self.assertEqual(c.folders['programs'], self.home / 'Programs')
    self.assertEqual(c.programs_x86, self.home / 'Programs/x86')
    self.assertEqual(c.roaming, self.home / '.local/share/windows/roaming')
    self.assertEqual(c.folders['saves'], self.home / 'Games/Saves')
    self.assertEqual(c.folders['temp'], self.home / '.cache/windows/temp')
    self.assertEqual(c.folders['documents'], self.home / 'Documents')
    self.assertEqual(c.state, self.home / '.local/state/omarchy-windows-like/compat')
    self.assertEqual(c.get('layer'), 'proton')

  def test_settings_and_environment_move_things(self):
    self.env.update(OWL_STATE_DIR='/s', OWL_DATA_DIR='/d', OWL_APPLICATIONS_DIR='/a', OWL_XDG_MUSIC='/m')
    self.cfg = Config(self.env)
    self.settings(prefix='~/win', folders={'programs': '/big/Programs', 'documents': '~/Docs', 'music': '/ignored'})
    c = self.cfg
    self.assertEqual((c.state, c.snapshots, c.applications), (Path('/s/compat'), Path('/d/snapshots'), Path('/a')))
    self.assertEqual(c.prefix, self.home / 'win')
    self.assertEqual(c.folders['programs'], Path('/big/Programs'))
    self.assertEqual(c.folders['documents'], self.home / 'Docs')
    self.assertEqual(c.folders['music'], Path('/m'))
    # What the settings don't mention keeps its default.
    self.assertEqual(c.folders['saves'], self.home / 'Games/Saves')

  def test_user_dirs_file_is_read(self):
    (self.home / '.config').mkdir()
    (self.home / '.config/user-dirs.dirs').write_text('XDG_DOCUMENTS_DIR="$HOME/Papers"\nXDG_DESKTOP_DIR="$HOME"\n')
    c = Config(self.env)
    self.assertEqual(c.folders['documents'], self.home / 'Papers')
    self.assertEqual(c.folders['desktop'], self.home / 'Desktop')

  def test_merge_lays_settings_over_defaults(self):
    self.assertEqual(merge({'a': {'b': 1, 'c': 2}, 'd': 3}, {'a': {'b': 5}}), {'a': {'b': 5, 'c': 2}, 'd': 3})

  def test_set_setting_keeps_the_rest(self):
    self.cfg.settings_file.write_text(json.dumps({'taskbar': {'height': 50}}))
    self.cfg.set_setting('compatibility.folders.saves', '~/S')
    saved = json.loads(self.cfg.settings_file.read_text())
    self.assertEqual(saved, {'taskbar': {'height': 50}, 'compatibility': {'folders': {'saves': '~/S'}}})
    self.assertEqual(self.cfg.folders['saves'], self.home / 'S')


class LayersTest(Sandbox):
  def tool(self, name, root=None):
    folder = (root or self.cfg.tools) / name
    folder.mkdir(parents=True)
    (folder / 'proton').write_text('#!/usr/bin/python3\n')
    return folder

  def test_proton_latest_is_the_newest_here_by_its_folder(self):
    # None yet: umu is asked for one of the family.
    none = layers.resolve(self.cfg, system=FakeSystem())
    self.assertEqual((none.name, none.path, none.protonpath), ('UMU-Proton', '', 'UMU-Proton'))
    self.tool('UMU-Proton-9.0-3')
    newest = self.tool('UMU-Proton-11.0-2e-x86_64')
    r = layers.resolve(self.cfg, system=FakeSystem())
    self.assertEqual((r.kind, r.name, r.path, r.protonpath, r.available), ('proton', newest.name, str(newest), str(newest), True))
    env = layers.build_env(self.cfg, r, base={'PROTONPATH': '/stale', 'PATH': '/usr/bin'}, number=3900000123)
    self.assertEqual(env['PROTONPATH'], str(newest))
    self.assertEqual(env['WINEPREFIX'], str(self.cfg.prefix))
    self.assertEqual(env['GAMEID'], 'umu-3900000123')
    self.assertEqual(env['WINEDLLOVERRIDES'], 'winemenubuilder.exe=d')
    self.assertNotIn('PROTON_VERB', env)
    self.assertEqual(layers.command(r, ['C:\\x.exe', '/S']), ['umu-run', 'C:\\x.exe', '/S'])

  def test_second_launch_does_not_wait_for_the_first(self):
    r = layers.resolve(self.cfg, system=FakeSystem())
    self.assertEqual(layers.build_env(self.cfg, r, base={}, in_use=True)['PROTON_VERB'], 'run')

  def test_pinned_version(self):
    pinned = self.tool('UMU-Proton-9.0-3')
    self.tool('UMU-Proton-11.0-2e')
    self.settings(version='UMU-Proton-9.0-3')
    r = layers.resolve(self.cfg, system=FakeSystem())
    self.assertEqual((r.name, r.protonpath), ('UMU-Proton-9.0-3', str(pinned)))
    self.settings(version='UMU-Proton-8.0')
    r = layers.resolve(self.cfg, system=FakeSystem())
    self.assertFalse(r.available)
    self.assertIn('not downloaded', r.reason)

  def test_ge_latest_and_pinned(self):
    self.settings(layer='proton-ge')
    r = layers.resolve(self.cfg, system=FakeSystem())
    self.assertEqual((r.protonpath, r.name, r.available), ('GE-Proton', 'GE-Proton', True))
    self.tool('GE-Proton11-9')
    newest = self.tool('GE-Proton11-16')
    self.tool('GE-Proton11-17-aarch64')
    r = layers.resolve(self.cfg, system=FakeSystem())
    self.assertEqual((r.protonpath, r.name), (str(newest), newest.name))
    self.settings(layer='proton-ge', version='GE-Proton11-9')
    r = layers.resolve(self.cfg, system=FakeSystem())
    self.assertEqual(layers.build_env(self.cfg, r, base={})['PROTONPATH'], str(self.cfg.tools / 'GE-Proton11-9'))

  def test_a_version_is_not_another_that_starts_like_it(self):
    self.tool('GE-Proton11-17-x86_64')
    self.settings(layer='proton-ge', version='GE-Proton11-1')
    self.assertIn('not downloaded', layers.resolve(self.cfg, system=FakeSystem()).reason)
    one = self.tool('GE-Proton11-1-x86_64')
    self.assertEqual(layers.resolve(self.cfg, system=FakeSystem()).path, str(one))

  def test_steam_protons(self):
    self.settings(layer='proton-steam')
    r = layers.resolve(self.cfg, system=FakeSystem())
    self.assertIn('Steam has no Proton', r.reason)
    common = self.cfg.steam / 'steamapps/common'
    self.tool('Proton - Experimental', common)
    self.tool('Proton 9.0', common)
    eleven = self.tool('Proton 11.0', common)
    r = layers.resolve(self.cfg, system=FakeSystem())
    self.assertEqual((r.name, r.protonpath), ('Proton 11.0', str(eleven)))
    self.settings(layer='proton-steam', version='Proton - Experimental')
    self.assertEqual(layers.resolve(self.cfg, system=FakeSystem()).name, 'Proton - Experimental')

  def test_wine(self):
    self.settings(layer='wine', env={'DXVK_HUD': 'fps', 'WINEDLLOVERRIDES': 'mscoree=d'})
    r = layers.resolve(self.cfg, system=FakeSystem())
    self.assertEqual((r.kind, r.name, r.wine, r.available), ('wine', 'wine-11.23', '/usr/bin/wine', True))
    env = layers.build_env(self.cfg, r, base={'GAMEID': 'x', 'PROTONPATH': 'y'}, in_use=True)
    self.assertEqual(env['WINEDLLOVERRIDES'], 'mscoree=d;winemenubuilder.exe=d')
    self.assertEqual(env['DXVK_HUD'], 'fps')
    for name in ('GAMEID', 'PROTONPATH', 'PROTON_VERB'):
      self.assertNotIn(name, env)
    self.assertEqual(layers.command(r, ['msiexec', '/i', 'Z:\\a.msi']), ['/usr/bin/wine', 'msiexec', '/i', 'Z:\\a.msi'])

  def test_what_is_missing(self):
    nothing = FakeSystem(commands=(), packages=())
    self.assertEqual(layers.resolve(self.cfg, system=nothing).missing, ['umu-launcher'])
    self.settings(layer='wine')
    self.assertEqual(layers.resolve(self.cfg, system=nothing).missing, ['wine', 'wine-mono', 'wine-gecko'])
    self.settings(layer='wine-staging')
    self.assertEqual(layers.resolve(self.cfg, system=FakeSystem()).missing, ['wine-staging'])
    rows = {l['id']: l for l in layers.describe(self.cfg, FakeSystem())}
    self.assertEqual(list(rows), ['proton', 'proton-ge', 'proton-steam', 'wine', 'wine-staging', 'custom'])
    self.assertTrue(rows['proton']['available'])
    self.assertEqual(rows['wine-staging']['reason'], 'wine-staging is not installed.')
    self.assertEqual(set(rows['custom']), {'id', 'label', 'kind', 'available', 'reason'})

  def test_custom(self):
    self.settings(layer='custom', customPath='')
    self.assertFalse(layers.resolve(self.cfg, system=FakeSystem()).available)
    proton = self.tool('MyProton', self.home)
    self.settings(layer='custom', customPath=str(proton))
    r = layers.resolve(self.cfg, system=FakeSystem())
    self.assertEqual((r.kind, r.protonpath), ('proton', str(proton)))
    (self.home / 'w/bin').mkdir(parents=True)
    for name in ('wine', 'wineserver'):
      (self.home / 'w/bin' / name).write_text('#!/bin/sh\n')
      (self.home / 'w/bin' / name).chmod(0o755)
    self.settings(layer='custom', customPath=str(self.home / 'w'))
    r = layers.resolve(self.cfg, system=FakeSystem())
    self.assertEqual((r.kind, r.wine), ('wine', str(self.home / 'w/bin/wine')))
    self.assertEqual(layers.build_env(self.cfg, r, base={})['WINESERVER'], str(self.home / 'w/bin/wineserver'))

  def test_menu_builder_override_respects_the_users(self):
    self.assertEqual(layers.dll_overrides(''), 'winemenubuilder.exe=d')
    self.assertEqual(layers.dll_overrides('d3d11=n;'), 'd3d11=n;winemenubuilder.exe=d')
    self.assertEqual(layers.dll_overrides('winemenubuilder.exe=n'), 'winemenubuilder.exe=n')

  def test_a_programs_own_choices(self):
    proton = layers.Resolved('proton', 'proton', 'x')
    real = layers.wayland_support
    layers.wayland_support = lambda cfg, resolved: (True, '')
    try:
      env = lambda **extras: layers.build_env(self.cfg, proton, base={}, extras=extras)
      self.assertEqual((env(hdr=True)['PROTON_ENABLE_HDR'], env(hdr=True)['PROTON_ENABLE_WAYLAND']), ('1', '1'))
      self.assertNotIn('PROTON_ENABLE_HDR', env(wayland=True))
      self.settings(wayland=True)
      self.assertNotIn('PROTON_ENABLE_WAYLAND', env(wayland=False))
      self.assertEqual(env(dlss=True)['PROTON_DLSS_UPGRADE'], '1')
      self.assertTrue({'MANGOHUD', 'DXVK_HUD'} & set(env(overlay=True)))
      layers.wayland_support = lambda cfg, resolved: (False, 'no')
      self.assertNotIn('PROTON_ENABLE_HDR', env(hdr=True))
    finally:
      layers.wayland_support = real

  def test_folders_the_user_shows(self):
    self.settings(showFolders=['/usr/share', '/nowhere', 'relative', ''])
    env = layers.build_env(self.cfg, layers.Resolved('proton', 'proton', 'x'), base={})
    self.assertEqual(env['PRESSURE_VESSEL_FILESYSTEMS_RW'], '/usr/share')

  def test_web_pages_in_programs_render_without_chromiums_sandbox(self):
    for resolved in (layers.Resolved('proton', 'proton', 'UMU-Proton'), layers.Resolved('wine', 'wine', 'wine', wine='/usr/bin/wine')):
      self.assertEqual(layers.build_env(self.cfg, resolved)['QTWEBENGINE_DISABLE_SANDBOX'], '1')
    # The user's own value, from where they run it or from the settings, wins.
    resolved = layers.Resolved('proton', 'proton', 'UMU-Proton')
    self.assertEqual(layers.build_env(self.cfg, resolved, base={'QTWEBENGINE_DISABLE_SANDBOX': '0'})['QTWEBENGINE_DISABLE_SANDBOX'], '0')
    self.settings(env={'QTWEBENGINE_DISABLE_SANDBOX': '0'})
    self.assertEqual(layers.build_env(self.cfg, resolved)['QTWEBENGINE_DISABLE_SANDBOX'], '0')

  def test_game_numbers_are_steady_and_in_range(self):
    a = layers.game_number('C:\\Program Files\\7-Zip\\7zFM.exe')
    self.assertEqual(a, layers.game_number('c:\\program files\\7-zip\\7zfm.exe'))
    self.assertNotEqual(a, layers.game_number('C:\\Program Files\\7-Zip\\7z.exe'))
    for key in ('a', 'b', 'c' * 50):
      self.assertTrue(3900000000 <= layers.game_number(key) < 2 ** 32)

  def test_container_is_shown_what_it_cannot_see(self):
    outside = Path('/srv/owl-compat-test/game')
    shown = layers.container_paths(self.cfg, [self.home / 'Downloads', '/mnt/usb/x.exe', outside / 'game.exe'])
    # The file's folder (or its drive, when it is on one of its own); never all of /.
    self.assertEqual(shown, [str(outside)])
    r = layers.resolve(self.cfg, system=FakeSystem())
    env = layers.build_env(self.cfg, r, base={'PRESSURE_VESSEL_FILESYSTEMS_RW': '/already'}, show=[outside / 'game.exe'])
    self.assertEqual(env['PRESSURE_VESSEL_FILESYSTEMS_RW'], '/already:' + shown[0])

  def test_builds_for_other_machines(self):
    self.assertTrue(layers.for_this_machine('GE-Proton11-16.tar.gz', 'x86_64'))
    self.assertFalse(layers.for_this_machine('GE-Proton11-16-aarch64.tar.gz', 'x86_64'))
    self.assertTrue(layers.for_this_machine('GE-Proton11-16-aarch64.tar.gz', 'aarch64'))


class PrefixTest(Sandbox):
  def test_new_prefix_is_linked_out(self):
    self.fake_prefix()
    made = prefix.ensure_links(self.cfg)
    c, f = self.cfg, self.cfg.folders
    user = c.drive_c / 'users/steamuser'
    self.assertEqual(os.readlink(c.drive_c / 'users/ada'), 'steamuser')
    expect = {
      c.drive_c / 'Program Files': f['programs'], c.drive_c / 'Program Files (x86)': f['programs'] / 'x86',
      c.drive_c / 'ProgramData': f['data'] / 'programdata', user / 'Desktop': f['desktop'],
      user / 'Documents': f['documents'], user / 'Downloads': f['downloads'], user / 'Music': f['music'],
      user / 'Pictures': f['pictures'], user / 'Videos': f['videos'], user / 'Saved Games': f['saves'],
      user / 'Documents/My Games': f['saves'], user / 'AppData/Roaming': f['data'] / 'roaming',
      user / 'AppData/Local': f['data'] / 'local', user / 'AppData/LocalLow': f['data'] / 'locallow',
      user / 'AppData/Local/Temp': f['temp'],
    }
    for link, target in expect.items():
      self.assertTrue(link.is_symlink(), link)
      self.assertEqual(os.path.realpath(link), str(target), link)
    self.assertEqual(len(made), len(expect) + 1)
    # What the layer had put there moved to its real home.
    self.assertTrue((f['programs'] / 'Common Files').is_dir())
    self.assertEqual((f['data'] / 'roaming/Microsoft/keep.ini').read_text(), 'k')
    self.assertEqual((f['temp'] / 'junk.tmp').read_text(), 't')
    self.assertEqual((f['documents'] / 'letter.txt').read_text(), 'from windows')
    self.assertTrue((f['data'] / 'programdata/Microsoft/Windows/Start Menu/Programs').is_dir())
    # The machinery stays inside.
    self.assertTrue((c.drive_c / 'windows/system32').is_dir() and not (c.drive_c / 'windows').is_symlink())
    # And a second look changes nothing.
    self.assertEqual(prefix.ensure_links(self.cfg), [])
    self.assertTrue(prefix.links_right(self.cfg))

  def test_a_layers_empty_folders_stay_out_of_the_users_own(self):
    self.fake_prefix()
    documents = self.cfg.profile / 'Documents'
    if documents.is_symlink():
      documents.unlink()
    for name in ('Downloads', 'Music', 'Templates/Deep'):
      (documents / name).mkdir(parents=True, exist_ok=True)
    (documents / 'Notes').mkdir()
    (documents / 'Notes/a.txt').write_text('mine')
    prefix.ensure_links(self.cfg)
    real = self.cfg.folders['documents']
    self.assertTrue(documents.is_symlink())
    self.assertEqual((real / 'Notes/a.txt').read_text(), 'mine')
    for name in ('Downloads', 'Music', 'Templates'):
      self.assertFalse((real / name).exists(), name)

  def test_a_folder_put_back_is_merged_and_relinked(self):
    self.fake_prefix()
    prefix.ensure_links(self.cfg)
    programs = self.cfg.folders['programs']
    (programs / 'App').mkdir()
    (programs / 'App/old.dll').write_text('old')
    (programs / 'App/same.dll').write_text('same')
    link = self.cfg.drive_c / 'Program Files'
    link.unlink()
    (link / 'App').mkdir(parents=True)
    (link / 'App/new.dll').write_text('new')
    (link / 'App/same.dll').write_text('same')
    (link / 'App/old.dll').write_text('newer')
    os.utime(programs / 'App/old.dll', (1, 1))
    self.assertEqual(prefix.ensure_links(self.cfg), [str(link)])
    self.assertTrue(link.is_symlink())
    self.assertEqual(sorted(p.name for p in (programs / 'App').iterdir()), ['new.dll', 'old.dll', 'same.dll'])
    self.assertEqual((programs / 'App/old.dll').read_text(), 'newer')

  def test_the_users_own_files_are_never_replaced(self):
    self.cfg.folders['documents'].mkdir(parents=True)
    (self.cfg.folders['documents'] / 'letter.txt').write_text('mine')
    (self.cfg.folders['documents'] / 'My Games').mkdir()
    (self.cfg.folders['documents'] / 'My Games/save.dat').write_text('native')
    self.fake_prefix(login_folder=False)
    prefix.ensure_links(self.cfg)
    documents = self.cfg.folders['documents']
    self.assertEqual((documents / 'letter.txt').read_text(), 'mine')
    self.assertEqual((documents / 'letter (Windows).txt').read_text(), 'from windows')
    # A My Games folder that was already theirs stays a folder.
    self.assertFalse((documents / 'My Games').is_symlink())
    self.assertEqual((documents / 'My Games/save.dat').read_text(), 'native')

  def test_a_link_to_somewhere_else_is_repointed(self):
    self.fake_prefix()
    desktop = self.cfg.profile.parent / 'ada' / 'Desktop'
    desktop.rmdir()
    desktop.symlink_to(self.home)  # as Wine links it to the real home
    prefix.ensure_links(self.cfg)
    self.assertEqual(os.path.realpath(self.cfg.profile / 'Desktop'), str(self.cfg.folders['desktop']))

  def test_windows_paths(self):
    self.fake_prefix()
    prefix.ensure_links(self.cfg)
    app = self.cfg.folders['programs'] / '7-Zip'
    app.mkdir()
    (app / '7zFM.exe').write_text('x')
    self.assertEqual(prefix.to_windows(self.cfg, app / '7zFM.exe'), 'C:\\Program Files\\7-Zip\\7zFM.exe')
    self.assertEqual(prefix.to_windows(self.cfg, self.cfg.programs_x86 / 'a.exe'), 'C:\\Program Files (x86)\\a.exe')
    self.assertEqual(prefix.to_windows(self.cfg, self.cfg.folders['documents'] / 'a.txt'), 'C:\\users\\steamuser\\Documents\\a.txt')
    self.assertEqual(prefix.to_windows(self.cfg, self.cfg.drive_c / 'windows/notepad.exe'), 'C:\\windows\\notepad.exe')
    self.assertEqual(prefix.to_windows(self.cfg, '/mnt/usb/Game Folder/game.exe'), 'Z:\\mnt\\usb\\Game Folder\\game.exe')
    self.assertEqual(prefix.through_prefix(self.cfg, app / '7zFM.exe'), str(self.cfg.drive_c / 'Program Files/7-Zip/7zFM.exe'))
    # Back again, without minding case.
    self.assertEqual(os.path.realpath(prefix.to_unix(self.cfg, 'c:\\PROGRAM FILES\\7-zip\\7zfm.EXE')), str(app / '7zFM.exe'))
    self.assertEqual(str(prefix.to_unix(self.cfg, 'Z:\\mnt\\usb')), '/mnt/usb')
    self.assertIsNone(prefix.to_unix(self.cfg, 'Q:\\nowhere'))
    self.assertIsNone(prefix.to_unix(self.cfg, 'relative\\path'))

  def test_scale(self):
    self.assertEqual(prefix.display_scale(self.cfg), 2.0)
    self.assertEqual(prefix.log_pixels(2), 192)
    self.assertEqual(prefix.log_pixels(1.25), 120)
    self.env['OWL_COMPAT_SCALE'] = ''
    cfg = Config(self.env)
    cfg.c['scale'] = 1.5
    self.assertEqual(prefix.display_scale(cfg), 1.5)
    self.fake_prefix()
    self.assertEqual(prefix.current_log_pixels(self.cfg), 96)
    prefix.set_log_pixels(self.cfg, 192)
    self.assertEqual(prefix.current_log_pixels(self.cfg), 192)
    text = (self.cfg.prefix / 'user.reg').read_text()
    self.assertIn('"LogPixels"=dword:000000c0', text)
    self.assertIn('"FontSmoothing"="2"', text)
    self.assertEqual(registry.get_value(self.cfg.prefix / 'user.reg', 'Software\\Wine\\Fonts', 'LogPixels'), 192)

  def test_light_or_dark(self):
    self.fake_prefix()
    for mode, value in (('dark', 0), ('light', 1)):
      self.env['OWL_COMPAT_THEME'] = mode
      cfg = Config(self.env)
      self.assertEqual(prefix.theme_mode(cfg), mode)
      self.assertEqual(runner.set_theme(cfg, None, None, live=False), mode)
      self.assertEqual(registry.get_value(cfg.prefix / 'user.reg', prefix.PERSONALIZE, 'AppsUseLightTheme'), value)
      self.assertEqual(registry.get_value(cfg.prefix / 'user.reg', prefix.PERSONALIZE, 'SystemUsesLightTheme'), value)
      self.assertEqual(prefix.current_theme(cfg), mode)
    # The setting wins over the desktop.
    del self.env['OWL_COMPAT_THEME']
    self.settings(theme='dark')
    self.assertEqual(prefix.theme_mode(Config(self.env)), 'dark')

  def test_snapshots(self):
    self.fake_prefix()
    prefix.write_marker(self.cfg, layers.Resolved('proton', 'proton', 'UMU-Proton-11'))
    self.assertEqual(prefix.marker(self.cfg)['layer'], 'proton')
    first = prefix.snapshot(self.cfg, 'by hand')
    for n in range(5):
      prefix.snapshot(self.cfg, f'Before {n}', automatic=True)
    listed = prefix.snapshots(self.cfg)
    # Three automatic ones kept (compatibility.snapshots), and the one by hand.
    self.assertEqual(sorted(m['label'] for m in listed), ['Before 2', 'Before 3', 'Before 4', 'by hand'])
    self.assertEqual((first['layer'], first['version'], first['automatic']), ('proton', 'UMU-Proton-11', False))
    self.assertGreater(first['size'], 0)
    (self.cfg.prefix / 'system.reg').write_text('changed')
    (self.cfg.prefix / 'later.txt').write_text('x')
    prefix.restore(self.cfg, first['id'])
    self.assertEqual((self.cfg.prefix / 'system.reg').read_text(), SYSTEM_REG)
    self.assertFalse((self.cfg.prefix / 'later.txt').exists())
    self.assertTrue((self.cfg.drive_c / 'Program Files').is_symlink())
    with self.assertRaises(FileNotFoundError):
      prefix.restore(self.cfg, 'nope')

  def test_no_wineserver_no_processes(self):
    self.fake_prefix()
    self.assertFalse(prefix.server_alive(self.cfg))
    self.assertTrue(prefix.wait_for_server_exit(self.cfg, 1))
    self.assertEqual(prefix.processes(self.cfg), [])


class RegistryTest(Sandbox):
  def setUp(self):
    super().setUp()
    self.fake_prefix()
    self.system = self.cfg.prefix / 'system.reg'

  def test_keys(self):
    keys = registry.keys(self.system)
    self.assertIn('Software\\7-Zip', keys)
    self.assertIn('Software\\Wow6432Node\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\Caf\u00e9_is1', keys)
    every = registry.all_keys(self.cfg.prefix)
    self.assertIn('HKLM\\Software\\7-Zip', every)
    self.assertIn('HKCU\\Control Panel\\Desktop', every)

  def test_uninstall_entries(self):
    entries = {e['key']: e for e in registry.uninstall_entries(self.cfg.prefix)}
    self.assertEqual(set(entries), {'7-Zip', '{D535B019-7406-58F2-8408-EA9A188713EF}', 'Caf\u00e9_is1'})
    seven = entries['7-Zip']
    self.assertEqual(seven['name'], '7-Zip 23.01 (x64)')
    self.assertEqual(seven['publisher'], 'Igor Pavlov')
    self.assertEqual(seven['version'], '23.01')
    self.assertEqual(seven['location'], 'C:\\Program Files\\7-Zip\\')
    self.assertEqual(seven['uninstall'], '"C:\\Program Files\\7-Zip\\Uninstall.exe"')
    self.assertEqual(seven['quiet'], '"C:\\Program Files\\7-Zip\\Uninstall.exe" /S')
    self.assertEqual(seven['path'], 'HKLM\\Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\7-Zip')
    self.assertEqual(entries['Caf\u00e9_is1']['name'], 'Caf\u00e9 "Deluxe"')
    self.assertTrue(entries['{D535B019-7406-58F2-8408-EA9A188713EF}']['msi'])
    # Wine's own are not programs anyone installed.
    self.assertEqual([e['key'] for e in journal.shown_entries(self.cfg)], ['7-Zip', 'Caf\u00e9_is1'])

  def test_delete_keys_takes_subkeys_along(self):
    gone = registry.delete_keys(self.system, ['software\\microsoft\\windows\\currentversion\\uninstall\\7-zip'])
    self.assertEqual(gone, 2)
    keys = registry.keys(self.system)
    self.assertNotIn('Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\7-Zip', keys)
    self.assertIn('Software\\7-Zip', keys)
    self.assertEqual(len(registry.uninstall_entries(self.cfg.prefix)), 2)
    self.assertEqual(registry.delete_keys(self.system, ['Nope']), 0)

  def test_topmost(self):
    self.assertEqual(registry.topmost({'A\\B', 'A\\B\\C', 'A\\Bee', 'a\\b\\D', 'Z'}), ['A\\B', 'A\\Bee', 'Z'])

  def test_uninstall_commands(self):
    entries = {e['key']: e for e in registry.uninstall_entries(self.cfg.prefix)}
    seven = entries['7-Zip']
    self.assertEqual(runner.uninstall_command(seven), ['C:\\Program Files\\7-Zip\\Uninstall.exe'])
    self.assertEqual(runner.uninstall_command(seven, silent=True), ['C:\\Program Files\\7-Zip\\Uninstall.exe', '/S'])
    self.assertEqual(runner.uninstall_command(entries['{D535B019-7406-58F2-8408-EA9A188713EF}'], silent=True),
                     ['msiexec', '/x{D535B019-7406-58F2-8408-EA9A188713EF}', '/qn'])
    self.assertEqual(runner.uninstall_command(entries['Caf\u00e9_is1'], silent=True),
                     ['C:\\Program Files (x86)\\Cafe\\unins000.exe', '/VERYSILENT', '/NORESTART'])
    self.assertIn('[-HKEY_LOCAL_MACHINE\\Software\\7-Zip]', runner.registry_file(['HKLM\\Software\\7-Zip', 'HKCU\\Software\\X']))


def shortcut(target, arguments='', working_dir='', icon='', description='', link_info=True, unicode_info=False):
  """A .lnk as Windows (or Wine) writes one."""
  flags = lnk.IS_UNICODE
  body = b''
  if link_info:
    flags |= lnk.HAS_LINK_INFO
    base = target.encode('cp1252') + b'\0'
    if unicode_info:
      wide = target.encode('utf-16-le') + b'\0\0'
      header = 0x24
      info = struct.pack('<7I2I', 0, header, 1, 0, header, 0, header + len(base), header + len(base) + 1, header + len(base) + 1 + len(wide))
      info += base + b'\0' + wide + b'\0\0'
    else:
      header = 0x1c
      info = struct.pack('<7I', 0, header, 1, 0, header, 0, header + len(base)) + base + b'\0'
    body += struct.pack('<I', len(info)) + info[4:]
  for flag, text in ((lnk.HAS_NAME, description), (lnk.HAS_RELATIVE_PATH, '' if link_info else target),
                     (lnk.HAS_WORKING_DIR, working_dir), (lnk.HAS_ARGUMENTS, arguments), (lnk.HAS_ICON_LOCATION, icon)):
    if text:
      flags |= flag
      body += struct.pack('<H', len(text)) + text.encode('utf-16-le')
  head = struct.pack('<I16sII', 0x4C, lnk.CLSID, flags, 0x20) + b'\0' * 24 + struct.pack('<IiI', 0, 2, 1) + b'\0' * 12
  return head + body + b'\0\0\0\0'


class LnkTest(unittest.TestCase):
  def test_link_info_and_strings(self):
    data = shortcut('C:\\Program Files\\7-Zip\\7zFM.exe', '"C:\\My Files" -x', 'C:\\Program Files\\7-Zip',
                    'C:\\Program Files\\7-Zip\\7z.ico', '7-Zip File Manager')
    link = lnk.parse(data)
    self.assertEqual(link['target'], 'C:\\Program Files\\7-Zip\\7zFM.exe')
    self.assertEqual(link['arguments'], '"C:\\My Files" -x')
    self.assertEqual(link['working_dir'], 'C:\\Program Files\\7-Zip')
    self.assertEqual(link['icon'], 'C:\\Program Files\\7-Zip\\7z.ico')
    self.assertEqual(link['name'], '7-Zip File Manager')
    self.assertEqual(link['icon_index'], 2)

  def test_unicode_base_path(self):
    link = lnk.parse(shortcut('C:\\Jeux\\Caf\u00e9\\caf\u00e9.exe', unicode_info=True))
    self.assertEqual(link['target'], 'C:\\Jeux\\Caf\u00e9\\caf\u00e9.exe')

  def test_id_list_only(self):
    def item(kind, payload):
      body = bytes([kind]) + payload
      return struct.pack('<H', len(body) + 2) + body
    ids = (item(0x1f, b'\x50' + b'\0' * 16) + item(0x2f, b'C:\\\0' + b'\0' * 19)
           + item(0x31, b'\0' * 11 + b'PROGRA~1\0') + item(0x32, b'\0' * 11 + b'app.exe\0') + b'\0\0')
    head = struct.pack('<I16sII', 0x4C, lnk.CLSID, lnk.HAS_ID_LIST, 0x20) + b'\0' * 24 + struct.pack('<IiI', 0, 0, 1) + b'\0' * 12
    link = lnk.parse(head + struct.pack('<H', len(ids)) + ids + b'\0\0\0\0')
    self.assertEqual(link['target'], 'C:\\PROGRA~1\\app.exe')

  def test_not_a_shortcut(self):
    with self.assertRaises(lnk.NotAShortcut):
      lnk.parse(b'MZ' + b'\0' * 100)

  def test_arguments_split_as_windows_does(self):
    self.assertEqual(lnk.split_arguments('a "b c" d'), ['a', 'b c', 'd'])
    self.assertEqual(lnk.split_arguments('"C:\\Program Files\\x.exe" /S'), ['C:\\Program Files\\x.exe', '/S'])
    self.assertEqual(lnk.split_arguments('say \\"hi\\" "" end\\'), ['say', '"hi"', '', 'end\\'])
    self.assertEqual(lnk.split_arguments('  '), [])


def tiny_exe(strings, machine=0x8664):
  """A PE file with nothing in it but a version resource."""
  def node(key, value=b'', children=b'', kind=1, value_length=None):
    head = key.encode('utf-16-le') + b'\0\0'
    body = head + b'\0' * (-(6 + len(head)) % 4) + value
    body += b'\0' * (-(6 + len(body)) % 4) + children
    return struct.pack('<HHH', 6 + len(body), len(value) // 2 if value_length is None else value_length, kind) + body + b'\0' * (-(6 + len(body)) % 4)

  pairs = b''.join(node(k, v.encode('utf-16-le') + b'\0\0') for k, v in strings.items())
  table = node('040904B0', children=pairs)
  version = node('VS_VERSION_INFO', b'\xbd\x04\xef\xfe' + b'\0' * 48, node('StringFileInfo', children=table), kind=0, value_length=52)
  rva = 0x1000

  def directory(entry_id, offset, leaf=False):
    return b'\0' * 12 + struct.pack('<HHII', 0, 1, entry_id, offset if leaf else offset | 0x80000000)

  resources = directory(16, 24) + directory(1, 48) + directory(1033, 72, leaf=True) + struct.pack('<4I', rva + 88, len(version), 0, 0) + version
  optional = struct.pack('<H', 0x20b) + b'\0' * 110 + b'\0' * 16 + struct.pack('<II', rva, len(resources)) + b'\0' * (13 * 8)
  coff = struct.pack('<HHIIIHH', machine, 1, 0, 0, 0, len(optional), 0x22)
  section = b'.rsrc\0\0\0' + struct.pack('<4I', len(resources), rva, len(resources), 0x400) + b'\0' * 16
  image = b'MZ' + b'\0' * 58 + struct.pack('<I', 0x80) + b'\0' * 64 + b'PE\0\0' + coff + optional + section
  return image + b'\0' * (0x400 - len(image)) + resources


class PeTest(Sandbox):
  def test_version_strings(self):
    exe = self.home / 'setup.exe'
    exe.write_bytes(tiny_exe({'CompanyName': 'Igor Pavlov', 'FileDescription': '7-Zip Installer',
                              'ProductName': '7-Zip', 'ProductVersion': '23.01'}))
    info = pe.info(exe)
    self.assertEqual(info['name'], '7-Zip')
    self.assertEqual(info['publisher'], 'Igor Pavlov')
    self.assertEqual(info['version'], '23.01')
    self.assertEqual(info['description'], '7-Zip Installer')
    self.assertEqual(info['arch'], 'x64')
    self.assertEqual(len(info['sha256']), 64)
    self.assertEqual(set(info), {'name', 'publisher', 'version', 'description', 'arch', 'sha256'})
    self.assertTrue(runner.installer_like(exe, info))

  def test_a_file_that_says_nothing(self):
    other = self.home / 'notes.msi'
    other.write_bytes(b'\xd0\xcf\x11\xe0' + b'\0' * 600)
    info = pe.info(other)
    self.assertEqual((info['name'], info['publisher'], info['arch']), ('notes', '', ''))
    self.assertTrue(runner.installer_like(other))
    self.assertFalse(runner.installer_like('/x/putty.exe', {'description': 'SSH client'}))


def dxc_zip(machines=None):
  """A release zip as Microsoft makes it: backslashes in the names, the two
  DLLs and dxc.exe per architecture, licences and headers."""
  import io
  import zipfile
  machines = machines or {'x64': 0x8664, 'x86': 0x14c, 'arm64': 0xaa64}
  data = io.BytesIO()
  with zipfile.ZipFile(data, 'w') as z:
    for arch, machine in machines.items():
      for name in ('dxc.exe', 'dxcompiler.dll', 'dxil.dll'):
        z.writestr(f'bin\\{arch}\\{name}', tiny_exe({'OriginalFilename': name}, machine))
    z.writestr('inc\\dxcapi.h', '// header')
    z.writestr('LICENSE-MS.txt', 'licence')
  return data.getvalue()


class FakeDxcRelease:
  """GitHub, as far as the shader compiler's download asks it: the API's
  latest release, and the archive. published is the checksum it shows (None:
  the archive's own, '': none)."""
  TAG = 'v1.10.2611'

  def __init__(self, archive=None, published=None):
    self.archive, self.published, self.calls = archive or dxc_zip(), published, []

  def release(self):
    import hashlib
    digest = hashlib.sha256(self.archive).hexdigest() if self.published is None else self.published
    return json.dumps({'tag_name': self.TAG, 'assets': [
      {'name': 'linux_dxc_2026_11_25.x86_x64.tar.gz', 'browser_download_url': 'https://x/linux.tar.gz', 'size': 1},
      {'name': 'dxc_2026_11_26.zip', 'browser_download_url': 'https://x/dxc.zip', 'size': len(self.archive),
       'digest': f'sha256:{digest}' if digest else None},
      {'name': 'pdb_2026_11_26.zip', 'browser_download_url': 'https://x/pdb.zip', 'size': 1}]}).encode()

  def __call__(self, url, timeout=None):
    self.calls.append(url)
    if url.endswith('/releases/latest') and 'api.github.com' in url:
      return url, self.release()
    if url == 'https://x/dxc.zip':
      return url, self.archive
    raise OSError(f'offline: {url}')


class ShaderCompilerTest(Sandbox):
  TAG = FakeDxcRelease.TAG

  def setUp(self):
    super().setUp()
    self.fetcher = FakeDxcRelease()

  def dlls(self, arch):
    return {name: dxc.folder(self.cfg) / arch / name for name in dxc.NAMES}

  def test_download_keeps_the_dlls_of_each_architecture(self):
    have = dxc.download(self.cfg, self.fetcher)
    self.assertEqual((have['name'], have['asset'], have['arches']), (self.TAG, 'dxc_2026_11_26.zip', ['x64', 'x86', 'arm64']))
    self.assertEqual(dxc.folder(self.cfg), self.home / '.local/share/omarchy-windows-like/dxc')
    for arch in ('x64', 'x86', 'arm64'):
      for path in self.dlls(arch).values():
        self.assertEqual(pe.info(path, with_hash=False)['arch'], arch)
    self.assertTrue((dxc.folder(self.cfg) / 'LICENSE-MS.txt').is_file())
    # Only what Windows programs load: no compiler, headers or libraries.
    self.assertEqual(sorted(p.name for p in dxc.folder(self.cfg).iterdir()),
                     ['LICENSE-MS.txt', 'arm64', 'release.json', 'x64', 'x86'])
    self.assertEqual(sorted(p.name for p in (dxc.folder(self.cfg) / 'x64').iterdir()), ['dxcompiler.dll', 'dxil.dll'])
    # The same release again: asked about, not downloaded.
    self.fetcher.calls.clear()
    self.assertEqual(dxc.download(self.cfg, self.fetcher)['name'], self.TAG)
    self.assertNotIn('https://x/dxc.zip', self.fetcher.calls)

  def test_a_download_that_doesnt_check_out_is_thrown_away(self):
    with self.assertRaises(OSError):
      dxc.download(self.cfg, FakeDxcRelease(published='0' * 64))
    self.assertIsNone(dxc.installed(self.cfg))
    self.assertFalse(dxc.folder(self.cfg).exists())
    # A 64-bit DLL where the 32-bit one should be.
    with self.assertRaises(OSError):
      dxc.download(self.cfg, FakeDxcRelease(dxc_zip({'x64': 0x8664, 'x86': 0x8664})))
    self.assertFalse(dxc.folder(self.cfg).exists())

  def test_the_release_page_when_the_api_wont_answer(self):
    page = f'''<li><a href="/microsoft/DirectXShaderCompiler/releases/download/{self.TAG}/dxc_2026_11_26.zip" rel="nofollow">
      <span class="text-bold">dxc_2026_11_26.zip</span></a>
      <span class="Truncate-text">sha256:{'a' * 64}</span></li>
      <li><a href="/microsoft/DirectXShaderCompiler/releases/download/{self.TAG}/pdb_2026_11_26.zip">pdb</a>
      <span class="Truncate-text">sha256:{'b' * 64}</span></li>'''

    def web(url, timeout=None):
      if 'api.github.com' in url:
        raise OSError('HTTP Error 403: rate limit exceeded')
      if url.endswith('/releases/latest'):
        return f'https://github.com/microsoft/DirectXShaderCompiler/releases/tag/{self.TAG}', b'<html>'
      if url.endswith(f'/releases/expanded_assets/{self.TAG}'):
        return url, page.encode()
      raise OSError('offline')

    found = dxc.latest(web)
    self.assertEqual(found, {'name': self.TAG, 'asset': 'dxc_2026_11_26.zip', 'sha256': 'a' * 64, 'size': 0,
                             'url': f'https://github.com/microsoft/DirectXShaderCompiler/releases/download/{self.TAG}/dxc_2026_11_26.zip'})
    # The API answering without a checksum: the page supplies one.
    def mixed(url, timeout=None):
      return (url, FakeDxcRelease(published='').release()) if 'api.github.com' in url else web(url)
    self.assertEqual(dxc.latest(mixed)['sha256'], 'a' * 64)
    # Nobody answering at all.
    with self.assertRaises(OSError):
      dxc.latest(lambda url, timeout=None: web('https://offline'))

  def linked_prefix(self):
    self.fake_prefix()
    (self.cfg.drive_c / 'windows/syswow64').mkdir()
    dxc.download(self.cfg, self.fetcher)
    return self.cfg.drive_c / 'windows/system32', self.cfg.drive_c / 'windows/syswow64'

  def test_linked_into_windows_own_system_folders(self):
    system32, syswow64 = self.linked_prefix()
    # A program put its own 32-bit dxil.dll in syswow64: it stays as it is.
    (syswow64 / 'DXIL.dll').write_text('theirs')
    made = dxc.link(self.cfg)
    self.assertEqual(sorted(made), sorted([str(system32 / 'dxcompiler.dll'), str(system32 / 'dxil.dll'),
                                           str(syswow64 / 'dxcompiler.dll')]))
    self.assertEqual(os.readlink(system32 / 'dxcompiler.dll'), str(self.dlls('x64')['dxcompiler.dll']))
    self.assertEqual(os.readlink(syswow64 / 'dxcompiler.dll'), str(self.dlls('x86')['dxcompiler.dll']))
    self.assertEqual((syswow64 / 'DXIL.dll').read_text(), 'theirs')
    self.assertFalse(os.path.lexists(syswow64 / 'dxil.dll'))
    self.assertEqual(dxc.link(self.cfg), [])
    self.assertEqual(len(dxc.linked(self.cfg)), 3)
    self.assertEqual(sorted(os.listdir(system32)), ['dxcompiler.dll', 'dxil.dll'])
    # A link left leading nowhere is put right.
    (system32 / 'dxil.dll').unlink()
    (system32 / 'dxil.dll').symlink_to('/nowhere/dxil.dll')
    self.assertEqual(dxc.link(self.cfg), [str(system32 / 'dxil.dll')])
    # Taken out again: only the links.
    self.assertEqual(len(dxc.withdraw(self.cfg)), 3)
    self.assertEqual(os.listdir(system32), [])
    self.assertEqual(os.listdir(syswow64), ['DXIL.dll'])

  def test_a_32_bit_windows_gets_the_32_bit_ones(self):
    self.linked_prefix()
    (self.cfg.prefix / 'system.reg').write_text(SYSTEM_REG.replace('#arch=win64', '#arch=win32'))
    self.assertEqual(dxc.targets(self.cfg), [(self.cfg.drive_c / 'windows/system32', 'x86')])
    dxc.link(self.cfg)
    self.assertEqual(os.readlink(self.cfg.drive_c / 'windows/system32/dxil.dll'), str(self.dlls('x86')['dxil.dll']))

  def test_before_a_launch(self):
    system32, _ = self.linked_prefix()
    shutil.rmtree(dxc.folder(self.cfg))
    # Downloaded the first time, with the setup window saying so.
    said = []
    class Window:
      def begin(self, *args, **kwargs):
        said.append(args[0])
    self.assertTrue(dxc.provide(self.cfg, Window(), fetcher=self.fetcher))
    self.assertEqual(said, ['downloading'])
    self.assertTrue((system32 / 'dxcompiler.dll').exists())
    # Turned off, the links go.
    self.settings(shaderCompiler=False)
    self.assertFalse(dxc.provide(self.cfg, fetcher=self.fetcher))
    self.assertFalse(os.path.lexists(system32 / 'dxcompiler.dll'))
    self.assertEqual(dxc.status(self.cfg)['enabled'], False)

  def test_a_failed_download_lets_runs_go_on_and_waits_to_try_again(self):
    self.fake_prefix()
    tried = []

    def offline(url, timeout=None):
      tried.append(url)
      raise OSError('offline')

    notes = []
    self.assertFalse(dxc.provide(self.cfg, say=notes.append, fetcher=offline))
    self.assertTrue(notes and 'offline' in notes[0])
    asked = len(tried)
    self.assertFalse(dxc.provide(self.cfg, fetcher=offline))
    self.assertEqual(len(tried), asked)
    self.assertIn('offline', dxc.status(self.cfg)['error'])
    # An hour on, it is tried again; and a download that works clears the note.
    failed = self.cfg.shared_state / 'dxc-failed.json'
    failed.write_text(json.dumps({'time': time.time() - dxc.RETRY_AFTER - 1, 'error': 'offline'}))
    self.assertTrue(dxc.provide(self.cfg, fetcher=self.fetcher))
    self.assertFalse(failed.exists())
    self.assertEqual(dxc.status(self.cfg)['error'], '')

  def test_the_links_are_no_programs_own(self):
    system32, _ = self.linked_prefix()
    prefix.ensure_links(self.cfg)
    watched = journal.roots(self.cfg)
    before = journal.scan_all(self.cfg, watched)
    since = time.time_ns()
    dxc.link(self.cfg)
    (system32 / 'app.dll').write_text('dll')
    files, _, _ = journal.run_difference(self.cfg, watched, before, since)
    self.assertEqual([os.path.basename(p) for p in files], ['app.dll'])


def translator_tar(top, arch_folders, dlls, mode, machines={'x64': 0x8664, 'x32': 0x14c, 'x86': 0x14c}):
  import io
  import tarfile
  data = io.BytesIO()
  with tarfile.open(fileobj=data, mode=mode) as tar:
    for folder in arch_folders:
      for dll in dlls:
        body = tiny_exe({'OriginalFilename': dll}, machines[folder])
        info = tarfile.TarInfo(f'{top}/{folder}/{dll}.dll')
        info.size = len(body)
        tar.addfile(info, io.BytesIO(body))
  return data.getvalue()


class FakeTranslatorReleases:
  """GitHub for DXVK and VKD3D-Proton: each one's latest release and archive."""

  def __init__(self, tag='v3.2'):
    import hashlib
    self.archives = {
      'dxvk': (f'dxvk-{tag[1:]}.tar.gz', translator_tar(f'dxvk-{tag[1:]}', ('x64', 'x32'), vulkan.COMPONENTS['dxvk']['dlls'], 'w:gz')),
      'vkd3d-proton': (f'vkd3d-proton-{tag[1:]}.tar.zst',
                       translator_tar(f'vkd3d-proton-{tag[1:]}', ('x64', 'x86'), vulkan.COMPONENTS['vkd3d-proton']['dlls'], 'w:zst')),
    }
    self.tag, self.sha = tag, {k: hashlib.sha256(v[1]).hexdigest() for k, v in self.archives.items()}
    self.calls = []

  def __call__(self, url, timeout=None):
    self.calls.append(url)
    for name, component in vulkan.COMPONENTS.items():
      asset, body = self.archives[name]
      if url == f'https://api.github.com/repos/{component["repository"]}/releases/latest':
        return url, json.dumps({'tag_name': self.tag, 'assets': [
          {'name': asset, 'browser_download_url': f'https://x/{asset}', 'size': len(body), 'digest': f'sha256:{self.sha[name]}'}]}).encode()
      if url == f'https://x/{asset}':
        return url, body
    raise OSError(f'offline: {url}')


class VulkanTest(Sandbox):
  WINE = layers.Resolved('wine', 'wine', 'wine-11.23', wine='/usr/bin/wine')
  PROTON = layers.Resolved('proton', 'proton', 'UMU-Proton')

  def setUp(self):
    super().setUp()
    self.fake_prefix()
    self.system32, self.syswow64 = self.cfg.drive_c / 'windows/system32', self.cfg.drive_c / 'windows/syswow64'
    self.syswow64.mkdir()
    # Wine's placeholders for its own Direct3D.
    for folder in (self.system32, self.syswow64):
      for name in vulkan.NAMES:
        (folder / name).write_text('wine placeholder')

  def test_download_link_and_put_back(self):
    fetcher = FakeTranslatorReleases()
    self.assertEqual(vulkan.download(self.cfg, fetcher), {'dxvk': 'v3.2', 'vkd3d-proton': 'v3.2'})
    self.assertTrue(vulkan.complete(self.cfg))
    self.assertEqual(pe.info(vulkan.folder(self.cfg) / 'dxvk/x86/d3d9.dll', with_hash=False)['arch'], 'x86')
    made = vulkan.link(self.cfg)
    self.assertEqual(len(made), 14)
    self.assertEqual(os.readlink(self.system32 / 'd3d12.dll'), str(vulkan.folder(self.cfg) / 'vkd3d-proton/x64/d3d12.dll'))
    self.assertEqual(os.readlink(self.syswow64 / 'dxgi.dll'), str(vulkan.folder(self.cfg) / 'dxvk/x86/dxgi.dll'))
    # Wine's own are kept aside, and come back when the links go.
    self.assertEqual((self.system32 / '.d3d11.dll.windows-like-original').read_text(), 'wine placeholder')
    self.assertEqual(vulkan.link(self.cfg), [])
    self.assertEqual(len(vulkan.withdraw(self.cfg)), 14)
    self.assertEqual((self.system32 / 'd3d11.dll').read_text(), 'wine placeholder')
    self.assertFalse(any('windows-like' in n for n in os.listdir(self.system32)))
    # The same release again is not downloaded again.
    fetcher.calls.clear()
    vulkan.download(self.cfg, fetcher)
    self.assertFalse(any(c.startswith('https://x/') for c in fetcher.calls))

  def test_only_under_wine_and_only_when_on(self):
    fetcher = FakeTranslatorReleases()
    self.assertFalse(vulkan.provide(self.cfg, self.PROTON, fetcher=fetcher))
    self.assertEqual(fetcher.calls, [])
    self.assertEqual(vulkan.overrides(self.cfg, self.WINE), '')
    self.assertTrue(vulkan.provide(self.cfg, self.WINE, fetcher=fetcher))
    self.assertEqual(vulkan.overrides(self.cfg, self.PROTON), '')
    self.assertEqual(vulkan.overrides(self.cfg, self.WINE), 'd3d8,d3d9,d3d10core,d3d11,dxgi,d3d12,d3d12core=n,b')
    self.assertIn('d3d12core=n,b', layers.build_env(self.cfg, self.WINE)['WINEDLLOVERRIDES'])
    self.assertNotIn('d3d12', layers.build_env(self.cfg, self.PROTON)['WINEDLLOVERRIDES'])
    # The user's own word on those DLLs wins.
    self.settings(env={'WINEDLLOVERRIDES': 'd3d11=b'})
    self.assertEqual(layers.build_env(self.cfg, self.WINE)['WINEDLLOVERRIDES'], 'd3d11=b;winemenubuilder.exe=d')
    self.settings(directxVulkan=False)
    self.assertFalse(vulkan.provide(self.cfg, self.WINE, fetcher=fetcher))
    self.assertEqual(vulkan.linked(self.cfg), [])
    self.assertEqual((self.syswow64 / 'd3d9.dll').read_text(), 'wine placeholder')

  def test_a_failed_download_runs_on_wines_own(self):
    def offline(url, timeout=None):
      raise OSError('offline')
    self.assertFalse(vulkan.provide(self.cfg, self.WINE, fetcher=offline))
    self.assertIn('offline', vulkan.status(self.cfg)['error'])
    self.assertEqual((self.system32 / 'd3d11.dll').read_text(), 'wine placeholder')


GOG_INFO = {'gameId': '1454315831', 'rootGameId': '1454315831', 'name': 'Fallout 3', 'playTasks': [
  {'category': 'launcher', 'isPrimary': True, 'name': 'Fallout 3', 'path': 'FalloutLauncher.exe', 'type': 'FileTask'},
  {'category': 'game', 'isHidden': True, 'name': 'Fallout 3', 'path': 'Fallout3.exe', 'type': 'FileTask'},
  {'category': 'tool', 'name': 'G.E.C.K.', 'path': 'Geck.exe', 'type': 'FileTask'},
  {'category': 'document', 'link': 'http://www.gog.com/support', 'name': 'Support', 'type': 'URLTask'}]}


class GogTest(Sandbox):
  def setUp(self):
    super().setUp()
    self.fake_prefix()
    prefix.ensure_links(self.cfg)
    self.game = self.cfg.programs_x86 / 'Fallout 3'
    self.game.mkdir(parents=True)
    for exe in ('FalloutLauncher.exe', 'Fallout3.exe', 'Geck.exe'):
      (self.game / exe).write_bytes(b'MZ')
    (self.game / 'goggame-1454315831.info').write_text(json.dumps(GOG_INFO))

  def galaxy_link(self, path='C:\\Program Files (x86)\\Fallout 3'):
    return {'target': 'C:\\Program Files\\GOG Galaxy\\GalaxyClient.exe',
            'arguments': f'/command=runGame /gameId=1454315831 /path="{path}"'}

  def test_a_shortcut_through_galaxy_is_the_games(self):
    game = gog.through_galaxy(self.cfg, self.galaxy_link())
    self.assertEqual(os.path.realpath(game['target']), os.path.realpath(self.game / 'FalloutLauncher.exe'))
    self.assertEqual(os.path.realpath(game['working_dir']), os.path.realpath(self.game))
    self.assertIsNone(gog.through_galaxy(self.cfg, {'target': 'C:\\x\\Game.exe', 'arguments': ''}))
    self.assertIsNone(gog.through_galaxy(self.cfg, self.galaxy_link('C:\\Nowhere')))
    shortcut = self.cfg.drive_c / 'ProgramData/Microsoft/Windows/Start Menu/Programs/Fallout 3.lnk'
    shortcut.parent.mkdir(parents=True, exist_ok=True)
    shortcut.write_bytes(b'')
    real_read = lnk.read
    lnk.read = lambda path: {**self.galaxy_link(), 'working_dir': '', 'name': '', 'icon': '', 'icon_index': 0}
    try:
      launch = runner.plan(self.cfg, str(shortcut))
      found = {s['name']: s['target'] for s in shortcuts.find_shortcuts(self.cfg)}
    finally:
      lnk.read = real_read
    self.assertEqual(launch.args, ['C:\\Program Files (x86)\\Fallout 3\\FalloutLauncher.exe'])
    self.assertEqual(os.path.realpath(found['Fallout 3']), os.path.realpath(self.game / 'FalloutLauncher.exe'))

  def test_games_galaxy_would_start_as_administrator(self):
    game = self.cfg.programs_x86 / 'Game'
    game.mkdir(parents=True)
    info = game / 'goggame-1.info'
    text = '{\n "gameId": "1",\n "playTasks": [{"path": "a.exe", "runAsAdmin": true}, {"path": "b.exe"}]\n}\n'
    info.write_text(text[:40])
    self.assertEqual(gog.without_admin(self.cfg), [])  # still being written
    info.write_text(text)
    self.settings(gameFixes=False)
    self.assertEqual(gog.without_admin(self.cfg), [])
    self.settings()
    self.assertEqual(gog.without_admin(self.cfg), [str(info)])
    self.assertEqual(info.read_text(), text.replace('true', 'false'))
    self.assertEqual(gog.without_admin(self.cfg), [])
    self.assertEqual([p.name for p in game.iterdir()], ['goggame-1.info'])

  def test_epics_games(self):
    notes = self.cfg.programdata / 'Epic/EpicGamesLauncher/Data/Manifests'
    notes.mkdir(parents=True)
    (notes / 'a.item').write_text(json.dumps({'AppName': 'Catnip', 'DisplayName': 'B3', 'InstallLocation': 'Z:' + str(self.home / 'B3').replace('/', '\\')}))
    (self.home / 'B3').mkdir()
    tools = self.cfg.tools / 'GE/protonfixes'
    tools.mkdir(parents=True)
    (tools / 'umu-database.csv').write_text('T,STORE,CODENAME,UMU_ID\nB3,egs,Catnip,umu-397540,,\n')
    extras = gog.extras(self.cfg, {}, self.home / 'B3/b3.exe')
    self.assertEqual((extras['gameId'], extras['env']['STORE']), ('umu-397540', 'egs'))
    self.assertIsNone(gog.umu_id(self.cfg, self.home / 'other.exe'))

  def test_umu_id_from_protons_database_then_umus_server(self):
    database = self.cfg.tools / 'GE-Proton11-16' / 'protonfixes' / 'umu-database.csv'
    database.parent.mkdir(parents=True)
    database.write_text('TITLE,STORE,CODENAME,UMU_ID\nFallout 3: Game of the Year Edition,gog,1454315831,umu-22370,,,\n')
    def offline(url, timeout=None):
      raise OSError('offline')
    self.assertEqual(gog.umu_id(self.cfg, self.game / 'Fallout3.exe', offline), 'umu-22370')
    # A tool of the game's is no game.
    self.assertIsNone(gog.umu_id(self.cfg, self.game / 'Geck.exe', offline))
    extras = gog.extras(self.cfg, {}, self.game / 'FalloutLauncher.exe', offline)
    self.assertEqual(extras, {'gameId': 'umu-22370', 'env': {'STORE': 'gog'}})
    self.assertEqual(gog.extras(self.cfg, {'gameId': 'umu-1'}, self.game / 'Fallout3.exe', offline), {'gameId': 'umu-1'})
    self.assertEqual(shortcuts.program_number(self.cfg, str(self.game / 'Fallout3.exe'), 'fallout-3'), 22370)
    # Not in the database: umu's server is asked, and the answer kept.
    database.unlink()
    asked = []
    def umu(url, timeout=None):
      asked.append(url)
      return url, b'[{"title":"Fallout 3","umu_id":"umu-22370"}]'
    self.assertEqual(gog.umu_id(self.cfg, self.game / 'Fallout3.exe', umu), 'umu-22370')
    self.assertEqual(gog.umu_id(self.cfg, self.game / 'Fallout3.exe', umu), 'umu-22370')
    self.assertEqual(len(asked), 1)
    self.assertIn('codename=1454315831&store=gog', asked[0])
    self.settings(gameFixes=False)
    self.assertIsNone(gog.umu_id(self.cfg, self.game / 'Fallout3.exe', umu))

  def test_an_installers_own_entry_among_the_runtimes_it_brings(self):
    files = [str(os.path.realpath(self.game / name)) for name in ('Fallout3.exe', 'FalloutLauncher.exe')]
    entries = [
      {'name': 'Microsoft Visual C++ 2005 Redistributable (x64)', 'location': '', 'icon': '', 'uninstall': 'MsiExec.exe /X{AD8A2FA1}'},
      {'name': 'Fallout 3', 'location': 'C:\\Program Files (x86)\\Fallout 3', 'icon': '', 'uninstall': ''},
      {'name': 'Microsoft Visual C++ 2005 Redistributable', 'location': '', 'icon': '', 'uninstall': 'MsiExec.exe /X{7299052b}'},
    ]
    self.assertEqual(runner.main_entry(self.cfg, entries, files, {'name': 'Fallout 3'})['name'], 'Fallout 3')
    self.assertEqual(runner.main_entry(self.cfg, entries[:1], files, {})['name'], entries[0]['name'])


class JournalTest(Sandbox):
  def setUp(self):
    super().setUp()
    self.fake_prefix()
    prefix.ensure_links(self.cfg)
    self.programs = self.cfg.folders['programs']
    self.portable = self.home / 'Downloads' / 'tool'
    self.portable.mkdir(parents=True)
    (self.portable / 'tool.exe').write_text('exe')
    (self.cfg.folders['documents'] / 'deep/er').mkdir(parents=True)
    (self.cfg.folders['documents'] / 'deep/er/old.txt').write_text('old')

  def a_run(self):
    """What an installer does between the two scans."""
    watched = journal.roots(self.cfg, self.portable)
    before = journal.scan_all(self.cfg, watched)
    keys_before = registry.all_keys(self.cfg.prefix)
    since = time.time_ns()
    time.sleep(0.02)
    (self.programs / 'App/data').mkdir(parents=True)
    (self.programs / 'App/app.exe').write_text('app')
    (self.programs / 'App/data/big.bin').write_text('x' * 1000)
    (self.cfg.roaming / 'App').mkdir()
    (self.cfg.roaming / 'App/settings.ini').write_text('s')
    (self.cfg.roaming / 'Microsoft/keep.ini').write_text('changed!')
    (self.cfg.folders['temp'] / 'setup.tmp').write_text('t')
    (self.cfg.folders['saves'] / 'App').mkdir(parents=True)
    (self.cfg.folders['saves'] / 'App/slot1.sav').write_text('save')
    (self.cfg.folders['documents'] / 'report.txt').write_text('r')
    (self.cfg.folders['documents'] / 'deep/er/new.txt').write_text('n')
    (self.cfg.folders['documents'] / 'Fresh/sub').mkdir(parents=True)
    (self.cfg.folders['documents'] / 'Fresh/sub/f.txt').write_text('f')
    (self.portable / 'tool.ini').write_text('i')
    (self.cfg.drive_c / 'windows/system32/app.dll').write_text('dll')
    return watched, before, keys_before, since

  def test_roots(self):
    kinds = {key: how for key, _, how in journal.roots(self.cfg, self.portable)}
    self.assertEqual(kinds['programs'], 'full')
    self.assertEqual(kinds['documents'], 'shallow')
    self.assertEqual(kinds['folder'], 'full')
    # A program in Programs, or right in Downloads, adds no folder of its own.
    self.assertNotIn('folder', [k for k, _, _ in journal.roots(self.cfg, self.programs / 'App')])
    self.assertNotIn('folder', [k for k, _, _ in journal.roots(self.cfg, self.cfg.folders['downloads'])])

  def test_difference_of_a_run(self):
    watched, before, _, since = self.a_run()
    files, folders, changed = journal.run_difference(self.cfg, watched, before, since)
    rel = lambda paths: sorted(os.path.relpath(p, self.home) for p in paths)
    self.assertEqual(rel(files), sorted([
      'Programs/App/app.exe', 'Programs/App/data/big.bin', '.local/share/windows/roaming/App/settings.ini',
      'Games/Saves/App/slot1.sav', 'Documents/report.txt', 'Documents/deep/er/new.txt', 'Documents/Fresh/sub/f.txt',
      'Downloads/tool/tool.ini', '.local/share/omarchy-windows-like/windows/drive_c/windows/system32/app.dll']))
    self.assertEqual(rel(folders), sorted(['Programs/App', 'Programs/App/data', '.local/share/windows/roaming/App',
                                           'Games/Saves/App', 'Documents/Fresh', 'Documents/Fresh/sub']))
    self.assertEqual(rel(changed), ['.local/share/windows/roaming/Microsoft/keep.ini'])
    # The temporary folder is nobody's record.
    self.assertFalse(any('setup.tmp' in p for p in files))

  def record_it(self):
    watched, before, keys_before, since = self.a_run()
    with open(self.cfg.prefix / 'system.reg', 'a') as f:
      f.write('\n[Software\\\\App] 1\n"a"="b"\n\n[Software\\\\App\\\\Sub] 1\n\n'
              '[Software\\\\Microsoft\\\\Windows\\\\CurrentVersion\\\\Uninstall\\\\App_is1] 1\n"DisplayName"="App 2.0"\n'
              '"Publisher"="Makers"\n"DisplayVersion"="2.0"\n"InstallLocation"="C:\\\\Program Files\\\\App"\n'
              '"UninstallString"="\\"C:\\\\Program Files\\\\App\\\\unins000.exe\\""\n')
    launch = runner.Launch(['Z:\\setup.exe', '/S'], self.portable, str(self.portable / 'tool.exe'))
    resolved = layers.Resolved('proton', 'proton', 'UMU-Proton-11')
    run = runner.record_run(self.cfg, resolved, launch, None, ('tool-0000', 'tool'), watched, before, keys_before, since,
                            [], [str(self.portable)], 'abc', {'publisher': 'P'}, time.time(), 0)
    return run

  def test_record_marks_and_listing(self):
    run = self.record_it()
    self.assertEqual(run['program'], 'app-2-0')
    self.assertEqual(run['registry'], ['HKLM\\Software\\App', 'HKLM\\Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\App_is1'])
    self.assertTrue((self.cfg.state / 'runs' / f'{run["id"]}.json').is_file())
    record = journal.load(self.cfg, 'app-2-0')
    self.assertEqual((record['name'], record['publisher'], record['version']), ('App 2.0', 'Makers', '2.0'))
    self.assertEqual(record['installDir'], str(self.programs / 'App'))
    self.assertEqual(record['installer'], {'path': str(self.portable / 'tool.exe'), 'sha256': 'abc'})
    self.assertEqual(record['layer'], 'proton')
    # Marks, where the filesystem takes them.
    app = self.programs / 'App/app.exe'
    if journal.mark(app, 'app-2-0'):
      self.assertEqual(journal.read_mark(app), 'app-2-0')
      self.assertEqual(journal.read_mark(self.programs / 'App'), 'app-2-0')
      self.assertEqual(journal.read_mark(self.cfg.folders['documents'] / 'report.txt'), 'app-2-0')
    self.assertEqual(journal.read_mark(self.portable / 'tool.exe'), '')

    listed = journal.programs(self.cfg)
    row = next(p for p in listed if p['id'] == 'app-2-0')
    self.assertEqual(set(row), {'id', 'name', 'publisher', 'version', 'installDir', 'size', 'installed', 'entries', 'canUninstall', 'files',
                                'environment'})
    self.assertEqual((row['installed'], row['canUninstall'], row['files']), (True, True, 9))
    self.assertGreaterEqual(row['size'], 1000)
    # The registry's other programs are listed too, without a record.
    self.assertIn('7-zip-23-01-x64', [p['id'] for p in listed])

    files = journal.files(self.cfg, 'app-2-0')
    groups = {g['key']: g for g in files['groups']}
    self.assertEqual(list(groups), ['programs', 'data', 'saves', 'documents', 'folder', 'windows'])
    self.assertEqual((groups['programs']['count'], groups['programs']['size'], groups['programs']['label']), (2, 1003, 'Programs'))
    self.assertEqual(groups['folder']['path'], str(self.portable))
    self.assertEqual([g['removable'] for g in files['groups']], [True, True, False, False, True, True])
    self.assertEqual(set(groups['data']['files'][0]), {'path', 'size'})
    self.assertEqual(files['registry'], run['registry'])
    everything = journal.files(self.cfg)
    self.assertEqual(everything['groups'][0]['files'][0]['program'], 'app-2-0')
    self.assertEqual(journal.files(self.cfg, 'nothing'), {'groups': [], 'registry': []})

    self.assertEqual(journal.origin(self.cfg, app), {'program': 'app-2-0', 'name': 'App 2.0', 'installed': True})
    self.assertIsNone(journal.origin(self.cfg, self.portable / 'tool.exe'))
    # A later run from the program's folder is the same program's.
    self.assertEqual(journal.program_for_file(self.cfg, app), ('app-2-0', 'App 2.0'))
    self.assertEqual(journal.program_for_file(self.cfg, self.cfg.drive_c / 'Program Files/7-Zip/7zFM.exe')[0][:5], '7zfm-')

  def test_undo_leaves_folders_as_they_were_and_the_users_files_alone(self):
    self.record_it()
    record = journal.load(self.cfg, 'app-2-0')
    removed = journal.remove_recorded(self.cfg, record)
    self.assertEqual(removed, {'files': 5, 'folders': 3, 'registry': 3})
    self.assertFalse((self.programs / 'App').exists())
    self.assertFalse((self.cfg.roaming / 'App').exists())
    self.assertFalse((self.portable / 'tool.ini').exists())
    self.assertFalse((self.cfg.drive_c / 'windows/system32/app.dll').exists())
    # Saves and documents are the user's: listed, never removed.
    self.assertTrue((self.cfg.folders['saves'] / 'App/slot1.sav').is_file())
    self.assertTrue((self.cfg.folders['documents'] / 'report.txt').is_file())
    self.assertTrue((self.cfg.folders['documents'] / 'Fresh/sub/f.txt').is_file())
    self.assertTrue((self.portable / 'tool.exe').is_file())
    keys = registry.keys(self.cfg.prefix / 'system.reg')
    self.assertFalse(any('App' in k.split('\\') or 'App_is1' in k for k in keys))
    self.assertIn('Software\\7-Zip', keys)
    self.assertIsNone(journal.load(self.cfg, 'app-2-0'))

  def test_leftovers_keep_what_stands_beside_a_program_run_in_place(self):
    self.record_it()
    record = journal.load(self.cfg, 'app-2-0')
    journal.remove_recorded(self.cfg, record, keep_in_place=True)
    self.assertTrue((self.portable / 'tool.ini').is_file())
    self.assertFalse((self.programs / 'App').exists())

  def test_another_programs_files_are_not_claimed(self):
    mine, theirs, shared = self.programs / 'Mine/a.txt', self.programs / 'Other Thing/b.txt', self.cfg.roaming / 'c.txt'
    for path in (mine, theirs, shared):
      path.parent.mkdir(parents=True, exist_ok=True)
      path.write_text('x')
    others = [{'pid': 1, 'name': 'Other Thing', 'folders': []}]
    claimed = journal.claim(self.cfg, 'mine', 'Mine', [str(mine), str(theirs), str(shared)], [], others)
    self.assertEqual(claimed, [str(mine), str(shared)])
    if journal.mark(shared, 'somebody'):
      self.assertEqual(journal.claim(self.cfg, 'mine', 'Mine', [str(shared)], [], []), [])


class ShortcutsTest(Sandbox):
  def setUp(self):
    super().setUp()
    self.fake_prefix()
    prefix.ensure_links(self.cfg)
    app = self.cfg.folders['programs'] / '7-Zip'
    app.mkdir()
    for name in ('7zFM.exe', 'Uninstall.exe', '7-zip.chm'):
      (app / name).write_bytes(b'MZ')
    self.menu = self.cfg.drive_c / 'ProgramData/Microsoft/Windows/Start Menu/Programs/7-Zip'
    self.menu.mkdir(parents=True)
    (self.menu / '7-Zip File Manager.lnk').write_bytes(shortcut('C:\\Program Files\\7-Zip\\7zFM.exe', description='Archives'))
    (self.menu / '7-Zip Help.lnk').write_bytes(shortcut('C:\\Program Files\\7-Zip\\7-zip.chm'))
    (self.menu / 'Uninstall 7-Zip.lnk').write_bytes(shortcut('C:\\Program Files\\7-Zip\\Uninstall.exe'))
    (self.menu / 'Gone.lnk').write_bytes(shortcut('C:\\Program Files\\Gone\\gone.exe'))
    (self.menu / 'broken.lnk').write_bytes(b'not a shortcut')
    (self.cfg.folders['desktop'] / '7-Zip.lnk').write_bytes(shortcut('C:\\Program Files\\7-Zip\\7zFM.exe'))
    self.proton = layers.Resolved('proton', 'proton', 'UMU-Proton-11')
    self.wine = layers.Resolved('wine', 'wine', 'wine-11.23', wine='/usr/bin/wine')

  def test_sync_writes_follows_the_layer_and_removes(self):
    result = shortcuts.sync(self.cfg, self.proton)
    name = 'windows-like-app-7-zip-file-manager.desktop'
    self.assertEqual(result['written'], [name])
    self.assertEqual(result['entries'], {name: '7-zip-23-01-x64'})
    text = (self.cfg.applications / name).read_text()
    number = layers.game_number('C:\\Program Files\\7-Zip\\7zFM.exe')
    self.assertIn('Name=7-Zip File Manager\n', text)
    self.assertIn('Comment=Archives\n', text)
    self.assertIn(f'StartupWMClass=steam_app_{number}\n', text)
    self.assertIn('X-Windows-Like-Program=7-zip-23-01-x64\n', text)
    exec_line = next(l for l in text.splitlines() if l.startswith('Exec='))
    self.assertTrue(exec_line.startswith(f'Exec={REPO}/bin/omarchy-windows-like run --no-confirm "'))
    self.assertTrue(exec_line.endswith('Start Menu/Programs/7-Zip/7-Zip File Manager.lnk"'))
    # Reached through the prefix, so moving the data folder doesn't orphan it.
    self.assertIn(str(self.cfg.drive_c / 'ProgramData'), exec_line)
    # Top level only: that is where Start's Recently installed looks.
    self.assertEqual([p.name for p in self.cfg.applications.iterdir()], [name])
    # Nothing to do the second time.
    self.assertEqual(shortcuts.sync(self.cfg, self.proton)['written'], [])
    # Under Wine the window is named after the exe.
    self.assertEqual(shortcuts.sync(self.cfg, self.wine)['written'], [name])
    self.assertIn('StartupWMClass=7zfm.exe\n', (self.cfg.applications / name).read_text())
    # The shortcut goes; so does the entry.
    (self.menu / '7-Zip File Manager.lnk').unlink()
    (self.cfg.folders['desktop'] / '7-Zip.lnk').unlink()
    self.assertEqual(shortcuts.sync(self.cfg, self.wine)['removed'], [name])
    self.assertEqual(list(self.cfg.applications.iterdir()), [])

  def test_shortcuts_off(self):
    self.settings(shortcuts=False)
    self.assertEqual(shortcuts.sync(self.cfg, self.proton)['entries'], {})

  def test_exec_quoting(self):
    self.assertEqual(shortcuts.quote_exec('/plain/path-1.lnk'), '/plain/path-1.lnk')
    self.assertEqual(shortcuts.quote_exec('/a b/100% "x" $y.lnk'), '"/a b/100%% \\"x\\" \\$y.lnk"')

  def test_generic_icon_without_icoutils(self):
    path = os.environ.get('PATH', '')
    os.environ['PATH'] = '/nonexistent'
    try:
      shortcuts.sync(self.cfg, self.proton)
    finally:
      os.environ['PATH'] = path
    text = (self.cfg.applications / 'windows-like-app-7-zip-file-manager.desktop').read_text()
    self.assertIn('Icon=application-x-ms-dos-executable\n', text)


class RunnerTest(Sandbox):
  def setUp(self):
    super().setUp()
    self.fake_prefix()
    prefix.ensure_links(self.cfg)

  def test_plans_by_kind_of_file(self):
    folder = self.home / 'Stuff' / 'A Game'
    folder.mkdir(parents=True)
    for name in ('game.exe', 'setup.msi', 'go.bat', 'manual.pdf'):
      (folder / name).write_text('x')
    z = 'Z:' + str(folder).replace('/', '\\')
    exe = runner.plan(self.cfg, folder / 'game.exe', ['-windowed'])
    self.assertEqual((exe.args, exe.cwd, exe.target), ([z + '\\game.exe', '-windowed'], str(folder), str(folder / 'game.exe')))
    self.assertEqual(runner.plan(self.cfg, folder / 'setup.msi', ['/qn']).args, ['msiexec', '/i', z + '\\setup.msi', '/qn'])
    self.assertEqual(runner.plan(self.cfg, folder / 'go.bat').args, ['cmd', '/c', 'call', z + '\\go.bat'])
    # What Windows opens it with, when something does.
    with self.assertRaisesRegex(runner.Refused, 'no Windows program here opens .pdf'):
      runner.plan(self.cfg, folder / 'manual.pdf')
    with open(self.cfg.prefix / 'system.reg', 'a') as f:
      f.write('\n[Software\\\\Classes\\\\.pdf] 1\n@="pdffile"\n\n[Software\\\\Classes\\\\pdffile\\\\shell\\\\open\\\\command] 1\n@="C:\\\\r.exe \\"%1\\""\n')
    other = runner.plan(self.cfg, folder / 'manual.pdf')
    self.assertEqual((other.args[:3], other.tracked), (['start', '/wait', '/unix'], False))
    for name, start in (('a.msp', ['msiexec', '/p']), ('a.vbs', ['wscript']), ('a.reg', ['regedit']), ('a.cpl', ['control'])):
      (folder / name).write_text('x')
      self.assertEqual(runner.plan(self.cfg, folder / name).args, start + [f'{z}\\{name}'])
    for name, why in (('a.ps1', 'PowerShell'), ('a.msix', 'Store'), ('a.DLL', 'part of a program'), ('a.jar', 'Java')):
      (folder / name).write_text('x')
      with self.assertRaisesRegex(runner.Refused, why):
        runner.plan(self.cfg, folder / name)
    # An installed program is run by its place under C:, in its own folder.
    app = self.cfg.folders['programs'] / 'App'
    app.mkdir()
    (app / 'app.exe').write_text('x')
    installed = runner.plan(self.cfg, app / 'app.exe')
    self.assertEqual(installed.args, ['C:\\Program Files\\App\\app.exe'])
    self.assertEqual(installed.cwd, str(self.cfg.drive_c / 'Program Files/App'))
    # A shortcut runs its target, with its arguments, in its folder.
    link = self.home / 'App.lnk'
    link.write_bytes(shortcut('C:\\Program Files\\App\\app.exe', '-a "b c"', 'C:\\windows'))
    planned = runner.plan(self.cfg, link, ['extra'])
    self.assertEqual(planned.args, ['C:\\Program Files\\App\\app.exe', '-a', 'b c', 'extra'])
    self.assertEqual((planned.cwd, planned.target), (str(self.cfg.drive_c / 'windows'), str(self.cfg.drive_c / 'Program Files/App/app.exe')))
    link.write_bytes(shortcut('C:\\Program Files\\Gone\\gone.exe'))
    with self.assertRaises(runner.Refused):
      runner.plan(self.cfg, link)

  def test_shortcuts_to_links_folders_and_damage(self):
    page = self.home / 'page.url'
    page.write_text('[InternetShortcut]\r\nURL=https://example.com/a?b=c\r\n')
    self.assertEqual(runner.plan(self.cfg, page).opens, 'https://example.com/a?b=c')
    page.write_text('[InternetShortcut]\nURL=com.epic.launcher://apps/x\n')
    with self.assertRaisesRegex(runner.Refused, 'no Windows program here opens such links'):
      runner.plan(self.cfg, page)
    with open(self.cfg.prefix / 'user.reg', 'a') as f:
      f.write('\n[Software\\\\Classes\\\\com.epic.launcher] 1\n"URL Protocol"=""\n\n'
              '[Software\\\\Classes\\\\com.epic.launcher\\\\shell\\\\open\\\\command] 1\n@="C:\\\\e.exe %1"\n')
    self.assertEqual(runner.plan(self.cfg, page).args, ['start', '/wait', 'com.epic.launcher://apps/x'])
    page.write_text('[InternetShortcut]\nURL=file:///etc/passwd\n')
    with self.assertRaises(runner.Refused):
      runner.plan(self.cfg, page)
    (self.cfg.folders['programs'] / 'App').mkdir()
    (self.cfg.folders['programs'] / 'App/app.exe').write_text('x')
    link = self.home / 'a.lnk'
    link.write_bytes(shortcut('%ProgramFiles%\\App\\app.exe'))
    self.assertEqual(runner.plan(self.cfg, link).args, ['C:\\Program Files\\App\\app.exe'])
    link.write_bytes(shortcut('C:\\Program Files\\App'))
    self.assertEqual(runner.plan(self.cfg, link).opens, str(self.cfg.folders['programs'] / 'App'))
    link.write_bytes(shortcut('C:\\Program Files\\App')[:80])
    with self.assertRaisesRegex(runner.Refused, 'not a shortcut that can be read'):
      runner.plan(self.cfg, link)

  def test_arguments_that_are_linux_paths(self):
    rom = self.home / 'roms' / 'base rom.z64'
    rom.parent.mkdir()
    rom.write_text('x')
    z = 'Z:' + str(rom).replace('/', '\\')
    one = lambda text, folder='': runner.windows_argument(self.cfg, text, folder)
    self.assertEqual(one(str(rom)), z)
    self.assertEqual(one(rom.as_uri()), z)
    self.assertEqual(one(str(self.cfg.folders['programs'])), 'C:\\Program Files')
    # Switches, and what isn't there.
    for text in ('/S', '/home', '/tmp/', '/D=C:\\x', '--out', 'build', 'C:\\x', str(rom) + '.new'):
      self.assertEqual(one(text), text)
    was = os.getcwd()
    try:
      os.chdir(rom.parent)
      self.assertEqual(one('base rom.z64', str(self.home)), z)
      self.assertEqual(one('base rom.z64', str(rom.parent)), 'base rom.z64')
      self.assertEqual(one('base rom.z64'), 'base rom.z64')
    finally:
      os.chdir(was)
    self.settings(pathArguments=False)
    self.assertEqual(one(str(rom)), str(rom))

  def test_programs_no_layer_runs(self):
    def program(name, machine=0x8664, subsystem=2, magic=b'PE\0\0'):
      head = bytearray(b'MZ' + b'\0' * 62)
      struct.pack_into('<I', head, 0x3c, 64)
      new = bytearray(magic + b'\0' * 120)
      struct.pack_into('<H', new, 4, machine)
      struct.pack_into('<H', new, 24 + 68, subsystem)
      (self.home / name).write_bytes(bytes(head + new))
      return str(self.home / name)
    proton = layers.Resolved('proton', 'proton', 'x')
    self.assertTrue(runner.check_program(proton, program('c.exe', subsystem=3))['console'])
    self.assertFalse(runner.check_program(proton, program('g.exe'))['console'])
    for path, why in ((program('o.exe', magic=b'NE\0\0'), '16-bit'), (program('d.exe', magic=b'\0\0\0\0'), 'DOSBox')):
      with self.assertRaisesRegex(runner.Refused, why):
        runner.check_program(proton, path)
    if not layers.for_this_machine('x', 'aarch64'):
      with self.assertRaisesRegex(runner.Refused, 'ARM'):
        runner.check_program(proton, program('a.exe', machine=0xaa64))

  def test_entries_appear_while_the_installer_still_runs(self):
    app = self.cfg.folders['programs'] / 'App'
    app.mkdir()
    (app / 'app.exe').write_bytes(b'MZ')
    menu = self.cfg.drive_c / 'ProgramData/Microsoft/Windows/Start Menu/Programs'
    entry = self.cfg.applications / 'windows-like-app-my-app.desktop'
    every, runner.NewShortcuts.EVERY = runner.NewShortcuts.EVERY, 0.05
    try:
      with runner.NewShortcuts(self.cfg, layers.Resolved('wine', 'wine', 'x', wine='/usr/bin/wine')):
        time.sleep(0.3)
        (menu / 'My App.lnk').write_bytes(shortcut('C:\\Program Files\\App\\app.exe'))
        for _ in range(100):
          if entry.exists():
            break
          time.sleep(0.05)
        self.assertTrue(entry.exists())
        time.sleep(0.3)
    finally:
      runner.NewShortcuts.EVERY = every

  def test_a_console_of_its_own(self):
    launch = runner.Launch(['cmd', '/c', 'call', 'Z:\\a b\\t.bat', '100%', 'x&y'], '/')
    script = runner.in_console(self.cfg, launch)
    self.assertIn('call "Z:\\a b\\t.bat" 100%%%% "x&y"\r\n', script.read_bytes().decode())
    self.assertEqual(launch.args[:3], ['wineconsole', 'cmd', '/c'])

  def test_steams_games(self):
    game = self.cfg.steam / 'steamapps/common/Dark Game'
    (game / 'bin').mkdir(parents=True)
    (game / 'bin/game.exe').write_text('x')
    (self.cfg.steam / 'steamapps/appmanifest_42.acf').write_text('"AppState"\n{\n\t"appid"\t\t"42"\n\t"name"\t\t"Dark Game™"\n\t"installdir"\t\t"Dark Game"\n}\n')
    self.assertEqual(steam.game_of(self.cfg, game / 'bin/game.exe'), {'id': '42', 'name': 'Dark Game™'})
    self.assertIsNone(steam.game_of(self.cfg, self.home / 'x.exe'))
    bin_, seen = self.home / 'bin', self.home / 'seen'
    bin_.mkdir()
    def tool(name, body):
      (bin_ / name).write_text('#!/bin/sh\n' + body + '\n')
      (bin_ / name).chmod(0o755)
    tool('steam', f'echo "$1" > "{seen}"')
    self.cfg.env.update(PATH=f'{bin_}:/usr/bin', DISPLAY=':none')
    real = runner.say
    runner.say = lambda text: None
    try:
      self.assertIs(runner.through_steam(self.cfg, game / 'bin/game.exe', True), False)
    finally:
      runner.say = real
    path = os.environ['PATH']
    os.environ['PATH'] = f'{bin_}:/usr/bin'
    try:
      tool('zenity', 'exit 1')
      self.assertIsNone(runner.through_steam(self.cfg, game / 'bin/game.exe', False))
      tool('zenity', 'echo "Run it here"; exit 1')
      self.assertIs(runner.through_steam(self.cfg, game / 'bin/game.exe', False), False)
      tool('zenity', 'exit 0')  # remembered: not asked again
      self.assertIs(runner.through_steam(self.cfg, game / 'bin/game.exe', False), False)
      steam.remember(self.cfg, game / 'bin/game.exe', 'steam')
      self.assertIs(runner.through_steam(self.cfg, game / 'bin/game.exe', False), True)
    finally:
      os.environ['PATH'] = path
    for _ in range(100):
      if seen.exists() and seen.read_text():
        break
      time.sleep(0.02)
    self.assertEqual(seen.read_text(), 'steam://rungameid/42\n')

  def test_anti_cheat(self):
    game = self.cfg.folders['programs'] / 'Game'
    (game / 'EasyAntiCheat').mkdir(parents=True)
    (game / 'bin').mkdir()
    exe = game / 'bin/game.exe'
    exe.write_text('x')
    self.assertIn('Proton EasyAntiCheat Runtime', anticheat.warning(self.cfg, exe, {}))
    runtime = self.cfg.steam / 'steamapps/common/Proton EasyAntiCheat Runtime'
    runtime.mkdir(parents=True)
    self.assertEqual(anticheat.warning(self.cfg, exe, {}), '')
    env = layers.build_env(self.cfg, layers.Resolved('proton', 'proton', 'x'), base={})
    self.assertEqual(env['PROTON_EAC_RUNTIME'], str(runtime))
    self.assertIn('real Windows', anticheat.warning(self.cfg, self.home / 'Battlefield_6_setup.exe', {}))
    self.assertEqual(anticheat.warning(self.cfg, self.home / 'other.exe', {'name': 'Battlefield 1942'}), '')

  def test_a_games_own_windows(self):
    app = self.cfg.folders['programs'] / '7-Zip'
    app.mkdir()
    (app / '7zFM.exe').write_bytes(b'MZ')
    program = journal.program_for_file(self.cfg, app / '7zFM.exe')[0]
    name = runner.own_on(self.cfg, program)
    own = runner.own_windows(self.cfg, app / '7zFM.exe')
    self.assertEqual((own.environment, own.of), (name, program))
    # The same folders, a registry of its own, and the same window to the taskbar.
    self.assertEqual(own.links()[0], (own.drive_c / 'Program Files', self.cfg.folders['programs']))
    self.assertEqual(prefix.ensure_links(own), [])
    self.assertTrue((own.prefix / 'system.reg').is_file() and not (own.prefix / 'system.reg').is_symlink())
    self.assertEqual(shortcuts.program_number(own, app / '7zFM.exe', program), shortcuts.program_number(self.cfg, app / '7zFM.exe', program))
    self.assertEqual(shortcuts.sync(own, layers.Resolved('proton', 'proton', 'x'))['written'], [])
    with self.assertRaises(runner.Refused):
      runner.own_on(self.cfg, program)
    runner.own_off(self.cfg, program)
    self.assertIsNone(runner.own_windows(self.cfg, app / '7zFM.exe'))
    self.assertFalse(own.prefix.exists())
    self.assertTrue((app / '7zFM.exe').exists())
    self.assertEqual(self.cfg.c.get('programs'), {})

  def test_folders_windows_programs_open(self):
    place = self.cfg.folders['programs'] / 'My App'
    place.mkdir()
    (place / 'a b.txt').write_text('x')
    ask = lambda *args: folders.wanted(self.cfg, ['C:\\windows\\explorer.exe', *args])
    item, folder = ('item', str(place / 'a b.txt')), ('folder', str(place))
    inside = 'C:\\Program Files\\My App'
    self.assertEqual(ask(f'/select,{inside}\\a b.txt'), item)
    self.assertEqual(ask('/select,', f'{inside}\\a b.txt'), item)
    self.assertEqual(ask('/select,C:\\Program', 'Files\\My', 'App\\a', 'b.txt'), item)
    self.assertEqual(ask(f'/e,/select,"{inside}\\a b.txt"'), item)
    self.assertEqual(ask(f'/select,{inside}\\gone.txt'), folder)
    self.assertEqual(ask(inside), folder)
    self.assertEqual(ask(f'/e,{inside}\\'), folder)
    self.assertEqual(ask(f'file:///{inside}'.replace('\\', '/').replace(' ', '%20')), folder)
    self.assertEqual(ask('https://example.com/'), ('link', 'https://example.com/'))
    for other in ((), ('/desktop',), ('/desktop=shell,800x600', 'x.exe'), ('shell:downloads',), (f'{inside}\\a b.txt',), ('C:\\nowhere',)):
      self.assertIsNone(ask(*other))

  def test_a_file_manager_that_stays_has_the_folder(self):
    bin_ = self.home / 'bin'
    bin_.mkdir()
    def opener(body):
      (bin_ / 'xdg-open').write_text('#!/bin/sh\n' + body + '\n')
      (bin_ / 'xdg-open').chmod(0o755)
    self.cfg.env['PATH'] = path = f'{bin_}:/usr/bin'
    was, wait = os.environ['PATH'], folders.GIVES_UP_IN
    os.environ['PATH'], folders.GIVES_UP_IN = path, 0.3
    try:
      alive = self.home / 'alive'
      opener(f'sleep 0.8; touch "{alive}"')
      self.assertTrue(folders.show(self.cfg, 'folder', str(self.home)))
      time.sleep(1)
      self.assertTrue(alive.exists())  # and its window isn't closed
      folders.GIVES_UP_IN = 5
      opener('exit 3')
      self.assertFalse(folders.show(self.cfg, 'folder', str(self.home)))
    finally:
      os.environ['PATH'], folders.GIVES_UP_IN = was, wait

  def test_offered_for_its_files(self):
    with open(self.cfg.prefix / 'system.reg', 'a') as f:
      for line in ('.txt]|@="App.txt"', 'App.txt\\\\shell\\\\open\\\\command]|@="\\"C:\\\\App\\\\app.exe\\" \\"%1\\""',
                   'nxm]|"URL Protocol"=""', 'nxm\\\\shell\\\\open\\\\command]|@="C:\\\\App\\\\app.exe %1"',
                   '.png]|@="Other"', 'Other\\\\shell\\\\open\\\\command]|@="C:\\\\App\\\\notapp.exe %1"',
                   'Applications\\\\app.exe\\\\SupportedTypes]|".exe"=""'):
        f.write('\n[Software\\\\Classes\\\\' + line.replace('|', ' 1\n') + '\n')
    self.assertEqual(registry.opened_by(self.cfg.prefix, 'app.exe'), (['.exe', '.txt'], ['nxm']))
    if os.path.isfile('/usr/share/mime/globs2'):
      self.assertEqual(shortcuts.file_types(self.cfg, 'x/app.exe'), ['text/plain'])
      self.assertEqual(shortcuts.file_types(self.cfg, 'x/app.exe', links=True), ['text/plain', 'x-scheme-handler/nxm'])
    text = shortcuts.entry_text('App', '/a.lnk', 'i', 'c', 'app', types=['text/plain'])
    self.assertRegex(text, r'Exec=.* run --no-confirm /a.lnk %u\n')
    self.assertIn('MimeType=text/plain;\n', text)

  def test_tools(self):
    resolved = layers.Resolved('proton', 'proton', 'x')
    self.assertEqual(runner.plan_tool(self.cfg, resolved, 'regedit', ['/S', 'a.reg']).args, ['regedit', '/S', 'a.reg'])
    self.assertFalse(runner.plan_tool(self.cfg, resolved, 'winecfg', []).tracked)
    with self.assertRaises(runner.Refused):
      runner.plan_tool(self.cfg, resolved, 'format', [])

  def test_asking_first(self):
    download = self.home / 'Downloads' / 'setup.exe'
    download.parent.mkdir(parents=True, exist_ok=True)
    download.write_text('x')
    digest = pe.sha256(download)
    self.assertTrue(runner.needs_confirm(self.cfg, download, digest))
    self.assertFalse(runner.needs_confirm(self.cfg, download, digest, no_confirm=True))
    self.assertFalse(runner.needs_confirm(self.cfg, download, digest, interactive=True))
    installed = self.cfg.folders['programs'] / 'app.exe'
    installed.write_text('x')
    self.assertFalse(runner.needs_confirm(self.cfg, installed, digest))
    self.assertFalse(runner.needs_confirm(self.cfg, self.cfg.drive_c / 'windows/notepad.exe', digest))
    runner.remember(self.cfg, download, digest)
    self.assertFalse(runner.needs_confirm(self.cfg, download, digest))
    # Remembered by what the file is, not what it is called.
    download.write_text('something else')
    self.assertTrue(runner.needs_confirm(self.cfg, download, pe.sha256(download)))
    self.settings(confirm=False)
    self.assertFalse(runner.needs_confirm(self.cfg, download, 'other'))
    text = runner.confirm_text(download, {'name': 'A & B', 'version': '1.0', 'publisher': ''})
    self.assertIn('A &amp; B 1.0', text)
    self.assertIn('Publisher: not stated', text)
    self.assertIn(str(download.parent), text)

  def test_lock_and_runs_in_progress(self):
    order = []
    with runner.locked(self.cfg):
      # Someone else waits their turn.
      other = subprocess.Popen([sys.executable, '-I', '-c',
                                'import fcntl,sys\nf=open(sys.argv[1],"w")\nfcntl.flock(f,fcntl.LOCK_EX)\nprint("in")',
                                str(self.cfg.state / 'lock')], stdout=subprocess.PIPE, text=True)
      time.sleep(0.3)
      self.assertIsNone(other.poll())
      order.append('mine')
    self.assertEqual(other.communicate(timeout=5)[0].strip(), 'in')
    active = self.cfg.state / 'active'
    active.mkdir(parents=True)
    (active / 'me.json').write_text(json.dumps({'pid': os.getpid(), 'name': 'me'}))
    (active / 'parent.json').write_text(json.dumps({'pid': os.getppid(), 'name': 'other'}))
    (active / 'dead.json').write_text(json.dumps({'pid': 2 ** 22 + 12345, 'name': 'gone'}))
    self.assertEqual([r['name'] for r in runner.active_runs(self.cfg, os.getpid())], ['other'])
    self.assertFalse((active / 'dead.json').exists())
    self.assertTrue(runner.in_use(self.cfg))

  def test_refusals(self):
    self.settings(enabled=False)
    with self.assertRaises(runner.Refused):
      runner.run(self.cfg, '/x.exe')
    self.settings(layer='wine')
    with self.assertRaisesRegex(runner.Refused, 'wine, wine-mono, wine-gecko'):
      runner.run(self.cfg, '/x.exe', system=FakeSystem(commands=(), packages=()))
    with self.assertRaisesRegex(runner.Refused, 'not a file'):
      runner.run(self.cfg, str(self.home / 'missing.exe'), system=FakeSystem())


class AssociateTest(Sandbox):
  def test_on_and_off(self):
    self.cfg.mimeapps.parent.mkdir(parents=True)
    self.cfg.mimeapps.write_text('[Default Applications]\ntext/plain=nvim.desktop\napplication/x-msi=other.desktop\n\n[Added Associations]\nx/y=z.desktop;\n')
    associate.associate(self.cfg, True)
    text = self.cfg.mimeapps.read_text()
    for kind in associate.TYPES:
      self.assertIn(f'{kind}=windows-like-run.desktop\n', text)
    self.assertNotIn('other.desktop', text)
    self.assertIn('text/plain=nvim.desktop', text)
    self.assertLess(text.index('x-ms-shortcut=windows-like-run'), text.index('[Added Associations]'))
    entry = (self.cfg.applications / 'windows-like-run.desktop').read_text()
    self.assertIn(f'Exec={REPO}/bin/omarchy-windows-like run %f\n', entry)
    self.assertIn('NoDisplay=true\n', entry)
    self.assertIn('application/x-msi;', entry)
    self.assertTrue(associate.handles_files(self.cfg))
    associate.associate(self.cfg, True)
    self.assertEqual(self.cfg.mimeapps.read_text(), text)
    associate.associate(self.cfg, False)
    self.assertFalse((self.cfg.applications / 'windows-like-run.desktop').exists())
    self.assertEqual(self.cfg.mimeapps.read_text(), '[Default Applications]\ntext/plain=nvim.desktop\n\n[Added Associations]\nx/y=z.desktop;\n')
    self.assertFalse(associate.handles_files(self.cfg))

  def test_from_nothing(self):
    associate.associate(self.cfg, True)
    self.assertTrue(self.cfg.mimeapps.read_text().startswith('[Default Applications]\napplication/vnd.microsoft.portable-executable=windows-like-run.desktop\n'))
    associate.associate(self.cfg, False)
    self.assertEqual(self.cfg.mimeapps.read_text().strip(), '[Default Applications]')


class RunningBuildTest(Sandbox):
  """Which build runs a program while another has the prefix. The processes
  are made up; the folders are real."""

  def setUp(self):
    super().setUp()
    self.fake_prefix()
    self.settings(layer='proton-ge')
    self.old, self.new = self.tool('GE-Proton11-16-x86_64'), self.tool('GE-Proton11-17-x86_64')
    self.running, self.alive, self.killed, self.spawned = [], False, 0, []
    self.log = open(self.home / 'run.log', 'ab', buffering=0)
    self.fakes = [(prefix, '_in_prefix', lambda cfg: list(self.running)), (prefix, 'server_alive', lambda cfg: self.alive),
                  (prefix, 'wait_for_server_exit', lambda cfg, timeout=60: not self.alive), (prefix, 'kill', self.kill),
                  (runner, 'spawn', self.spawn), (versions, 'newer', lambda cfg, layer: None),
                  (runner, 'say', lambda text: None)]
    self.fakes = [(module, name, getattr(module, name), setattr(module, name, fake)) for module, name, fake in self.fakes]

  def tearDown(self):
    for module, name, real, _ in self.fakes:
      setattr(module, name, real)
    self.log.close()
    super().tearDown()

  def settings(self, **compat):
    # No downloads from here.
    super().settings(**{'shaderCompiler': False, 'directxVulkan': False, **compat})

  def tool(self, name):
    folder = self.cfg.tools / name
    (folder / 'files/bin').mkdir(parents=True)
    for file in ('proton', 'version', 'files/bin/wineserver'):
      (folder / file).write_text(name)
    return folder

  def kill(self, cfg, resolved=None):
    self.killed, self.alive = self.killed + 1, False
    return True

  def spawn(self, cfg, resolved, args, *rest, **more):
    self.spawned.append((resolved.name, args))
    return 0

  def serve(self, build, *programs):
    """A wineserver of this build, the helpers every session has, and programs."""
    self.alive = True
    self.running = [(1, [f'{build}/files/lib/wine/../../bin/wineserver']), (2, ['C:\\windows\\system32\\services.exe']),
                    (3, ['C:\\windows\\system32\\explorer.exe', '/desktop']), (4, ['start.exe', '/exec']),
                    (5, ['\\\\?\\X:\\GE\\share\\wine/../xalia/xalia.exe'])]
    (build / 'files/lib/wine').mkdir(parents=True, exist_ok=True)
    self.running += [(10 + i, list(p)) for i, p in enumerate(programs)]

  def prepare(self):
    return runner.prepare(self.cfg, layers.resolve(self.cfg, system=FakeSystem()), self.log)

  def marked(self, build):
    prefix.write_marker(self.cfg, layers.proton_at('proton-ge', build))

  def test_the_latest_joins_the_build_that_is_running(self):
    # What the marker said when this went wrong: the new one, which never ran.
    self.marked(self.new)
    self.serve(self.old, ['C:\\App\\app.exe'])
    # A newer build's wineserver waiting for this one is not the one that serves.
    self.running.insert(0, (9, [f'{self.new}/files/bin/wineserver', '-w']))
    self.assertEqual(self.prepare().protonpath, str(self.old))
    self.assertEqual((prefix.marker(self.cfg)['name'], self.killed, prefix.snapshots(self.cfg)), (self.old.name, 0, []))
    # Once everything is closed, the new one, as any change of layer.
    self.alive, self.running = False, []
    self.assertEqual(self.prepare().protonpath, str(self.new))
    self.assertIn((self.new.name, ['wineboot', '-u']), self.spawned)
    self.assertEqual([s['label'] for s in prefix.snapshots(self.cfg)], [f'Before switching to {self.new.name}'])
    self.assertEqual(prefix.marker(self.cfg)['name'], self.new.name)

  def test_a_chosen_version_is_refused_while_programs_are_open(self):
    self.settings(layer='proton-ge', version=self.new.name)
    self.marked(self.old)
    for program, name in ((['C:\\App\\app.exe'], 'app.exe'), (['C:\\windows\\system32\\msiexec.exe', '/i', 'x'], 'msiexec.exe'),
                          (['C:\\windows\\explorer.exe'], 'explorer.exe'), (['/bin/sh', '/usr/bin/winetricks', 'x'], 'winetricks')):
      self.serve(self.old, program)
      with self.assertRaisesRegex(runner.Refused, f'^{name} is still running under {self.old.name}'):
        self.prepare()
    self.assertEqual((self.killed, prefix.marker(self.cfg)['name']), (0, self.old.name))

  def test_a_wineserver_nobody_uses_is_stopped(self):
    self.settings(layer='proton-ge', version=self.new.name)
    self.marked(self.old)
    self.serve(self.old)
    active = self.cfg.state / 'active'
    active.mkdir(parents=True)
    # A run that has only just begun may not have its program yet.
    record = {'pid': os.getppid(), 'name': 'x', 'started': time.time()}
    (active / 'x.json').write_text(json.dumps(record))
    with self.assertRaises(runner.Refused):
      self.prepare()
    self.assertEqual(self.killed, 0)
    # An old one only waits for the prefix to fall quiet.
    (active / 'x.json').write_text(json.dumps({**record, 'started': time.time() - 3600}))
    self.assertEqual((self.prepare().name, self.killed), (self.new.name, 1))

  def test_a_running_build_that_is_gone_cant_be_joined(self):
    self.serve(self.old, ['C:\\App\\app.exe'])
    shutil.rmtree(self.old)
    with self.assertRaisesRegex(runner.Refused, 'GE-Proton11-16'):
      self.prepare()
    # Nor is one that can't be found out stopped.
    self.marked(self.new)
    self.running = []
    self.settings(layer='wine')
    with self.assertRaises(runner.Refused):
      self.prepare()
    self.assertEqual(self.killed, 0)

  def test_a_run_just_starting_has_chosen_the_build(self):
    self.marked(self.old)
    active = self.cfg.state / 'active'
    active.mkdir(parents=True)
    (active / 'x.json').write_text(json.dumps({'pid': os.getppid(), 'started': time.time(), 'layer': 'proton-ge', 'path': str(self.old)}))
    self.assertEqual(self.prepare().name, self.old.name)

  def test_an_update_in_place_is_a_change(self):
    self.marked(self.new)
    (self.new / 'version').write_text('later')
    self.prepare()
    self.assertEqual(len(prefix.snapshots(self.cfg)), 1)

  def test_a_failed_update_leaves_the_marker(self):
    self.marked(self.old)
    self.log.write(b'wine client error:0: version mismatch 975/938.\n')
    with self.assertRaisesRegex(runner.Refused, 'another version of Proton or Wine'):
      self.prepare()
    self.assertEqual(prefix.marker(self.cfg)['name'], self.old.name)

  def test_a_new_release_is_brought_or_done_without(self):
    self.marked(self.new)
    versions.newer = lambda cfg, layer: {'name': 'GE-Proton11-18', 'folder': 'GE-Proton11-18'}
    real = versions.download
    try:
      def offline(*a, **k):
        raise OSError('offline')
      versions.download = offline
      self.assertEqual(self.prepare().name, self.new.name)
      versions.download = lambda cfg, name, say=None: self.tool(name)
      # Not while programs are open.
      self.serve(self.new, ['C:\\App\\app.exe'])
      self.assertEqual(self.prepare().name, self.new.name)
      self.alive, self.running = False, []
      self.assertEqual(self.prepare().name, 'GE-Proton11-18')
    finally:
      versions.download = real

  def test_a_build_in_use_is_not_removed(self):
    self.serve(self.old, ['C:\\App\\app.exe'])
    with self.assertRaisesRegex(PermissionError, 'running Windows programs'):
      versions.remove(self.cfg, self.old.name, FakeSystem())
    self.alive, self.running = False, []
    separate = runner.create_environment(self.cfg, 'game')
    self.assertEqual(separate.get('version'), self.new.name)
    self.tool('GE-Proton11-18')
    with self.assertRaisesRegex(PermissionError, 'the version game uses'):
      versions.remove(self.cfg, self.new.name, FakeSystem())
    rows = {v['name']: v['removable'] for v in versions.listing(self.cfg, system=FakeSystem(), online=False)}
    self.assertEqual((rows[self.old.name], rows[self.new.name]), (True, False))
    versions.remove(self.cfg, self.old.name, FakeSystem())
    self.assertFalse(self.old.exists())


class FailureTest(Sandbox):
  def test_what_is_told_about_a_failed_run(self):
    log = self.home / 'x.log'
    proton = layers.Resolved('proton', 'proton', 'x')
    log.write_text("INFO: Running 'x'\nerr: no such thing\n")
    self.assertIn('no such thing', runner.failure(proton, log, 3))
    # A game that ran and left with a code of its own.
    self.assertIsNone(runner.failure(proton, log, 300))
    log.write_text('INFO: Downloading the runtime\nERROR: no space left\n')
    self.assertIn('no space left', runner.failure(proton, log, 300))
    log.write_text('wine client error:0: version mismatch 975/938.\n')
    self.assertIn('another version of Proton', runner.failure(proton, log, 300))
    log.write_text('Application could not be started, or no application associated with the specified file.\n')
    self.assertIn('no program that opens', runner.failure(proton, log, 1))

  def test_every_error_is_shown_when_there_is_no_terminal(self):
    seen, bin_ = self.home / 'seen', self.home / 'bin'
    bin_.mkdir()
    (bin_ / 'notify-send').write_text(f'#!/bin/sh\nprintf "%s\\n" "$@" >> "{seen}"\n')
    (bin_ / 'notify-send').chmod(0o755)
    env = dict(os.environ, **self.env, PATH=f'{bin_}:/usr/bin', OWL_SETTINGS_APP='')
    env.pop('OWL_COMPAT_NOTIFY')
    for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'OWL_COMPAT_DEBUG'):
      env.pop(name, None)
    code = ('import sys; sys.path.insert(0, sys.argv[1]); sys.dont_write_bytecode = True\n'
            'from compat import cli, runner\n'
            'def fail(*a, **k): raise {"os": OSError("the disk is full"), "odd": ZeroDivisionError("odd one")}[sys.argv[2]]\n'
            'runner.run = fail\nsys.exit(cli.main(["run", "x.exe"]))')
    for kind, text in (('os', 'the disk is full'), ('odd', 'odd one')):
      seen.unlink(missing_ok=True)
      done = subprocess.run([sys.executable, '-I', '-c', code, str(REPO), kind], env=env, capture_output=True, text=True)
      self.assertEqual(done.returncode, 1, done.stderr)
      for _ in range(100):
        if seen.exists() and text in seen.read_text():
          break
        time.sleep(0.05)
      self.assertIn(text, seen.read_text())
    logs = list((self.home / '.local/state/omarchy-windows-like/compat/logs').glob('*error.log'))
    self.assertIn('ZeroDivisionError', logs[0].read_text())


class VersionsTest(Sandbox):
  RELEASES = json.dumps([
    {'tag_name': 'GE-Proton11-16', 'assets': [
      {'name': 'GE-Proton11-16-aarch64.tar.gz', 'browser_download_url': 'https://x/arm.tar.gz', 'size': 9},
      {'name': 'GE-Proton11-16.tar.gz', 'browser_download_url': 'https://x/GE-Proton11-16.tar.gz', 'size': 10},
      {'name': 'GE-Proton11-16.sha512sum', 'browser_download_url': 'https://x/GE-Proton11-16.sha512sum'}]},
    {'tag_name': 'GE-Proton11-15', 'assets': [
      {'name': 'GE-Proton11-15.tar.gz', 'browser_download_url': 'https://x/GE-Proton11-15.tar.gz', 'size': 10},
      {'name': 'GE-Proton11-15.sha512sum', 'browser_download_url': 'https://x/GE-Proton11-15.sha512sum'}]},
  ]).encode()

  def fetcher(self, url):
    if 'proton-ge-custom' in url:
      return self.RELEASES
    if 'api.github.com' in url:
      return b'[]'
    raise OSError('offline')

  def test_listing(self):
    for name in ('UMU-Proton-11.0-2e-x86_64', 'GE-Proton11-15'):
      (self.cfg.tools / name).mkdir(parents=True)
      (self.cfg.tools / name / 'proton').write_text('x' * 100)
    if layers.for_this_machine('x', 'aarch64'):
      self.skipTest('the sample releases are for x86')
    listed = versions.listing(self.cfg, system=FakeSystem(), fetcher=self.fetcher)
    rows = {v['name']: v for v in listed}
    self.assertEqual(list(rows), ['UMU-Proton-11.0-2e-x86_64', 'GE-Proton11-15', 'GE-Proton11-16', 'wine-11.23'])
    self.assertEqual(set(rows['GE-Proton11-16']), {'name', 'layer', 'kind', 'path', 'size', 'source', 'installed', 'current', 'removable'})
    self.assertEqual((rows['UMU-Proton-11.0-2e-x86_64']['current'], rows['UMU-Proton-11.0-2e-x86_64']['size']), (True, 100))
    self.assertEqual((rows['GE-Proton11-16']['installed'], rows['GE-Proton11-16']['layer'], rows['GE-Proton11-16']['size']), (False, 'proton-ge', 10))
    self.assertEqual((rows['GE-Proton11-15']['installed'], rows['GE-Proton11-15']['current']), (True, False))
    self.assertEqual((rows['wine-11.23']['layer'], rows['wine-11.23']['source']), ('wine', 'pacman'))
    # Kept: the next listing asks nobody.
    def offline(url):
      raise OSError('offline')
    self.assertEqual(len(versions.listing(self.cfg, system=FakeSystem(), fetcher=offline)), 4)
    self.assertEqual(len(versions.listing(self.cfg, system=FakeSystem(), online=False)), 3)

  def test_newer(self):
    if layers.for_this_machine('x', 'aarch64'):
      self.skipTest('the sample releases are for x86')
    def have(name):
      (self.cfg.tools / name).mkdir(parents=True)
      (self.cfg.tools / name / 'proton').write_text('x')
    self.assertIsNone(versions.newer(self.cfg, 'proton-ge', self.fetcher))  # the first is umu's to fetch
    have('GE-Proton11-15')
    asked = []
    def offline(url):
      asked.append(url)
      raise OSError('offline')
    self.assertIsNone(versions.newer(self.cfg, 'proton-ge', offline))
    self.assertIsNone(versions.newer(self.cfg, 'proton-ge', offline))
    self.assertEqual(len(asked), 1)  # not again for a while
    versions._failure_file(self.cfg).unlink()
    self.assertEqual(versions.newer(self.cfg, 'proton-ge', self.fetcher)['name'], 'GE-Proton11-16')
    have('GE-Proton11-16-x86_64')
    self.assertIsNone(versions.newer(self.cfg, 'proton-ge', self.fetcher))

  def test_checksum(self):
    import hashlib
    blob = self.home / 'a.tar.gz'
    blob.write_bytes(b'proton')
    good = hashlib.sha512(b'proton').hexdigest()
    self.assertTrue(versions.checksum_ok(blob, f'{good}  a.tar.gz\n'))
    self.assertFalse(versions.checksum_ok(blob, f'{"0" * 128}  a.tar.gz\n'))
    self.assertFalse(versions.checksum_ok(blob, ''))

  def test_remove_only_what_was_downloaded(self):
    (self.cfg.tools / 'GE-Proton11-15').mkdir(parents=True)
    (self.cfg.tools / 'GE-Proton11-15/proton').write_text('x')
    for name in ('../etc', 'nope', ''):
      with self.assertRaises(LookupError):
        versions.remove(self.cfg, name, FakeSystem())
    self.settings(layer='proton-ge', version='GE-Proton11-15')
    with self.assertRaises(PermissionError):
      versions.remove(self.cfg, 'GE-Proton11-15', FakeSystem())
    self.settings(layer='proton')
    versions.remove(self.cfg, 'GE-Proton11-15', FakeSystem())
    self.assertFalse((self.cfg.tools / 'GE-Proton11-15').exists())


class CommandLineTest(Sandbox):
  """The real commands, as Settings calls them, against the fake prefix."""

  def owl(self, *args):
    env = dict(os.environ, **self.env)
    env['OWL_APPLICATIONS_DIR'] = str(self.home / 'apps')
    # Without this the real ~/.config/mimeapps.list is the one written.
    env['OWL_MIMEAPPS'] = str(self.home / 'mimeapps.list')
    for name in ('XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME'):
      env.pop(name, None)
    env['OWL_SETTINGS_APP'] = ''
    return subprocess.run([str(REPO / 'bin/omarchy-windows-like'), *args], env=env, capture_output=True, text=True)

  def test_json_shapes(self):
    self.fake_prefix()
    prefix.ensure_links(self.cfg)
    status = json.loads(self.owl('compat', 'status', '--json').stdout)
    for key in ('ready', 'layer', 'version', 'resolved', 'missing', 'prefix', 'folders', 'running', 'handlesFiles'):
      self.assertIn(key, status)
    self.assertEqual(set(status['resolved']), {'kind', 'name', 'path'})
    self.assertEqual(status['prefix']['path'], str(self.cfg.prefix))
    self.assertTrue(status['prefix']['exists'])
    self.assertEqual(set(status['folders']['programs']), {'path', 'size', 'exists'})
    self.assertEqual(status['running'], [])
    self.assertEqual([l['id'] for l in json.loads(self.owl('compat', 'layers', '--json').stdout)],
                     ['proton', 'proton-ge', 'proton-steam', 'wine', 'wine-staging', 'custom'])
    programs = json.loads(self.owl('compat', 'programs', '--json').stdout)
    self.assertEqual([p['name'] for p in programs], ['7-Zip 23.01 (x64)', 'Caf\u00e9 "Deluxe"'])
    self.assertEqual(json.loads(self.owl('compat', 'files', '--json').stdout), {'groups': [], 'registry': []})
    self.assertEqual(json.loads(self.owl('compat', 'origin', str(self.home), '--json').stdout), None)
    self.assertEqual(json.loads(self.owl('compat', 'snapshots', '--json').stdout), [])
    self.assertEqual(self.owl('compat', 'snapshot', 'first').returncode, 0)
    snaps = json.loads(self.owl('compat', 'snapshots', '--json').stdout)
    self.assertEqual((len(snaps), snaps[0]['label']), (1, 'first'))
    self.assertRegex(snaps[0]['date'], r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$')
    self.assertEqual(self.owl('compat', 'restore', snaps[0]['id']).returncode, 0)
    self.assertEqual(json.loads(self.owl('compat', 'versions', '--json', '--installed').stdout)[-1:][0]['installed'], True)

  def test_shader_compiler(self):
    self.fake_prefix()
    (self.cfg.drive_c / 'windows/syswow64').mkdir()
    dxc.download(self.cfg, FakeDxcRelease())
    status = json.loads(self.owl('compat', 'status', '--json').stdout)['shaderCompiler']
    self.assertEqual(set(status), {'enabled', 'version', 'folder', 'linked', 'error'})
    self.assertEqual((status['enabled'], status['version'], status['linked']), (True, FakeDxcRelease.TAG, []))
    dxc.link(self.cfg)
    listed = json.loads(self.owl('compat', 'shader-compiler', '--json').stdout)
    self.assertEqual([(w['environment'], len(w['linked'])) for w in listed['windows']], [('', 4)])
    self.assertIn('system32, syswow64', self.owl('compat', 'shader-compiler').stdout)
    off = json.loads(self.owl('compat', 'shader-compiler', 'off', '--json').stdout)
    self.assertEqual((off['enabled'], off['windows'][0]['linked']), (False, []))
    self.assertEqual(json.loads(self.cfg.settings_file.read_text())['compatibility']['shaderCompiler'], False)
    self.assertEqual(self.owl('compat', 'shader-compiler', 'sideways').returncode, 1)

  def test_moving_a_folder(self):
    self.fake_prefix()
    prefix.ensure_links(self.cfg)
    (self.cfg.folders['saves'] / 'Game').mkdir()
    (self.cfg.folders['saves'] / 'Game/slot.sav').write_text('s')
    record = journal.new_record('game', 'Game')
    record['files'] = [str(self.cfg.folders['saves'] / 'Game/slot.sav')]
    journal.save(self.cfg, record)
    result = self.owl('compat', 'folders', 'move', 'saves', str(self.home / 'My Saves'))
    self.assertEqual(result.returncode, 0, result.stderr)
    self.assertEqual((self.home / 'My Saves/Game/slot.sav').read_text(), 's')
    self.assertFalse((self.home / 'Games/Saves').exists())
    self.assertEqual(os.path.realpath(self.cfg.profile / 'Saved Games'), str(self.home / 'My Saves'))
    self.assertEqual(json.loads(self.cfg.settings_file.read_text())['compatibility']['folders']['saves'], '~/My Saves')
    self.assertEqual(journal.load(self.cfg, 'game')['files'], [str(self.home / 'My Saves/Game/slot.sav')])
    self.assertNotEqual(self.owl('compat', 'folders', 'move', 'windows', '/x').returncode, 0)

  def test_associate_and_errors(self):
    self.assertEqual(self.owl('compat', 'associate', 'off').returncode, 0)
    self.assertFalse(json.loads(self.cfg.settings_file.read_text())['compatibility']['handleFiles'])
    self.assertEqual(self.owl('compat', 'associate', 'auto').returncode, 0)
    self.assertFalse((self.home / 'apps/windows-like-run.desktop').exists())
    self.assertEqual(self.owl('compat', 'associate', 'on').returncode, 0)
    self.assertTrue((self.home / 'apps/windows-like-run.desktop').exists())
    self.assertEqual(self.owl('compat', 'nonsense').returncode, 2)
    self.assertEqual(self.owl('compat', 'reset').returncode, 1)
    self.assertEqual(self.owl('compat', 'undo', 'nothing').returncode, 1)
    missing = self.owl('run', str(self.home / 'missing.exe'))
    self.assertEqual(missing.returncode, 1)
    self.assertIn('is not a file', missing.stderr)
    self.assertEqual(self.owl('run').returncode, 2)
    info = self.owl('compat', 'info', str(REPO / 'README.md'), '--json')
    self.assertEqual(json.loads(info.stdout)['name'], 'README')


class EnvironmentTest(Sandbox):
  """Separate Windows environments: prefixes of their own."""

  def make(self, name='npp'):
    separate = runner.create_environment(self.cfg, name)
    c = separate.drive_c
    for folder in ('Program Files/Notepad++', 'Program Files (x86)', 'ProgramData/Microsoft/Windows/Start Menu/Programs',
                   'windows', 'users/steamuser/AppData/Roaming', 'users/steamuser/Documents', 'users/steamuser/Saved Games'):
      (c / folder).mkdir(parents=True)
    (c / 'Program Files/Notepad++/notepad++.exe').write_bytes(b'MZ')
    (separate.prefix / 'system.reg').write_text(SYSTEM_REG.replace('7-Zip', 'Notepad++').replace('7zFM', 'notepad++'))
    (separate.prefix / 'user.reg').write_text(USER_REG)
    return separate

  def test_its_folders_are_inside_it_and_the_users_are_shared(self):
    self.settings(layer='wine', version='latest')
    separate = self.make()
    self.assertEqual(separate.prefix, self.cfg.data / 'environments/npp/windows')
    self.assertEqual(separate.state, self.cfg.state / 'environments/npp')
    self.assertEqual(separate.shared_state, self.cfg.state)
    self.assertEqual(separate.folders['programs'], separate.drive_c / 'Program Files')
    self.assertEqual(separate.programs_x86, separate.drive_c / 'Program Files (x86)')
    self.assertEqual(separate.roaming, separate.profile / 'AppData/Roaming')
    self.assertEqual(separate.folders['documents'], self.cfg.folders['documents'])
    self.assertEqual(sorted(l.name for l, _ in separate.links()),
                     ['Desktop', 'Documents', 'Downloads', 'Music', 'My Games', 'Pictures', 'Saved Games', 'Videos'])
    prefix.ensure_links(separate)
    self.assertFalse((separate.drive_c / 'Program Files').is_symlink())
    self.assertFalse((separate.profile / 'AppData/Roaming').is_symlink())
    self.assertEqual(os.path.realpath(separate.profile / 'Documents'), str(self.cfg.folders['documents']))
    self.assertEqual(os.path.realpath(separate.profile / 'Saved Games'), str(self.cfg.folders['saves']))
    self.assertFalse((separate.drive_c / 'Program Files/.hidden').exists())
    # The shared Windows is untouched by it.
    self.assertFalse(prefix.exists(self.cfg))
    self.assertEqual(self.cfg.environment_names(), ['npp'])
    self.assertEqual([c.environment for c in self.cfg.everywhere()], ['', 'npp'])

  def test_its_layer_is_its_own(self):
    self.settings(layer='wine', version='latest', env={'A': '1', 'B': '1'})
    separate = self.make()
    self.assertEqual(separate.get('layer'), 'wine')
    # The global choice moves on; the environment keeps the one it was made with.
    self.settings(layer='proton', env={'A': '1', 'B': '1'})
    separate = self.cfg.for_environment('npp')
    self.assertEqual((self.cfg.get('layer'), separate.get('layer')), ('proton', 'wine'))
    self.assertEqual(layers.resolve(separate, system=FakeSystem()).kind, 'wine')
    separate.set_environment(env={'B': '2'})
    self.assertEqual(separate.c['env'], {'A': '1', 'B': '2'})
    self.assertEqual(layers.build_env(separate, layers.resolve(separate, system=FakeSystem()), base={})['WINEPREFIX'], str(separate.prefix))

  def test_names(self):
    for bad in ('', 'Has Space', '../up', 'UPPER', '-lead', 'a' * 60):
      with self.assertRaises(runner.Refused):
        runner.create_environment(self.cfg, bad)
    self.assertEqual(runner.environment_name('Notepad++ (64-bit x64)'), 'notepad-64-bit-x64')
    self.assertEqual(runner.environment_name('***'), 'windows')

  def test_its_programs_carry_its_name(self):
    separate = self.make()
    prefix.ensure_links(separate)
    rows = journal.programs(separate)
    self.assertEqual([(p['id'], p['environment']) for p in rows if 'Notepad' in p['name']], [('notepad-23-01-x64@npp', 'npp')])
    exe = separate.drive_c / 'Program Files/Notepad++/notepad++.exe'
    self.assertEqual(journal.program_for_file(separate, exe)[0], 'notepad-23-01-x64@npp')
    self.assertEqual(journal.program_for_file(separate, self.home / 'x/tool.exe')[0][-4:], '@npp')
    self.assertEqual(journal.environment_of('notepad-23-01-x64@npp'), 'npp')
    self.assertEqual(journal.environment_of('7-zip'), '')
    # The same program in the shared Windows is another window to Proton.
    self.fake_prefix()
    prefix.ensure_links(self.cfg)
    shared = self.cfg.folders['programs'] / 'Notepad++'
    shared.mkdir()
    (shared / 'notepad++.exe').write_bytes(b'MZ')
    self.assertNotEqual(shortcuts.program_number(separate, exe), shortcuts.program_number(self.cfg, shared / 'notepad++.exe'))

  def test_its_entries_run_in_it_and_stay_out_of_the_shared_sync(self):
    self.fake_prefix()
    prefix.ensure_links(self.cfg)
    app = self.cfg.folders['programs'] / '7-Zip'
    app.mkdir()
    (app / '7zFM.exe').write_bytes(b'MZ')
    menu = self.cfg.drive_c / 'ProgramData/Microsoft/Windows/Start Menu/Programs'
    (menu / '7-Zip File Manager.lnk').write_bytes(shortcut('C:\\Program Files\\7-Zip\\7zFM.exe'))
    separate = self.make()
    prefix.ensure_links(separate)
    (separate.drive_c / 'ProgramData/Microsoft/Windows/Start Menu/Programs/Notepad++.lnk').write_bytes(
      shortcut('C:\\Program Files\\Notepad++\\notepad++.exe'))
    wine = layers.Resolved('wine', 'wine', 'wine-11.23', wine='/usr/bin/wine')
    self.assertEqual(shortcuts.sync(separate, wine)['written'], ['windows-like-app-notepad--npp.desktop'])
    self.assertEqual(shortcuts.sync(self.cfg, wine)['written'], ['windows-like-app-7-zip-file-manager.desktop'])
    text = (self.cfg.applications / 'windows-like-app-notepad--npp.desktop').read_text()
    self.assertIn(' run --no-confirm --environment npp "', text)
    self.assertIn('X-Windows-Like-Environment=npp\n', text)
    self.assertIn('X-Windows-Like-Program=notepad-23-01-x64@npp\n', text)
    # Each sync removes only its own environment's stale entries.
    self.assertEqual(shortcuts.sync(self.cfg, wine)['removed'], [])
    self.assertEqual(shortcuts.sync(separate, wine)['removed'], [])
    self.assertEqual(len(list(self.cfg.applications.iterdir())), 2)
    runner.remove_environment(self.cfg, 'npp')
    self.assertEqual([p.name for p in self.cfg.applications.iterdir()], ['windows-like-app-7-zip-file-manager.desktop'])
    self.assertFalse((self.cfg.environments / 'npp').exists())
    self.assertFalse(separate.state.exists())
    with self.assertRaises(runner.Refused):
      runner.remove_environment(self.cfg, 'npp')


class ExtrasTest(Sandbox):
  def test_a_programs_own_variables_and_id(self):
    self.settings(env={'A': 'all', 'B': 'all'}, programs={'game-1234': {'env': {'B': 'mine', 'C': 3}, 'gameId': 'umu-271590'}})
    r = layers.resolve(self.cfg, system=FakeSystem())
    plain = layers.build_env(self.cfg, r, base={}, number=3900000001, extras=self.cfg.program_extras('other'))
    self.assertEqual((plain['A'], plain['B'], plain['GAMEID']), ('all', 'all', 'umu-3900000001'))
    mine = layers.build_env(self.cfg, r, base={}, number=3900000001, extras=self.cfg.program_extras('game-1234'))
    self.assertEqual((mine['A'], mine['B'], mine['C'], mine['GAMEID']), ('all', 'mine', '3', 'umu-271590'))
    # Its windows are then named after that id, and its entry says so.
    self.fake_prefix()
    prefix.ensure_links(self.cfg)
    self.assertEqual(shortcuts.program_number(self.cfg, self.home / 'game.exe', 'game-1234'), 271590)
    self.assertGreaterEqual(shortcuts.program_number(self.cfg, self.home / 'game.exe', 'other'), 3900000000)

  def test_wayland(self):
    wine_root = self.home / 'w'
    (wine_root / 'bin').mkdir(parents=True)
    (wine_root / 'bin/wine').write_text('#!/bin/sh\n')
    (wine_root / 'bin/wine').chmod(0o755)
    wine = layers.Resolved('custom', 'wine', 'wine-11', wine_root / 'bin/wine', wine=str(wine_root / 'bin/wine'))
    proton_root = self.cfg.tools / 'GE-Proton11-16'
    (proton_root / 'files/lib/wine/x86_64-unix').mkdir(parents=True)
    proton = layers.Resolved('proton-ge', 'proton', 'GE-Proton11-16', proton_root, 'GE-Proton')
    self.cfg.env['WAYLAND_DISPLAY'] = 'wayland-1'
    self.settings(wayland=True)
    base = {'DISPLAY': ':1', 'WAYLAND_DISPLAY': 'wayland-1'}
    # Built without the driver: said so, and left on XWayland.
    for resolved in (wine, proton):
      supported, why = layers.wayland_support(self.cfg, resolved)
      self.assertFalse(supported)
      self.assertIn('Wayland driver', why)
      env = layers.build_env(self.cfg, resolved, base=base)
      self.assertEqual(env['DISPLAY'], ':1')
      self.assertNotIn('PROTON_ENABLE_WAYLAND', env)
    (wine_root / 'lib/wine/x86_64-unix').mkdir(parents=True)
    (wine_root / 'lib/wine/x86_64-unix/winewayland.so').write_text('')
    (proton_root / 'files/lib/wine/x86_64-unix/winewayland.so').write_text('')
    self.assertEqual(layers.wayland_support(self.cfg, wine), (True, ''))
    # Wine takes Wayland when there is no X display; Proton when told.
    self.assertNotIn('DISPLAY', layers.build_env(self.cfg, wine, base=base))
    self.assertEqual(layers.build_env(self.cfg, proton, base=base)['PROTON_ENABLE_WAYLAND'], '1')
    self.settings(wayland=False)
    self.assertEqual(layers.build_env(self.cfg, wine, base=base)['DISPLAY'], ':1')
    self.assertNotIn('PROTON_ENABLE_WAYLAND', layers.build_env(self.cfg, proton, base=base))
    del self.cfg.env['WAYLAND_DISPLAY']
    self.assertEqual(layers.wayland_support(self.cfg, wine), (False, 'This is not a Wayland session.'))
    self.assertFalse(layers.wayland_support(self.cfg, layers.Resolved('proton-ge', 'proton', 'GE-Proton', ''))[0])

  def test_windows_version_is_set_when_it_differs(self):
    self.fake_prefix()
    resolved = layers.Resolved('wine', 'wine', 'wine-11.23', wine='/usr/bin/wine')
    calls = []
    real = runner.spawn
    runner.spawn = lambda cfg, r, args, *a, **k: calls.append(args) or 0
    try:
      runner.set_windows_version(self.cfg, resolved, None, False)
      self.assertEqual(calls, [])  # "" leaves it as the layer sets it
      self.settings(windowsVersion='win7')
      runner.set_windows_version(self.cfg, resolved, None, False)
      runner.set_windows_version(self.cfg, resolved, None, False)
      self.assertEqual(calls, [['winecfg', '/v', 'win7']])
      self.assertEqual(prefix.marker(self.cfg)['windowsVersion'], 'win7')
      # The note survives the marker being rewritten after a run.
      prefix.write_marker(self.cfg, resolved)
      self.assertEqual(prefix.marker(self.cfg)['windowsVersion'], 'win7')
      # A layer change can put the layer's own back: set again.
      runner.set_windows_version(self.cfg, resolved, None, False, again=True)
      self.settings(windowsVersion='win11')
      runner.set_windows_version(self.cfg, resolved, None, False)
      self.settings(windowsVersion='winxp; rm -rf')
      runner.set_windows_version(self.cfg, resolved, None, False)
      self.assertEqual(calls[1:], [['winecfg', '/v', 'win7'], ['winecfg', '/v', 'win11']])
    finally:
      runner.spawn = real

  def test_what_install_would_run(self):
    from compat import cli
    nothing = FakeSystem(commands=('omarchy',), packages=())
    self.assertEqual(cli.install_plan(self.cfg, 'proton', nothing),
                     (['umu-launcher', 'icoutils', 'winetricks'], ['omarchy', 'pkg', 'add', 'umu-launcher', 'icoutils', 'winetricks']))
    self.assertEqual(cli.install_plan(self.cfg, 'wine-staging', nothing, extras=False)[1],
                     ['omarchy', 'pkg', 'add', 'wine-staging', 'wine-mono', 'wine-gecko'])
    no_omarchy = FakeSystem(commands=(), packages=('wine-mono', 'wine-gecko', 'icoutils', 'winetricks'))
    self.assertEqual(cli.install_plan(self.cfg, 'wine', no_omarchy)[1], ['sudo', 'pacman', '-S', '--needed', 'wine'])
    everything = FakeSystem(commands=('umu-run', 'wine', 'omarchy'),
                            packages=('umu-launcher', 'wine', 'wine-mono', 'wine-gecko', 'icoutils', 'winetricks'))
    for layer in ('proton', 'proton-ge', 'proton-steam', 'wine', 'custom'):
      self.assertEqual(cli.install_plan(self.cfg, layer, everything), ([], []))
    # wine and wine-staging conflict: one replaces the other, which
    # omarchy pkg add (pacman --noconfirm) refuses to do.
    self.assertEqual(cli.install_plan(self.cfg, 'wine-staging', everything),
                     (['wine-staging'], ['sudo', 'pacman', '-S', '--needed', '--noconfirm', '--ask', '4', 'wine-staging']))
    staging = FakeSystem(commands=('wine', 'omarchy'), packages=('wine-staging', 'wine-mono', 'wine-gecko', 'icoutils', 'winetricks'))
    self.assertEqual(cli.install_plan(self.cfg, 'wine', staging)[1][:7], ['sudo', 'pacman', '-S', '--needed', '--noconfirm', '--ask', '4'])


class LeftoversTest(JournalTest):
  # JournalTest's own tests are its own; only its fixture is wanted here.
  test_roots = test_difference_of_a_run = test_record_marks_and_listing = None
  test_undo_leaves_folders_as_they_were_and_the_users_files_alone = None
  test_leftovers_keep_what_stands_beside_a_program_run_in_place = test_another_programs_files_are_not_claimed = None

  def test_groups_to_tick_and_removing_some(self):
    self.record_it()
    record = journal.load(self.cfg, 'app-2-0')
    groups = {g['key']: g for g in journal.leftovers(self.cfg, record)}
    self.assertEqual(list(groups), ['programs', 'data', 'saves', 'documents', 'folder', 'windows', 'registry'])
    self.assertEqual({k: g['removable'] for k, g in groups.items()},
                     {'programs': True, 'data': True, 'saves': False, 'documents': False, 'folder': False, 'windows': True,
                      'registry': True})
    self.assertEqual(set(groups['data']), {'key', 'label', 'path', 'count', 'size', 'removable', 'files'})
    self.assertEqual(groups['registry']['count'], 2)
    # Only what is named goes, and never what isn't removable.
    removed = journal.remove_groups(self.cfg, record, ['data', 'documents', 'saves', 'folder'])
    self.assertEqual((removed['files'], removed['forgotten']), (1, False))
    self.assertFalse((self.cfg.roaming / 'App').exists())
    self.assertTrue((self.programs / 'App/app.exe').is_file())
    self.assertTrue((self.cfg.folders['documents'] / 'report.txt').is_file())
    self.assertTrue((self.portable / 'tool.ini').is_file())
    record = journal.load(self.cfg, 'app-2-0')
    self.assertNotIn('data', [g['key'] for g in journal.leftovers(self.cfg, record)])
    removed = journal.remove_groups(self.cfg, record, ['programs', 'windows', 'registry'])
    self.assertEqual((removed['files'], removed['registry'], removed['forgotten']), (3, 3, True))
    self.assertFalse((self.programs / 'App').exists())
    self.assertIsNone(journal.load(self.cfg, 'app-2-0'))
    self.assertTrue((self.cfg.folders['saves'] / 'App/slot1.sav').is_file())


class ProgressTest(Sandbox):
  def fake_app(self):
    seen = self.home / 'seen.txt'
    app = self.home / 'app'
    # The runner looks for the word --setup-progress in the app itself.
    app.write_text(f'#!/bin/sh\n# --setup-progress <file>\necho "$1" > "{seen}"\ncat "$2" >> "{seen}"\n')
    app.chmod(0o755)
    return app, seen

  def test_an_app_from_before_the_window_is_left_alone(self):
    old = self.home / 'old-app'
    old.write_text('#!/bin/sh\nexit 0\n')
    old.chmod(0o755)
    self.cfg.env['OWL_SETTINGS_APP'] = str(old)
    progress = runner.Progress(self.cfg, self.home / 'x.log', interactive=False)
    progress.begin('creating', 'Setting up Windows…')
    self.assertFalse(progress.shown or progress.file.exists())

  def test_the_file_the_window_is_drawn_from(self):
    app, seen = self.fake_app()
    self.cfg.env['OWL_SETTINGS_APP'] = str(app)
    log = self.home / 'run.log'
    log.write_text('INFO: Downloading\n')
    stale = self.cfg.shared_state / 'setup-99999999.json'
    stale.parent.mkdir(parents=True)
    stale.write_text(json.dumps({'pid': 99999999, 'stage': 'failed'}))
    progress = runner.Progress(self.cfg, log, interactive=False)
    progress.begin('downloading', 'Downloading…', 'Once only.', after_download=('creating', 'Setting up Windows…', ''))
    self.assertTrue(progress.shown)
    state = json.loads(progress.file.read_text())
    self.assertEqual(state, {'stage': 'downloading', 'text': 'Downloading…', 'detail': 'Once only.', 'pid': os.getpid(), 'log': str(log)})
    self.assertFalse(stale.exists())
    for _ in range(50):
      if seen.exists() and 'stage' in seen.read_text():
        break
      time.sleep(0.05)
    self.assertTrue(seen.read_text().startswith('--setup-progress\n'))
    progress.follow()
    self.assertEqual(progress.stage, 'downloading')
    with open(log, 'a') as f:
      f.write("INFO: Running 'UMU-Proton' using runtime 'steamrt4'\n")
    progress.follow()
    self.assertEqual(json.loads(progress.file.read_text())['stage'], 'creating')
    progress.done()
    self.assertEqual(json.loads(progress.file.read_text())['stage'], 'done')
    progress.close()
    self.assertFalse(progress.file.exists())
    # A failure stays for the window to show.
    progress.failed('Windows could not be set up.', 'last line')
    progress.close()
    self.assertEqual(json.loads(progress.file.read_text())['stage'], 'failed')

  def test_no_window_from_a_terminal_or_without_the_app(self):
    app, seen = self.fake_app()
    self.cfg.env['OWL_SETTINGS_APP'] = str(app)
    typed = runner.Progress(self.cfg, self.home / 'x.log', interactive=True)
    typed.begin('creating', 'Setting up Windows…')
    self.assertFalse(typed.shown or typed.file.exists() or seen.exists())
    self.cfg.env['OWL_SETTINGS_APP'] = ''
    none = runner.Progress(self.cfg, self.home / 'x.log', interactive=False)
    none.begin('creating', 'Setting up Windows…')
    self.assertFalse(none.shown or none.file.exists())
    self.cfg.env['OWL_SETTINGS_APP'] = str(self.home / 'missing')
    gone = runner.Progress(self.cfg, self.home / 'x.log', interactive=False)
    gone.begin('creating', 'Setting up Windows…')
    self.assertFalse(gone.shown)

  def test_umus_own_progress(self):
    def after(env, own_window, terminal):
      runner.umu_progress(env, own_window, terminal)
      return env.get('UMU_ZENITY')
    self.assertEqual(after({}, False, False), '1')
    self.assertIsNone(after({}, False, True))
    self.assertIsNone(after({'UMU_ZENITY': '1'}, True, False))
    # Never "0": umu then downloads nothing and fails.
    self.assertIsNone(after({'UMU_ZENITY': '0'}, False, False))
    self.assertEqual(after({'UMU_ZENITY': '1'}, False, True), '1')

  def test_when_there_is_something_to_download(self):
    proton = layers.Resolved('proton', 'proton', 'UMU-Proton', '')
    self.assertTrue(runner.needs_download(self.cfg, proton))
    (self.home / '.local/share/umu/steamrt4').mkdir(parents=True)
    self.assertTrue(runner.needs_download(self.cfg, proton))
    here = self.cfg.tools / 'UMU-Proton-11'
    here.mkdir(parents=True)
    self.assertFalse(runner.needs_download(self.cfg, layers.Resolved('proton', 'proton', 'UMU-Proton-11', here)))
    self.assertFalse(runner.needs_download(self.cfg, layers.Resolved('wine', 'wine', 'wine', '/usr/bin/wine', wine='/usr/bin/wine')))


class EnvironmentCommandsTest(CommandLineTest):
  test_json_shapes = test_moving_a_folder = test_associate_and_errors = None

  def test_environment_commands(self):
    self.fake_prefix()
    prefix.ensure_links(self.cfg)
    self.assertEqual(json.loads(self.owl('compat', 'environments', '--json').stdout), [])
    separate = EnvironmentTest.make(self)
    listed = json.loads(self.owl('compat', 'environments', '--json').stdout)
    self.assertEqual(len(listed), 1)
    self.assertEqual(set(listed[0]), {'name', 'of', 'path', 'size', 'layer', 'version', 'programs', 'running'})
    self.assertEqual((listed[0]['name'], listed[0]['path'], listed[0]['layer'], listed[0]['running']),
                     ('npp', str(separate.prefix), 'proton', False))
    self.assertIn('notepad-23-01-x64@npp', listed[0]['programs'])
    rows = json.loads(self.owl('compat', 'programs', '--json').stdout)
    self.assertEqual(sorted({p['environment'] for p in rows}), ['', 'npp'])
    status = json.loads(self.owl('compat', 'status', '--json').stdout)
    self.assertEqual(set(status['wayland']), {'supported', 'reason'})
    self.assertEqual(self.owl('compat', 'environment', 'set', 'npp', 'layer', 'wine').returncode, 0)
    self.assertEqual(self.owl('compat', 'environment', 'set', 'npp', 'version', 'x').returncode, 0)
    listed = json.loads(self.owl('compat', 'environments', '--json').stdout)
    self.assertEqual((listed[0]['layer'], listed[0]['version']), ('wine', 'x'))
    self.assertEqual(json.loads(self.owl('compat', 'status', '--json').stdout)['layer'], 'proton')
    self.assertEqual(self.owl('compat', 'environment', 'set', 'npp', 'layer', 'dosbox').returncode, 1)
    self.assertEqual(self.owl('compat', 'environment', 'set', 'nope', 'layer', 'wine').returncode, 1)
    self.assertEqual(json.loads(self.owl('compat', 'leftovers', 'notepad-23-01-x64@npp', '--json').stdout), {'groups': []})
    self.assertEqual(self.owl('compat', 'files', 'x@nope', '--json').returncode, 1)
    self.assertEqual(self.owl('run', '--environment', 'nope', str(REPO / 'README.md')).returncode, 1)
    self.assertEqual(self.owl('run', '--separate=Bad Name', str(REPO / 'README.md')).returncode, 1)
    self.assertEqual(self.owl('compat', 'environment', 'remove', 'npp').returncode, 1)
    self.assertTrue(separate.prefix.is_dir())
    self.assertEqual(self.owl('compat', 'environment', 'remove', 'npp', '--yes').returncode, 0)
    self.assertFalse(separate.prefix.exists())
    self.assertEqual(json.loads(self.owl('compat', 'environments', '--json').stdout), [])


if __name__ == '__main__':
  unittest.main(verbosity=1)
