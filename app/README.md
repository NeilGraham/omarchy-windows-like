# Settings, File Explorer, the desktop, Task Manager and This PC in Files

Settings laid out like Windows 11's: your account at the top left (a click
opens Accounts), a search box, and the categories down the left; the current
page on the right under a large title (with the pages above it before it,
each a link back), its settings in cards, a picture of what it's about at the
top of each category. Every icon is drawn in two tones of the Omarchy theme's
accent, and the window follows the theme live, light themes too. It fits half
of a small screen: the categories get slimmer, then go behind a menu button
(☰) as on Windows, and wide controls go under their words.

Each setting does what Omarchy itself does: the `omarchy` commands where there
is one (`omarchy bluetooth`, `omarchy network wifi`, `omarchy powerprofiles`,
`omarchy theme set`, `omarchy font set`, `omarchy language`, `omarchy toggle …`,
`omarchy update`…), Omarchy's own files where there isn't
(`~/.config/omarchy/shell.json` for when the screen locks, `~/.config/hypr/*.lua`
for the mouse, keyboard, pointer and night light). Hyprland settings apply at
once (`hyprctl eval`) and are kept in a marked block of their own in the
right file (`-- BEGIN …` … `-- END …`), the rest of the file as it was and a
copy kept first (`<file>.bak.<seconds>`). Anything that asks for a password
(a package, the firewall, the host name, a snapshot) runs in Omarchy's
floating terminal, where the prompt is the usual one; anything that can't be
taken back asks first. What a PC doesn't have (a battery, a touchpad, a
backlight, Bluetooth) isn't offered.

- **Home**: this PC (its name, model, theme and background), whether it's
  online and up to date, and the settings people come for most.
