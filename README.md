# omarchy-windows-like

**A Windows workspace layout for [Omarchy](https://omarchy.org), on Super + L.**
Omarchy's Super + L cycles a workspace through tiling, floating and
scrolling; this adds a fourth, **Windows**: a Windows 11 taskbar and Start
menu in place of Omarchy's bar and dock, and windows that float and are
focused with a click. Press Super + L again and the workspace is Omarchy's,
bar and all, in about a tenth of a second.

Around it, quality-of-life features from Windows: window previews, snap
layouts and snap assist, tabs, resizing from any side, a Task Manager, and
`.exe` files that run when you double-click them. One plugin, and it follows
your Omarchy theme.

![The Windows 11 style taskbar and Start menu on Omarchy](docs/screenshots/start-menu.webp)

```sh
omarchy plugin add https://github.com/NeilGraham/omarchy-windows-like --enable
```

then **Finish setup** on the notification that follows. Requires Omarchy 4.
`omarchy-windows-like uninstall` puts Omarchy's own bar and dock back. More
under [Install](#install).

## A quick look

| | |
|---|---|
| **Window previews.** Rest on a taskbar button to see its windows; click one to bring it forward, or close it from there. | **Snap layouts.** Super + Z, or drag a window toward the top of the screen, and drop it on a zone. |
| ![Previews of an app's windows above its taskbar button](docs/screenshots/window-previews.webp) | ![The snap layout picker](docs/screenshots/snap-layouts.webp) |
| **Snap by dragging.** Drag a window to an edge or a corner and it shows where it will land. | **Snap assist.** Then choose what fills the space that is left. |
| ![A window dragged to the left edge, with the half it will take highlighted](docs/screenshots/snap-drag.webp) | ![Snap assist offering the other windows for the free half](docs/screenshots/snap-assist.webp) |
| **Workspaces as desktops.** Next to Start, each a small picture of its screen: click to go there, drag a window onto another, rename them. | **The classic layout.** Prefer Start in the corner? One setting. |
| ![Workspaces shown as cards above the taskbar](docs/screenshots/desktops.webp) | ![The classic taskbar, with Start on the left](docs/screenshots/classic-taskbar.webp) |

**Task Manager** on Ctrl + Shift + Esc, with processes, performance, startup
apps, users, details and services:

![Task Manager listing the open apps](docs/screenshots/task-manager.webp)

## What you get

**The Windows workspace layout.** Super + L goes Windows → tiling →
floating → scrolling → Windows on the focused workspace (Super + Alt + L goes
back). Windows is the default for workspaces without a layout of their own
(*Default workspace layout* in Settings, `general.defaultLayout`: windows,
dwindle, floating or scrolling).

- On a Windows workspace: the taskbar and Start, Omarchy's dock out of the
  way, windows focused by a click (and scrolled under the pointer, focused or
  not), Super alone opens Start, Super + Alt + Space opens All apps.
- On tiling, floating and scrolling: Omarchy's own bar, dock and keys, as
  Omarchy has them. Snapping, tabs, side resizing and the rest still work
  wherever windows float.
- The bar follows the focused workspace: moving between a Windows workspace
  and an Omarchy one swaps the taskbar and Omarchy's bar. Changes made to
  either bar are kept for next time.
- Floating windows come back where they were when a workspace goes back to
  floating after tiling.
- Under the hood a Windows workspace is floating to Omarchy, so its bar's
  layout button and dock menu, which know Omarchy's three, show it as
  floating.

**A Windows 11 taskbar and Start menu** (or a classic Windows 10 layout).
Omarchy's bar moves to the bottom (or stays at the top), grows to taskbar
height, and is laid out like Windows 11: weather, the world clock and Omarchy's indicators
(passwordless sudo, screen recording, night light…) on the left, where
Windows keeps its weather; the Omarchy mark, your workspaces and your apps in
the middle (classic: all on the left, as on Windows 10); the tray on the right
with a two-line clock last, whose calendar opens above it. Which widgets go on
the left is `taskbar.leftWidgets` in settings.json; Omarchy's own workspace
numbers can come back there with *Show Omarchy's workspace row* in Settings.

- App buttons show pinned and running apps, with Windows 11's line under a
  running app and a longer accent line under the focused one. Click to open,
  bring forward, minimize, or step through an app's windows; right-click to
  pin, open another window, or close. Rest the pointer on a running app for
  a preview of each of its windows, as on Windows 11: click one to bring it
  forward, middle-click or × to close it. A window with tabs is one window,
  on the taskbar, in its previews, in snap assist and on the workspaces.
- **Workspaces**, right of the Omarchy mark: Omarchy's workspaces are what
  Windows calls virtual desktops, and this is its Task View. The button shows
  the number of the workspace you're on. Rest the pointer on it for your
  workspaces along the taskbar, or click it to keep them open, each a small picture of the screen: your background with every
  window where it is, as it looks, and the app's icon on it. Click a
  workspace to go there, or a window in one to go straight to that window;
  drag a window onto another workspace (or onto **+**) to move it there;
  **+** for a new workspace, and click a name (or right-click a workspace) to
  rename it, as on Windows. Names are kept in
  settings.json (`desktops.names`) and apply to that workspace on every
  monitor.
- **Notification area**, first on the right, as on Windows: **^** opens a
  flyout with the background apps' icons (the system tray). Drag one onto the
  taskbar to keep it beside ^, where you drop it; drag it along to move it,
  or onto ^ (or up off the taskbar) to put it back once you let go. ^ is there
  even with every icon on the taskbar. Click, right-click and scroll do what
  each app asks, with Omarchy's tray menus. Widgets that were in Omarchy's tray drawer sit on the
  bar beside it. `taskbar.trayFlyout = false` keeps Omarchy's tray.
- **Quick settings**, left of the clock, as on Windows 11: the network, the
  volume and (on a laptop) the battery as one button. It opens a flyout with a
  tile for each of Omarchy's icons that used to sit there (network, Bluetooth,
  Display, Agents, Superwhisper and any other widget with a panel), the
  brightness where it can be set, the volume, and Settings. A tile opens that
  widget's own panel; Bluetooth and Wi-Fi have a switch on their left half.
  Scroll on the button for the volume, right-click it to mute; in the flyout
  the arrow keys, Tab and Enter work too. Omarchy's shortcuts for the panels
  (Super + Ctrl + A for Audio…) open them above the button. A red dot means one
  of them wants attention, such as Agents with its usage nearly out.
  `taskbar.quickSettings`, *Quick settings button* in Settings, puts each
  icon back on the taskbar.
- **The notification centre** (Windows 11's): a click on the clock, or
  **Super + N**, opens one panel at the right. On top are the notifications
  by app, newest first: click one for what it is about, its × (or a middle
  click) dismisses it, an app's × all of that app's, and *Clear all* the lot;
  the bell is *Do not disturb*. Below is the calendar, with today marked and
  the week starting as your language has it (the arrows beside the month, the
  wheel or ← → go through the months), which folds away. ↑ ↓, Enter and Delete work
  too; Esc or a click outside closes it. The clock counts what came since it
  was last open. The notifications are Omarchy's own (its service keeps them
  for a day; those closed by hand as they popped up aren't listed), and a
  right-click on the clock still changes how it writes the time.
  `taskbar.notificationCentre`, *Notification center* in Settings; off, the
  clock opens Omarchy's calendar.
- **Badges:** when something new arrives for an app that isn't focused, its
  button gets Windows 11's reddish tile and the number of new messages, white
  on red. Clicking the button or focusing the app clears both, read or not;
  after that only what is new counts. New is a notification from the app, or
  a higher unread count at the start of its window's title ("(3) Chat |
  Microsoft Teams", as Teams, Slack, Gmail, WhatsApp, Discord and Outlook
  do). They show on the workspaces the app has a window on, and a click goes
  to the window that asked; an app with no window at all has them on its pin. With such an app behind **•••**, the
  tile and number are on that too. `taskbar.badges`, *Show badges on taskbar
  apps* in Settings.
- **Progress on the taskbar.** While an app downloads or copies, its button
  fills from the left, as on Windows: green, yellow when paused, red when it
  went wrong, and a sweep while there is no telling how far. Browsers and
  others say so with the `com.canonical.Unity.LauncherEntry` signal, and so
  does File Explorer for its copies, moves and deletes; one `busctl monitor`
  listens for all the taskbars, and what an app showed goes when it does.
  `taskbar.progress`, *Show progress on taskbar apps* in Settings.
- **The pointer stays where it is.** Hyprland carries the pointer to a
  window or workspace it is told to focus; nothing here lets it: clicking an
  app's button (to bring it forward or minimize it), a preview, a workspace,
  snap assist's choices or *Switch to* in Task Manager leaves the pointer
  where it clicked, as on Windows.
- **Labels everywhere:** rest the pointer on anything on the taskbar for its
  name or state: Start, pinned apps, the weather's details,
  ^ and each tray icon, and Omarchy's widgets that show none of their own
  ("Volume: 45%", "Wi-Fi: Home", "Bluetooth: AirPods").
- **Right-click empty space on the taskbar** for what it shows, ticked:
  the workspaces button, Omarchy's workspace numbers, app names on buttons,
  the weather, the world clock, and Start and apps on the left (classic);
  and *Taskbar settings*.
- The icons of Settings (a gear), Task Manager, File Explorer (a folder)
  and This PC are drawn in the Omarchy theme's accent color, again when the
  theme changes, on the taskbar, in Start (and its footer) and in the app
  launcher. Start and the workspaces button are in the accent as well; what is
  only read (the workspace's number, the clock, the weather) is in the
  theme's text color. Tabs' titles follow the theme too, the inactive ones in its
  muted text where that can be read on the title bar. Start's power button is drawn in the menu's text
  color, so it shows on a dark theme.
- **Move to this screen:** Shift + right-click an app button for each of its
  windows, wherever it is (another workspace, another screen, a virtual
  display no screen shows), and bring it to the middle of the screen whose
  taskbar you clicked, made smaller only if it doesn't fit. A window stranded
  on a virtual display keeps a button on your taskbar: click it to bring the
  window here, or right-click for *Move to this screen*.
- Drag an app button sideways to move it; the others make room. Pinned apps
  keep their new order (it is saved with the pins); a running app that isn't
  pinned keeps its place until the shell restarts, as on Windows.
- When the buttons no longer fit beside the tray, the last ones go behind a
  **•••** button, which opens them in a flyout, as on Windows 11.
- **Start** (tap **Super** on its own, or click the mark), in either of
  Windows 11's (*Start style* in Settings > Personalization > Start):
  **New**, Windows 11's since 2025, one page that scrolls from your pinned
  apps (*Show all* for the rest) to Recommended to All, by category (a tile
  of four icons for each group: a click on an icon opens that app, anywhere
  else the whole group), as a grid or as a list with the most used first;
  or **Original**, the first Windows 11 Start: pages of pinned apps (the wheel
  or the dots turn them) over Recommended, with *All apps* and *More* a click
  away. Recommended mixes recently added apps, the files you opened lately
  ("14m ago", from `recently-used.xbel`) and the apps you use, leaving out
  the ones pinned to Start; *More pins*, *Default* or *More
  recommendations* shares the room between them. Search finds apps,
  settings and those files. Along the bottom: your name (your account's
  settings, Lock, Sign out), the folders you choose (Settings, File
  Explorer, Documents, Downloads, Music, Pictures, Videos, your personal
  folder) and power (Sleep, Shut down, Restart).
  **Super + Alt + Space** opens All apps. Right-click an app, as on Windows
  11: *Open*, pin to or unpin from Start and the taskbar, *Open file
  location* (the folder its program is in; a Windows program's shortcut; for
  a web app, the folder its launcher entry is in) and, for a Windows program,
  *Uninstall*, which opens Settings on the installed programs.
- **Over a fullscreen game or video**, Start brings the taskbar up with it.
  Click an app there, or open one from Start, and it comes forward over the
  game, which stays fullscreen; the taskbar stays up while it is in front.
  Click the game, or its button, to go back to it; it doesn't take the
  keyboard back by itself. This needs the native
  plugin, and windows that float.
- The bar reserves its space, so snapped, stretched and maximized windows
  never end up behind it. Omarchy's dock steps aside while the taskbar is on.

**Settings** is Windows 11's Settings for Omarchy, in its theme: Home,
System, Bluetooth & devices, Network & internet, Personalization, Apps,
Accounts (with your AI subscription accounts), Time & language, Gaming,
Accessibility, Privacy & security (the firewall and open ports), Updates,
and Plugin, each with its pages, every setting doing what Omarchy's own
commands and files do ([more](app/README.md)). Search finds any setting, in
Settings and from the Start menu. The plugin's own settings are where Windows keeps them
(**Personalization > Taskbar** and **Start**, snapping in **System >
Multitasking**), the rest under **Plugin > Configuration**; **Display** sets up your monitors the way Windows
does, all on one page: arrange them by dragging, extend, duplicate or turn
them off, and change scale, resolution, orientation, refresh rate, variable
refresh rate, HDR and color, brightness and night light, with *Keep these
display settings?* for anything that could leave a screen blank.
**File Explorer** (**Super + E**) is Windows 11's, in the Omarchy theme:
Home with Quick access and recent files, This PC with every drive's space
used and free, the Up arrow beside the address bar, search to its right,
Sort, View and Filter above it (hidden items, file name extensions, shown
by default), columns to pick and drag about in Details, and a Get Info
window, as on a Mac, for any file, folder or drive: a preview, then sections
that open and close for its type and what opens it, sizes, dates, owner and
permissions, what is inside a picture, song or video, the drive it is on,
and a checksum. *Open folders with* in Settings picks File Explorer or Files
for folders from every app.
**The desktop** shows the Desktop folder's files as icons, as Windows 11
does: drag them where you like, and right-click for View (icon sizes, auto
arrange, align to grid), Sort by, New (folder, text document, zip), the
background, Display settings and Personalize; right-click a file for File
Explorer's menu.
**This PC** is also in Files, Omarchy's file manager: a *This PC* row in its
sidebar shows this computer's drives and then the network's, as tiles with
the space free on each, like Windows' This PC, and opens them there; each
drive is a row in the sidebar too.
**Jump lists:** right-click an app's taskbar button for the files it opened
lately (as apps record them in `~/.local/share/recently-used.xbel`), newest
first; click one to open it with that app.
**Task Manager** (**Ctrl + Shift + Esc**, or right-click the taskbar) is
Windows 11's, laid out as Settings is: **Processes** as Windows groups them
(Apps, each with what it started inside it; Background processes; System
processes) with CPU, memory, disk, network and GPU for each and for the whole
computer over the columns, *End task*, *End process tree*, *Efficiency mode*
and *Run new task*, and the columns Windows offers on a right-click of the
headings (Publisher from pacman, Resource values as percents);
**Performance** with a graph of the last minute for the processor (as one,
or each logical processor, with kernel times), memory, every disk, network
connection and graphics card, a graph summary view and Copy; **Startup
apps** with Enable, Disable and the last BIOS time; **Users**; **Details**,
every process on its own line with Set priority; **Services** (systemd's,
with Start, Stop and Restart); and its own **Settings**. All three come in
one package (see [app/README.md](app/README.md)). Settings live in
`~/.config/omarchy-windows-like/settings.json`; `omarchy-windows-like apply`
applies them, and turning the taskbar off brings back Omarchy's bar exactly as
it was.

**Windows stay within reach.** A floating window whose title bar ends up off
its screen (an app that opens itself at the very top, a window left where a
display was, or one pushed off an edge) comes back so its title bar can be
grabbed: when it opens, moves, is focused or dropped, and when a display comes
or goes. A window on a virtual display is left there.

**Snapping by dragging** (by the title bar, or with Super + drag):

| Drop the window…                     | It becomes…                     |
|--------------------------------------|---------------------------------|
| at the left or right edge            | that half of the screen         |
| in any corner                        | that quarter                    |
| at the very top edge                 | maximized                       |
| on the layout picker near the top    | that zone (halves, ⅔ + ⅓, thirds, ½ + two quarters, quarters) |

Next to a window that stands the full height of the screen (one snapped and
then resized, or one stretched from top to bottom), a snapped window fills the
room beside it instead of exactly half — so a window stretched down the middle
and two snapped to the sides stand three side by side.

Snapped windows meet each other and the edges of the screen, with no gaps,
as on Windows (`snapping.gaps`, *Leave gaps between snapped windows* in
Settings, keeps Hyprland's gaps instead).

A maximized window is an ordinary window that fills the screen, as on
Windows: one brought forward over it is on top and takes the clicks. The
title bar's maximize button and a double click on the title bar do the same,
and a second time puts the window back where it was.

A preview shows where the window will land before you let go. After a snap,
**snap assist** offers the other windows on that workspace (minimized ones
included) for the rest of the layout (Tab to skip a space, Esc to stop). Dragging a snapped window away gives it back the
size it had before.

**Smooth motion:** a snapped window glides into its place with a short
decelerating ease (220 ms, like Windows), animated by Hyprland every frame at
your monitor's refresh rate (this is Hyprland's window-move animation, so
other moves and resizes Hyprland animates get the same ease). Start slides up from the taskbar (down from a bar
at the top) as it fades in and goes back quicker than it came; the snap
preview and layout picker fade in and out. `animations.enabled` in
settings.json turns all of this off (windows then land at once), and so does
Omarchy's own switch for animations, which turns them off everywhere.

**Full-height stretch:** drag a window's top or bottom border to the edge of
the screen and it stretches from top to bottom, keeping its width.

**Resizing snapped windows together:** windows standing side by side (or one
above another) share the edge between them. Hover it and the cursor becomes a
split arrow; drag it and every window on that edge resizes, like Windows 11.
The vertical line through four quarters moves all four; a horizontal line
moves only the two windows of its column.

**Resizing like Windows:** dragging a window's side resizes it in that
direction only (Hyprland on its own always resizes from the nearest corner),
corners resize both ways, and the top edge above the title bar shows a resize
cursor and resizes the top, just like the other three sides.

**Apps with their own title bar** (Chrome's tabs with minimize, maximize and
close beside them, GTK apps, Amazon WorkSpaces) have only that one, as on
Windows, with its buttons shown and working; every other app has Omarchy's.
Which is which is told by what the app runs on and asks for; of Electron
apps, which may draw a title bar with no buttons in it, only those known to
have all three: VS Code and the editors made from it, Obsidian, Steam, and
Teams for Linux with its integrated title bar, each only while it asks to draw
its own. Another app that shows two can be named in `general.ownTitleBars`, a
list of window classes (`hyprctl clients`).
Omarchy turns apps' own buttons off (the desktop's `button-layout`);
`general.appButtons` set to false in settings.json, then `apply`, puts that
back. Chrome has to be let: right-click an empty part of its tab strip and
turn off **Use system title bar and borders**.

**Tabs for any window** (Mac Terminal style), in the title bar: the app's logo
sits where its name was (rest the pointer on it for the name), then the tabs, then a **+** that opens another
window of the same app as a new tab, with the minimize, maximize and close
buttons left where they are at the right. foot and File Explorer show their tab from the
start; other apps once they have a second one. Each tab has a ✕ (on the active tab,
and on any tab you hover), middle-click closes a tab, dragging the logo or the
empty title bar moves the window, and when tabs no longer fit they scroll
sideways with the wheel or touchpad, getting a little narrower the more of
them are out of view (never less than half their full width). **‹** and **›**
lie over the tabs at an end that has more: click for the next tab, or hold to
go on; at the first or last tab the arrow there goes. Tabs drag like in Windows Terminal: along
the tab strip to reorder them, or out of it to tear one off into a window of
its own, which follows the pointer (and snaps like any dragged window). A
window dragged by its tab (a torn-off tab, or a window with one tab, which its
tab simply moves) joins another window's tabs when dropped on them, where it
is dropped. A double click on a tab maximizes, as on the title bar. Opening
and closing tabs is instant, like switching them (no window animations), and
takes no room from the window. A window without a title bar (a tiled one) gets
a tab bar of its own under its border once it has a second tab. File Explorer's
tabs are all in its one window, so a new one is there at once and takes next to
no memory; every other app's are windows. Both can be in one title bar. Tabs are
Hyprland groups underneath, so Omarchy's group shortcuts (Super + G, Super +
Alt + 1–5…) work on them too.

In **foot**, Mac Terminal's shortcuts work with Ctrl in place of Cmd:

| Keys | Action |
|---|---|
| Ctrl + T | New tab, in the current tab's folder |
| Ctrl + W | Close tab |
| Ctrl + 1 … 8, Ctrl + 9 | Go to tab 1 … 8, last tab |
| Ctrl + Tab, Ctrl + Shift + Tab | Next / previous tab |
| Ctrl + Shift + ] / [ | Next / previous tab |

Every other app still gets these keys (Ctrl + T still opens a browser tab).
In foot, fzf's file picker moves from Ctrl + T to **Alt + T**, and Alt +
Backspace deletes a word. Terminal tabs are named after what runs in them: the
folder while the shell waits, the program (`nvim README.md`, `ssh server`,
`claude`) while one runs, or the title the program sets itself.

**Super + Z** opens the layout picker for the focused window, like Win + Z.

**Ctrl + Shift + Esc** opens Task Manager, and brings it forward when it is
already open (`general.taskManager`, *Ctrl + Shift + Esc opens Task Manager*
in Settings). Until the app is installed the key opens Omarchy's Activity
(btop) instead.

**Alt + Enter** makes the focused window full screen, without borders or
bars, and back, on a Windows workspace (`general.altEnter`). On Omarchy's
layouts the key is the app's, and a Windows program gets it too: it goes full
screen on Alt + Enter itself, as on Windows.

**Windows' keys** on a Windows workspace (each under `keys.*` in settings.json;
Omarchy's layouts keep Omarchy's own):

