# A "Windows program: <name>" item in Files' right-click menu on a file that
# a Windows program created, opening what that program made in Settings >
# Compatibility. omarchy-windows-like marks such files with the extended
# attribute user.windows-like.program=<id> as it records each run, so the
# file itself says where it came from. Loaded only where nautilus-python is
# installed.
import json
import os
import shutil
import subprocess

from gi import require_version

require_version("Nautilus", "4.1")

from gi.repository import GObject, Gio, Nautilus

MARK = "user.windows-like.program"
PLUGIN = "~/.config/omarchy/plugins/io.github.neilgraham.windows-like"


def program_of(path):
    """The id of the Windows program that created a file, or None."""
    try:
        return os.getxattr(path, MARK).decode("utf-8", "replace").strip() or None
    except (OSError, AttributeError):
        # Not marked, or a filesystem that keeps no attributes.
        return None


def compat_command():
    """omarchy-windows-like, which a launcher's PATH may not include."""
    root = os.environ.get("OMARCHY_WINDOWS_LIKE_ROOT")
    candidates = [os.path.join(root, "bin", "omarchy-windows-like")] if root else []
    candidates += [shutil.which("omarchy-windows-like"),
                   os.path.expanduser("~/.local/bin/omarchy-windows-like"),
                   os.path.expanduser(PLUGIN + "/bin/omarchy-windows-like")]
    for candidate in candidates:
        if candidate and os.access(candidate, os.X_OK):
            return candidate
    return None


def name_from_journal(program):
    """The program's name from the record of its install, if it is there."""
    # Where the runner keeps its records (OWL_STATE_DIR moves it, for tests).
    state = os.environ.get("OWL_STATE_DIR") or os.path.expanduser("~/.local/state/omarchy-windows-like")
    try:
        with open(os.path.join(state, "compat", "installs", program + ".json"),
                  encoding="utf-8") as journal:
            record = json.load(journal)
    except (OSError, ValueError):
        return None
    name = record.get("name") if isinstance(record, dict) else None
    return name if isinstance(name, str) and name else None


def name_from_command(path):
    """The name `compat origin <path> --json` gives: {program, name, installed} or null."""
    command = compat_command()
    if not command:
        return None
    try:
        answer = subprocess.run([command, "compat", "origin", path, "--json"], capture_output=True,
                                text=True, timeout=2, check=False)
        origin = json.loads(answer.stdout)
    except (OSError, ValueError, subprocess.SubprocessError):
        return None
    name = origin.get("name") if isinstance(origin, dict) else None
    return name if isinstance(name, str) and name else None


def settings_command(program):
    """What opens Settings on what a program created, the way Omarchy starts apps."""
    command = ["windows-like-settings", "--page", "compatibility/files/" + program]
    if shutil.which("uwsm-app"):
        command = ["uwsm-app", "--"] + command
    return command


class WindowsProgramMenu(GObject.GObject, Nautilus.MenuProvider):
    def __init__(self):
        super().__init__()
        # Names by program id: asked for once, the first time one is needed.
        self._names = {}

    def _name(self, program, path):
        if program not in self._names:
            self._names[program] = name_from_journal(program) or name_from_command(path) or program
        return self._names[program]

    def get_file_items(self, *args):
        # Nautilus 4 passes the files alone; older versions a window first.
        files = args[-1]
        if len(files) != 1 or not shutil.which("windows-like-settings"):
            return []
        location = files[0].get_location()
        path = location.get_path() if location else None
        program = program_of(path) if path else None
        if not program:
            return []
        item = Nautilus.MenuItem(name="WindowsLike::Program",
                                 label="Windows program: %s" % self._name(program, path),
                                 tip="What this program created, in Settings")
        item.connect("activate", self._open, program)
        return [item]

    def _open(self, _item, program):
        Gio.Subprocess.new(settings_command(program), Gio.SubprocessFlags.NONE)
