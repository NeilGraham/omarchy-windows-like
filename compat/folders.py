"""Folders opened by Windows programs, in Files. "Open folder" and "Show in
folder" start Wine's explorer.exe, whose window shows Windows' view of the
disk. While a program runs, the runner watches that file: when it is opened a
new explorer.exe is starting, and one that was asked for a folder is stopped
and the real folder is shown in the desktop's file manager instead (the
file itself, for "Show in folder").

Nothing in the Windows system is replaced: the same explorer.exe also holds
every session's desktop, and that one, like any other use of it, is left
alone. So is run --tool explorer. compatibility.openFolders turns it off."""
import ctypes
import fcntl
import os
import re
import select
import shutil
import signal
import subprocess
import threading
import time
import urllib.parse
from pathlib import Path

from . import prefix

# In the environment of an explorer.exe that is wanted for itself.
OWN = 'OWL_EXPLORER'
IN_OPEN = 0x20
# How long after the file is opened its process is looked for.
LOOK_FOR = 3
# What opens a folder may stay for as long as its window does. One that hasn't
# given up after this long has it.
GIVES_UP_IN = 2


def enabled(cfg):
  return bool(cfg.get('openFolders', True)) and bool(cfg.env.get('WAYLAND_DISPLAY') or cfg.env.get('DISPLAY'))


def wanted(cfg, argv):
  """What an explorer.exe's command line asks for: ('item', path) to show a
  file in its folder, ('folder', path), ('link', address), or None when it
  is something for Wine's own."""
  text = ' '.join(argv[1:]).strip()
  if re.match(r'(?i)"?https?://', text):
    return 'link', text.strip('"')
  chosen = re.match(r'(?i)^(?:/[en],\s*)*/select,?\s*(.+)$', text)
  if not chosen:
    # /e, /n, /root, and the like come before the folder.
    text = re.sub(r'(?i)^(?:/(?:e|n|root|separate)\b,?\s*)+', '', text)
  path = (chosen.group(1) if chosen else text).strip().strip('"').strip()
  if path.lower().startswith('file:'):
    path = urllib.parse.unquote(re.sub(r'(?i)^file:/*', '', path))
    path = path if path[1:2] == ':' else 'Z:/' + path
  unix = prefix.to_unix(cfg, path) if path else None
  if not unix:
    return None
  real = os.path.realpath(unix)
  if chosen:
    if os.path.exists(real):
      return 'item', real
    real = os.path.dirname(real)
  return ('folder', real) if os.path.isdir(real) else None


def show(cfg, kind, what):
  """Shows it on the desktop. Returns whether something took it. What is
  started is left to itself: it can be the file manager's own window."""
  def run(*command):
    try:
      return subprocess.Popen(command, env=cfg.env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL, start_new_session=True).wait(GIVES_UP_IN) == 0
    except subprocess.TimeoutExpired:
      return True
    except OSError:
      return False

  if kind == 'item':
    name = 'org.freedesktop.FileManager1'
    if run('busctl', '--user', 'call', name, '/org/freedesktop/FileManager1', name, 'ShowItems', 'ass', '1',
           Path(what).as_uri(), ''):
      return True
    what = os.path.dirname(what)
  return run('xdg-open', what)


class Watcher:
  """Watches one prefix from a thread, for as long as a run lasts. Of several
  runs in a prefix one watches; another takes over when it ends."""

  def __init__(self, cfg):
    self.cfg, self.over, self.thread = cfg, threading.Event(), None

  def __enter__(self):
    if enabled(self.cfg) and shutil.which('xdg-open', path=self.cfg.env.get('PATH')):
      self.thread = threading.Thread(target=self.watch, daemon=True)
      self.thread.start()
    return self

  def __exit__(self, *_):
    self.over.set()

  def watch(self):
    try:
      self.cfg.state.mkdir(parents=True, exist_ok=True)
      with open(self.cfg.state / 'folders.lock', 'w') as lock:
        while not self.over.is_set():
          try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            break
          except OSError:
            self.over.wait(2)
        if not self.over.is_set():
          self.listen()
    except OSError:
      pass  # without it, folders open in Wine's window

  def files(self):
    windows = self.cfg.drive_c / 'windows'
    return [p for p in (windows / 'system32/explorer.exe', windows / 'syswow64/explorer.exe', windows / 'explorer.exe') if p.exists()]

  def listen(self):
    libc = ctypes.CDLL(None, use_errno=True)
    fd = libc.inotify_init1(os.O_NONBLOCK | os.O_CLOEXEC)
    if fd < 0:
      return
    # Windows of files that are open already stay.
    seen = {pid for pid, _ in self.explorers(set())}
    try:
      while not self.over.is_set():
        # Again each time round: a layer's update puts new files in place.
        for path in self.files():
          libc.inotify_add_watch(fd, os.fsencode(path), IN_OPEN)
        if select.select([fd], [], [], 2)[0]:
          self.drain(fd)
          until = time.monotonic() + LOOK_FOR
          while time.monotonic() < until and not self.over.is_set():
            self.look(seen)
            time.sleep(0.05)
            if select.select([fd], [], [], 0)[0]:
              self.drain(fd)
              until = time.monotonic() + LOOK_FOR
    finally:
      os.close(fd)

  @staticmethod
  def drain(fd):
    try:
      while os.read(fd, 4096):
        pass
    except BlockingIOError:
      pass

  def explorers(self, seen):
    """(pid, command line) of each explorer.exe of this prefix not seen yet."""
    home = os.path.realpath(self.cfg.prefix)
    for entry in os.listdir('/proc'):
      if not entry.isdigit() or int(entry) in seen:
        continue
      try:
        with open(f'/proc/{entry}/cmdline', 'rb') as f:
          raw = f.read()
        first = raw.split(b'\0', 1)[0].lower()
        if not first.replace(b'/', b'\\').endswith(b'explorer.exe') or first[:1] == b'/':
          continue
        with open(f'/proc/{entry}/environ', 'rb') as f:
          env = dict(v.split(b'=', 1) for v in f.read().split(b'\0') if b'=' in v)
      except OSError:
        continue
      place = os.fsdecode(env.get(b'WINEPREFIX', b''))
      if place and os.path.realpath(place) == home and OWN.encode() not in env:
        yield int(entry), [a.decode('utf-8', 'replace') for a in raw.rstrip(b'\0').split(b'\0')]

  def look(self, seen):
    for pid, argv in self.explorers(seen):
      seen.add(pid)
      found = None if prefix.is_background(argv) else wanted(self.cfg, argv)
      if not found:
        continue
      try:
        # Held still until Files has it; let go again if it can't be had.
        os.kill(pid, signal.SIGSTOP)
        os.kill(pid, signal.SIGKILL if show(self.cfg, *found) else signal.SIGCONT)
      except OSError:
        pass
