"""Another app, for drag_files.py: a GTK window that takes files dropped on its
left half and writes down what it was given, and whose right half is a file (or
a web address) to drag out.

Usage: python -I drag_client.py <app-id> <log> <file or address to drag out> [late]
"""
import sys

import gi
gi.require_version('Gdk', '4.0')
gi.require_version('Gtk', '4.0')
from gi.repository import Gdk, Gio, GLib, Gtk  # noqa: E402

app_id, log, offer = sys.argv[1:4]
late = 'late' in sys.argv
GLib.set_prgname(app_id)
Gtk.init()
window = Gtk.Window(title=app_id, default_width=400, default_height=300)
halves = Gtk.Box(homogeneous=True)
window.set_child(halves)


def note(line):
  with open(log, 'a') as out:
    out.write(line + '\n')


takes = Gtk.Label(label='Drop here', hexpand=True, vexpand=True)
if late:
  # An app that never finishes with what it was given.
  target = Gtk.DropTargetAsync.new(Gdk.ContentFormats.new(['text/uri-list']), Gdk.DragAction.COPY)
  target.connect('drop', lambda *_: note('kept waiting') or True)
else:
  target = Gtk.DropTarget.new(Gdk.FileList, Gdk.DragAction.COPY)
  target.set_preload(True)
  target.connect('drop', lambda _t, files, _x, _y: note('dropped ' + ' '.join(f.get_path() for f in files.get_files())) or True)
takes.add_controller(target)
halves.append(takes)

gives = Gtk.Label(label='Drag this', hexpand=True, vexpand=True)
source = Gtk.DragSource(actions=Gdk.DragAction.COPY | Gdk.DragAction.MOVE)
uri = offer if '://' in offer else Gio.File.new_for_path(offer).get_uri()
source.connect('prepare', lambda *_: Gdk.ContentProvider.new_for_bytes('text/uri-list', GLib.Bytes.new((uri + '\r\n').encode())))
source.connect('drag-end', lambda *_: note('drag ended'))
gives.add_controller(source)
halves.append(gives)

loop = GLib.MainLoop()
window.connect('close-request', lambda *_: loop.quit() or False)
window.present()
loop.run()
