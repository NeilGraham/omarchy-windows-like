"""File Explorer's dialog service answers while the portal doesn't.

xdg-desktop-portal starts its file dialogs' backend and waits for it, and
answers nobody until it is there. If the backend asks the portal anything as
it starts, both wait until the portal gives up after 25 seconds, and then no
app has file dialogs. Here a stand-in portal holds the portal's name and
never answers, on a bus of its own, with the platform theme Omarchy sets.

Usage: dbus-run-session -- python3 app/tests/file_chooser_startup.py <windows-like-settings binary>
"""
import os
import subprocess
import sys
import time

from gi.repository import Gio, GLib

NAME = 'org.freedesktop.impl.portal.desktop.windowslike'
LIMIT = 5

bus = Gio.bus_get_sync(Gio.BusType.SESSION)
bus.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus', 'RequestName',
              GLib.Variant('(su)', ('org.freedesktop.portal.Desktop', 0)), None, 0, -1, None)


def silent(_connection, message, incoming):
  return None if incoming and message.get_message_type() == Gio.DBusMessageType.METHOD_CALL else message


bus.add_filter(silent)
env = dict(os.environ, QT_QPA_PLATFORMTHEME='qtengine')
env.setdefault('QT_QPA_PLATFORM', 'offscreen')
start = time.monotonic()
service = subprocess.Popen([os.path.abspath(sys.argv[1]), '--file-chooser-service'], env=env)
answered = None
try:
  while answered is None and time.monotonic() - start < LIMIT:
    seen = subprocess.run(['busctl', '--user', 'introspect', '--auto-start=no', '--timeout=1', NAME, '/org/freedesktop/portal/desktop'],
                          capture_output=True, text=True).stdout
    if 'org.freedesktop.impl.portal.FileChooser' in seen:
      answered = time.monotonic() - start
    else:
      time.sleep(.05)
finally:
  service.kill()
  service.wait()
print(f'ok    the service answers with the portal busy ({answered:.2f} s)' if answered is not None
      else f'FAIL  the service waited for the portal (no answer in {LIMIT} s)')
sys.exit(answered is None)
