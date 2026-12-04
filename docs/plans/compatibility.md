# Compatibility: running Windows programs

Status: **built** (2026-12-04), uncommitted on this branch. Phase 0's findings are below and override the design where they differ; *As built* lists what differs from the design.
Branch: `feature/compatibility` (worktree `.claude/worktrees/compatibility`).

## Goal

Double-click an `.exe` or `.msi` in Files and it runs, as on Windows. An
installer installs; what it installed shows up in Start, can be pinned to the
taskbar, and can be uninstalled. Which compatibility layer does the work is
chosen in **Settings > Compatibility**: the latest stable Proton by default,
or Proton-GE (GloriousEggroll's), plain Wine, or a build you point at.

Everything installs into **one Windows system** (one registry, one set of
programs), not a separate one per program as Steam does. And what programs
install and save goes into **Omarchy's own folders** (programs beside your
other programs, documents in Documents, saves where you can find them), not
into a nested `drive_c` nobody looks in. Everything the compatibility layer
creates is **recorded**, so you can see what a program put where and remove
it.

## What was checked on this machine

| Fact | Finding |
|---|---|
| `umu-launcher` | 1.4.4 in `multilib` (enabled), not installed. Runs Proton outside Steam, inside the Steam Linux Runtime. |
| Its default Proton | **UMU-Proton**: Valve's stable Proton rebuilt for umu. Latest is `UMU-Proton-11.0-2e` (2026-11-18). umu downloads it and keeps it current by itself. |
| Valve's own builds | Valve's GitHub releases carry **no binaries** (latest tag `proton-11.0-3`, no assets). Valve's build only comes through Steam; this machine has `Proton 11.0` (11.0-2e) and `Proton - Experimental` under `~/.local/share/Steam/steamapps/common/`. |
| Proton-GE | `GE-Proton11-16` (2026-12-01), tarball + sha512 on GitHub. `PROTONPATH=GE-Proton` makes umu fetch the latest. |
| Wine | `wine` and `wine-staging` 11.23 in `extra` (593 MB installed), `winetricks` in `extra`. None installed. |
| Icons | `icoutils` (`wrestool`, `icotool`) in `extra`, not installed. |
| 32-bit graphics | `lib32-nvidia-utils` and `lib32-vulkan-icd-loader` are installed (Steam brought them). |
| File types | Nothing handles `.exe` or `.msi` today. |
| Disk | `/home` is btrfs, so reflink copies are nearly free. |
| Start | *Recently installed* reads `*.desktop` at the top level of `~/.local/share/applications` only (`StartMenu.qml:183`), so shortcuts must be written there, not in a subfolder. |

Not yet checked (each is an item in Phase 0): how a shared prefix behaves
with two programs at once under umu, which window class Proton windows
report to Hyprland, whether Proton's Wine creates menu entries, how a prefix
survives a switch between Proton and Wine, and whether the Steam Linux
Runtime container follows links that lead out of the prefix.

## As built

Everything in the phases below exists, with these differences:

- **Under Wine, windows float at their own size** through a Hyprland rule in
  `hypr/windows-like.lua` (class `*.exe`). Without it Omarchy's floating
  workspaces give every Wine window one fixed size, dialogs included. Proton
  windows are `steam_app_<n>`, which Omarchy already leaves alone as games.
- **Windows' own folders are hidden in Programs** (`Common Files`,
  `Internet Explorer`…) by a `.hidden` file Files reads.
- **The run prompt** is a zenity dialog; `run` typed in a terminal doesn't ask.
- **The Windows version** programs are told (`compatibility.windowsVersion`:
  `win11`, `win10`, `win81`, `win7`, or empty to leave what the layer sets)
  is set through `winecfg /v` when it differs from what was set last, and
  again after a layer change.
- **Wayland instead of XWayland** (`compatibility.wayland`) works where the
  layer is built with Wine's Wayland driver: the system's Wine 11.23 (it
  takes Wayland when `DISPLAY` is unset) and Proton-GE
  (`PROTON_ENABLE_WAYLAND=1`). UMU-Proton 11.0-2e and Steam's Proton 11.0
  ship no `winewayland.so`: there the switch does nothing, and
  `compat status --json` says so in `wayland: {supported, reason}`. The
  class of a window is the same either way, and Windows' DPI is still ours
  to set (Wine's Wayland driver doesn't scale by itself).
- **Per-program extras** on the shared Windows:
  `compatibility.programs.<id>: {env: {…}, gameId: "umu-…"}`. A numeric
  `gameId` also names the program's windows, and its entry follows.
- **Separate Windows environments**: `run --separate[=<name>] <installer>`
  makes a prefix of its own under `<data>/environments/<name>/windows`
  (its own registry, Program Files and AppData inside it; only the user's
  folders and Saves are the shared, linked ones), with the layer and version
  in use at that moment as its own (`environment.json` beside it;
  `compat environment set <name> layer|version`). Its programs' ids end in
  `@<name>`, which is how every command that takes an id finds them; their
  records are under `<state>/compat/environments/<name>/`, their desktop
  entries are `windows-like-app-<slug>--<name>.desktop` and run
  `run --environment <name>`. Environments run side by side under different
  layers. `compat environments`, `compat environment remove <name> --yes`.