- **Alt + Tab** switches windows: held, a picture of each window on the screens'
  workspaces (and those minimized from them), the one used before picked; Tab
  and Shift + Tab or the arrows pick another, letting go of Alt goes to it,
  Escape leaves things as they were. A quick Alt + Tab goes straight back to
  the window before.
- **Super + Left / Right** snap to a half (from the other half, back to where
  it stood; past the last half, on to the screen beside); **Super + Up**
  maximizes, or takes a half to its top quarter; **Super + Down** restores,
  takes a half to its bottom quarter, a quarter back to its half, and
  minimizes the rest. **Super + Shift + Left / Right** move a window to the
  screen beside.
- **Super + D** shows the desktop, and the same windows again.
- **Super + M** minimizes to the taskbar.
- **Super + E** opens File Explorer (Files at This PC without the Settings
  app).
- **Super + V** opens the clipboard history (Omarchy's clipboard manager).
- **Super + N** opens the notification centre.
- **Super + X**, or a right-click on Start, opens Windows' quick menu:
  Installed apps, Power options, System, network and storage settings, Terminal,
  Task Manager, File Explorer, Search, Run, Shut down or sign out, Desktop. The
  underlined letters pick a line (U, then U, shuts down). *Taskbar options* in
  it is the taskbar's own menu, which a right-click on empty taskbar still
  opens. On a Windows workspace this takes Omarchy's universal cut (Ctrl + X
  still cuts); `keys.quickMenu` off gives it back.
