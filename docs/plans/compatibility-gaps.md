# Compatibility gaps: Wine and Proton

Review of the Windows-program runner (`compat/`, its file associations and its
tests) at `c6af6da`, 2026-12-06. The runner was in Python then; the file
and line references below are to that code (`git show c6af6da:compat/runner.py`).
It is in Rust now, with the same module and function names under `compat/src/`. It starts from a three-item list by Qwen4,
checks each item, and adds what that list missed. **All of it is built**, but
games haven't been tried yet ("What to test with"). The sections below describe
the code as it was before; "How it was done" says where the result differs.

## What it is for

1. **Play current Windows-only games**, single-player ones above all.
2. **Run decomps and recomps where they are.** They are unpacked anywhere, read
   ROMs and assets from anywhere, and may look for the original game in the
   registry, `C:\Program Files` or AppData.

So **the shared Windows stays the default**. A separate one is chosen per game,
never made automatically (gap 13).

Evidence is marked **tested** (reproduced in a throwaway prefix, or seen on the
live machine) or **from the code** (read, not run). File-type and batch tests
used the system's Wine 11.23 with no display, not Proton.

## Verdict on the original list

| Item | Verdict |
|---|---|
| 1. Layer version drift | **Real, and worse than described.** The existing guard can't catch it, because the record it reads is wrong. Refusing should be the last resort: a running prefix can keep using its own build. |
| 2. PowerShell is a dead end | **Half confirmed.** Wine's stub exits 0 and does nothing. Refusing `.ps1` is right for now, but "dead end" is too strong: winetricks has `powershell_core` and `powershell` verbs, which weren't tried. |
| 3. Silent fall-through | **Real, but the cause is broader.** `.com`, `.scr` and files with no extension are handled too, and `.vbs` runs. The message exists but is thrown away, and other failures are silent as well. |

The list is not complete. Most of the gaps below are new or widen item 3; 11 to
16 come from the two goals above.

## Order of work

Gaps keep their numbers; this is the order to do them in.

| Step | # | Gap | Size |
|---|---|---|---|
| **A. Launches work, and say so when they don't** | 1 | The layer's version drifts under a running prefix | M |
| | 2 | A removed or mis-matched Proton version | S |
| | 3 | Failures that nobody sees | S |
| **B. Decomps, recomps and their tools** | 10a | Linux paths as arguments | S |
| | 7 | Console programs opened from Files are invisible | M |
| | 8 | Batch files with spaces in path and argument fail | S |
| | 11 | Folders Proton can't see | S |
| | 5 | PowerShell | S |
| | 17 | Folders opened by programs open in Files | M |
| **C. Games** | 12 | Steam games should go to Steam | M |
| | 13 | A Windows of its own, by choice | M |
| | 14 | Fixes for stores other than GOG | M |
| | 15 | Anti-cheat | M |
| | 16 | Settings per game | M |
| **D. The rest** | 4 | Unsupported file types don't explain themselves | M |
| | 6 | Some Windows files bypass the runner | M |
| | 9 | Valid shortcuts refused or crashing | S |
| | 10b | Windows programs can't be used to open files or links | L |

## Reliability, decomps and file types

### 1. The layer's version drifts under a running prefix

**Tested.** On the live machine:

- The prefix's wineserver is GE-Proton11-16, kept alive since 4 December by GOG Galaxy.
- umu put GE-Proton11-17 on disk on 6 December at 08:49.
- `windows-like.json` says the prefix last used 11-17, which is not what is running.

Starting 11-17's Wine against an 11-16 wineserver in a throwaway prefix gives
`wine client error:0: version mismatch 975/938`, exit 1.

Why the guard in `_prepare` (`compat/runner.py:437`) misses it:

1. With `latest`, `layers.resolve` (`layers.py:200`) reports the newest build on
   disk but hands umu only `GE-Proton`, or nothing. umu then asks GitHub and may
   download and run a different build.
