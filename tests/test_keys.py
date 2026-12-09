"""Tapping Super alone opens Start; Super + anything else doesn't; the setting
turns it off. Ctrl + Shift + Esc is bound to Task Manager, unless its setting
is off.

Usage: python -I tests/test_keys.py native/drag-events/drag-events.so [artifacts-dir]
"""
import json
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from nested import Nested  # noqa: E402

plugin = Path(sys.argv[1]).resolve()
artifacts = Path(sys.argv[2] if len(sys.argv) > 2 else '/tmp/owl-test-keys')
artifacts.mkdir(parents=True, exist_ok=True)
settings_lua = artifacts / 'settings.lua'
# Omarchy's saved layouts: floating by default, which is Windows here
# (general.defaultLayout), and workspace 2 tiling.
state = artifacts / 'state'
layouts = state / 'omarchy/workspace-layouts'
layouts.mkdir(parents=True, exist_ok=True)
(layouts / 'default.lua').write_text('o.workspace_mode({ default = "floating" })\n')
(layouts / '2.lua').write_text('o.workspace_mode({ workspace = "2", mode = "dwindle" })\n')

EXTRA = f'''
o = o or {{
  bind = function(keys, desc, action, opts) hl.bind(keys, action, opts or {{ description = desc }}) end,
  rebind = function(keys, desc, action, opts) hl.bind(keys, action, opts or {{ description = desc }}) end,
  window = function() end,
}}
dofile("{HERE.parent / 'hypr' / 'windows-like.lua'}")
'''


def start_events(n):
  return [e for e in n.custom('windows-like-start')]


def run(superOpens):
  on = 'true' if superOpens else 'false'
  settings_lua.write_text('return { start = { superOpens = %s }, general = { taskManager = %s } }\n' % (on, on))
  with Nested(artifacts, extra_config=EXTRA, extra_env={'OMARCHY_WINDOWS_LIKE_NATIVE': str(plugin),
                                                        'OMARCHY_WINDOWS_LIKE_SETTINGS': str(settings_lua),
                                                        'XDG_STATE_HOME': str(state)}) as n:
    assert not n.ctl('configerrors').strip(), n.ctl('configerrors')
    w = n.open_window()
    n.ctl('dispatch', f'hl.dsp.focus({{ window = "address:{w["address"]}" }})')
    time.sleep(.3)

    n.events.clear()
    n.shortcut('Super_L')  # a clean tap
    time.sleep(.4)
    tapped = start_events(n)

    n.events.clear()
    n.shortcut('Super_L', 'z')  # Super + Z: its own bind, not Start
    time.sleep(.4)
    combo = start_events(n)
    toggles = n.custom('windows-like-toggle')

    n.events.clear()
    n.shortcut('Super_L', 'Alt_L', 'space')
    time.sleep(.4)
    apps = n.custom('windows-like-start-apps')
    # Bound, not pressed: it would start the app. Ctrl is 4 and Shift 1.
    task_manager = [b for b in json.loads(n.ctl('binds', '-j'))
                    if b['key'].lower() == 'escape' and b['modmask'] == 5]
    # On a tiling workspace (Omarchy's layout) Super alone is Omarchy's again.
    n.ctl('dispatch', 'hl.dsp.focus({ workspace = "2" })')
    time.sleep(.3)
    n.events.clear()
    n.shortcut('Super_L')
    time.sleep(.4)
    tiling = start_events(n)
    return tapped, combo, toggles, apps, task_manager, tiling


tapped, combo, toggles, apps, task_manager, tiling = run(True)

assert tapped == ['windows-like-start'], tapped
print('PASS: tapping Super opens Start', flush=True)
assert combo == [] and toggles == ['windows-like-toggle'], (combo, toggles)
print('PASS: Super + Z does its own thing, not Start', flush=True)
assert apps == ['windows-like-start-apps'], apps
print('PASS: Super + Alt + Space opens All apps', flush=True)
assert len(task_manager) == 1 and task_manager[0]['description'] == 'Task Manager' and 'exec_cmd' in task_manager[0]['dispatcher'], task_manager
print('PASS: Ctrl + Shift + Esc is bound to Task Manager', flush=True)

assert tiling == [], tiling
print('PASS: on a tiling workspace Super alone leaves Start shut', flush=True)

tapped, _, _, _, task_manager, _ = run(False)
assert tapped == [], tapped
print('PASS: start.superOpens = false leaves Super alone', flush=True)
assert task_manager == [], task_manager
print('PASS: general.taskManager = false leaves Ctrl + Shift + Esc alone', flush=True)
print('ALL PASS', flush=True)