- **Leftovers as a list to tick:** `compat leftovers <id> --json` and
  `compat leftovers <id> remove --groups …`. Registry keys are a group of
  their own (`registry`). Saves, the user's folders and what stands beside
  a program run in place are listed, never removable.
- **The first-run window:** a run not started from a terminal that has to
  set Windows up starts `windows-like-settings --setup-progress <file>`
  (`OWL_SETTINGS_APP`, else the one on `PATH`) and keeps
  `<state>/compat/setup-<pid>.json` current; without the app, umu's zenity
  progress as before.
- **A program's `gameId` brings umu's own fixes for that game**: with
  `umu-2620` the log shows *Using early stage global protonfix for Call of
  Duty (umu-2620)* and the variable that fix sets reaches the program.
- **`compat install` swaps wine and wine-staging itself.** The two conflict,
  and `omarchy pkg add` (pacman `--noconfirm`) answers *Remove wine?* with
  no and fails; for that one case the command is
  `sudo pacman -S --needed --noconfirm --ask 4 <package>`. Run both ways
  for real; the main end-to-end part passes under Wine Staging 11.23.
- **umu's own progress is switched off by unsetting `UMU_ZENITY`**, never
  by setting it to 0: umu 1.4.4 then downloads nothing and fails on the file
  it didn't fetch. Found when the setup window's *downloading* stage was
  run for real (UMU-Proton moved aside: downloading at 0.2 s, creating at
  9.6 s, done at 14.7 s, the window there throughout and closed by itself).
- **Files here is Folio, not Nautilus.** The package ships a Folio plugin
  (`app/folio/windows-like/`): a *Windows program* row in a marked file's
  details, a *Windows Program* entry in the right-click menu under the
  linked folders (Folio's menu entries depend on where a file is, not on
  the file), and This PC and Programs in the sidebar. The Nautilus
  extension stays for machines with Nautilus; it was never run inside one.
- **Batch files are associated too** (`application/x-bat`,
  `text/x-msdos-batch`): left to Wine's own entry they ran in `~/.wine`,
  past the runner.
- **Making or updating the Windows system under Wine runs unseen**, so
  Wine's own "being updated" dialog doesn't stand beside the setup window.