2. After the run, failed or not, `runner.py:580` resolves again and writes the
   newest build into the marker. The next run compares new with new and goes on.
3. Once the prefix is quiet, the marker already matches, so the snapshot, the
   update pass and the entry sync that go with a layer change are skipped too.

Related, from the code:

- A separate environment is documented to keep its version, but
  `create_environment` (`runner.py:851`) stores the word `latest`, so it drifts.
- Steam updates "Proton 11.0" in place. The name stays the same, so the change
  isn't noticed. Custom Proton folders have the same problem.
- Offline with no UMU-Proton on disk, the default layer makes umu take any
  Proton it finds, GE included (**tested** against umu 1.4.4's own functions).

**Do:**

- Always resolve `latest` to a folder and pass that path as `PROTONPATH`.
  Only the runner decides when to update, and only while the prefix is quiet.
  `versions.download` already fetches and checks builds.
- Add `prefix.live_build(cfg)`: find this prefix's wineserver in `/proc` and work
  out its build from its path. Trust it over the marker.
- With a live wineserver:

  | Situation | Action |
  |---|---|
  | `latest`, and the running build is still on disk | Run under the running build; update later |
  | Nothing is using the wineserver | Stop it, then run under the chosen build |
  | Another layer or version was chosen, or the running build is gone | Refuse, naming the programs to close |

- Write the marker from the build that actually ran, and include the contents of
  Proton's `version` file.
- Store a concrete version when an environment is made.

**Two traps when deciding that nothing is using the wineserver:**

- `prefix.processes` (`prefix.py:281`) hides everything under `C:\windows\`. That
  includes `msiexec`, `regedit` and `notepad`, so an install under way would look
  idle and be killed. Use a list of known background services instead.
- `active/` records can't say what is open. WinSCP's is still there with no
  WinSCP process: its runner is waiting for the whole prefix to go quiet. A
  message built from those records would name the wrong program. A *recent*
  record still has to count as in use, since its program may not have started.

**Tests:** `test_proton_latest_leaves_the_choice_to_umu` and
`test_ge_latest_and_pinned` assert today's behaviour and have to change. Add a
case for each row of the table, one for `msiexec` counting as in use, and one
for a failed run leaving the marker alone.

### 2. A removed or mis-matched Proton version

**From the code.**

- `versions.remove` (`versions.py:172`) protects only the build the shared
  settings resolve to. Right now that is 11-17, so Settings would delete 11-16
  while GOG Galaxy is running on it. It doesn't look at separate environments.
- Versions are matched by prefix (`layers.py:207`, `versions.py:80`). Asking for
  `GE-Proton11-1` picks `GE-Proton11-17-x86_64`, and 11-1 is hidden from the
  downloads as if it were installed.

**Do:** refuse to remove a build that any environment pins or any live
wineserver uses. Match the exact name, or the name plus an architecture suffix.

### 3. Failures that nobody sees

**From the code**, except where marked.

- The failure notification needs the run to have ended within 20 seconds
  (`runner.py:593`). That clock starts before the prefix is prepared and stops
  after `settle`, which can wait 45 seconds. A failure after a Proton download is
  therefore never shown.
- Windows programs' standard output isn't logged (`runner.py:250`). `start`
  writes "no application associated with the specified file" there (**tested**),
  so from Files the one useful line is lost.
- `cli.main` (`cli.py:639`) notifies for `Refused` only. A full disk during the
  automatic snapshot is an `OSError`: from Files, nothing appears.
- Other exceptions end in a traceback, also unseen from Files.

**Do:** time the program itself, not the preparation and the wait. Log standard
output when there is no terminal. For `run` without a terminal, notify on every
error. Recognise `version mismatch` in the log and say it in plain words.

### 4. Unsupported file types don't explain themselves

**Tested:** `start /wait /unix` exits 1 for `.ps1 .js .wsf .msix .jar .dll .sys
.hta .msc` and unknown types in a new prefix. `.vbs` is accepted (exit 0).
Before that, the user is asked "Run this Windows program?" for a file that
can't run. `.dll`, `.sys` and `.cpl` reach the runner by double-click, because
they share the MIME type of `.exe`.

**Do:** one table in `runner.plan`, checked before the prompt and before the
prefix is touched:

| Type | Action |
|---|---|
| `.msp` | `msiexec /p` |
| `.reg` | `regedit`, after the usual prompt |
| `.vbs .vbe .js .jse .wsf` | `wscript`, or `cscript` in a terminal; check each one first |
| `.cpl` | `control` |
| `.url` | Open http and https links in the Linux browser; refuse other schemes |
| `.ps1 .psm1` | Refuse (gap 5) |
| `.msix .msixbundle .appx .appxbundle .appinstaller` | Refuse: Store packages; look for an .exe or .msi |
| `.dll .sys .ocx` | Refuse: part of a program, not one to run |
| `.inf .msu .msc .application .appref-ms .hta` | Refuse, with the reason |
| `.jar` | Refuse: run it with Linux Java |
| Anything else | Ask Windows' registry for a handler; refuse by name when there is none |

Also read the program's header: `pe.py` already knows the architecture, but it
is never used to refuse an ARM64 program, or a 16-bit or DOS one, on x86-64.

### 5. PowerShell

**Tested:** Wine's `powershell.exe` returns 0 for `-Command 'exit 5'` and for
`-File`, and runs nothing. An installer that calls it believes it worked.

**Not checked:** the report that PowerShell 7 exits silently. The winetricks
`powershell` verb adds a wrapper and a profile on top of PowerShell 7.4, so a
standalone test doesn't settle it.

**Do:**

- Refuse `.ps1` in `run` and through shortcuts, and say why.
- Leave the association alone. Files opens `.ps1` in the editor, as Windows does.
- Add it to "What it can't do" in the README.
- Try winetricks `powershell` properly, in a throwaway environment, with a real
  decomp's setup script. If it works, the refusal can point to it. Don't build
  it in. Many such scripts also run under Linux's own `pwsh`.

### 6. Some Windows files bypass the runner

**Tested.** `associate.TYPES` (`associate.py:9`) covers seven MIME types. With the
`wine` package installed, `.url` opens with `wine.desktop`, in `~/.wine`. Any
direct `wine` run also lets Wine's menu builder claim `.reg .vbs .chm .hlp .msp`
and `.crt`. Those files then open in another Windows, without the prompt.

This happened here: a manual PowerShell test on 6 December left six
`wine-extension-*.desktop` files pointing at a deleted prefix in `/tmp`. They
have been removed, but the next direct `wine` run can make new ones.

**Do:** claim `.url`, `.reg`, `.vbs`, `.msp`, `.chm` and `.hlp` once gap 4 handles
them. Leave `.crt` and `.js` to Linux. Have `compat status` report
`wine-extension-*` entries, and remove them only when asked.

### 7. Console programs opened from Files are invisible

**Tested** with no input: a batch file using `set /p` and `pause` reads nothing
and ends. From Files (`Terminal=false`), its questions and output go nowhere.

**Do:** read the PE subsystem in `pe.info` (3 is console). With no terminal, open
console programs and batch files in the user's terminal and keep it open at the
end. Use `wineconsole` under *Proton from Steam*, whose output doesn't reach a
terminal. Don't do this for runs started by Settings or an uninstaller.

### 8. Batch files with spaces in path and argument fail

**Tested:** `cmd /c "…\sp ace\t.bat" "one two"` fails with "Can't recognize…",
because `cmd` strips the outer quotes. A space in only one of the two works.

**Do:** use `cmd /c call <path> <args>` (`runner.py:132`), which passed the same
test. Check it under Proton, and with `&`, `%` and `^` in names.

### 9. Valid shortcuts refused or crashing

- **Tested:** a truncated `.lnk` raises `struct.error`, which `plan` doesn't
  catch (`runner.py:111`): a traceback, and nothing shown from Files.
- **Tested:** `%ProgramFiles%\…` targets aren't expanded, so `to_unix` finds
  nothing and the shortcut is refused as "not there".
- From the code: a shortcut to a folder is refused the same way.
- From the code: only `.exe` targets get a Start entry (`shortcuts.py:54`), so a
  program started by a `.bat` has none.

**Do:** raise `NotAShortcut` for any parse error, expand the common variables,
open folders in Files, and allow `.bat` and `.cmd` targets in Start.

### 10. Windows programs can't be used to open files or links

**From the code.** Start's entries have no `%f` and no `MimeType`
(`shortcuts.py:104`), so an installed Windows editor never appears under *Open
with*. Links such as a launcher's sign-in callback don't reach the program.
Linux paths given as arguments are passed on as they are, and many Windows
programs read a leading `/` as a switch.

**10a, do early:** turn arguments that are existing absolute Linux paths into
Windows paths, so `tool.exe /home/you/baserom.z64` works. Leave everything else
as typed: `/S` and `/qn` are switches. Have a way to turn it off.

**10b, do last:** offer *Open with* from the program's registered types, never as
the default. Then link schemes, one program at a time and only when asked.

### 11. Folders Proton can't see

**From the code.** Proton's container shows the home, `/mnt`, `/media`,
`/run/media`, `/opt` and `/tmp`. The runner adds where the program and the
Windows folders are (`layers.py:258`), but nothing else. A recomp in the home
can't open a ROM in `/srv/roms`, and only sees that it isn't there.

**Do:** add `compatibility.showFolders`, a list of extra folders, with a place for
it in Settings. Also show the folders of path arguments (10a).

### 17. Folders opened by programs open in Files

**Tested:** *Open folder* and *Show in folder* in a Windows program start Wine's
own file window. A registry setting doesn't change that, and replacing
`explorer.exe` is risky: the same program holds every session's desktop.

**Done** by watching instead (`compat/folders.py`): the runner sees
`explorer.exe` being opened, stops the one that was asked for a folder, and shows
the real folder in Files.

## Games

This PC is mostly ready: an RTX 5090 with current 64-bit and 32-bit drivers,
`/dev/ntsync`, and a high `vm.max_map_count`. Variable refresh rate and tearing
are off in Hyprland; MangoHud and gamescope aren't installed.

### 12. Steam games should go to Steam

**From the code:** an `.exe` in a Steam library is run like any other, without
Steam's DRM, fixes, controller support, shader downloads or the game's prefix.

**Do:** when a program is in `steamapps/common/<folder>`, find its app id in the
`appmanifest_*.acf` beside it and start it through Steam. Only for the game
itself: mod tools there, and decomps or recomps unpacked there, still run in
place. Ask once when it isn't clear, and have an option to run it here anyway.

### 13. A Windows of its own, by choice

A separate environment is not a sandbox: it sees the same disk, and the same
Documents and saves. But its registry, Program Files and AppData are its own,
so a recomp there can't find a game installed in the shared Windows, and
settings kept in AppData start again.

In the shared Windows, a game misses Proton's fixes while another program is
open, and everything open at once has to use one Proton build.

**Do:**

- Decomps, recomps and anything run from its own folder: always the shared
  Windows.
- Installed games and launchers: the shared Windows, with *Give this game its
  own Windows* in Settings. Say what doesn't come along before doing it, and
  leave the shared copy as it was.
- A launcher and the games it starts stay together.
- Where a fix is being missed (`runner.py:555`), the notification can offer this.

### 14. Fixes for stores other than GOG

**From the code.** `gog.py` finds umu ids for GOG only. GE-Proton11-17 also has
fixes for Epic (29), Ubisoft (8), Battle.net (2) and EA (1). A game started by a
launcher runs inside the launcher's process and gets the launcher's id.

**Do:** look up Epic first, from the launcher's own manifests in
`ProgramData\Epic`, with the umu database that Proton carries. Start games
directly where the store allows it, as is done for Galaxy. Add others when
there is a game that needs one.

### 15. Anti-cheat

**From the code:** nothing here sets `PROTON_EAC_RUNTIME` or
`PROTON_BATTLEYE_RUNTIME`, which Lutris passes to umu. Steam's copies of those
runtimes aren't installed on this PC.

**Do:**

- Use Steam's runtimes when they are installed, and say how to get them when a
  game has Easy Anti-Cheat or BattlEye beside it. Check first what GE-Proton 11
  still needs.
- Say so before installing a game that is known to refuse Linux.
- Never work around an anti-cheat: it can get the account banned. Games that
  refuse Linux, such as Battlefield 6, need real Windows.

### 16. Settings per game

**From the code.** `wayland` is for everything or nothing, and other choices mean
writing variables into `compatibility.programs.<id>.env` by hand.

**Do:** on a program's page in Settings, add HDR, Wayland, DLSS upgrade and a
performance overlay. HDR needs a build with the Wayland driver, such as
Proton-GE. A Proton version per game needs its own Windows (gap 13). Offer
variable refresh rate and tearing as display settings, off unless chosen.

## How it was done

Where the result differs from the plan above:

- **5:** PowerShell 7 was tried, alone and with winetricks' wrapper. It starts
  and can complain about its arguments, but runs no script. Refused.
- **7:** a console window of Wine's, not a terminal. Under Proton a program can't
  read a terminal's input, whichever way it is started. `run --console` opens
  the window from a terminal too.
- **4:** `.vbe`, `.jse` and `.wsf` are refused; `.wsf` was tried and doesn't run.
- **12:** which `.exe` is the game can't be told from Steam's manifests, so it is
  asked once per file and remembered.
- **13:** a copy of the shared Windows that keeps the same Program Files, AppData
  and saves, so a recomp still finds the original game. What is installed
  afterwards isn't in its registry, and its runs aren't recorded.
- **14:** Epic only. A game its launcher starts still runs as the launcher's.
- **15:** the list of games that refuse Linux is short and built in.
- **17:** one Windows call for *Show in folder* fails inside Proton. Programs that
  use it usually fall back to opening the folder.

Not tried with the real thing: Steam hand-off, Epic ids, the anti-cheat
runtimes, HDR, DLSS, the overlay, variable refresh rate and tearing.

## Limits to document, not fix

In the README: anti-cheat that refuses Linux, drivers, Store packages,
PowerShell, DOS and most 16-bit programs, and Windows updates.

## Not covered by this review

Video codecs, controllers, audio, and how particular games behave. The test
games below are the way to find out.

## What to test with

The actual titles are still to be chosen.

- A recomp in its own folder, with its ROM on another drive.
- A recomp or mod that finds the original game through the registry.
- A decomp's Windows build tools: console, batch file, paths as arguments.
- A current DirectX 12 game, with DLSS.
- A game that starts through a store's launcher.
- An online game whose anti-cheat allows Linux.
- A game with a controller and HDR.

## Done when

- A new Proton release while a Windows program is open doesn't stop the next
  program from starting.
- Every failed or refused run from Files shows a reason.
- A decomp or recomp runs from any folder and opens files from any drive, and
  nothing moves it to a separate Windows by itself.
- A Steam game opened from Files starts through Steam.
- Each test above passes, or its limit is written down.
- No Windows file type the runner claims opens outside its own Windows.
- `python -I tests/test_compat_unit.py` passes with the
  new cases. The end-to-end run covers drift with two Proton builds in a
  throwaway prefix. That harness closes every `steam_app_*` window when it ends,
  so close your own Windows programs first.