- **Super + R** opens the Run box (`keys.run`): a program or a command, a
  folder, a document or a web address, with what was opened before (F4 lists
  it). It knows a few of Windows' names: `cmd`, `explorer`, `taskmgr`,
  `control`, `ms-settings:display`, `notepad`, `calc`, `appwiz.cpl`.
- **Super + .** opens the emoji picker (Omarchy's, as Super + Ctrl + E does;
  `keys.emoji`).
- **Super + Shift + S** snips the screen: a small bar offers **Rectangle**,
  **Window** and **Full screen** (the pointer, the arrows and Enter, or R, W
  and F; Escape leaves it). The picture goes on the clipboard and into the
  screenshots folder, and a click on the notification opens it to draw on.
  All of that is Omasnap's, Omarchy's screenshot tool, which stays on Print;
  `keys.snip` turns it off. Omarchy's layouts keep the key's web app (Maps).

**The pointer stays where it is** on a Windows workspace, as on Windows: a
window that opens or is focused doesn't carry it to its middle
(`general.keepPointer`; Hyprland's `cursor:no_warps`, and no warp on leaving
for another workspace). Omarchy's layouts keep your own cursor settings.

**A minimized window that asks for attention** (a chat app with a message, a
browser handed a link) comes back to a Windows workspace in front, as on
Windows. Hyprland would show all the minimized windows over the workspace,
dimmed behind them, with no other window to be had until it was closed.