- **System**: **Display** (below), **Sound** (where sound plays and the
  microphone, each device's level, live), **Notifications** (do not disturb,
  history, crash notifications), **Power** (*Power & battery* on a laptop:
  when the screensaver starts and the screen locks, stay awake, the power
  mode for plugged in and on battery, the battery's health and charge limit,
  suspend and hibernate), **Storage** (what takes room in your folders and
  caches, the package cache and the Trash to clean up, every drive),
  **Multitasking** (snapping and desktops, as links to the plugin's pages),
  **Recovery** (snapshots, going back to one, the firmware settings, Reset this
  PC), **Clipboard** and **About** (rename this PC; the device's and
  Omarchy's specifications, to copy).
- **Bluetooth & devices**: the paired devices as tiles (connect, disconnect,
  remove), Bluetooth on or off, **Devices** (add one: scan, pair, trust),
  **Mouse** (primary button, pointer speed and precision, scrolling),
  **Touchpad** (taps, right-click, off while typing, gestures), **Keyboard**
  (repeat delay and rate, Num Lock, the top row of keys) and **Printers**.
- **Network & internet**: how this PC is connected (its address, speed and
  data used), **Wi-Fi** (nearby networks to join, known ones to forget, the
  password and its QR code, the band), **Ethernet** (automatic or manual
  addresses), **VPN** (Tailscale and NetworkManager's), airplane mode and
  **Advanced** (adapters, DNS servers, a speed test).
- **Personalization**: the themes you use most as pictures to pick from (by
  how long each has been on, which the shell plugin keeps in
  `~/.local/state/omarchy-windows-like/theme-usage.json`), **Themes** (every
  one; install from git, remove, update), **Background** (the theme's
  pictures, or your own), **Colors** (light or dark for apps and websites,
  the theme's or your own choice, kept through theme changes by a
  `theme-set` hook; the accent, transparency, window corners, the bar's
  background), **Lock screen** (the screensaver and its text or
  picture), **Fonts**, **App icons**, and Start and the taskbar (the plugin's
  page).
- **Apps**: **Installed apps** (every app in the launcher with its size,
  version and date, to search, sort, filter and uninstall), **Default apps**
  (browser, terminal, editor, coding agent, and what opens each kind of file),
  **Startup** (what starts when you sign in, to turn off), **Apps for
  websites** and **Optional features** (what Omarchy can install for you).
- **Accounts**: **Your info** (your picture and name), **Sign-in options**
  (password, fingerprint, security key, passwordless login and sudo), **AI
  accounts** (Omarchy's Claude, Codex and Grok subscription accounts: which is
  in use, how much of each limit is used and when it resets, switching,
  adding and signing in again; the default coding agent) and **Git and
  GitHub**.
- **Time & language**: **Date & time** (the time zone, setting the clock
  automatically, the taskbar clock), **Language & region** and **Typing**
  (keyboard layouts and input methods).
- **Gaming**: the game launchers Omarchy installs (Steam, Heroic, Lutris…)
  and cloud gaming, to install, open or remove; Game Mode, MangoHud and
  Gamescope; Xbox controllers; and Windows games under Compatibility.
- **Accessibility**: **Text size** (everywhere, with a preview), **Visual
  effects**, **Mouse pointer** (its size), **Magnifier** (Hyprland's zoom
  around the pointer) and light or high-contrast themes.
- **Privacy & security**: whether this PC is protected, **Firewall** (ufw: on
  or off, what it lets in), **Open ports** (what listens, and whether the
  firewall lets it in), **SSH server**, **Device security** (Secure Boot, the
  TPM, disk encryption) and what is using the camera and microphone now.
- **Updates**: whether Omarchy or any package has an update (checked at most
  every six hours by itself, as it downloads the package lists), *Update now*,
  the version and release channel, **Update history** (from pacman's log) and
  **Advanced options** (AUR, firmware, plugins, snapshots, cleaning up).
- **Plugin**: omarchy-windows-like itself, with **Configuration** (windows
  and tabs, below) and **Compatibility** (running Windows programs,
  [below](#compatibility)).

**Search** finds every page and every setting on them, opened or not:
`config/settings-index.json`, written from every page by
`windows-like-settings --search-index` (`app/bin/search-index` writes it and
builds the app with it; `app/bin/test` fails while it's out of date). The
**Start menu's** search finds them too, under *Settings* after the apps, and
opens Settings on the page, pointing at the setting. There is one Settings,
as on Windows: started again (from Start, or `--page`), it hands the page to
the one open and brings it forward. Right-click a tile in the taskbar's
quick settings for its page.

`windows-like-settings --page <id> [--setting <title>]` opens a page (`display`,
`system/sound`, `network/wifi`, `accounts/ai`, `compatibility/files/<program>`…);
`--screenshot <file.png> [--size WxH] [--wait ms]` takes a picture of the
window and quits, for checking pages by eye with no compositor
(`QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software`).

**How it is built.** Pages are QML (`app/src`), made the first time they are
opened. Each area of Settings is a folder of its own under
`app/src/areas/` (`system`, `connect`, `personal`, `apps`): its pages, its
`Pages.js` (each page's id and file), its icons, its C++ and its tests
(`app/tests/<area>_tests`). Pages ask the system through `sys`
(`systools.h`): commands run without a shell, their output handed back,
small files read and written whole.

- **Display** is Windows' display settings, with everything on one page (no
  advanced settings behind another):
  - **The arrangement**: your displays where they stand, numbered. Click one
    to change its settings; drag one to move it, and it lands against the
    side of the nearest display, lined up with its edge. Displays that are
    off sit smaller and greyed under *Off*; a duplicate shares its picture
    ("1 | 2"). *Detect* asks Hyprland again.
  - **Multiple displays**, for the display picked: extend the desktop to it,
    duplicate another display on it, show only on it, or disconnect it (never
    the last one on). Turning a display off or making it a copy closes the
    gap it leaves.
  - **Scale & layout**: scale (with Windows' suggestion from the display's
    size), resolution, and orientation. A display that changes size moves the
    ones beside it, so they still touch.
  - **Refresh rate & color**: refresh rate, variable refresh rate (off, on,
    or only for full screen apps), HDR (with where its brightness range comes
    from, and SDR content brightness and color saturation), the color profile
    when HDR is off (sRGB, the display's own EDID, wide color, DCI-P3, Display
    P3, Adobe RGB), and 10-bit color.
  - **Display information**: manufacturer, model, serial number, connector,
    size, mode, desktop size, position, color format, bit depth, color space
    and whether variable refresh rate is active.

  Changes apply at once (`hyprctl eval 'hl.monitor({ … })'`). One that can
  leave a screen blank (resolution, refresh rate, orientation, HDR and color,
  turning a display on, off or into a copy) asks *Keep these display
  settings?*, and goes back by itself after 15 seconds, as on Windows; closing
  Settings meanwhile goes back too. **Revert** is the button with the focus,
  so Enter or Space on a dialog that came up unexpectedly, or on a screen
  that can't be read any more, puts the displays back; keeping takes a click
  on *Keep changes*. Kept changes are saved to
  `~/.config/hypr/monitors.lua`, in the block the Displays app keeps there
  (`-- BEGIN Displays` … `-- END Displays`), one rule per display, by its
  description, so it follows the display from port to port. Only the displays
  changed are rewritten, the rest of the file stays as it was, and a copy of
  the file is kept first (`monitors.lua.bak.<date>`). Each rule says every
  setting, since Hyprland keeps any a rule leaves out from the one before.
- The plugin's own settings are where Windows 11 keeps them:
  **Personalization > Taskbar** (Windows-style taskbar on or off, desktops and
  Omarchy's workspace row, the quick settings button, alignment (centered
  Windows 11 or classic at the left), position, height, window titles,
  badges, pinned apps), **Personalization > Start** (the More pins / Default /
  More recommendations layout, the new or original Windows 11 Start, how All
  apps is shown, recently added and most used apps, recent files, the folders
  beside Power, Super opening Start, pinned apps), **System > Multitasking**
  (Snap windows: each kind of snapping, snap layouts, snap assist) and
  **Accessibility > Visual effects** (animation effects: windows gliding into
  place when they snap, the snap preview and layouts fading, Start sliding
  up). **Plugin > Configuration** keeps what has no place in Windows'
  Settings: **Windows & tabs** (the default workspace layout, resizing from
  any side or together, Ctrl + Shift + Esc, the file manager, tabs and their
  terminal shortcuts). Reset to defaults is on the Plugin page.

Every change is saved to `~/.config/omarchy-windows-like/settings.json` as you
make it and applied right away with `omarchy-windows-like apply`. The shell
picks up the file live; pins made from the Start menu show up here too.

## Compatibility

**Compatibility** is where running Windows programs is set up and looked
after. What is there and what can be done comes from
`omarchy-windows-like compat …`; the choices are settings like the rest
(`compatibility.*`).

- **Status**: whether Windows programs can run, with what, and which are
  running. When packages are missing, *Install* opens a terminal running
  `omarchy-windows-like compat install`, so the password prompt is the usual
  one.
- **Compatibility layer**: Proton (latest stable), Proton-GE, Proton from
  Steam, Wine, Wine Staging or a build of your own (a Proton folder or a wine
  program). A layer that can't run yet says what it needs. Changing the layer
  while Windows programs run says so and offers to close them; a snapshot of
  the Windows system is taken first.
- **Version** (its own page): *Latest, kept up to date* or one version to
  stay on, and the versions there are with their size, *Download*, *Remove*
  and *Check now*.
- **Open Windows programs from Files**: the file associations for `.exe`,
  `.msi` and Windows shortcuts, and **Ask before running something new**.
- **Folders**: where programs, program data, saves and temporary files go,
  each with its size, *Open* and *Change…*, which moves what's there.
- **Installed programs** (its own page): each program with what it takes up
  across all its folders and, when it isn't in the shared Windows, which
  Windows it is in. *Files* shows what it created, folder by folder, and its
  registry keys. *Options* is the program's own page: extra environment
  variables and the id Proton looks its fixes up by (saved under
  `compatibility.programs.<id>`), or, for a program in a Windows of its own,
  that Windows' layer and version; and *Undo install*, which takes back
  exactly what was recorded. *Uninstall* runs the program's own uninstaller
  and then lists what it left behind, to tick from: settings, caches and its
  own folders are ticked, saves and what is in your own folders are shown but
  can't be ticked, each with its size and its files to look at. *Remove
  leftovers* opens the same list for a program already uninstalled.
- **Separate Windows** (its own page): Windows systems of their own, for a
  program that needs another layer or would upset the rest. Each with its
  size, its programs, whether it is running, its own layer and version, and
  *Remove* (not while it runs). *Install a program…* runs an installer into a
  new one, named after the installer.
- **Windows system**: its size, *Open in Files*, snapshots (*Take a
  snapshot*, *Go back*, how many are kept) and *Reset Windows*. Programs'
  folders and your files are outside it and stay.
- **Tools**: *Run a program…*, *Install into its own separate Windows…*, Wine configuration, Control Panel, Registry
  Editor, Task Manager, Winetricks, *Update Start's shortcuts* and *Close all
  Windows programs*.
- **Advanced**: the size Windows programs draw at (Automatic follows the
  display's scale, or 100 % to 300 %), the Windows version programs are told
  they run on (as the layer sets it, or Windows 11, 10, 8.1 or 7), Wine's
  Wayland driver instead of XWayland (off and saying why where the layer
  can't), the DirectX shader compiler (`dxcompiler.dll` and `dxil.dll` in
  Windows' system folders, for DirectX 12 programs), verbose logging,
  environment variables and *Open logs*.

Anything that can't be taken back (reset, going back to a snapshot,
uninstalling, removing leftovers, undoing an install, removing a separate
Windows) asks first, naming what
goes and what stays. Things that take a while (a download, an uninstall) run
one after another and show beside the page's title; a failure stays at the
top of the page until dismissed. *Reset to defaults* on the Plugin page
leaves the layer, its version, the Windows system and the folders alone:
they hold what's installed.

**Setting up Windows.** The first Windows program has to wait for the runtime
and Proton to download and the Windows system to be made. Unless it was
started from a terminal, the runner shows a small window meanwhile:
`windows-like-settings --setup-progress <file>`, where `<file>` is JSON the
runner keeps current (`stage`: downloading, creating, updating, done or
failed; `text`, `detail`, its `pid`, and the `log`). The window says what is
happening over a bar that keeps moving, and closes by itself when the stage
is done or the runner is gone. A failure stays, with *Open log*. Closing the
window stops nothing.

`windows-like-settings --page compatibility` opens Settings on that page, and
`--page compatibility/files/<program>` on what one program created.

## This PC

**This PC** is Windows 11's This PC, inside Files (Folio), Omarchy's file
manager. A **This PC** section in its sidebar has a row for every drive, and
a *This PC* row that opens them all as a view, tiles in Files' grid layout
(Ctrl + 3):

- **This computer's drives** first: each filesystem worth opening, with how
  full it is and what is free (▰▰▰▱▱ 599 GB free). The system drive shows
  once as *System*, however many subvolumes it's mounted as, and after it
  **Windows (C:)**, the Windows system's own drive with what it takes up,
  once Windows programs have been set up. Other drives go by their label,
  USB drives, SD cards, discs and phones (from gvfs) among them. Drives that
  aren't mounted show their size, and are mounted when opened (through
  `udisksctl`, so polkit asks for a password where it needs one). Left out:
  swap and zram, loop devices, EFI, boot, Microsoft reserved and recovery
  partitions, LVM, RAID and LUKS containers (the filesystem inside an
  unlocked one shows instead) and empty card readers.
- **Network drives** after them: kernel mounts (SMB/CIFS, NFS, SSHFS,
  WebDAV) and shares opened in Files (gvfs).

Enter or a double click on a tile, or a click on a drive's row in the
sidebar, opens its top folder, there in Files. In the columns layout the
details column shows a drive's properties: its type, file system, the space
used, free and in all, its device, disk and connection, and where it is.
Your own folders (Documents, Downloads…) aren't repeated here: they are
Home's, at the top of the sidebar. The list is asked again every 15 seconds
and on F5. Ejecting a drive is Files' own, from Devices in the sidebar.

There is no This PC window of its own any more: the launcher's *This PC*
entry (`windows-like-settings --this-pc`) opens Files, where This PC is one
click away in the sidebar. What Files lets a plugin do sets the limits: a
view is one list in the plugin's order with an icon, a name and a short line
of text each, so there is no heading between this computer's drives and the
network's and no drawn bar; the layout (tiles, list or columns) is the one
Files is in, not the view's own; Files' own Devices section stays, beside
This PC's; a drive can't be renamed from a view; and Files has no way to
start on a plugin's view from the command line.

**The plugin.** Files takes plugins, and the package ships one
(`folio/windows-like/`, installed to
`/usr/share/folio/plugins/windows-like/`; Files reads it when it starts and
on F5). It asks `windows-like-settings --this-pc-json` for the lists (the
same code that reads `lsblk`, `findmnt` and gvfs, with no window) and gives
Files:

- the **This PC** view and its section in the sidebar, as above;
- for a file a Windows program created, a **Windows program** row in the
  details column naming it, from the mark the file carries
  (`user.windows-like.program`) and the record of its install;
- a **Windows Program** entry in the right-click menu of files under
  `~/Programs`, `~/.local/share/windows` and `~/Games/Saves`, which opens
  what that program created in Settings (`--page compatibility/files/<id>`).
  A plugin's entries can't depend on the file itself, only on where it is, so
  it shows for every file there and says so when no Windows program made the
  one chosen.

Where GNOME's Files (Nautilus) is used instead, with `nautilus-python`, an
extension does the Windows-program part from its right-click menu, as
follows. (Nautilus has no way for an extension to add a view, so This PC is
in Omarchy's Files only.)

Where Programs and Windows (C:) are comes from
`omarchy-windows-like compat status --json`, asked now and then and kept in
`~/.cache/windows-like-settings/compat-status.json`, so This PC never waits
for it and is the same as ever when Windows programs were never set up.

On a file that a Windows program created, Files' right-click menu also says
which (*Windows program: 7-Zip*), from the mark the file carries
(`user.windows-like.program`), and opens what that program created in
Settings (`nautilus/windows-like-program.py`).

Both windows follow the Omarchy theme live: its accent and colors (light
themes too) and Hyprland's rounding.

## File Explorer

**File Explorer** (`windows-like-settings --file-explorer [folder]`, its own
launcher entry, and **Super + E**) is Windows 11's File Explorer, in the
Omarchy theme: its accent, its colors (light themes too) and Hyprland's
rounding. It is a file manager of its own, beside Files (Folio), which stays
Omarchy's.

- **Tabs** in the title bar, the same as foot's ([Tabs for any
  window](../README.md)): each is a window of its own, so it can be dragged out
  or onto another File Explorer; **+** or Ctrl + T opens Home, Ctrl + W, Ctrl +
  Tab, Ctrl + 1–9 and Ctrl + Shift + T (the last one closed) do what they do in
  Windows. Without the native plugin File Explorer draws a strip of its own
  along the top instead, as Windows 11's: each with its folder's icon and
  name and a ×, and **+** for a new one, which opens Home. Each keeps its own
  place, back and forward, selection, scrolling, search, view and sort, and
  changing between them is instant: nothing is listed again unless the folder
  changed, and a search goes on behind. A middle click closes a tab, a drag
  moves it along the strip, and its right-click menu has *Close tab*, *Close
  other tabs*, *Close tabs to the right*, *Duplicate tab* and *Move to new
  window*. **Open in new tab** is in the menus of folders, drives and the
  navigation pane, and a middle click on any of them opens it in a tab
  behind. More tabs than fit get narrower, then scroll (the wheel, or the
  arrows at the ends). Folders opened from other apps open windows, not tabs;
  file dialogs have no tabs. A new window or tab starts with the view and
  sort picked last; hidden items, extensions and the pane are every tab's.
- **The command bar** under them: *New* (folder, text document), Cut,
  Copy, Paste, Rename, Properties and Delete, then **Sort** (name, date
  modified, type, size; ascending or descending), **View** (Large, Medium and
  Small icons, List, Details, Tiles; *Compact view*; and *Show*: Navigation
  pane, **File name extensions**, **Hidden items**), **Filter** (Folders,
  Documents, Pictures, Videos, Music, Archives, Code and text, Programs,
  Other; the button says how many are ticked) and **⋯** (select all, none or
  the rest, Open in Terminal, New window, Copy as path, Pin to Quick access,
  Properties, the keyboard shortcuts). File name extensions show unless
  turned off, unlike Windows. In a narrow window its buttons are icons alone.
- **The address row**: Back, Forward, the places visited, and **Up** (↑, or
  Alt + ↑, or Backspace), which from a drive's top folder goes to This PC.
  The address bar is a trail of places, each a click away, with an arrow after
  each listing the folders in it (the drives after This PC). On a network drive
  it starts at the drive, with every folder from the server's top. Click its empty
  part (or Ctrl + L) to type a path: `~`, relative paths and `file://`
  addresses work, and a file's path opens it. **Search** is to its right: it
  looks through the folder and every folder below it as you type (anywhere in
  a name, ignoring case, or a pattern with `*` and `?`), nearest first,
  with each result's folder in a column of its own.
- **Scrolling**: a notch of the wheel is three rows, gone to smoothly, and up to
  three times that when it is spun; a
  touchpad's fingers move the files with them, and they run on when let go.
  Where there is more than fits, a scroll bar beside the files stays in sight, to
  drag or to click in.
- **The navigation pane**: Home; the folders pinned to Quick access; **This
  PC** with each drive under it; Network when there are network drives; and the
  **Recycle Bin**.
  Drag its edge to make it wider.
- **Home** is Quick access (Desktop, Downloads, Documents, Pictures, Music and
  Videos to begin with; pin and unpin from any folder's right-click menu),
  **Favorites** (files and folders added from their right-click menu) and
  **Recent**, the files opened lately, from
  `~/.local/share/recently-used.xbel`.
- **The right-click menu** is Windows 11's: Cut, Copy, Rename, Share and
  Delete as icons along its top, then Open, *Open in new window* (a folder),
  **Open with** ▸ (the apps whose desktop entries open the type, the default
  first, and *Choose default apps*), *Edit in …* (a text file, in Omarchy's
  default editor), **Extract all** (an archive, into a folder named after
  it), *Troubleshoot compatibility* (a Windows program), *Pin to Quick
  access*, **Pin to Start** (a launcher for it among Start's pins), **Add to
  Favorites**, **Compress to** ▸ ZIP, 7z, TAR, TAR.GZ, TAR.XZ or TAR.ZST
  (`bsdtar`, beside the first, named after it), *Copy as path* (Ctrl +
  Shift + C) and *Properties*; then the apps that open files and folders,
  **Open with Code** (and VSCodium, Cursor, Windsurf, Zed, Sublime Text or
  Kate where they are installed) and commands of your own, *Open in
  Terminal*, *Delete permanently* (which Windows doesn't have), and **Show
  more options**. That is the full menu, as Windows 10 had it, with **Send
  to** ▸ (Compressed folder, Desktop as a shortcut, Documents, LocalSend, and
  drives that can be taken out) and **Create shortcut**; Shift + right-click
  and Shift + F10 open it at once. *Share* sends with LocalSend
  (`omarchy share`). **Settings › System › File Explorer** has the menu's
  settings: the full menu at once, Delete permanently, which editors show,
  your own commands (`{path}` for each item, quoted), and file extensions and
  hidden files. Left out, with nothing behind them here: *Give access to*,
  *Restore previous versions* (snapper keeps the system's, not your files)
  and *Run as administrator*.
- **This PC** is every drive with how full it is (a bar, red once 90 % full,
  and "X free of Y"), then network locations: the same list as This PC in
  Files. A drive that isn't mounted is mounted when opened (`udisksctl`, so
  polkit asks for a password where it must). Right-click a removable drive to
  eject it.
- **Folders**, in any view. Pictures show as thumbnails in the bigger views;
  hidden items and what is cut are drawn faded. Select as on Windows: click,
  Ctrl + click, Shift + click, a box drawn over the background, Ctrl + A, the
  arrows, Home, End, Page Up/Down, or the first letters of a name. Ctrl +
  wheel makes the icons bigger or smaller.
- **Group by** (under Sort, and in the background's right-click menu): name,
  date modified, type or size, and which group comes first, in every view.
  The headings are Windows' (*Today*, *Last week*; *Tiny* to *Gigantic*;
  *A – H*), each with its count. Click one to select what is under it, its
  arrow (or a double click) to fold it; the arrow keys go through the headings
  too, ← and → folding them, Space selecting. Sorting is within each group.
  (`foldergroups.*` says which group and lays them out, making only what is on
  screen; `FeGroups.qml` shows it. Grouped, List runs across, then down.)
- **Details' columns**, as Windows has them: click a heading to sort by it,
  drag its edge to resize it (Name too; a double click on an edge puts the
  width back), drag the heading itself to move the column, and
  right-click the headings to choose which show: Date modified, Type and Size
  (and Folder, in search results) to begin with; Date created, Extension,
  Owner and Permissions besides. *Reset columns* puts them back. The columns
  are kept; wider than the window, they scroll sideways (Shift + wheel).
- **Changing things**: a new folder or text document is named where it is,
  as is a rename (F2, or a second, slower click on the name of what is
  selected, as in Windows; the name is selected without its extension). Cut, Copy
  and Paste use the clipboard Files and GNOME's Files use, so files go
  between them. Pasting where things of the same names are asks: replace,
  skip, or keep both ("name (2)"); into the same folder, a copy is "name -
  Copy". Copies, moves and deletes that take more than a moment have
  Windows' window ("21% complete"): a bar, or with More details a graph of the
  speed, the time and the items left; Pause and Cancel. It goes on with File
  Explorer closed, and the desktop has it too. A folder can't go into itself. **Delete** moves to
  the Recycle Bin, and **Shift + Delete** asks,
  then deletes outright, as does anything on a drive without a trash.
- **Network drives.** Right-click This PC (at the left, or between its drives)
  and *Add a network drive…*: **SFTP** with an SSH host from `~/.ssh/config` (its
  key, user and port come with it) or a server, user name and password, and
  **FTP**, plain or with TLS. A saved password is in the login keyring; without
  one it is asked for on connecting. They are kept in
  `~/.config/omarchy-windows-like/network-drives.json`, never with a password,
  and are under *Network locations* whether connected or not; their right-click
  menu connects, disconnects, changes and removes them. While one connects, the
  its row turns a wheel and the status bar says so, with a button to give up; go somewhere else meanwhile and
  the window stays there. gvfs connects them, so
  other programs open files there too. Copying goes with many requests under
  way, small files several at once, and a big one gets its name on the server
  only once it is whole.
- **Its own connection to an SFTP server** (sftp.h). What every program does in
  gvfs's folders goes through one process, and a search of the whole computer
  (`find /`) can leave that stuck with the server as well as ever. So File
  Explorer lists, searches, copies, renames and deletes over a connection of its
  own: another channel of gvfs's login, which asks for no password again, or,
  where that is stuck or gone, a login by key. Where neither can be had (a server
  that takes a password only, once gvfs's login is gone), and for FTP and shares,
  it goes through gvfs as before. Opening a file in another program, a terminal
  there, previews and checksums need gvfs's folders, and say so when they don't
  answer.
- **Paths on a network drive** are written `sftp://home/srv/files` (`ftp://…`
  for FTP), in the address bar and by *Copy as path*. Right-click the address
  bar, a file or the drive, *Copy path as*, for the other ways: for scp and rsync
  (`home:/srv/files`), as it is on the server (`/srv/files`), or the long path
  where programs here find it (`/run/user/…/gvfs/…`). Any of them typed into the
  address bar but the server's own path goes there, connecting first; a server
  that isn't on the list is offered to be added.
- **The tree at the left.** Each drive, and each folder in it, opens to its
  folders with the arrow before it or a double click; a right-click has Open in
  new tab, Pin to Quick access and the rest, and files can be dropped on any.
  What is open is kept for next time.
- **Archives** being made or extracted are in the same window as copies, with
  Pause and Cancel.
- **Undo and redo** (Ctrl + Z, Ctrl + Y, and *Undo Move* and the like in the
  right-click menu of a folder's or the desktop's empty space): moves, copies,
  renames, new things and deletes, the last 50 of the window they were done in
  (undohistory.h). Undoing a copy or a new file puts it in the Recycle Bin, and
  nothing is written over: what isn't where it was left, or whose old name is
  taken, stays as it is and the window says so. Not undone: what replaced or
  merged into something, compressing and extracting, and deleting for good.
- **The Recycle Bin** (in the sidebar, *Recycle Bin* in the address bar, or
  `--file-explorer recycle-bin`) is freedesktop.org's trash, the one Files and
  `gio trash` use: your home's and those of every mounted drive (`.Trash/<uid>`
  and `.Trash-<uid>`), as one list with Name, Original location, Date deleted,
  Type and Size to sort by. *Empty Recycle Bin* and *Restore the selected
  items* / *Restore all items* are in the command bar; right-click for Restore,
  Cut (to paste it elsewhere), Delete (for good, which asks) and Properties.
  Restoring makes the folder again if it is gone, and asks when something else
  has the place: replace it (it goes to the bin in turn), skip, or keep both.
  What a drive's trash says is not trusted: it can only put things back on that
  drive, and deleting never follows a link. A network drive that doesn't answer
  keeps nothing else waiting (recyclebin.h).
- **Dragging files**, as in Windows: out of the list (one, or all that is
  selected) into another File Explorer window, onto the desktop or into
  another app, and from other apps into it. They can be dropped on the open
  folder, a folder in the list, a pinned folder or drive in the navigation
  pane, and a folder of the address bar; what would be dropped on lights up,
  and beside the pointer it says what will happen (*Move to Documents*). On
  the same drive files move, to another they are copied; **Ctrl** copies,
  **Shift** moves, **Alt** (or Ctrl + Shift) makes a shortcut, **Esc** stops.
  Names that are there already are asked about, as in pasting; dropped where
  they are, nothing happens. Resting on a folder or a place for a second opens
  it, and near an edge the list scrolls. Another app is offered a copy, and a
  web address dropped here isn't taken. (`filedrag.*` starts drags and
  decides; `FeDrops.qml` takes them in, for each of its `places`.)
- **Get Info** (Properties: Alt + Enter, Ctrl + I, or the right-click menu)
  is a window of its own for each thing, as on a Mac: narrow and tall, the
  same size whatever is open in it (the page scrolls), and read top to
  bottom: the item (click its name, or F2, to rename it there, extension and
  all), its size and when it changed; a small **preview** (a
  picture, a frame of a video and a song's cover with `ffmpeg`, a PDF's first
  page on white paper as its viewer shows it, the first lines of a text or
  code file); then sections that open and close, each remembered:
  - **General**: the kind (and MIME type), size and size on disk (in bytes
    too), what a folder contains (counted as you watch), where it is (with
    *Show in File Explorer*), a link's target, what opens it, and when it was
    created, modified, last opened and changed.
  - **More Info**: a picture's dimensions and megapixels; for music and video
    (with `ffprobe`) the length, title, artists, album, year, genre, track,
    frame size and rate, the codecs and the bit rate.
  - **Sharing & Permissions**: read, write and run (or enter, for a folder)
    for the owner, the group and everyone, as boxes the owner can tick, with
    `rw-r--r--` and `644` under them.
  - **Drive**: the drive it is on, its file system and device, and the space
    free, with a bar.
  - **Checksum**: SHA-256 on request.

  A drive's Get Info has its kind, file system, where it is mounted, its
  device, disk and connection, and its space with Windows' ring; past eight
  items, one window sums them up. Esc or Ctrl + W closes it. The windows float
  on any workspace (`… Info`, a rule in hypr/windows-like.lua).
  `windows-like-settings --info <file>…` opens them on their own.
- **The preview pane** (Alt + P, or *View › Show › Preview pane*) is at the
  right of the list: the one file selected in the tab, as Get Info previews it
  but as big as the pane, with its type, size, date and dimensions or length
  under it. It is made in the background once the selection has rested on a
  file, never for pictures and documents over 100 MB. Drag its edge to resize
  it; it hides by itself while the window is too narrow for it.
- **The status bar**: how many items (and of how many, when filtered), how
  many are selected and their size, a search's progress,
  and Details / Large icons at its right end, as in Windows.

**Open folders with** (Settings > Plugin > Configuration > Windows & tabs,
`files.fileManager`) picks File Explorer (the default once it is installed)
or Omarchy's Files for folders everywhere: `omarchy-windows-like apply`
makes it the default app for folders (`xdg-mime`, putting back what was
there when Files is picked again), Super + E opens it, and apps' *Show in
folder* (`org.freedesktop.FileManager1` on D-Bus) goes to it: a service file
in `~/.local/share/dbus-1/services` takes the name over from Files' while File
Explorer is picked, and starts `windows-like-settings --file-manager-service`,
which opens the window (with the file selected) and goes after a minute idle.
Omarchy's Super + Shift + F (and Super + Alt + Shift + F, in the focused
terminal's folder) open File Explorer too.

**Shortcuts.** **New › Shortcut**, here and on the desktop, is Windows' Create
Shortcut wizard: what to open (a file, a folder, a program or a command with
its arguments, or a web address; **Browse…** picks one), then its name. A file
or a folder gets a link; a program or an address a `.desktop` file, with the
program's own icon when it is installed. Both show with an arrow in the corner,
and the `.desktop` ones by their name, which F2 changes. Opening one starts the
program (`gio launch`) or the browser; Get Info has its target. A `.desktop`
file that isn't executable, as a downloaded one isn't, shows as the plain file
it is and **asks before it runs anything**, with the command it would run:
*Allow launching* makes it executable, and it isn't asked about again. (Those
installed in an `applications` folder are trusted. A web shortcut opens only
http and https addresses.)

**The Run box** (`windows-like-settings --run`, Super + R on a Windows
workspace) is Windows' Win + R, at the bottom left of the screen in use. What is
typed is read as the shortcut wizard reads it; a command's words go to the
program as they are, never through a shell, and one that has no window runs in
a terminal. The last 26 are kept in
`~/.local/state/omarchy-windows-like/run-history.json`.

**Open and Save As dialogs.** With File Explorer picked, every app's file
dialog is File Explorer, laid out as Windows' Open and Save As: the address
row, the navigation pane and the folder, and at the bottom the file name, the
type (the app's filters), the app's own choices, and Open / Save / Select
Folder and Cancel. Double-clicking a file chooses it; a folder's name or a
path typed in the name box goes there; Save asks before replacing a file
(*No* is the default) and adds the type's extension to a name without one. A
dialog starts in the folder the app names, else where that app chose from
last (`file-chooser.ini`), else Downloads to save and home to open. It is
an xdg-desktop-portal FileChooser backend (`windowslike.portal`, named as the config names it, started
by D-Bus as `windows-like-settings --file-chooser-service`), so the request's
reply waits for the dialog. `omarchy-windows-like apply` puts it first in
`~/.config/xdg-desktop-portal/hyprland-portals.conf`
(`org.freedesktop.impl.portal.FileChooser=windowslike;…`, what was there
before kept after it and put back when Files is picked) and restarts the
portal when that changed. The portal waits for the service as it starts, so
the service asks the portal nothing then (no Qt platform theme). GTK 3 apps, Firefox and Electron apps only ask the
portal with `GTK_USE_PORTAL=1`, and GTK 4 apps with `GDK_DEBUG=portals`:
apply sets both for the session (`systemctl --user set-environment`) and
from the next login (`~/.config/uwsm/env.d/50-windows-like-file-chooser`).
Chrome and Qt apps (through Omarchy's qtengine theme) ask the portal anyway.
`--file-chooser-demo open|save|folder --screenshot <file.png>` shows one
without D-Bus.

The window's choices (view, sort and group, hidden items, extensions, columns, the pane
and its width), Get Info's open sections and Quick access are kept in
`~/.config/omarchy-windows-like/file-explorer.ini`. Ctrl + N opens another
window; `--file-explorer this-pc` starts at This PC. All windows are in one
program (`src/explorerwindow.*`): started again, it hands the folder to the one
running, which opens it in a quarter of the time and for some 20 MB instead of
200. Where that one is stuck or is an older build, the new one runs by itself.
Menus and dialogs are made when first opened and let go of 20 seconds after
(`src/FeLater.qml`), and icons are one object each (`src/iconitem.*`).
Its tabs are all in the one window and share what it has loaded, so one more
takes a few milliseconds and next to no memory.

**Tabs in the title bar, for any app here:** `src/titletabs.h` tells a window's
own tabs to the plugin, which draws them in the title bar beside foot's (each of
those a window) and says what is done to them: `show(window, tabs, current)`
when they change, and a signal for each of select, close, new, move, detach
(dragged out), adopt (dropped here from another window) and leave. Where
`available` is false (no plugin, or its tabs off) the window shows them itself.
What goes between the two is in `native/drag-events/apptabs.cpp`, so a program
that isn't made with Qt can do the same.

In the code, the window (`FileExplorer.qml`) always is the tab in front:
`location`, the histories, `viewMode`, the selection and `folder` are that
tab's. `FeTabs.qml` keeps the others', swapping them in with `takeTab()` and
`putTab()` (what a tab should keep of its own goes there) and
`FolderModel.exchange()`, and `FeTabStrip.qml` draws them. `openTab(folder,
background)` opens one.

What isn't there: network discovery, and the details pane (Get Info has what
it shows).

## The desktop

**The desktop** (`windows-like-settings --desktop`) puts the Desktop folder's
files on the desktop, as Windows 11 does: icons over the wallpaper and under
every window, down the left in columns on the main screen, labelled in white.
It is the desktop folder from `xdg-user-dir DESKTOP`, or `~/Desktop` when that
is your home folder (as Omarchy sets it), made if it isn't there. Files copied
in show at once.

- **Icons stay where they're put:** drag one (or a rubber-band selection) to
  any cell; onto a taken one it goes to the next free cell below; onto a
  folder it moves into it. Dragged over a window, it goes there, and files
  dragged here from a window or another app land where they are dropped
  (File Explorer's *Dragging files*). Click, Ctrl + click and drag over empty space
  select; double-click opens (folders in File Explorer); F2 renames in
  place.
- **The Recycle Bin** is an icon among them, with paper in it when there is
  something in it: double-click opens it in File Explorer, right-click empties
  it, and files dropped on it are deleted. It moves like the others but can't be
  renamed or deleted; **View › Show Recycle Bin** hides it (`recycleBin` under
  `[desktop]`).
- **Right-click an icon** for File Explorer's own menus (Windows 11's, and
  the classic one with Shift or *Show more options*).
- **Right-click the desktop** for Windows 11's menu: **View** (Large, Medium,
  Small icons, Ctrl + Shift + 2/3/4; Auto arrange icons; Align icons to grid;
  Show desktop icons), **Sort by** (Name, Size, Item type, Date modified:
  lined up once, as Windows does), Refresh, Paste, **New** (Folder,
  Shortcut, Text Document, Compressed (zipped) Folder, placed where you right-clicked and
  named at once), **Explore background** (Omarchy's background picker),
  **Next background**, **Display settings**, **Personalize**, your editors and
  Open in Terminal, and **Show more options** (the classic menu).
- The keys File Explorer has: Delete, Shift + Delete, Ctrl + Z, Y, C, X, V, A,
  Ctrl + Shift + N, Enter, Alt + Enter, Ctrl + Shift + C, F5, Shift + F10.
- Double-click empty space for Omarchy's background picker, as before.
- A click on the desktop gives it the keyboard; it goes back to your windows as
  the pointer leaves, or as a window is clicked, opened or brought forward.

The shell plugin starts it on a bottom layer (layer-shell) of every screen and
again if it stops; **Personalization > Desktop icons** turns it off
(`desktop.enabled`). Where the icons are and the View choices are kept with
File Explorer's in `file-explorer.ini`, under `[desktop]` (`screen=` picks
the screen for the icons). Not there: Bitmap image under New.

## Task Manager

**Task Manager** (`windows-like-settings --task-manager`, its own launcher
entry; **Ctrl + Shift + Esc**, or *Task Manager* in the taskbar's right-click
menu) is Windows 11's, for what Linux can tell, and is built the way Settings
is: the pages down the left (Processes, Performance, Startup apps, Users,
Details, Services, and Settings at the bottom), its name and search across the
top, and the page on a card beside them with its commands along the card's
top (Run new task, End task, Efficiency mode, View; what doesn't fit goes
under ⋯). In a narrow window the pages are icons alone and ≡ opens them over
the page, so it fits half of a small screen. Lists scroll and spring back at
their ends as Settings' pages do, and sideways when their columns are wider
than the window. Started again, it brings the one already open to the front.

- **Processes**, grouped as Windows groups them:
  - **Apps**: whatever has a window (Hyprland is asked), named and drawn as
    its desktop entry says, with every process it started inside it; a
    program started from another app's window (a browser from a terminal) is
    an app of its own. Open one (the arrow, double-click, →) for its
    processes, a window by its title.
  - **Background processes**: the rest of what is yours, each with its
    helpers.
  - **System processes**: other users' (root's services), and the kernel's
    threads as one row, *Linux kernel*.

  Over each resource column is the whole computer's figure, and every cell is
  shaded by how much it is. **CPU** is the share of all processors together,
  as on Windows. **Memory** is the process's alone (resident less shared, like
  Windows' private working set). **Disk** is what it read and wrote in the
  last second, which Linux tells only about your own processes. **Network**
  is what your processes' TCP connections sent and received (from `ss`):
  Linux counts no other traffic by process, so streaming over UDP or QUIC
  isn't in it, and its heading says so. **GPU** and **GPU engine** ("GPU 0 -
  3D") are how busy a process keeps a graphics card: NVIDIA's through
  `nvidia-smi pmon`, the others through what their drivers write in
  `/proc/<pid>/fdinfo` (amdgpu, i915, xe). A right-click on the headings
  ticks columns on and off: Type, Status, Publisher (where its package comes
  from: Arch Linux, Omarchy, or *AUR or local*, asked of pacman), PID,
  Process name, Command line, CPU, Memory, Disk, Network, GPU, GPU engine,
  and **Resource values** ▸ Memory, Disk, Network ▸ Values or Percents.
  **View** groups by type or not, and opens or closes every group.

  *End task* (Delete) asks the group's processes to close; *End task now*
  (Shift + Delete) ends them outright, and *End process tree* ends one and
  everything it started. A process that isn't yours is ended through
  `pkexec`, which asks for your password; one that would take the session
  or the system with it (Hyprland, systemd, anything of the system's) asks
  first. **Efficiency mode** (a leaf in Status) gives your own processes the
  processor only when nothing else wants it: systemd's `CPUWeight=idle` on
  what they run in, and a scope of their own first when they share it with
  others; it asks first, unless *Ask me before applying Efficiency mode* is
  off. The right-click menu also has *Switch to*, *Go to details*, *Open
  file location*, *Search online* and *Properties* (File Explorer's Get Info
  on the program). *Run new task* (Ctrl + N) runs a command as typed, or
  with administrative privileges through `pkexec`.
- **Performance**: each device down the left with a small graph of its last
  minute, and the one picked on the right, with its graphs, the figures now
  and what it is. A right-click on a graph: *Change graph to* ▸ Overall
  utilization or Logical processors, *Show kernel times* (the kernel's part,
  shaded darker), *Graph summary view* (the graphs alone, the window's frame
  put away; double-click or Esc for the rest), *View* ▸ another device, and
  *Copy* (Ctrl + C: the device's figures as text).
  - **CPU**: utilization as one graph or one for each logical processor;
    speed, processes, threads, handles (open files), up time; sockets, cores,
    logical processors, virtualization and the caches.
  - **Memory**: in use over the last minute, and its composition (in use,
    modified, standby, free); available, committed, cached and swap.
  - **Disk N**: active time and transfer rate (read, and write dashed);
    response time, capacity, model, type and whether the system is on it.
    Loop devices, zram and volumes made of other disks are left out.
  - **Ethernet / Wi-Fi**: throughput (receive, and send dashed), in bits as
    Windows counts it; the adapter, link speed and addresses. Only real
    adapters that are connected.
  - **GPU N**: utilization and dedicated memory (and shared memory where the
    card has it), temperature, power draw, fan, video encode and decode, the
    driver and where the card is. NVIDIA cards are read from `nvidia-smi`
    (one is kept running while Task Manager is open), AMD cards from `/sys`.
    Intel cards say neither how busy they are nor their memory there, and
    are left out.

  Each kind of device is drawn in a color of the Omarchy theme (blue,
  magenta, green, yellow, cyan), or its accent where the theme has none.
- **Startup apps**: what starts when you sign in, from the places Settings'
  Startup apps page reads (Hyprland's autostart, the autostart folders, your
  systemd services), with its publisher, whether it is enabled and how it
  starts; *Running now*, *Description* and *Command line* can be ticked on.
  *Enable* and *Disable* change it where it is written; *Properties* is Get
  Info on that file. **Last BIOS time** is how long the firmware took at the
  last start (systemd's firmware and boot loader timestamps), where the
  firmware says. Windows' *Startup impact* is left out: it is measured at
  sign-in, and nothing here measures that.
- **Users**: each person with an account who has anything running, what all
  of it uses, and opened, their processes; *Sign out* for your own, and
  *Manage user accounts* (Settings' Accounts).
- **Details**: every process on its own line with its PID, status, user,
  CPU, memory and description (its package's); Parent PID, Base priority,
  threads, disk, network, GPU, GPU engine, dedicated GPU memory, publisher,
  package, image path name and command line can be ticked on. *Set priority*
  ▸ High … Low (`setpriority` for every thread; higher than it was asks for
  your password through `pkexec renice`), *End process tree*, *Efficiency
  mode* and *Properties*.
- **Services**: systemd's services, the system's and your own, with whether
  each is running, and Start, Stop and Restart (a system service asks for
  your password the usual way).
- **Settings**: the page it opens on, the real time update speed (High,
  every half second; Normal; Low, every four seconds; Paused), grouping by
  type, and whether efficiency mode asks first.
- **Columns, as on Windows**, on every table: drag the line at the end of a
  heading to make its column wider or narrower (double-click it for the
  width it began with), and right-click the headings to tick which columns
  show. Kept between runs, with Task Manager's settings, in
  `~/.config/omarchy-windows-like/task-manager.ini`.

What isn't there: **App history**, as Linux keeps no record of what each app
used before Task Manager was opened; *Power usage* and *Power usage trend*,
which nothing measures by process here; and *Startup impact*.

## Install

```sh
omarchy-windows-like install-app     # or: app/bin/install
```

It builds the app and installs it as an Arch package (`makepkg -fsi`, which
asks for your password), so **Settings**, **File Explorer**, **This PC** and
**Task Manager** appear in the launcher and in Start. The package, binary and Settings' desktop
entry keep the id `windows-like-settings`, so pins and Start's settings button
keep working; File Explorer's entry is `windows-like-file-explorer`, This PC's
(which opens Files) `windows-like-this-pc` and Task Manager
`windows-like-task-manager`.

## Shortcuts

| Key | Action |
|---|---|
| Ctrl + F | Find a setting (↑ ↓ to choose, Enter to open, Esc to clear) |
| Ctrl + 1 … 9 | Go to a category (Home, System, Bluetooth & devices, …) |
| Ctrl + Tab, Ctrl + Shift + Tab | Next / previous category |
| Alt + ← | Back |
| Space | Toggle the focused setting |
| ? | Show or hide the shortcuts |
| Ctrl + Q | Quit |

In File Explorer (F1 shows them):

| Key | Action |
|---|---|
| Alt + ←, Alt + → | Back, forward |
| Alt + ↑, Backspace | Up a folder |
| Ctrl + L, Alt + D, F4 | Type an address |
| Ctrl + F, Ctrl + E, F3 | Search (Esc to clear) |
| Enter; Alt + Enter, Ctrl + I | Open; Get Info |
| F2 | Rename |
| Ctrl + Shift + N | New folder |
| Ctrl + C, Ctrl + X, Ctrl + V | Copy, cut, paste |
| Delete, Shift + Delete | Move to the Trash; delete permanently |
| Ctrl + A | Select all |
| Ctrl + H | Show or hide hidden items |
| Alt + P | Show or hide the preview pane |
| Ctrl + Shift + 2 … 7 | Large icons, Medium, Small, List, Details, Tiles |
| Ctrl + wheel, Ctrl + + / − | Bigger or smaller icons |
| F5, Ctrl + R | Refresh |
| Ctrl + N | New window |
| Ctrl + T, Ctrl + W | New tab; close the tab (the last one closes the window) |
| Ctrl + Tab, Ctrl + Shift + Tab | Next / previous tab |
| Ctrl + 1 … 9 | Go to that tab |
| Ctrl + Shift + T | Open the last tab closed again |
| Ctrl + Shift + Page Up, Page Down | Move the tab along the strip |
| Menu | The right-click menu |
| Shift + F10, Shift + right-click | The full right-click menu (Show more options) |
| Ctrl + Shift + C | Copy as path |

In Task Manager:

| Key | Action |
|---|---|
| Ctrl + 1 … 7 | Processes, Performance, Startup apps, Users, Details, Services, Settings |
| Ctrl + Tab, Ctrl + Shift + Tab | Next / previous page |
| Ctrl + F | Search by name, publisher or PID (Esc to clear) |
| Ctrl + N | Run new task |
| ↑ ↓ | Move through the list (or the devices on Performance) |
| → ← , Enter | Open / close a group |
| Delete, Shift + Delete | End task; end it outright |
| Menu, Shift + F10 | Switch to, End task, Efficiency mode, Go to details, Properties |
| Ctrl + C | Copy a device's figures, on Performance |
| F5 | Refresh now |
| ? | Show or hide the shortcuts |
| Q | Quit |

## Development

```sh
bin/build    # build/windows-like-settings
bin/test     # Qt tests, offscreen (fake hyprctl, lsblk, udisksctl, omarchy-windows-like and the rest: no real display, drive or Windows program is touched)
python -I tests/test_nautilus_extension.py   # the Nautilus extension alone (bin/test runs it too)
python -I tests/test_folio_plugin.py         # the Folio plugin alone (bin/test runs it too)
python -I tests/onscreen.py [pages|files|taskmanager|explorer|all] [folder]   # screenshots from a real compositor, see below
python -I tests/dialogs_onscreen.py ../native/drag-events/drag-events.so [folder]   # every kind of dialog (AppDialog.qml): a window of its own, in the middle of its app, in front; and drop-downs
python -I tests/network_addresses.py [dir]   # the addresses of what is on one: shown, typed, copied
python -I tests/network_drives.py [test...]   # network drives against an SFTP and an FTP server of the test's own, every file compared, and with gvfs stuck
python -I tests/frozen_drive.py [dir]   # File Explorer with gvfs stuck (the drive goes on), then with the server silent (the window does)
python -I tests/network_onscreen.py [folder]   # the same in File Explorer: added, signed in to, copied from and to
python -I tests/transfer_onscreen.py [folder] [theme folder]   # the window for files being copied, File Explorer's and the desktop's
python -I tests/scrolling_onscreen.py [folder]   # a folder of thousands scrolled with the wheel, a touchpad and the scroll bar
python -I tests/explorer_windows.py [folder]   # File Explorer's windows, all in one program: opened, closed, one stuck, a copy that goes on, and the memory they take
python -I tests/explorer_tabs.py [folder] [theme]   # File Explorer's tabs with a real pointer and keyboard, in the same kind of compositor
```

C++ reads and writes the settings and runs `apply` (`src/backend.*`), asks
Hyprland about the monitors, sets them, and saves their rules
(`src/monitors.*`; the arrangement arithmetic, snapping a dragged display and
what each multiple-displays choice sets, is `src/DisplayLayout.js`, which the
tests run too), and finds
This PC's drives (`src/drives.*`: `lsblk -J` for the drives, which gives the
whole disk, partition, LUKS and LVM tree with labels, partition types, mount
points and space in one call and is easy to test against canned output in
`tests/data/`; `findmnt` and gvfs's FUSE folder for network locations), and
asks `omarchy-windows-like compat` about Windows programs and has it do
things (`src/compat.*`: questions side by side, things that change something
one after another, programs and the install terminal started and left alone;
the tests run it against `tests/data/fake-compat.sh`). Task Manager reads
`/proc` and `/sys` itself (`src/procfs.*` for the text of the files,
`src/processes.*` for the processes and how they group, `src/procextras.*`
for what `ss`, `nvidia-smi pmon`, the drivers' fdinfo and pacman say about
them, `src/tmstartup.*` for Startup apps, `src/performance.*`
for the devices and their last minute, `src/services.*` for systemctl), and
hands its lists to QML through `src/rowmodel.*`, which changes only the rows
that differ so a list refreshed every second keeps its place; its window is
`src/TaskManager.qml` and the `src/Tm*.qml` beside it, and its tests
(`tests/task-manager_tests.cpp`) run it on a made-up `/proc` and `/sys`. The window that shows
while Windows is set up is `src/setup.*` and `src/SetupProgress.qml`. The
Files extension's test loads it as Files does and gives it real files with
the mark, in a temporary folder under `~/.cache`. With
`OMARCHY_WINDOWS_LIKE_ROOT` set to a checkout, its `bin/omarchy-windows-like`
is the one asked. QML
is the window (`src/Main.qml`), a page per file (`src/*Page.qml`) built from
cards (`src/SettingsCard.qml` and the switch, choice, slider and link cards
on it). The theme and language handling follow Omarchy's own apps (Omacut,
Monologue).

**Seeing it on a screen.** `tests/onscreen.py` runs the built app, and Files
with the plugin, inside a disposable nested Hyprland (the repository's
`tests/nested.py`) and takes screenshots with grim, into
`~/.cache/owl-verify/onscreen` unless told otherwise. `pages` is the
Compatibility page top to bottom, Installed programs, the list of what a
program left behind, Separate Windows, a program's options and the Setting up
Windows window, against the stand-in command. `files` is Files itself: a
file a Windows program made (the details row, the right-click entry, which
it then chooses and checks how Settings was started), the This PC section,
and an `.exe` opened with Enter, which goes through the real runner and the
Wine layer into a throwaway Windows (the prompt, then Setting up Windows).
`taskmanager` is Task Manager on what is really running: Processes (and a
group opened, a search and a row's menu), each device on Performance,
Startup apps, Users, Details, Services, Settings, Run new task and the
shortcuts.
The nested compositor runs headless, so nothing opens on the screen in use;
the home is a temporary folder under `~/.cache`, Files runs on a session bus
of its own, and no X display is passed on. It needs `bin/build` to have run,
and Hyprland, grim, wtype and (for `files`) folio and wine.

To add a category, add it to `categories` in `Main.qml` and add its page to
`pages` there with the same `pageId`; a page under it names it as its
`parentId`. Search finds every card on every page by itself.
