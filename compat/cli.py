"""omarchy-windows-like run ... and omarchy-windows-like compat ...: the
commands Settings, This PC and Files call. Every --json form prints one JSON
value on stdout and nothing else."""
import json
import os
import shutil
import subprocess
import sys
import time
import traceback
import zipfile

from . import associate, dxc, journal, layers, pe, prefix, runner, shortcuts, steam, versions, vulkan
from .config import Config

USAGE = '''Usage: omarchy-windows-like run [--no-confirm] [--program <id>] <file> [arguments...]
       omarchy-windows-like run --tool <winecfg|regedit|control|uninstaller|taskmgr|explorer|winetricks|cmd> [arguments...]
       omarchy-windows-like run --separate[=<name>] <installer> [arguments...]   into a Windows of its own
       omarchy-windows-like run --environment <name> <file> | --tool <tool>      in that one
       omarchy-windows-like compat <command>

  run options: --here        in the folder you are in, not the program's own
               --console     in a console window (under Proton, the only way to type to a program)
               --steam       through Steam, for a file in a Steam game's folder
               --in-place    here, even when it is in a Steam game's folder

  status [--json]            Whether Windows programs can run, with what, and where things are
  layers [--json]            The compatibility layers and whether each is available
  versions [--json] [--refresh] [--installed]
                             Versions of the layers, here and downloadable
  versions download <name>   Download a Proton-GE or UMU-Proton release
  versions remove <name>     Remove a downloaded one
  install [--layer <id>] [--no-extras]
                             Install the packages a layer needs (omarchy pkg add)
  programs [--json]          Installed Windows programs
  files [<id>] [--json]      What a program created, by folder (all programs without an id)
  origin <path> [--json]     Which program created a file
  info <file> [--json]       What a Windows file says about itself
  uninstall <id> [--leftovers] [--silent]
                             Run a program's uninstaller, then remove what it left
  leftovers <id> [--json]    What is still recorded for a program, by group
  leftovers <id> remove --groups <key,key,...>
                             Remove exactly those groups of it
  undo <id>                  Take an install back from its record
  sync                       Bring Start's entries in line with the Start Menu shortcuts
  snapshots [--json]         Snapshots of the Windows system
  snapshot [label]           Take one
  restore <id>               Go back to one
  folders move <key> <path>  Move programs, data, saves or temp and relink it
  kill                       Close every Windows program
  reset --yes                A new Windows system (programs' folders and your files stay)
  associate on|off           Open .exe, .msi and .lnk files from Files
  associate clean            Remove entries Wine made that open files past the runner
  own <id> on|off            Give a program a Windows of its own (a copy of the shared one,
                             with the same files, settings and saves), or take it back
  open-with <id> [on|links|off]
                             Offer a program for the files it opens (links: and its links);
                             what opens them now stays the default
  shader-compiler [--json]   Whether DirectX 12 programs get Microsoft's dxcompiler.dll and dxil.dll
  shader-compiler on|off|update
                             Put them in every Windows (downloading them once) or take them out,
                             or get the latest release
  dxvk [--json]              Whether the Wine layers draw Direct3D through DXVK and VKD3D-Proton
  dxvk on|off|update         The same for them (Proton layers bring their own)
  environments [--json]      The separate Windows environments
  environment set <name> layer <id> | version <v>
  environment remove <name> --yes
                             Remove one: its Windows, its programs' records and entries

sync, snapshots, snapshot, restore, reset, kill and shader-compiler take
--environment <name> for a separate environment; kill, sync and
shader-compiler without it cover them all.
'''


def out(value):
  print(json.dumps(value, indent=1, ensure_ascii=False))


def flag(args, name):
  if name in args:
    args.remove(name)
    return True
  return False


def option(args, name):
  if name in args:
    i = args.index(name)
    if i + 1 >= len(args):
      raise runner.Refused(f'{name} needs a value.')
    value = args[i + 1]
    del args[i:i + 2]
    return value
  return None


def human(size):
  for unit in ('B', 'KB', 'MB', 'GB'):
    if size < 1024 or unit == 'GB':
      return f'{size:.0f} {unit}' if unit in ('B', 'KB') else f'{size:.1f} {unit}'
    size /= 1024