**Default workspace layout:** setup (and `apply`) makes Windows the
default layout (floating, to Omarchy), so every workspace without a layout
of its own has the taskbar; *Default workspace layout* in Settings picks
another.

## Windows programs

Double-click an `.exe` or `.msi` in File Explorer or Files and it runs, as on Windows; or
from a terminal:

```sh
omarchy-windows-like run ~/Downloads/setup.exe          # an installer, a program, a .msi, a .bat, a .lnk
omarchy-windows-like run tool.exe ~/roms/base.z64        # Linux paths become Windows ones
omarchy-windows-like run --here tool.exe                # in the folder you are in, not the program's
omarchy-windows-like run --tool winecfg                 # or regedit, control, uninstaller, taskmgr, explorer, winetricks, cmd
```

It needs a compatibility layer: `omarchy-windows-like compat install` brings
`umu-launcher` (for Proton, the default) or Wine, whichever
*Settings > Compatibility* has chosen. The layers:

| Layer | What runs |
|---|---|
| **Proton** (default) | UMU-Proton, Valve's stable Proton; the latest, or a version you download and pin |
| **Proton-GE** | GloriousEggroll's build; the latest, or a version you download and pin |
| **Proton from Steam** | A Proton that Steam has installed |
| **Wine**, **Wine Staging** | The system's Wine |
| **Custom** | A Proton folder or a `wine` binary you point at |

