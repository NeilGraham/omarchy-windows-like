"""The FileChooser portal backend end to end, on a bus of its own: File
Explorer's file dialog (windows-like-settings --file-chooser-service) is
started on a private session bus with a scratch home, asked for a Save As,
an Open and a folder with gdbus as xdg-desktop-portal asks, and answers
through the test hook (OWL_FILE_CHOOSER_TEST: what to type in the name box,
then Enter). Nothing on the real desktop is touched: no real bus, no real
home, no window shown (offscreen).

Usage: dbus-run-session -- python -I app/tests/file_chooser_service.py <windows-like-settings binary>
"""
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path

failures = []


def check(what, ok, detail=''):
  print(('ok    ' if ok else 'FAIL  ') + what + (f'\n      {detail}' if detail and not ok else ''))
  if not ok:
    failures.append(what)


def gbytes(path):
  # ay, NUL-terminated, as the portal sends paths.
  return '[byte ' + ', '.join(str(b) for b in path.encode() + b'\0') + ']'


def ask(binary, home, method, options, answer, title='Choose', app='org.example.Test', timeout=30):
  env = dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'), XDG_DATA_HOME=str(home / '.local/share'),
             QT_QPA_PLATFORM='offscreen', QT_QUICK_BACKEND='software', QT_FORCE_STDERR_LOGGING='1',
             # No platform theme: it would start the real portal on this bus.
             QT_QPA_PLATFORMTHEME='none', OWL_FILE_CHOOSER_TEST=answer)
  service = subprocess.Popen([binary, '--file-chooser-service'], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
  try:
    for _ in range(100):
      names = subprocess.run(['gdbus', 'call', '--session', '--dest', 'org.freedesktop.DBus', '--object-path', '/org/freedesktop/DBus',
                              '--method', 'org.freedesktop.DBus.ListNames'], capture_output=True, text=True).stdout
      if 'org.freedesktop.impl.portal.desktop.windowslike' in names:
        break
      time.sleep(0.1)
    reply = subprocess.run(['gdbus', 'call', '--session', '--timeout', str(timeout), '--dest', 'org.freedesktop.impl.portal.desktop.windowslike',
                            '--object-path', '/org/freedesktop/portal/desktop', '--method', 'org.freedesktop.impl.portal.FileChooser.' + method,
                            '/org/freedesktop/portal/desktop/request/1_1/t' + str(int(time.time() * 1000)), app, '', title, options],
                           capture_output=True, text=True)
    return reply.stdout.strip() + reply.stderr.strip()
  finally:
    service.terminate()
    out = service.communicate(timeout=10)[0]
    warnings = [l for l in out.splitlines() if 'qrc:/' in l]
    check(f'{method}: no QML warnings', not warnings, '\n'.join(warnings))


def main():
  binary = os.path.abspath(sys.argv[1])
  with tempfile.TemporaryDirectory() as scratch:
    home = Path(scratch)
    docs = home / 'Documents'
    docs.mkdir()
    (home / 'Downloads').mkdir()
    (docs / 'notes.txt').write_text('hello\n')
    (docs / 'old.pdf').write_text('pdf\n')

    # Save As in the folder the app names, the name it suggests, and the type picked.
    reply = ask(binary, home, 'SaveFile',
                "{'current_name': <'report.pdf'>, 'current_folder': <%s>, "
                "'filters': <[('PDF', [(uint32 0, '*.pdf')]), ('Text', [(uint32 1, 'text/plain')])]>, "
                "'choices': <[('enc', 'Encoding', [('utf8', 'UTF-8'), ('latin1', 'Western')], 'latin1')]>}" % gbytes(str(docs)),
                'report.pdf')
    check('SaveFile: chose the file in the folder asked for', f"'file://{docs}/report.pdf'" in reply, reply)
    check('SaveFile: answered 0 (chosen)', reply.startswith('(uint32 0,'), reply)
    check('SaveFile: current_filter is the first', "('PDF', [(uint32 0, '*.pdf')])" in reply, reply)
    check('SaveFile: choices as they were', "[('enc', 'latin1')]" in reply, reply)

    # A name without its extension gets the type's.
    reply = ask(binary, home, 'SaveFile', "{'current_folder': <%s>, 'filters': <[('PNG', [(uint32 0, '*.png')])]>}" % gbytes(str(docs)), 'picture')
    check('SaveFile: the type\'s extension added', f"'file://{docs}/picture.png'" in reply, reply)

    # Save with nothing named, from an app that hasn't saved before: Downloads.
    reply = ask(binary, home, 'SaveFile', "{'current_name': <'a b.txt'>}", 'a b.txt', app='org.example.Other')
    check('SaveFile: Downloads when no folder is named', f"'file://{home}/Downloads/a%20b.txt'" in reply, reply)

    # Open: a file by name, relative to where the dialog is.
    reply = ask(binary, home, 'OpenFile', "{'current_folder': <%s>}" % gbytes(str(docs)), 'notes.txt')
    check('OpenFile: the file named', f"'file://{docs}/notes.txt'" in reply, reply)

    # Open several, in quotes.
    reply = ask(binary, home, 'OpenFile', "{'current_folder': <%s>, 'multiple': <true>}" % gbytes(str(docs)), '"notes.txt" "old.pdf"')
    check('OpenFile: several', f"'file://{docs}/notes.txt'" in reply and f"'file://{docs}/old.pdf'" in reply, reply)

    # The folder used last for this app is where it starts next.
    reply = ask(binary, home, 'OpenFile', '{}', 'notes.txt')
    check('OpenFile: starts where this app chose last', f"'file://{docs}/notes.txt'" in reply, reply)

    # A folder: the one named.
    reply = ask(binary, home, 'OpenFile', "{'directory': <true>}", str(docs))
    check('OpenFile (directory): the folder', f"'file://{docs}'" in reply, reply)

    # Several files saved at once: a folder, each file named as the app asked.
    reply = ask(binary, home, 'SaveFiles', "{'files': <[%s, %s]>}" % (gbytes('one.txt'), gbytes('two.txt')), str(home / 'Downloads'))
    check('SaveFiles: each file in the folder chosen',
          f"'file://{home}/Downloads/one.txt'" in reply and f"'file://{home}/Downloads/two.txt'" in reply, reply)

    # Nothing there: the dialog says so and stays; cancelled from the app instead.
    reply = ask(binary, home, 'OpenFile', "{'current_folder': <%s>}" % gbytes(str(docs)), 'missing.txt', timeout=5)
    check('OpenFile: a missing file is not chosen', "file://" not in reply, reply)

  print('FAILED: ' + ', '.join(failures) if failures else 'all passed')
  return 1 if failures else 0


if __name__ == '__main__':
  sys.exit(main())
