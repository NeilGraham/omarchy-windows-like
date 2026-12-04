# A stand-in for omarchy-windows-like in the app's tests (the tests put
# "#!/bin/sh" before it and their own folder in place of @DIR@): it answers
# each question with the shape the real command prints, and writes down
# everything it's asked. No Wine, no downloads, nothing outside @DIR@.
echo "$*" >> '@DIR@/compat.log'
case "$*" in
  'compat status --json') cat '@DIR@/status.json' ;;
  'compat layers --json') echo '[{"id": "proton", "label": "Proton", "kind": "proton", "available": true, "reason": ""},
    {"id": "proton-ge", "label": "Proton-GE", "kind": "proton", "available": true, "reason": ""},
    {"id": "wine", "label": "Wine", "kind": "wine", "available": false, "reason": "wine isn'"'"'t installed"}]' ;;
  'compat versions --json'|'compat versions --json --refresh') echo '[
    {"name": "UMU-Proton-11.0-2e", "layer": "proton", "kind": "proton", "path": "/steam/UMU-Proton-11.0-2e", "size": 1503238553, "source": "umu", "installed": true, "current": true},
    {"name": "GE-Proton11-16", "layer": "proton-ge", "kind": "proton", "path": "", "size": 0, "source": "github", "installed": false, "current": false},
    {"name": "GE-Proton11-15", "layer": "proton-ge", "kind": "proton", "path": "/steam/GE-Proton11-15", "size": 1288490188, "source": "github", "installed": true, "current": false}]' ;;
  'compat programs --json') echo '[
    {"id": "7zip", "name": "7-Zip", "publisher": "Igor Pavlov", "version": "24.09", "installDir": "/home/me/Programs/7-Zip", "size": 5242880, "installed": true, "entries": ["windows-like-app-7-zip"], "canUninstall": true, "files": 12, "environment": ""},
    {"id": "notepad", "name": "Notepad++", "publisher": "", "version": "", "installDir": "", "size": 2048, "installed": false, "entries": [], "canUninstall": false, "files": 1, "environment": ""},
    {"id": "oldgame", "name": "Old Game", "publisher": "Games Inc", "version": "1.0", "installDir": "", "size": 1048576, "installed": true, "entries": ["windows-like-app-old-game"], "canUninstall": true, "files": 3, "environment": "old-game"}]' ;;
  'compat environments --json') echo '[{"name": "old-game", "path": "@DIR@/environments/old-game", "size": 269484032, "layer": "wine", "version": "latest", "programs": ["oldgame"], "running": false},
    {"name": "busy", "path": "@DIR@/environments/busy", "size": 1024, "layer": "proton-ge", "version": "GE-Proton11-15", "programs": [], "running": true}]' ;;
  'compat leftovers notepad --json'|'compat leftovers 7zip --json') echo '{"groups": [
    {"key": "data", "label": "Program data", "path": "/home/me/.local/share/windows/roaming/Notepad++", "count": 2, "size": 2048, "removable": true,
     "files": [{"path": "/home/me/.local/share/windows/roaming/Notepad++/config.xml", "size": 1536}, {"path": "/home/me/.local/share/windows/roaming/Notepad++/session.xml", "size": 512}]},
    {"key": "data", "label": "Program data", "path": "/home/me/.local/share/windows/local/Notepad++", "count": 1, "size": 1024, "removable": true, "files": [{"path": "/home/me/.local/share/windows/local/Notepad++/cache.bin", "size": 1024}]},
    {"key": "programs", "label": "Programs", "path": "/home/me/Programs/Notepad++", "count": 1, "size": 512, "removable": true, "files": [{"path": "/home/me/Programs/Notepad++/updater.log", "size": 512}]},
    {"key": "saves", "label": "Saves", "path": "/home/me/Games/Saves/Notepad++", "count": 1, "size": 4096, "removable": false, "files": [{"path": "/home/me/Games/Saves/Notepad++/notes.sav", "size": 4096}]},
    {"key": "documents", "label": "Documents", "path": "/home/me/Documents", "count": 1, "size": 100, "removable": false, "files": [{"path": "/home/me/Documents/list.txt", "size": 100}]}]}' ;;
  'compat leftovers '*' --json') echo '{"groups": []}' ;;
  'compat snapshots --json') echo '[{"id": "20261204-070000", "label": "Before 7-Zip", "date": "2026-12-04T07:00:00", "size": 269484032, "layer": "proton"},
    {"id": "20261203-120000", "label": "", "date": "2026-12-03T12:00:00", "size": 269484032, "layer": "proton"}]' ;;
  'compat files 7zip --json') echo '{"groups": [
    {"key": "programs", "label": "Programs", "path": "/home/me/Programs/7-Zip", "count": 2, "size": 5241344,
     "files": [{"path": "/home/me/Programs/7-Zip/7z.exe", "size": 1536}, {"path": "/home/me/Programs/7-Zip/7z.dll", "size": 5239808}]},
    {"key": "data", "label": "Program data", "path": "/home/me/.local/share/windows/roaming/7-Zip", "count": 1, "size": 1536,
     "files": [{"path": "/home/me/.local/share/windows/roaming/7-Zip/settings.ini", "size": 1536}]}],
    "registry": ["HKEY_LOCAL_MACHINE\\Software\\7-Zip"]}' ;;
  'compat files '*) echo '{"groups": [], "registry": []}' ;;
  'compat versions download '*) sleep 0.3 ;;
  'compat versions remove in-use') echo 'Checking…' >&2; echo 'in-use is the version in use.' >&2; exit 1 ;;
esac