The latest is looked for every few hours, when a program starts and no other is
open. While programs are open, the next one runs under the build they have, and
the new one waits until all are closed. Another layer or a version you choose
can't join them: the runner says which programs to close. `compat status` shows
the build that is running, and `compat versions remove` leaves one in use alone.

**One Windows, in your own folders.** Every program installs into the same
Windows system, and what a person would look for is a real folder in your
home, which the Windows path is only a link to:

| In Windows | Where it really is |
|---|---|
| `C:\Program Files`, `C:\Program Files (x86)` | `~/Programs`, `~/Programs/x86` |
| Desktop, Documents, Downloads, Music, Pictures, Videos | your own |
| `Saved Games`, `Documents\My Games` | `~/Games/Saves` |
| `AppData\Roaming`, `Local`, `LocalLow`, `C:\ProgramData` | `~/.local/share/windows/roaming`, `local`, `locallow`, `programdata` |
| `AppData\Local\Temp` | `~/.cache/windows/temp` |
| `C:\windows` and the registry | `~/.local/share/omarchy-windows-like/windows` (the only hidden part) |

A program anywhere else (a portable app unzipped in Downloads, a game folder
on another disk) runs where it is, in its own folder, and reads and writes
beside itself. Nothing is copied into Windows first.

**Programs as apps.** The shortcuts an installer leaves in the Start Menu
become entries in Start, with the program's own icon, and each program is its
own button on the taskbar. A GOG game's shortcut that would start it through
GOG Galaxy starts the game itself, so it is its own program, with its own
fixes, rather than part of Galaxy. Windows programs draw at your display's scale
(`compatibility.scale`, `"auto"` or a number).