- **The DirectX Shader Compiler for programs that draw nothing**
  (`compat/dxc.py`, `compatibility.shaderCompiler`, on by default). DirectX 12
  programs that compile shaders as they run load `dxcompiler.dll` (and older
  builds of it `dxil.dll`, to sign) by name; neither Wine nor Proton ships
  them, and without them such a program opens an empty window. Before each
  launch the runner makes sure the latest release of
  microsoft/DirectXShaderCompiler is downloaded once into
  `<data>/dxc/{x64,x86,arm64}/` (`OWL_DXC_DIR`), checked against the sha256
  GitHub publishes for the asset (from the API, or from the release page
  when the API's 60 questions an hour are spent), each DLL checked to be a
  PE of its folder's architecture, and links the two into the prefix's
  `system32` (64-bit; 32-bit in a `#arch=win32` prefix) and `syswow64`.
  Not beside programs: Windows looks beside a program first, so one that
  ships its own keeps it, and a file of that name a program put in
  `system32` is left alone. The links are nobody's in the journal, follow
  the download when `compat shader-compiler update` replaces it, and go when
  the setting is off. A failed download is noted and the program runs
  without; the next try is an hour on. Run for real under GE-Proton 11-16,
  UMU-Proton 11.0-2e and Wine 11.23 with DXC v1.10.2611: `dxc.exe` alone in
  a folder starts (`+loaddll`: `C:\windows\system32\dxcompiler.dll`, native,
  for the 64-bit and the 32-bit build alike) and compiles a signed shader;
  `regsvr32 dxil.dll` loads `dxil.dll` by name from `system32` and
  `syswow64`; with the setting off `dxc.exe` exits 126 (*dxcompiler.dll
  failed to load*). DXC 1.10 itself validates and signs with its own
  validator and no longer loads `dxil.dll`; it is there for the programs
  that ship an older `dxcompiler.dll`.
- **Programs with a web view inside run without Chromium's sandbox**
  (`QTWEBENGINE_DISABLE_SANDBOX=1` for every program, a value of the user's
  winning). Under Proton GE 11-16 GOG Galaxy 2.1's Qt WebEngine renderer
  exited with code 43 the moment it started, three times, and Galaxy shut
  down; with the sandbox off its login page loads and signing in works. The
  sandbox wants Windows' restricted tokens and job objects, and under Wine
  it would isolate nothing anyway: every Windows program runs as you.
- **Direct3D through Vulkan under the Wine layers** (`compat/vulkan.py`,
  `compatibility.directxVulkan`): DXVK and VKD3D-Proton (v3.2 each) are
  downloaded once, checked against GitHub's sha256, and linked into
  system32 and syswow64 with `WINEDLLOVERRIDES=d3d8,…,d3d12core=n,b`.
  Wine's placeholders are kept aside (`.<dll>.windows-like-original`) and
  put back when it is turned off: without them Wine can't find its own
  DLLs (`import_dll … not found`, exit 53, found the hard way). Under
  Proton nothing is done; Proton removes a link before copying its own.
  Measured with `tests/data/d3dprobe.c` under Wine 11.23 on an RTX 5090:
  on, the real adapter, shader model 6.8, ray tracing tier 1.2, mesh
  shaders, as under GE-Proton; off, a "GeForce GTX 470" and no Direct3D 12
  device at feature level 12.
- **GOG games** (`compat/gog.py`): the `goggame-<id>.info` beside a game
  gives its GOG id, umu's database (the CSV GE-Proton's protonfixes carries,
  else umu's API, answers kept) its umu id, and it runs with
  `GAMEID=umu-<n> STORE=gog` (`compatibility.gameFixes`), so protonfixes
  applies `gamefixes-gog`; its windows are `steam_app_<n>` and its entry
  follows. Tools GOG lists (an editor) get no id. protonfixes runs only for
  the `waitforexitandrun` verb, which the shared prefix can't use while
  another program is open; the runner says so when a fix exists. Start
  Menu shortcuts that run `GalaxyClient.exe /command=runGame` are followed
  to the game's primary play task, for the entry and the run alike, which
  also merges them with the desktop copy.
- **An installer's own Uninstall entry**: a run that adds several is put down
  to the one that isn't a runtime (Visual C++, DirectX, .NET), then the one
  whose folder took the new files. GOG's Fallout 3 installer adds the game
  and two Visual C++ 2005 entries, and the game had been recorded as one of
  those (its uninstall with leftovers would have removed the game).
- **Light or dark** (`compatibility.theme`, "auto" by default): before each
  launch `AppsUseLightTheme` and `SystemUsesLightTheme` under
  `HKCU\\…\\Themes\\Personalize` follow GNOME's color-scheme, which
  Omarchy's theme sets.
- **Not built:** a letter per mounted drive (the layers already make them);
  per-program *layer* overrides on the shared Windows (a separate
  environment is the way to give a program its own layer).
- **Known limits:** Steam's own Proton loses console programs' output; with
  several programs open, registry changes are attributed when the last one
  closes. Opening files through the desktop's associations is in the automated
  run under the Wine layer only (with `XDG_DATA_HOME` elsewhere umu would
  fetch its runtime anew); under Proton it was run by hand (`gio open` of an
  `.exe`: the prompt, then first-time setup, then the program's window).

Tests: `python -I tests/test_compat_unit.py`, `app/bin/test`, and
`python -I tests/test_compat_e2e.py [--layers proton,wine,proton-ge]`, which
installs, runs, uninstalls and undoes real programs (7-Zip as exe and msi,
Notepad++ installer and portable, Inno Setup) in a throwaway prefix, and in
its second part (`--part more`) exercises `compat install`, winetricks, the
custom layer, a program on another mount, the desktop's file associations,
the Windows version, per-program variables, leftovers, separate
environments, Wayland, the setup window and the DirectX shader compiler.

## Phase 0 findings (2026-12-04)

Measured with UMU-Proton-11.0-2e (umu-launcher 1.4.4) and Wine 11.23, on
throwaway prefixes, with 7-Zip, Notepad++ and a batch file.

| Question | Answer |
|---|---|
| First run | Runtime (699 MB) and UMU-Proton (1.4 GB) download and a prefix (257 MB) is made in under half a minute on this connection. |
| Linked folders | **Work under both layers.** `Program Files`, `Program Files (x86)`, `ProgramData`, `AppData\Roaming`, `AppData\Local`, `Documents` and `Saved Games` as symlinks out of the prefix: installers wrote through them, and neither Proton's prefix upgrade nor Wine's put folders back. |
| One profile | umu already makes `users/<login>` a link to `users/steamuser`. Wine then runs as `<login>`, Proton as `steamuser`, on the same folders. |
| Two programs at once | The second launch needs `PROTON_VERB=run`; with it both run in one wineserver. |
| Stopping everything | `<proton>/files/bin/wineserver -k` with `WINEPREFIX` works from outside the container (`wineserver -k` for Wine). |
| Window class, Proton | `steam_app_<n>` where `GAMEID=umu-<n>` and n is a **number**; anything else gives `steam_app_0`, and `umu-default` gives `steam_app_default`. So each program gets its own numeric id (3900000000 + a stable hash) and its desktop entry `StartupWMClass=steam_app_<n>`. No taskbar change needed. |
| Window class, Wine | The exe's name (`notepad++.exe`). Desktop entries are rewritten when the layer changes. |
| Windows are X11 | Under both layers, through XWayland (`PROTON_ENABLE_WAYLAND=1` changed nothing here). |
| Scaling | Hyprland runs XWayland unscaled (`xwayland:force_zero_scaling`), so on a 2× display Windows programs come up half size. **The runner sets Windows' DPI** (`HKCU\Control Panel\Desktop\LogPixels` = 96 × the display's scale) before each launch; `compatibility.scale` is `"auto"` or a number. |
| Menu entries | Under Proton the menu builder leaves only empty folders (`~/.local/share/applications/wine/`); installers write `.lnk` files to the Start Menu folders. The runner disables the menu builder under both layers (`WINEDLLOVERRIDES=winemenubuilder.exe=d`) and writes its own entries. |
| Switching layers | Proton → Wine 11.23 → Proton on one prefix: each updated it and Notepad++ kept running under both. Snapshot first all the same. |
| Wine's first run | Stops on an *install Mono* dialog unless `wine-mono` and `wine-gecko` are installed; they are part of what *Install* brings for the Wine layers. |
| The container | Sees home, `/mnt`, `/run/media`, `/opt`; `/usr` is its own. Drive letters appear for mounts by themselves (`D:` was a USB drive). The working directory is kept. |
| Marks | `user.*` attributes can be set on files written through Wine. |

## The `compat` commands

What Settings, This PC and Files call; every `--json` form prints one JSON
value on stdout and nothing else.

| Command | Result |
|---|---|
| `run [--no-confirm] [--program <id>] <file> [args…]` | Runs a file in place. `.lnk` inside the prefix runs its target. |
| `run --tool <winecfg\|regedit\|control\|uninstaller\|taskmgr\|explorer\|winetricks\|cmd> [args…]` | A tool, in the prefix. |
| `compat status --json` | `{ready, layer, version, resolved: {kind, name, path}, missing: [package…], prefix: {path, exists, size, layer}, folders: {<key>: {path, size, exists}}, running: [{pid, exe}], handlesFiles}` |
| `compat layers --json` | `[{id, label, kind, available, reason}]` |
| `compat versions --json` | `[{name, layer, kind, path, size, source, installed, current}]`; `compat versions download <name>`, `compat versions remove <name>` |
| `compat install [--layer <id>]` | Installs the packages the layer needs (`omarchy pkg add`); meant for a terminal. |
| `compat programs --json` | `[{id, name, publisher, version, installDir, size, installed, entries: [desktop id…], canUninstall, files}]` |
| `compat files [<id>] --json` | `{groups: [{key, label, path, count, size, files: [{path, size}]}], registry: [key…]}` |
| `compat uninstall <id> [--leftovers]`, `compat undo <id>` | The program's uninstaller, then (asked for) what it left; or take the install back from its journal. |
| `compat origin <path> --json` | `{program, name, installed}` or `null`, from the mark on the file. |
| `compat info <file> --json` | `{name, publisher, version, description, arch, sha256}` from the PE header. |
| `compat sync` | Brings desktop entries and icons in line with the Start Menu shortcuts. |
| `compat snapshots --json`, `compat snapshot [label]`, `compat restore <id>` | Reflink copies of the prefix. |
| `compat folders move <key> <path>` | Moves a linked folder and relinks it. |
| `run --separate[=<name>] <installer> [args…]`, `run --environment <name> <file>\|--tool <tool>` | Installs into a Windows of its own (named after the installer when no name is given); runs in one. |
| `compat environments --json` | `[{name, path, size, layer, version, programs: [id…], running}]`; `compat environment set <name> layer <id>\|version <v>`, `compat environment remove <name> --yes` |
| `compat leftovers <id> --json` | `{groups: [{key, label, path, count, size, removable, files: [{path, size}]}]}`; `compat leftovers <id> remove --groups <key,…>` |
| `compat kill`, `compat reset --yes`, `compat associate on\|off` | Stop every Windows program; a new prefix; the file associations. |
| `compat shader-compiler --json` | `{enabled, version, folder, linked: [path…], error, windows: [{environment, linked}]}`; `compat shader-compiler on\|off\|update` downloads it (when not the latest) and links it into, or takes it out of, every Windows. `compat status --json` carries the first five as `shaderCompiler`. |

## Design

### 1. The runner: `omarchy-windows-like run`

One command that everything else goes through:

```
omarchy-windows-like run <file.exe|file.msi|file.lnk|file.bat> [args…]
omarchy-windows-like run --tool winecfg|regedit|control|uninstaller|taskmgr|explorer|winetricks [args…]
omarchy-windows-like compat status | install | versions | kill | sync | files [program]
```

It reads `compatibility.*` from the merged settings, builds the environment
and execs the layer:

| Setting | What runs |
|---|---|
| Proton (default) | `WINEPREFIX=<prefix> GAMEID=umu-default umu-run <file>`, `PROTONPATH` unset, so UMU-Proton latest |
| Proton-GE | the same with `PROTONPATH=GE-Proton` (latest) or `GE-Proton11-16` (pinned) |
| Proton from Steam | `PROTONPATH=~/.local/share/Steam/steamapps/common/Proton 11.0` (or Experimental), listed only when present |
| Wine | `WINEPREFIX=<prefix> wine <file>` (system `wine` or `wine-staging`) |
| Custom | a Proton folder (through umu) or a `wine` binary, by path |

By file type: `.msi` → `msiexec /i`; `.bat`/`.cmd` → `cmd /c`; `.lnk` →
`start /unix`; `.exe` directly.

Details that matter:

- **A second program while one runs.** Proton's default verb
  (`waitforexitandrun`) waits for the prefix's wineserver to exit, which
  with one shared prefix would block every launch after the first. The runner
  uses `PROTON_VERB=run` when the prefix is already in use (a lock file plus
  a check for a live wineserver), as Steam does for a second launch.
- **Files outside your home.** The Steam Linux Runtime container shows the
  program only part of the disk. An `.exe` on a USB drive or another mount
  needs its folder passed in (`STEAM_COMPAT_LIBRARY_PATHS` /
  `PRESSURE_VESSEL_FILESYSTEMS_RW`). The runner adds the file's mount point,
  and every folder section 2 links out to.
- **First run** downloads the runtime and Proton (several hundred MB). umu
  can show a zenity progress bar (`UMU_ZENITY=1`; zenity is already
  installed and is a dependency of umu). Phase 1 uses that; a themed window
  comes later.
- **Failures are shown**, not swallowed: a notification with the last lines
  of the log and *Open log*. Logs go to
  `~/.local/state/omarchy-windows-like/compat/`.
- **Language:** Python, standard library only (umu already requires Python).
  It has to parse `.lnk` files, registry files and PE headers, and diff file
  trees, which bash does badly. It lives in `bin/` beside the bash CLI, which
  hands `run` and `compat` to it. Unit tests run with `python -I`, like the
  existing ones.

### 2. Windows' folders are Omarchy's folders

Wine needs a prefix: a registry and a `C:\windows` with its DLLs. That part
is machinery, and stays out of sight in
`~/.local/share/omarchy-windows-like/windows/` (`compatibility.prefix`). It
is the only part that does. Everything a person would look for is a real
folder in your home, and the Windows path is a link to it:

| Windows path | Where it really is | Why there |
|---|---|---|
| `C:\Program Files`, `C:\Program Files (x86)` | `~/Programs/` and `~/Programs/x86/` | Installed programs, in the open, one folder each, as on Windows |
| `C:\users\<you>\Desktop`, `Documents`, `Downloads`, `Music`, `Pictures`, `Videos` | your XDG folders | The same folders This PC shows |
| `Documents\My Games`, `C:\users\<you>\Saved Games` | `~/Games/Saves/` | Saves in one findable place, not mixed into Documents |
| `AppData\Roaming` | `~/.local/share/windows/roaming/` | Program data, where Linux keeps program data |
| `AppData\Local`, `AppData\LocalLow` | `~/.local/share/windows/local/`, `…/locallow/` | The same |
| `C:\ProgramData` | `~/.local/share/windows/programdata/` | Machine-wide program data |
| `AppData\Local\Temp` | `~/.cache/windows/temp/` | Disposable, and outside backups |
| Start Menu, `C:\windows`, the registry | inside the prefix | Machinery; Start menu entries become desktop entries (section 6) |

The exact homes (`~/Programs` in particular) are question 2 below; they are
settings (`compatibility.folders.*`), not constants.

- **One profile for every layer.** Proton's user is `steamuser`, Wine's is
  your login name. Both names lead to the same linked folders, so a switch of
  layer changes nothing you can see.
- **Drives.** `C:` is the prefix, `Z:` is `/` as Wine does by default, so a
  program's *Open* dialog can also reach any real path directly. Later: a
  letter per mounted drive that This PC shows.
- **This PC** gains *Programs* among the folders, and the Windows system
  under *Devices and drives* as *Windows (C:)* for the few times you need the
  raw tree.

How the links are made matters: Wine follows symlinks at these paths, and
its own `winecfg` desktop integration works the same way. Two things to
prove in Phase 0: that an installer writing to a linked `Program Files` and
an updater replacing files there both behave, and that the Proton container
sees the targets. If links to `Program Files` prove fragile, the fallback is
the reverse: the real folder stays in the prefix and `~/Programs` links in.

### 3. A program's folder stays whole, and exes run in place

The mapping in section 2 is only of Windows' own top-level folders, which
are separate places on real Windows too. It never reaches inside a
program's folder:

- **Installed programs.** An installer that targets
  `C:\Program Files\Foo` puts everything in `~/Programs/Foo/`: the exe,
  its DLLs, its data, and whatever it later writes beside itself. The program
  only ever sees `C:\Program Files\Foo`.
- **An exe anywhere else** (a portable app unzipped in Downloads, a game
  folder copied from another disk) runs where it is, with its own folder as
  the working directory. It reads its neighbours and writes its saves right
  there. Nothing is copied or moved into the Windows system first.
- **Saves beside the exe** work, and better than on Windows: there,
  `Program Files` needs admin rights and Windows redirects such writes
  elsewhere; here the folder is yours.
- **The record still holds.** Those files are journaled and marked as that
  program's (section 4), wherever the folder is. A folder run in place is
  scanned for that run even though it isn't one of the linked folders.

Limits: a program that saves beside itself fails on a read-only location (a
mounted ISO, a write-protected drive), as it would on Windows; the runner
says so rather than leaving a silent failure. And an exe outside your home
needs its folder shown to Proton's container (section 1).

### 4. Knowing what Windows programs created

Once files land all over your home, the record of who put them there is what
keeps it clean. Three layers of it:

1. **A journal per run.** Before an installer (or any program not seen
   before) starts, the runner records the state of every linked folder and of
   the registry; when the last process exits it records it again and stores
   the difference in `~/.local/state/omarchy-windows-like/compat/installs/<id>.json`:
   files and folders added, files changed, registry keys added, the desktop
   entries and icons written for it, the installer's path and hash, the layer
   and version used, the date. Scanning is by name, size and mtime, and only
   of the linked folders, so it takes moments. XDG folders (Documents,
   Downloads…) are scanned one level deep plus anything newer than the start
   of the run, so a big Documents folder costs nothing.
2. **A mark on the files themselves.** Each file a run added gets an extended
   attribute, `user.windows-like.program=<id>` (btrfs keeps them, and so do
   copies and moves within the disk). So the question "what is this file?"
   can be answered from the file, in a terminal with `getfattr`, or from
   Files: a *Windows program* line in the right-click menu, through the
   Nautilus extension this package already ships.
3. **One index.** `compat files` lists everything recorded, by program or by
   folder, with sizes. Settings shows it per program (*Installed programs* →
   a program → *Files*: N files in `~/Programs/Foo`, M in
   `~/.local/share/windows/roaming/Foo`, saves in `~/Games/Saves/Foo`).

What the record is used for:

- **Uninstall that finishes the job.** The program's own uninstaller runs
  first; then Settings offers what it left behind (settings, caches, empty
  folders), listing saves and documents separately and unticked.
- **Undo an install**: remove exactly what the journal lists. Together with
  a reflink snapshot of the prefix taken before each install (the registry
  and `C:\windows`; `compatibility.snapshots` keeps the last few), an install
  can be taken back entirely.
- **Storage**: how much each Windows program uses, across every folder.

Limits, stated plainly: files a program creates *later* (a save made next
month) are caught by the journal of that later run and attributed to the
program that was running, which is exact with one program open and a best
guess (by folder name) with several. A file you save yourself into Documents
from a Windows program is marked as created through compatibility, but is
yours: it is never offered for removal.

### 5. The cost of one system

To decide on knowingly:

1. *Switching layers.* A prefix is upgraded in place by whichever layer opens
   it, and Wine prefixes do not downgrade safely. Proton also keeps its own
   version stamp and DXVK/VKD3D DLLs in `system32`. Going Proton 11 → GE 11
   is routine; Proton ↔ plain Wine, or to an older version, can break the
   prefix. Proposed: changing the layer requires that no Windows program is
   running, takes a snapshot of the prefix first, then lets the new layer
   update it; *Go back* restores the snapshot. With programs and data living
   outside the prefix (section 2), the prefix is small and a broken one loses
   little. How robust Proton ↔ Wine really is gets measured in Phase 0.
2. *Programs that conflict.* Two programs wanting different versions of a
   runtime, or one needing a registry tweak that breaks another, now share a
   system. Escape hatch (Phase 5): a per-program override of the layer, and
   *Install into its own separate Windows* for the rare program that needs
   it. The default stays shared.
3. *protonfixes are per game.* umu applies fixes keyed by `GAMEID`; with a
   shared prefix a fix that installs something lands in everyone's system.
   The default `umu-default` applies none. A per-program `GAMEID` is an
   opt-in in the per-program override.

### 6. Programs as apps: Start, taskbar, uninstall

- **File associations.** `setup` writes
  `~/.local/share/applications/windows-like-run.desktop` (absolute `Exec`,
  `NoDisplay=true`) and makes it the default for
  `application/vnd.microsoft.portable-executable`,
  `application/x-ms-dos-executable`, `application/x-msdownload`,
  `application/x-msi` and `application/x-ms-shortcut`. `uninstall`
  removes it. It is written by `setup` rather than shipped in the package
  because the runner lives in the plugin, whose path a launcher's `PATH`
  doesn't include. Controlled by `compatibility.handleFiles`.
- **Start menu shortcuts.** Proton is believed to disable Wine's own menu
  builder (to confirm in Phase 0), and its entries would point at one layer
  anyway. So after every run the runner scans the prefix's two Start Menu
  folders and the Desktop for `.lnk` files, and for each new one writes
  `~/.local/share/applications/windows-like-app-<slug>.desktop`:
  `Exec=… run --lnk <path>`, the name from the shortcut, the icon pulled
  from the target `.exe` (`wrestool` + `icotool` into
  `~/.local/share/icons/hicolor/`), and `StartupWMClass`. Shortcuts
  that vanish (uninstalled) lose their entry. Uninstallers, readmes and
  website links are skipped. Because the entries are ordinary desktop files at
  the top level, Start's *All apps*, search, *Recently installed* and pinning
  work without changes. These entries and icons go in the journal too.
- **Taskbar identity.** The taskbar pairs windows with desktop entries by
  class (`TaskbarModel.js`, `claimingEntryId`). Proton windows may all
  report `steam_app_<id>` rather than the program's name, which would put
  every Windows program on one button. Phase 0 finds out what Hyprland sees
  under each layer (XWayland and Wine's Wayland driver); the fix is either a
  per-program `SteamGameId`, or matching by the process's `.exe` in
  `TaskbarModel.js`, which already falls back to the process for
  windows with no class.
- **Installed programs.** A list in Settings from the registry's Uninstall
  keys joined with the journals (name, publisher, version, size across all
  folders), each with *Files* and *Uninstall*.

### 7. Settings > Compatibility

A third category in `Main.qml` beside Display and Package, with its own
`CompatibilityPage.qml` and a `Compat` C++ object (like `Monitors`
and `Drives`) that runs `omarchy-windows-like compat …` and reports
state. Choices are saved through the existing `Backend`.

| Card | What it does |
|---|---|
| **Status** | Whether running Windows programs is ready. If `umu-launcher` (or `wine`) is missing: *Install*, which runs `omarchy pkg add` in a terminal so the password prompt is the usual one. |
| **Compatibility layer** | Proton (latest stable) · Proton-GE · Proton from Steam · Wine · Wine Staging · Custom… |
| **Version** | *Latest, kept up to date* or a pinned version; installed versions with their size, *Download* and *Remove*; *Check for updates*. |
| **Open Windows programs from Files** | The file associations, on or off. |
| **Folders** | Where programs, program data and saves go (the table in section 2), each with *Open* and *Change…* (which moves what's there). |
| **Installed programs** | Each with its size, *Files* (what it created, by folder) and *Uninstall*. |
| **Windows system** | The prefix: its size, *Open in Files*, *Go back to a snapshot*, *Reset Windows* (asks; programs and your files are outside it and stay). |
| **Tools** | Run a program…, Wine configuration, Control Panel, Registry Editor, Task Manager, Winetricks, *Close all Windows programs*. |
| **Advanced** | Windows version reported, Wayland or XWayland, environment variables, verbose logging, *Open logs*. |

New defaults in `config/defaults.json`:

```json
"compatibility": {
  "enabled": true,
  "layer": "proton",
  "version": "latest",
  "customPath": "",
  "prefix": "",
  "folders": {
    "programs": "~/Programs",
    "data": "~/.local/share/windows",
    "saves": "~/Games/Saves",
    "temp": "~/.cache/windows/temp"
  },
  "handleFiles": true,
  "shortcuts": true,
  "track": true,
  "snapshots": 3,
  "confirm": true,
  "scale": "auto",
  "wayland": false,
  "log": false,
  "env": {}
}
```

`resetToDefaults` resets the switches, but never the layer's files, the
folders or the prefix.

### 8. Asking before running something new

Double-clicking a download now runs Windows code with access to your home
folder, all the more so with its folders linked to yours. Windows answers
this with SmartScreen. Proposed: the first time a given file is run from
outside `~/Programs`, a prompt names the file, its publisher and version
from the PE header, and where it came from: *Run*, *Cancel*, *Don't ask for
this file again* (remembered by hash). `compatibility.confirm` turns it off.

This is a prompt, not a sandbox. Real isolation (no `Z:`, a restricted home)
runs against the goal of one shared filesystem and is not planned.

## Phases

**Phase 0: measure (no product code).** Install `umu-launcher`, make a
throwaway prefix, and answer the unknowns with a few real installers (7-Zip,
Notepad++, an MSI, something .NET, a launcher that updates itself, one game):

1. Two programs at once in one prefix under umu (`PROTON_VERB=run`).
2. Window class and title as Hyprland reports them, per layer, XWayland and Wayland.
3. Whether Proton writes menu entries or `.lnk` files only.
4. Proton → GE → Wine → Proton on one prefix: what breaks.
5. **Linked folders:** `Program Files`, `AppData`, `ProgramData` and the user
   folders as links out of the prefix, under Wine and inside the Proton
   container: install, self-update, uninstall. Whether prefix updates put the
   links back as folders.
6. What the container hides (USB drives, `/mnt`, link targets).
7. The `steamuser` profile and the login name as one profile.
8. Before/after scan time on the real folders, and that `user.*` attributes
   can be set on files written through Wine.
9. **In place:** a portable program run from Downloads, from another disk and
   from a USB drive, reading files beside it and saving there, under Wine and
   inside the Proton container; the same for a program installed to
   `~/Programs` that saves into its own folder.
10. First-run download size and time; whether `UMU_ZENITY` is enough.

Outcome: this document updated with findings, and the design adjusted.

**Phase 1: run things.** The Python runner, `run` and `compat status` in
the CLI, prefix creation with the linked folders, the lock and second-launch
handling, logs and failure notifications, the desktop entry and MIME
defaults in `setup`/`uninstall`, the `compatibility` defaults. Proton
(latest) only. *Done when:* double-clicking an installer in Files installs it
into `~/Programs` and the installed program starts with `run`.

**Phase 2: the record.** Journals, the marks on files, `compat files`,
snapshots of the prefix before installs. *Done when:* after an install,
`compat files <program>` lists every file and registry key it added, and
undoing the install leaves the folders as they were.

**Phase 3: Settings > Compatibility.** The page, the `Compat` object, the
layer and version choices (GE, Steam's Proton, Wine, custom), installing
what's missing, folders, tools, snapshot before a layer change. *Done when:*
every layer in the table can be chosen and runs the same installed program.

**Phase 4: programs as apps.** Shortcut sync, icons, taskbar identity,
Installed programs with Files and Uninstall, *Programs* and *Windows (C:)* in
This PC, the *Windows program* line in Files. *Done when:* an installed
program appears in Start with its icon, pins to the taskbar as its own
button, and uninstalling it offers its leftovers.

**Phase 5: polish.** The run prompt, per-program overrides and separate
environments, drive letters for mounted drives, a themed first-run window,
README and `app/README.md`, translations (`i18n/en.json`).

## Testing

- **Python unit tests** (`tests/test_compat_*.py`, no Wine needed):
  environment built for each layer, link layout of a new prefix, tree diff
  and journal against fake folders, attributes set and read, `.lnk` parsing
  against sample files, desktop entry text, shortcut sync against a fake
  prefix, Uninstall-key parsing against a sample `system.reg`, lock handling.
- **App tests** (`app/tests`): the `Compat` object against a fake
  `compat` command, as `Backend` is tested against a fake apply.
- **Node tests**: any change to `TaskbarModel.js` matching.
- **End to end**, opt-in because it downloads Proton
  (`tests/test_compat_e2e.py`): a tiny `.exe` that writes files to Program
  Files, AppData and Documents and creates a shortcut, run in a temporary
  prefix and temporary folders under each installed layer; the journal must
  list exactly those files.

## Not in scope

- Kernel-level anti-cheat, drivers, and anything else no Wine runs.
- Store packages (`.msix`, `.appx`).
- Importing existing Steam, Lutris or Bottles prefixes.
- Replacing Steam for Steam games: those stay in Steam.

## Open questions

1. **"Latest stable Proton" = UMU-Proton?** Valve publishes no binaries
   outside Steam, so the default would be UMU-Proton (Valve's stable, rebuilt
   by Open Wine Components, currently one point release behind Valve's tag),
   with Steam's own copy offered when Steam has it. Is that the right
   reading, or should Steam's copy be preferred when present?
2. **Which folders?** Is `~/Programs` the right home for installed programs
   (alternatives: `~/Applications`, `~/.local/opt`, hidden), and should
   program data go under `~/.local/share/windows/` as proposed, or be
   visible? Should saves be pulled out to `~/Games/Saves`, or stay in
   Documents where Windows puts them?
3. **How far should "incorporated" go?** The plan maps Windows' folders onto
   Omarchy's. It does not try to place each program's files by kind (its
   config into `~/.config/<program>`, and so on): Windows programs decide
   their own paths, and remapping per program is fragile. Is folder-level
   mapping what you had in mind?
4. **Layer switching on one prefix.** Accept snapshot-and-update (proposed),
   or keep one prefix per layer family (Proton / Wine)? With programs and
   data outside the prefix, the second costs less than it sounds, but
   installs that wrote to the registry would need repeating.
5. **Marks on files:** are extended attributes on your files welcome, or
   should the record live only in the journals?
6. **Python for the runner**, alongside the bash CLI? The alternative is
   C++ in the settings binary, which would make running an `.exe` depend
   on the package being installed.
7. **The run prompt:** on by default?
8. **Apps or games first?** Proton is tuned for games (the container,
   `steamuser`, no menu entries). If ordinary applications are the main
   use, plain Wine may be the better default for them and Proton for games.
   The request says Proton by default; Phase 0 will show how well installers
   and desktop apps fare under it.
9. **Installing dependencies:** is a terminal running `omarchy pkg add`
   acceptable for the first-time install, or should it be a polkit prompt
   from the app?