def status(cfg):
  resolved = layers.resolve(cfg)
  mark = prefix.marker(cfg)
  folders = {}
  for key in ('programs', 'data', 'saves', 'temp'):
    path = cfg.folders[key]
    folders[key] = {'path': str(path), 'size': prefix.size_of(path), 'exists': path.is_dir()}
  for key in journal.USER_DIRS:
    # The user's own folders: where they are, not what they weigh.
    folders[key] = {'path': str(cfg.folders[key]), 'size': 0, 'exists': cfg.folders[key].is_dir()}
  optional = [p for p in layers.EXTRAS if not layers.System().has_package(p)]
  running = []
  for each in cfg.everywhere():
    if prefix.exists(each):
      running += [{**p, 'environment': each.environment} for p in prefix.processes(each)]
  supported, why = layers.wayland_support(cfg, resolved)
  live = prefix.live_build(cfg) if prefix.server_alive(cfg) else None
  return {
    'ready': bool(cfg.get('enabled', True)) and resolved.available,
    'enabled': bool(cfg.get('enabled', True)),
    'layer': resolved.layer,
    'version': str(cfg.get('version', 'latest')),
    'resolved': resolved.as_json(),
    'reason': resolved.reason,
    'missing': resolved.missing,
    'optional': optional,
    'prefix': {'path': str(cfg.prefix), 'exists': prefix.exists(cfg),
               'size': prefix.size_of(cfg.prefix) if prefix.exists(cfg) else 0,
               'layer': mark.get('layer', ''), 'version': mark.get('name', '')},
    'folders': folders,
    'running': running,
    # The build open programs have, which a newer one waits for.
    'runningUnder': (live.name if live.root else mark.get('name') or live.name) if live else '',
    'handlesFiles': associate.handles_files(cfg),
    'strayEntries': associate.stray_entries(cfg),
    'scale': prefix.display_scale(cfg),
    'wayland': {'supported': supported, 'reason': why},
    'shaderCompiler': dxc.status(cfg),
    'directxVulkan': vulkan.status(cfg),
  }


def environments(cfg):
  """[{name, path, size, layer, version, programs, running}] for each
  separate Windows."""
  listed = []
  for each in cfg.everywhere()[1:]:
    listed.append({
      'name': each.environment, 'of': each.of, 'path': str(each.prefix),
      'size': prefix.size_of(each.prefix) if each.prefix.is_dir() else 0,
      'layer': each.get('layer', 'proton'), 'version': str(each.get('version', 'latest')),
      'programs': [each.of] if each.of else [p['id'] for p in journal.programs(each)] if prefix.exists(each) else [],
      'running': runner.in_use(each),
    })
  return listed


def owner(cfg, program):
  """The configuration of the Windows a program is in: its id says."""
  name = journal.environment_of(program)
  if name and name not in cfg.environment_names():
    raise runner.Refused(f'There is no program {program}.')
  return cfg.for_environment(name) if name else cfg


def origin(cfg, path):
  """Whose a file is, in whichever Windows the program is."""
  for each in cfg.everywhere():
    found = journal.origin(each, path)
    if found and (journal.environment_of(found['program']) == each.environment):
      return found
  return None


def install_plan(cfg, layer, system=None, extras=True):
  """(the packages a layer still needs, the command that brings them)."""
  system = system or layers.System()
  custom = layers.resolve(cfg, layer, system=system).kind if layer == 'custom' else None
  wanted = layers.missing_packages(layer, system, custom)
  if extras:
    wanted += [p for p in layers.EXTRAS if not system.has_package(p)]
  command = ['omarchy', 'pkg', 'add', *wanted] if system.which('omarchy') else ['sudo', 'pacman', '-S', '--needed', *wanted]
  if replaced_wine(layer, wanted, system):
    # wine and wine-staging can't both be installed, and omarchy pkg add
    # (pacman --noconfirm) answers "Remove wine?" with no. Asking for the
    # layer is the yes: --ask 4 gives that one answer.
    command = ['sudo', 'pacman', '-S', '--needed', '--noconfirm', '--ask', '4', *wanted]
  return wanted, command if wanted else []