**Files, folders and consoles, as on Windows.** *Open folder* and *Show in
folder* in a Windows program open the real folder in Files
(`compatibility.openFolders`; `false` is Wine's file explorer instead). A batch file or command-line program opened from
Files gets a console window to read and type in, which waits for a key at the
end (`compatibility.console`). In a terminal its output goes there; under Proton
it can't read what you type there, so use `run --console` for that. A file that
can't run (a PowerShell script, a Store package, a DLL, a DOS or ARM program)
is refused with the reason.

**Games.** An `.exe` in a Steam game's folder asks once whether Steam should
start it or it should run here, which is what a mod tool, decomp or recomp
needs (`compatibility.steamGames`; `run --steam`, `run --in-place`). GOG and Epic
games get the fixes Proton has for them. Easy Anti-Cheat and BattlEye use
Steam's two Proton runtimes when they are installed, and a game known not to
allow Linux says so first. A program's page in Settings has HDR, Wayland, the
latest DLSS and a performance overlay.

**A record of what they created.** Each run is compared before and after:
the files, folders and registry keys it added are kept as a journal per run
and a record per program (`~/.local/state/omarchy-windows-like/compat/`), and
each file is marked with the program's id
(`getfattr -n user.windows-like.program <file>`). So:

```sh
omarchy-windows-like compat programs                 # what is installed, and how much room it takes
omarchy-windows-like compat files <id>               # what a program created, by folder
omarchy-windows-like compat origin <file>            # which program made this file
omarchy-windows-like compat uninstall <id> --leftovers   # its own uninstaller, then what it left behind
omarchy-windows-like compat undo <id>                # take an install back from its record
```

Saves and documents are listed but never removed. A copy of the Windows
system (cheap on btrfs) is taken before each installer and before a change of
layer: `compat snapshots`, `compat snapshot [label]`, `compat restore <id>`,
and `compat reset --yes` for a new one (your programs' folders and files are
outside it and stay).

The rest: `compat status`, `layers`, `versions` (`versions download
GE-Proton`, `versions remove <name>`), `sync` (Start's entries from the
shortcuts), `folders move <programs|data|saves|temp> <path>`, `kill` (close
every Windows program), `associate on|off` (opening them from Files), and
`info <file>`. Each takes `--json`, which is what Settings reads.

The first time a file from outside `~/Programs` is opened from Files, a
prompt names it, its publisher and where it is from, with *Run*, *Cancel* and
*Don't ask for this file again* (`compatibility.confirm`). It is a prompt,
not a sandbox: a Windows program can read and change what you can. When a
program fails to start, a notification says why, or shows the end of its log
(`~/.local/state/omarchy-windows-like/compat/logs/`).

**A Windows of its own** for the program that doesn't get along with the
rest: `omarchy-windows-like run --separate setup.exe` installs it into a
separate environment (its own registry, Program Files and AppData; your
Documents and saves are still the shared ones), named after the program or
with `--separate=<name>`. It keeps the layer and version in use when it was
made (`compat environment set <name> layer wine` changes it), so one program
can stay on Wine while the rest run under Proton, both at once. Its entries
in Start run it there; `run --environment <name> <file>` and
`run --environment <name> --tool winecfg` do so by hand.
`compat environments` lists them, `compat environment remove <name> --yes`
removes one.

**A game's own copy.** `compat own <id> on` (or *A Windows of its own* on its
page) copies the shared Windows for one installed program: the registry is its
own from then on, while its files, settings and saves are the same folders. It
can then have its own Proton version, and Proton's fixes while other programs
are open. `compat own <id> off` goes back. Nothing is moved by itself.

More settings, in `~/.config/omarchy-windows-like/settings.json` under
`compatibility` (and in Settings > Compatibility):

- `windowsVersion`: the Windows programs are told they run on: `"win11"`,
  `"win10"`, `"win81"`, `"win7"`, or `""` to leave what the layer sets.
- `wayland`: draw through Wayland instead of XWayland. Wine and Proton-GE
  can; UMU-Proton and Steam's Proton are built without Wine's Wayland driver
  and stay on XWayland (`compat status` says which).
- `shaderCompiler` (on by default): Microsoft's DirectX Shader Compiler
  for DirectX 12 programs that compile shaders as they run and otherwise open
  to an empty window. `dxcompiler.dll` and `dxil.dll` from
  [microsoft/DirectXShaderCompiler](https://github.com/microsoft/DirectXShaderCompiler/releases)
  are downloaded once (about 30 MB, checked against the sha256 GitHub
  publishes) into `~/.local/share/omarchy-windows-like/dxc`, and linked into
  each Windows system's own `system32` (64-bit) and `syswow64` (32-bit):
  nothing is put beside a program, and one that brings its own copy keeps
  using it. `compat shader-compiler` says which release is in use;
  `compat shader-compiler on|off|update` puts it in or takes it out of every
  Windows at once, or gets the latest release.
- `directxVulkan` (on by default): under the Wine layers, Direct3D 8 to 12
  through DXVK and VKD3D-Proton, downloaded once from their GitHub releases
  and linked into each Windows system (Wine's own are kept aside and put back
  when it is off). Proton layers bring their own. Without it, Wine draws
  Direct3D 9 to 11 through OpenGL and has no ray tracing or shader model 6
  for Direct3D 12. `compat dxvk [on|off|update]`.
- `gameFixes` (on by default): a GOG game is run with umu's id for it
  (`GAMEID=umu-…`, `STORE=gog`), as Heroic and Lutris do, so umu applies
  the fixes it knows for that release. The id comes from the
  `goggame-<id>.info` beside the game and umu's database (the copy GE-Proton
  carries, else umu.openwinecomponents.org); its windows then also carry
  that id. Proton runs those fixes only when no other Windows program is
  open; the runner says so when that keeps them from running.
- `theme`: `"auto"` (Windows programs light or dark as your Omarchy theme
  is), `"dark"` or `"light"`; set before each launch, so a program that is
  open already changes when it next starts.
- `showFolders`: other folders Proton's programs may see. They have your home,
  `/mnt`, `/media`, `/run/media`, `/opt` and `/tmp`, and where the program is.
- `pathArguments` (on by default): arguments that are Linux files become Windows
  paths.
- `programs.<id>`: a program's own extras on the shared Windows,
  `{"env": {"NAME": "value"}, "gameId": "umu-…", "hdr": true, "wayland": true,
  "dlss": true, "overlay": true}`.
- `games.vrr`, `games.tearing` (beside `compatibility`, off by default): variable
  refresh rate in full screen, and letting Windows games tear.
- `env`: variables for every Windows program.

What a program left behind after its uninstaller can be removed group by
group: `compat leftovers <id>` lists them (program data, registry, what is
still in Programs; saves and documents are listed as yours and never
removed), `compat leftovers <id> remove --groups data,registry` removes
those.

The first time, Windows has to be set up (and Proton downloaded, about
2 GB). Started from Files or Start, that shows a small *Setting up Windows*
window from the Settings app, when it is installed.

Programs with a web page inside (GOG Galaxy, and other Qt WebEngine apps)
run with Chromium's sandbox off, `QTWEBENGINE_DISABLE_SANDBOX=1`: under Wine
its renderer can't start, and every Windows program runs as you anyway.

`compat open-with <id> on` offers a program under *Open with* for the files it
opens (`links`: its links too); what opens them now stays the default.
`compat associate clean` removes entries that a Wine run outside of this made,
which open files past the runner.

What it can't do: kernel-level anti-cheat and drivers, Store packages (`.msix`),
PowerShell (it ends without running anything, winetricks' version too), DOS
programs, most 16-bit ones, and Windows updates (`.msu`). Files a program creates while others are running are put down to
it by a best guess. Under *Proton from Steam* a console program runs but its
output doesn't reach the terminal (Valve's build starts programs through its
stand-in for Steam); the other layers pass it on.

## Linux programs from File Explorer and Files

A double-click in File Explorer, on the desktop or in Files runs a Linux
program, as Windows runs a program:

- An app (a program that opens windows, or an `.AppImage`) starts.
- A program for the terminal, or a `.sh` script, runs in a terminal that stays
  open afterwards with what it printed.
- Other scripts (Python, Perl, Ruby) run when marked executable, and open in the
  editor, as before, when not.
- A file not marked executable yet, such as a download, is asked about first:
  *Run* marks it executable, so it isn't asked about again. Scripts also offer
  *Open in editor*.
- A library, or anything else that isn't a program, opens with what opened it
  before.

Which programs have windows is read from the libraries they link (`readelf`),
without running them. `omarchy-windows-like apply` makes a hidden entry
(`windows-like-open.desktop`) the default for these types and keeps what
opened them before, which `files.runPrograms: false` in settings.json (then
`apply`) or `uninstall` puts back.

## Install

Requires Omarchy 4 (Hyprland 0.56+ with the Lua config).

```sh
omarchy plugin add https://github.com/NeilGraham/omarchy-windows-like --enable
```

A few seconds later a notification offers **Finish setup**, which runs setup in
a terminal (or run it yourself:
`~/.config/omarchy/plugins/io.github.neilgraham.windows-like/bin/omarchy-windows-like setup`).
Nothing needs building: setup downloads the parts that are native code, built
for exactly this version and your Hyprland by the repository's CI
(`.github/workflows/prebuilt.yml`, checked against their sha256). Only a
checkout with changes of its own, or a Hyprland too new to have a build yet,
builds them here, which takes `base-devel` and `rust`.

`setup`:

1. downloads the small `drag-events` Hyprland plugin built for your exact
   Hyprland package into `~/.local/lib/omarchy-windows-like/`, and the runner
   for Windows programs (`compat/`, in Rust) into `compat/target/release/` of
   the plugin (or builds them),
2. writes `~/.config/hypr/windows-like.lua` and adds
   `require("hypr.windows-like")` to `~/.config/hypr/hyprland.lua` (after
   backing it up),
3. adds an Alt + T binding for fzf's file picker to `~/.bashrc`,
4. installs a `post-update` hook that gets the plugin for the new Hyprland
   after `omarchy update` brings one,
5. makes Windows the default workspace layout,
6. links `omarchy-windows-like` into `~/.local/bin`,
7. makes `.exe`, `.msi`, Windows shortcuts, batch, `.vbs`, `.reg` and help files open with
   `omarchy-windows-like run` (a hidden `windows-like-run.desktop` in
   `~/.local/share/applications`, set as their default app); *Open Windows
   programs from Files* in Settings, or `compat associate off`, undoes it,
8. asks whether to install the Settings app (Settings, File Explorer, This
   PC and Task Manager, as the `windows-like-settings` package) and what runs Windows
   programs (`umu-launcher`, `icoutils`, `winetricks`), and installs them
   together, with one password. `setup --yes` takes every default without
   asking; `--no-app` and `--no-windows-programs` leave those out.

Other commands: `omarchy-windows-like status`, `apply`, `install-app`,
`build`, `refresh`, `uninstall` (which also restores Omarchy's bar and dock).

**Updates take care of themselves.** After `omarchy plugin update`, the next
start of the shell (the plugin runs `omarchy-windows-like first-run`) fetches
the new version's runner and plugin, and offers a newer Settings app with a
notification. After `omarchy update` brings a new Hyprland, the hook fetches
the plugin built for it; when CI hasn't built that one yet (it looks every
six hours), it is fetched at a later login, or built at once where
`base-devel` is installed. `omarchy-windows-like build` does all of it at once,
and restarts the shell, which keeps `WindowsLike.qml` loaded and doesn't
notice changes made through a linked plugin folder (a development checkout).

The Settings app is also a package of its own for the AUR
(`packaging/aur/windows-like-settings-git`; see `packaging/README.md`).

### Settings

```sh
omarchy-shell windowslike drag off     # stop snapping by dragging (on/off/status)
omarchy-shell windowslike assist off   # no snap assist after a snap (on/off/status)
```

Both are saved in `~/.config/omarchy/shell.json`.

## How it works

Two parts, each kept as small as possible:

- **`native/drag-events/`** — a small Hyprland plugin. Hyprland has no
  event for "a window is being dragged", and Omarchy's title bars swallow the
  mouse button, so nothing outside the compositor can see a title-bar drag.
  The plugin watches Hyprland's drag controller (for dragging it hooks
  nothing and changes no input) and reports `start` / `move` / `end` with the pointer and window
  position as `custom` IPC events. It also restarts border resizes on the
  side that was pressed and sets the border cursor from the whole window,
  title bar included. And it draws tabs in the title bar (`tabs.cpp`), in
  place of Hyprland's group bar: the one place it takes input, from a hook on
  Hyprland's mouse button handler, so a press on a tab, its ✕ or **+** goes to
  the tab and not to the title bar under it (tab drags are run from there).
  It also draws every window's popups (tooltips, menus) after all the windows,
  as Windows does: a browser's hover text no longer goes behind the focused
  window beside it. And a click on a window with a dialog open brings the
  dialog forward; Hyprland gives it to whatever is behind the two.