def replaced_wine(layer, wanted, system):
  """The Wine package that installing this layer's takes the place of."""
  other = {'wine': 'wine-staging', 'wine-staging': 'wine'}.get(layer)
  return other if other and layer in wanted and system.has_package(other) else ''


def snapshot_json(meta):
  return {**meta, 'time': meta.get('date', 0),
          'date': time.strftime('%Y-%m-%dT%H:%M:%S', time.localtime(meta.get('date', 0)))}


def need_quiet(cfg, doing):
  if runner.in_use(cfg):
    raise runner.Refused(f'Windows programs are running. Close them before {doing} '
                         '(omarchy-windows-like compat kill closes them all).')


def move_folder(cfg, key, target):
  if key not in ('programs', 'data', 'saves', 'temp'):
    raise runner.Refused('The folders that can be moved are: programs, data, saves, temp.')
  need_quiet(cfg, 'moving a folder')
  new = (cfg.path(target) or cfg.home).absolute()
  old = cfg.folders[key]
  if os.path.realpath(new) == os.path.realpath(old):
    return
  if os.path.realpath(new).startswith(os.path.realpath(old) + os.sep):
    raise runner.Refused('A folder cannot be moved into itself.')
  if new.exists() and not new.is_dir():
    raise runner.Refused(f'{new} is a file.')
  if old.is_dir():
    new.parent.mkdir(parents=True, exist_ok=True)
    if new.is_dir() and any(new.iterdir()):
      prefix.merge_into(old, new, keep_both=key == 'saves')
    else:
      if new.is_dir():
        new.rmdir()
      shutil.move(str(old), str(new))
  else:
    new.mkdir(parents=True, exist_ok=True)
  home = str(cfg.home)
  shown = '~' + str(new)[len(home):] if str(new).startswith(home + os.sep) else str(new)
  cfg.set_setting(f'compatibility.folders.{key}', shown)
  # The records name files by where they are.
  old_s, new_s = os.path.realpath(old) if old.exists() else str(old), os.path.realpath(new)

  def moved(path):
    return new_s + path[len(old_s):] if path == old_s or path.startswith(old_s + os.sep) else path

  for record in journal.records(cfg):
    for field in ('files', 'folders', 'changed', 'inPlace'):
      record[field] = [moved(p) for p in record.get(field, [])]
    for field in ('installDir', 'exe'):
      record[field] = moved(record.get(field, ''))
    journal.save(cfg, record)
  if prefix.exists(cfg):
    prefix.ensure_links(cfg)
    shortcuts.sync(cfg, layers.resolve(cfg))


def install(cfg, args):
  layer = option(args, '--layer') or cfg.get('layer', 'proton')
  if layer not in layers.LAYER_IDS:
    raise runner.Refused(f'There is no compatibility layer called {layer}.')
  wanted, command = install_plan(cfg, layer, extras=not flag(args, '--no-extras'))
  if not wanted:
    print('Everything needed is installed.')
    return 0
  print('Installing: ' + ' '.join(wanted))
  replaced = replaced_wine(layer, wanted, layers.System())
  if replaced:
    print(f'{layer} takes the place of {replaced}: the two can\'t be installed together.')
  return subprocess.run(command, check=False).returncode


def shader_compiler(cfg, args, where, as_json):
  """compat shader-compiler: on downloads the release the first time, update
  gets the latest; on, off and update bring every Windows (or the one named)
  in line at once rather than at its next run."""
  choice = args[0] if args else ''
  if choice not in ('', 'on', 'off', 'update') or len(args) > 1:
    raise runner.Refused('Usage: compat shader-compiler [on|off|update]')
  if choice in ('on', 'off') and dxc.enabled(cfg) != (choice == 'on'):
    cfg.set_setting('compatibility.shaderCompiler', choice == 'on')
  if choice == 'update' or (choice == 'on' and not dxc.installed(cfg)):
    try:
      have = dxc.download(cfg, say=runner.say)
    except (OSError, LookupError, ValueError, zipfile.BadZipFile) as error:
      raise runner.Refused(f'The DirectX shader compiler could not be downloaded: {error}')
    if choice == 'update':
      runner.say(f'{have["name"]} is the latest.')
  every = [cfg] if where else [each for each in cfg.everywhere() if prefix.exists(each)]
  for each in every:
    if choice in ('on', 'update') and dxc.enabled(each):
      dxc.link(each)
    elif choice == 'off':
      dxc.withdraw(each)
  s = dxc.status(cfg)
  s['windows'] = [{'environment': each.environment, 'linked': dxc.linked(each)} for each in every]
  if as_json:
    out(s)
    return 0
  print('shader compiler: ' + ('on' if s['enabled'] else 'off') + (f', {s["version"]}' if s['version'] else ', not downloaded yet')
        + (f' ({s["folder"]})' if s['version'] else ''))
  if s['error']:
    print(f'last download:   {s["error"]}')
  for each in s['windows']:
    places = sorted({os.path.basename(os.path.dirname(p)) for p in each['linked']})
    print(f'{(each["environment"] or "Windows") + ":":<17}' + (', '.join(places) if places else 'not in it'))
  return 0


def open_with(cfg, args, as_json):
  """compat open-with: which files a program could open, and offering it."""
  if not args or len(args) > 2 or args[1:] not in ([], ['on'], ['links'], ['off']):
    raise runner.Refused('Usage: compat open-with <program> [on|links|off]')
  program = args[0]
  cfg = owner(cfg, program)
  mine = [s for s in shortcuts.find_shortcuts(cfg) if journal.program_for_file(cfg, s['target'])[0] == program]
  if not mine:
    raise runner.Refused(f'{program} has no entry in Start to open files with.')
  choice = args[1] if len(args) > 1 else ''
  types = sorted({t for s in mine for t in shortcuts.file_types(cfg, s['target'], links=True)})
  if choice:
    if choice != 'off':
      associate.keep_defaults(cfg, [t for t in types if choice == 'links' or not t.startswith('x-scheme-handler/')])
    cfg.for_environment('').set_program(program, openFiles=None if choice == 'off' else choice)
    cfg.reload()
    shortcuts.sync(cfg, layers.resolve(cfg))
  now = cfg.program_extras(program).get('openFiles') or 'off'
  if as_json:
    out({'program': program, 'offered': now, 'types': types})
  else:
    print(f'offered: {now}')
    for kind in types:
      print(f'  {kind}')
  return 0


def dxvk(cfg, args, where, as_json):
  """compat dxvk: DXVK and VKD3D-Proton for the Wine layers (vulkan.py); on,
  off and update bring every Windows under a Wine layer in line at once."""
  choice = args[0] if args else ''
  if choice not in ('', 'on', 'off', 'update') or len(args) > 1:
    raise runner.Refused('Usage: compat dxvk [on|off|update]')
  if choice in ('on', 'off') and vulkan.enabled(cfg) != (choice == 'on'):
    cfg.set_setting('compatibility.directxVulkan', choice == 'on')
  if choice == 'update' or (choice == 'on' and not vulkan.complete(cfg)):
    try:
      done = vulkan.download(cfg, say=runner.say)
    except (OSError, LookupError, ValueError, vulkan.tarfile.TarError) as error:
      raise runner.Refused(f'DXVK and VKD3D-Proton could not be downloaded: {error}')
    if choice == 'update':
      runner.say('The latest: ' + ', '.join(f'{vulkan.COMPONENTS[k]["label"]} {v}' for k, v in done.items()) + '.')
  every = [cfg] if where else [each for each in cfg.everywhere() if prefix.exists(each)]
  for each in every:
    wine = layers.resolve(each).kind == 'wine'
    if choice in ('on', 'update') and vulkan.enabled(each) and wine:
      vulkan.link(each)
    elif choice == 'off':
      vulkan.withdraw(each)
  s = vulkan.status(cfg)
  s['windows'] = [{'environment': each.environment, 'kind': layers.resolve(each).kind, 'linked': vulkan.linked(each)}
                  for each in every]
  if as_json:
    out(s)
    return 0
  versions = ', '.join(f'{vulkan.COMPONENTS[k]["label"]} {v}' for k, v in s['versions'].items() if v)
  print('dxvk:            ' + ('on' if s['enabled'] else 'off') + (f', {versions}' if versions else ', not downloaded yet'))
  if s['error']:
    print(f'last download:   {s["error"]}')
  for each in s['windows']:
    shown = ('Proton brings its own' if each['kind'] == 'proton'
             else f'{len(each["linked"])} DLLs linked' if each['linked'] else 'not in it')
    print(f'{(each["environment"] or "Windows") + ":":<17}{shown}')
  return 0