- **`WindowsLike.qml`** — an Omarchy shell plugin (Quickshell) that listens for
  those events, draws the preview and the layout picker, and places windows
  with `hyprctl eval`. Gaps, border size and title bar height are read from
  Hyprland, so snapped windows line up with the rest of Omarchy.

Without the native plugin nothing snaps by dragging, but Super + Z still works.

## Tests

The tests run a disposable nested Hyprland in a window, drive it with a
virtual pointer, and never touch your session:

```sh
make -C native/drag-events
python -I tests/test_drag_events.py native/drag-events/drag-events.so
python -I tests/test_snapping.py native/drag-events/drag-events.so
python -I tests/test_edges.py native/drag-events/drag-events.so
python -I tests/test_tabs.py native/drag-events/drag-events.so
python -I tests/test_tab_overflow.py native/drag-events/drag-events.so
python -I tests/test_tabs_only_foot.py native/drag-events/drag-events.so
python -I tests/test_tab_drag.py native/drag-events/drag-events.so
python -I tests/test_taskbar_space.py native/drag-events/drag-events.so
python -I tests/test_fullscreen_start.py native/drag-events/drag-events.so
python -I tests/test_popups_on_top.py native/drag-events/drag-events.so
python -I tests/test_unlock_focus.py native/drag-events/drag-events.so
python -I tests/test_workspace_layouts.py
python -I tests/test_display_loss.py
python -I tests/test_display_return_look.py
python -I tests/test_titlebar_buttons.py
python -I tests/test_app_buttons.py
python -I tests/test_start_search.py
python -I tests/test_look_keeps_places.py
python -I tests/test_open_linux.py
python -I tests/test_alt_enter.py
python -I tests/test_keep_pointer.py
python -I tests/test_minimized_activate.py
python -I tests/test_windows_keys.py
python -I tests/test_notification_centre.py native/drag-events/drag-events.so
node tests/notices.test.js
python -I tests/test_snip.py
python -I tests/test_jump_list.py
python -I tests/test_multi_monitor.py
python -I tests/test_keys.py native/drag-events/drag-events.so
python -I tests/test_snap_fill.py native/drag-events/drag-events.so
python -I tests/test_joint_resize.py native/drag-events/drag-events.so
node --test tests/taskbar_model.test.js tests/layouts.test.js tests/quick_menu.test.js
cargo test --manifest-path compat/Cargo.toml
python -I tests/test_setup.py <folder of a Prebuilt run's files>
app/bin/test
```

`cargo test` in `compat/` covers the runner for Windows programs without
Wine: the environment built for each layer, the linked folders of a new
prefix, journals and marks against fake folders, `.lnk` and PE parsing,
desktop entries, Uninstall keys from a sample registry, runs end to end
under a fake Wine, and the commands' JSON.

`test_setup.py` runs setup, `first-run` and `refresh` on a clean clone in a
scratch home, against prebuilt files served from a folder (`gh run download`
of a Prebuilt run leaves them so), with stubs for what would reach the
desktop or the system, and no compiler or cargo on `PATH`.

`python -I tests/test_compat_e2e.py [--layers proton,wine,proton-ge]` is the
same end to end, and opt-in: it downloads 7-Zip, Notepad++ and Inno Setup
(and the latest Proton-GE for that layer), installs, runs, uninstalls and
undoes them through `run` and `compat` in a throwaway Windows system under
`~/.cache/owl-compat-e2e`, and shows a few windows for a few seconds each
(`--no-windows` skips those). Its second part (`--part more`) covers the
rest: `compat install`, winetricks, the custom layer, a program on another
mount (a tmpfs it mounts with `sudo` for the moment, skipped without
passwordless sudo), the desktop's file associations in a throwaway
`XDG_CONFIG_HOME`, the Windows version, per-program variables, leftovers,
separate environments, a new Proton arriving while a program is open, folders,
scripts and consoles (on a display of their own, with `Xvfb` and `xdotool`),
Wayland, the setup window and the DirectX shader compiler. It needs `umu-launcher` and `wine`; the
variables that point the runner at throwaway folders are listed at the top
of `compat/src/lib.rs`.

`tests/preview_shell.py` runs Omarchy's real shell, with the taskbar applied
to a copy of your shell config, inside a nested Hyprland and takes screenshots
of the taskbar, Start, All apps and the calendar
(`python -I tests/preview_shell.py native/drag-events/drag-events.so /tmp/preview classic bottom`).

`tests/keyboard.c` is a virtual keyboard with the standard US keymap: wtype
uploads a keymap of its own, which Hyprland's key bindings don't match.

Hyprland 0.56 can crash while shutting down with grouped windows still open
(it does so without any plugin loaded), so the harness closes its windows
before stopping the nested compositor.

`test_snapping.py` runs `WindowsLike.qml` in its own Quickshell with stand-ins
for Omarchy's theme modules (`tests/qs-stub/`), drags real windows by their
title bars and borders, and checks where they land. Screenshots go to
`/tmp/owl-test-snapping/`.

## Roadmap

- Restore the pre-snap size as soon as a snapped window is dragged (not on drop)
- Tab shortcuts for every app (e.g. Super + Alt + T / W), not just foot
- Jump lists for apps that don't record what they open (Qt apps such as Files)
- Snapping by dragging across a shared screen edge without the short pause

## Credits

See [CREDITS.md](CREDITS.md). The layout picker and snap assist started from
[n0rthstar88/omarchy-snap-layouts](https://github.com/n0rthstar88/omarchy-snap-layouts) (MIT).

## License

[GPL-3.0-or-later](LICENSE). Copyright (c) 2026 Neil Graham. The MIT-licensed
work it builds on is listed, with its notices, in [CREDITS.md](CREDITS.md).