def compat(cfg, args):
  if not args or args[0] in ('-h', '--help', 'help'):
    print(USAGE, end='')
    return 0 if args else 2
  command, args = args[0], list(args[1:])
  as_json = flag(args, '--json')
  where = option(args, '--environment')
  if where is not None:
    if where not in cfg.environment_names():
      raise runner.Refused(f'There is no environment called {where}.')
    shared, cfg = cfg, cfg.for_environment(where)
  if command in ('files', 'uninstall', 'undo', 'leftovers') and args:
    cfg = owner(cfg, args[0])

  if command == 'status':
    s = status(cfg)
    if as_json:
      out(s)
    else:
      print(f'layer:    {s["layer"]} ({s["resolved"]["name"] or "not here yet"})')
      print('ready:    ' + ('yes' if s['ready'] else 'no: ' + (s['reason'] or 'needs ' + ', '.join(s['missing']))))
      print(f'windows:  {s["prefix"]["path"]}' + (f' ({human(s["prefix"]["size"])})' if s['prefix']['exists'] else ' (made on first use)'))
      for key in ('programs', 'data', 'saves', 'temp'):
        print(f'{key + ":":<10}{s["folders"][key]["path"]}')
      print('files:    ' + ('opened from Files' if s['handlesFiles'] else 'not opened from Files'))
      shaders = s['shaderCompiler']
      if not shaders['enabled']:
        said = 'no shader compiler'
      elif not shaders['version']:
        said = 'shader compiler downloaded at the next run'
      else:
        said = f'shader compiler {shaders["version"]}' + ('' if shaders['linked'] else ', put in at the next run')
      print('dx12:     ' + said)
      print('running:  ' + (', '.join(p['exe'].rsplit('\\', 1)[-1] for p in s['running']) or 'nothing')
            + (f' (under {s["runningUnder"]})' if s['runningUnder'] else ''))
  elif command == 'layers':
    listed = layers.describe(cfg)
    if as_json:
      out(listed)
    else:
      for l in listed:
        print(f'{l["id"]:<14}{l["label"]:<26}' + ('available' if l['available'] else l['reason']))
  elif command == 'versions':
    if args[:1] == ['download']:
      if len(args) != 2:
        raise runner.Refused('Which version? For example: compat versions download GE-Proton')
      versions.download(cfg, args[1])
    elif args[:1] == ['remove']:
      if len(args) != 2:
        raise runner.Refused('Which version?')
      versions.remove(cfg, args[1])
    else:
      listed = versions.listing(cfg, online=not flag(args, '--installed'), refresh=flag(args, '--refresh'))
      if as_json:
        out(listed)
      else:
        for v in listed:
          state = 'in use' if v['current'] else human(v['size']) if v['installed'] else 'not downloaded'
          print(f'{v["layer"]:<14}{v["name"]:<34}{state}')
  elif command == 'install':
    return install(cfg, args)
  elif command == 'programs':
    listed = sorted((p for each in cfg.everywhere() if not each.of and prefix.exists(each) or each.environment == ''
                     for p in journal.programs(each)), key=lambda p: p['name'].lower())
    if as_json:
      # Desktop ids, as Start and the taskbar know entries: without .desktop.
      out([{**p, 'entries': [e[:-8] for e in p['entries']]} for p in listed])
    else:
      for p in listed:
        print(f'{p["id"]:<28}{p["name"]:<34}{human(p["size"]):>10}' + ('' if p['installed'] else '  (uninstalled)'))
  elif command == 'files':
    if args:
      listed = journal.files(cfg, args[0])
    else:
      listed = {'groups': [], 'registry': []}
      for each in cfg.everywhere():
        mine = journal.files(each)
        listed['groups'] += mine['groups']
        listed['registry'] += mine['registry']
    if as_json:
      out(listed)
    else:
      for group in listed['groups']:
        print(f'{group["label"]}: {group["path"]} ({group["count"]} files, {human(group["size"])})')
        for item in group['files']:
          print(f'  {item["path"]}')
      if listed['registry']:
        print('Registry:')
        for key in listed['registry']:
          print(f'  {key}')
  elif command == 'origin':
    if not args:
      raise runner.Refused('Which file?')
    found = origin(cfg, args[0])
    if as_json:
      out(found)
    else:
      print(f'{found["name"]} ({found["program"]})' if found else 'Not from a Windows program, as far as is recorded.')
    return 0 if found or as_json else 1
  elif command == 'info':
    if not args or not os.path.isfile(args[0]):
      raise runner.Refused('Which file?')
    found = pe.info(args[0])
    if as_json:
      out(found)
    else:
      for key, value in found.items():
        print(f'{key + ":":<13}{value}')
  elif command == 'uninstall':
    leftovers, silent = flag(args, '--leftovers'), flag(args, '--silent')
    if not args:
      raise runner.Refused('Which program? See: omarchy-windows-like compat programs')
    result = runner.uninstall(cfg, args[0], leftovers, silent)
    if as_json:
      out(result)
    elif not result['uninstalled']:
      print('It is still installed: its uninstaller did not finish the job.', file=sys.stderr)
    elif result['removed']:
      print(f'Uninstalled, and removed {result["removed"]["files"]} files it left behind.')
    else:
      print('Uninstalled.')
    return 0 if result['uninstalled'] else 1
  elif command == 'leftovers':
    if not args:
      raise runner.Refused('Which program?')
    record = journal.load(cfg, args[0])
    if args[1:2] == ['remove']:
      keys = [k for k in (option(args, '--groups') or '').split(',') if k]
      if not keys:
        raise runner.Refused('Which groups? For example: compat leftovers <id> remove --groups data,registry')
      removed = runner.remove_leftovers(cfg, args[0], keys)
      if as_json:
        out(removed)
      else:
        print(f'Removed {removed["files"]} files, {removed["folders"]} folders and {removed["registry"]} registry keys.'
              + (' Nothing more is recorded for it.' if removed['forgotten'] else ''))
    else:
      groups = journal.leftovers(cfg, record) if record else []
      if as_json:
        out({'groups': groups})
      else:
        for group in groups:
          print(f'{group["key"]:<11}{group["label"]}: {group["path"]} ({group["count"]}, {human(group["size"])})'
                + ('' if group['removable'] else '  kept: yours'))
  elif command == 'environments':
    listed = environments(cfg)
    if as_json:
      out(listed)
    else:
      for e in listed:
        print(f'{e["name"]:<24}{e["layer"]:<14}{human(e["size"]):>10}  ' + ', '.join(e['programs']))
  elif command == 'environment':
    if args[:1] == ['set'] and len(args) == 4 and args[2] in ('layer', 'version'):
      if args[1] not in cfg.environment_names():
        raise runner.Refused(f'There is no environment called {args[1]}.')
      if args[2] == 'layer' and args[3] not in layers.LAYER_IDS:
        raise runner.Refused(f'There is no compatibility layer called {args[3]}.')
      separate = cfg.for_environment(args[1])
      # A version belongs to its layer: a new layer starts at its latest.
      separate.set_environment(**({'layer': args[3], 'version': 'latest'} if args[2] == 'layer' else {'version': args[3]}))
    elif args[:1] == ['remove'] and len(args) >= 2:
      if not flag(args, '--yes'):
        raise runner.Refused(f'This removes {args[1]} and everything installed in it. Say so with: --yes')
      runner.remove_environment(cfg, args[1])
      print(f'{args[1]} is removed.')
    else:
      raise runner.Refused('Usage: compat environment set <name> layer <id> | version <v>; compat environment remove <name> --yes')
  elif command == 'undo':
    if not args:
      raise runner.Refused('Which program?')
    removed = runner.undo(cfg, args[0])
    if as_json:
      out(removed)
    else:
      print(f'Removed {removed["files"]} files, {removed["folders"]} folders and {removed["registry"]} registry keys.')
  elif command == 'sync':
    result = {'written': [], 'removed': [], 'entries': {}}
    for each in ([cfg] if where else cfg.everywhere()):
      mine = shortcuts.sync(each, layers.resolve(each))
      result['written'] += mine['written']
      result['removed'] += mine['removed']
      result['entries'].update(mine['entries'])
    if as_json:
      out(result)
    else:
      print(f'{len(result["entries"])} entries; {len(result["written"])} written, {len(result["removed"])} removed.')
  elif command == 'snapshots':
    listed = [snapshot_json(m) for m in prefix.snapshots(cfg)]
    if as_json:
      out(listed)
    else:
      for m in listed:
        print(f'{m["id"]:<20}{m["date"]:<21}{m.get("layer", ""):<14}{m.get("label", "")}')
  elif command == 'snapshot':
    if not prefix.exists(cfg):
      raise runner.Refused('There is no Windows system yet to take a snapshot of.')
    need_quiet(cfg, 'taking a snapshot')
    meta = prefix.snapshot(cfg, ' '.join(args))
    out(snapshot_json(meta)) if as_json else print(f'Snapshot {meta["id"]} taken.')
  elif command == 'restore':
    if not args:
      raise runner.Refused('Which snapshot? See: omarchy-windows-like compat snapshots')
    need_quiet(cfg, 'going back to a snapshot')
    with runner.locked(cfg):
      prefix.restore(cfg, args[0])
      shortcuts.sync(cfg, layers.resolve(cfg))
    print(f'Windows is as it was at {args[0]}.')
  elif command == 'folders':
    if args[:1] != ['move'] or len(args) != 3:
      raise runner.Refused('Usage: compat folders move <programs|data|saves|temp> <path>')
    with runner.locked(cfg):
      move_folder(cfg, args[1], args[2])
    print(f'{args[1]} is now {cfg.folders[args[1]]}.')
  elif command == 'kill':
    stubborn = [each.environment or 'Windows' for each in ([cfg] if where else cfg.everywhere())
                if prefix.exists(each) and not prefix.kill(each, layers.resolve(each))]
    if stubborn:
      raise runner.Refused('Some Windows programs would not close.')
  elif command == 'reset':
    if not flag(args, '--yes'):
      raise runner.Refused('This replaces the Windows system with a new one. Say so with: compat reset --yes')
    if prefix.exists(cfg):
      prefix.kill(cfg, layers.resolve(cfg))
      with runner.locked(cfg):
        if int(cfg.get('snapshots', 3) or 0) > 0:
          prefix.snapshot(cfg, 'Before resetting Windows', automatic=True)
        prefix.remove(cfg)
    print('Windows will be set up anew the next time a program runs.')
  elif command == 'dxvk':
    return dxvk(cfg, args, where, as_json)
  elif command == 'shader-compiler':
    return shader_compiler(cfg, args, where, as_json)
  elif command == 'associate':
    choice = args[0] if args else ''
    if choice in ('on', 'off'):
      # The setting too, so the next apply doesn't put it back.
      if bool(cfg.get('handleFiles', True)) != (choice == 'on'):
        cfg.set_setting('compatibility.handleFiles', choice == 'on')
      associate.associate(cfg, choice == 'on')
    elif choice == 'auto':
      # What apply calls: as the settings say.
      associate.associate(cfg, bool(cfg.get('enabled', True)) and bool(cfg.get('handleFiles', True)))
    elif choice == 'remove':
      associate.associate(cfg, False)
    elif choice == 'clean':
      for path in associate.stray_entries(cfg):
        os.unlink(path)
        print(f'Removed {path}')
    else:
      raise runner.Refused('Usage: compat associate on|off|clean')
  elif command == 'own':
    if len(args) != 2 or args[1] not in ('on', 'off') or where:
      raise runner.Refused('Usage: compat own <program> on|off')
    if args[1] == 'on':
      print(f'{args[0]} has a Windows of its own now: {runner.own_on(cfg, args[0])}')
    else:
      runner.own_off(cfg, args[0])
      print(f'{args[0]} is back in the shared Windows.')
  elif command == 'open-with':
    return open_with(cfg, args, as_json)
  else:
    print(USAGE, end='', file=sys.stderr)
    return 2
  return 0


def run(cfg, args):
  args = list(args)
  no_confirm, program, tool, where, separate = False, None, None, None, None
  options, through = {}, False
  # Options come first; everything from the file on is the program's own.
  while args and args[0].startswith('--'):
    if args[0] == '--no-confirm':
      no_confirm = True
      del args[0]
    elif args[0] in ('--here', '--console', '--in-place'):
      options[args[0][2:].replace('-', '_')] = True
      del args[0]
    elif args[0] == '--steam':
      through = True
      del args[0]
    elif args[0] in ('--program', '--tool', '--environment'):
      if len(args) < 2:
        raise runner.Refused(f'{args[0]} needs a value.')
      if args[0] == '--program':
        program = args[1]
      elif args[0] == '--tool':
        tool = args[1]
      else:
        where = args[1]
      del args[:2]
    elif args[0] == '--separate' or args[0].startswith('--separate='):
      separate = args[0][11:]
      del args[0]
    elif args[0] == '--':
      del args[0]
      break
    else:
      raise runner.Refused(f'Unknown option {args[0]}.')
  if where is not None:
    if where not in cfg.environment_names():
      raise runner.Refused(f'There is no environment called {where}.')
    cfg = cfg.for_environment(where)
  if tool:
    return runner.run(cfg, tool=tool, args=args)
  if not args:
    print(USAGE, end='', file=sys.stderr)
    return 2
  if through:
    game = steam.game_of(cfg, args[0])
    if not game or not steam.installed(cfg):
      raise runner.Refused(f'{args[0]} is not in the folder of a game Steam has installed.')
    steam.start(cfg, game)
    return 0
  if separate is not None:
    if not os.path.isfile(args[0]):
      raise runner.Refused(f'{args[0]} is not a file.')
    # A Windows of its own, named after what is being installed.
    name = separate or runner.environment_name(pe.info(args[0], with_hash=False)['name'])
    cfg = runner.create_environment(cfg, name)
  return runner.run(cfg, args[0], args[1:], program=program, no_confirm=no_confirm, **options)


def failed(cfg, argv, text, log=None):
  """An error, said where it will be read: started from Files or Start there
  is no terminal, so as a notification too."""
  runner.say(text + (f' Log: {log}' if log else ''))
  if argv[:1] == ['run'] and not sys.stdout.isatty():
    runner.notify(cfg, 'Windows program not run', text, log, urgent=True)
  return 1


def error_log(cfg):
  """The traceback of an error nobody foresaw, kept with the runs' logs."""
  try:
    path, log = runner.open_log(cfg, 'error')
    with log:
      log.write(traceback.format_exc().encode('utf-8', 'replace'))
    return path
  except OSError:
    return None


def main(argv):
  cfg = Config()
  try:
    if argv[:1] == ['run']:
      return run(cfg, argv[1:])
    if argv[:1] == ['compat']:
      return compat(cfg, argv[1:])
    print(USAGE, end='', file=sys.stderr)
    return 2
  except runner.Refused as refusal:
    return failed(cfg, argv, str(refusal))
  except (LookupError, OSError) as error:
    if cfg.env.get('OWL_COMPAT_DEBUG'):
      raise
    return failed(cfg, argv, str(error))
  except KeyboardInterrupt:
    return 130
  except Exception as error:
    if cfg.env.get('OWL_COMPAT_DEBUG'):
      raise
    return failed(cfg, argv, f'Something went wrong in the runner ({type(error).__name__}: {error}).', error_log(cfg))
