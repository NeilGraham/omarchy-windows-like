"""Opening Windows files from Files: a hidden desktop entry that hands them
to the runner, made the default for their types."""
import subprocess

from .config import CLI
from .shortcuts import quote_exec

ENTRY = 'windows-like-run.desktop'
# Batch files too: left alone, Wine's own entry opens them in a Windows of its
# own (~/.wine), past the runner and its question.
TYPES = ('application/vnd.microsoft.portable-executable', 'application/x-ms-dos-executable',
         'application/x-msdownload', 'application/x-msi', 'application/x-ms-shortcut',
         'application/x-bat', 'text/x-msdos-batch',
         # And what Wine's entries would otherwise take the same way: internet
         # shortcuts, registry files, scripts, patches and help files.
         'application/x-mswinurl', 'text/x-ms-regedit', 'text/vbscript', 'application/microsoftpatch',
         'application/vnd.ms-htmlhelp', 'application/winhlp')
SECTION = '[Default Applications]'


def entry_text():
  # The path is spelled out: the runner lives in the plugin, which a
  # launcher's PATH doesn't include.
  return '\n'.join([
    '[Desktop Entry]', 'Type=Application', 'Name=Windows program', 'Comment=Run a Windows program',
    f'Exec={quote_exec(CLI)} run %f', 'Icon=application-x-ms-dos-executable', 'Terminal=false', 'NoDisplay=true',
    'MimeType=' + ';'.join(TYPES) + ';', '',
  ])


def _defaults(text, on):
  """mimeapps.list with our types pointed at the entry, or no longer."""
  lines = text.splitlines()
  out, section, placed = [], None, False
  for line in lines:
    stripped = line.strip()
    if stripped.startswith('['):
      if section == SECTION and on and not placed:
        out += [f'{t}={ENTRY}' for t in TYPES]
        placed = True
      section = stripped
      out.append(line)
      continue
    if section == SECTION and '=' in stripped:
      kind, value = stripped.split('=', 1)
      # Ours go (and come back below when on); another app's choice for
      # one of these types gives way only while this is on.
      if kind.strip() in TYPES and (on or value.strip().rstrip(';') == ENTRY):
        continue
    out.append(line)
  if on and not placed:
    if section != SECTION:
      if out and out[-1].strip():
        out.append('')
      out.append(SECTION)
    out += [f'{t}={ENTRY}' for t in TYPES]
  return '\n'.join(out).rstrip('\n') + '\n' if out else ''


def handles_files(cfg):
  try:
    text = cfg.mimeapps.read_text(encoding='utf-8')
  except OSError:
    return False
  return (cfg.applications / ENTRY).is_file() and f'{TYPES[0]}={ENTRY}' in text.replace(' ', '')


def stray_entries(cfg):
  """Entries Wine's menu builder made in a Wine run directly, not from here:
  they open files in a Windows of their own, past the runner."""
  return sorted(str(p) for p in cfg.applications.glob('wine-extension-*.desktop'))


def keep_defaults(cfg, types):
  """Before a Windows program is offered for types: what opens them now, set
  down as the default, so that being offered isn't taking over."""
  try:
    text = cfg.mimeapps.read_text(encoding='utf-8')
  except OSError:
    text = ''
  section, named = None, set()
  for line in text.splitlines():
    if line.strip().startswith('['):
      section = line.strip()
    elif section == SECTION and '=' in line:
      named.add(line.split('=', 1)[0].strip())
  added = []
  for kind in types:
    if kind in named:
      continue
    try:
      now = subprocess.run(['xdg-mime', 'query', 'default', kind], env=cfg.env, capture_output=True, text=True, timeout=10,
                           check=False).stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
      now = ''
    if now:
      added.append(f'{kind}={now}')
  if not added:
    return
  lines = text.splitlines()
  if SECTION not in [l.strip() for l in lines]:
    lines += ([''] if lines else []) + [SECTION]
  at = [l.strip() for l in lines].index(SECTION) + 1
  lines[at:at] = added
  cfg.mimeapps.parent.mkdir(parents=True, exist_ok=True)
  cfg.mimeapps.write_text('\n'.join(lines) + '\n', encoding='utf-8')


def associate(cfg, on):
  entry = cfg.applications / ENTRY
  try:
    text = cfg.mimeapps.read_text(encoding='utf-8')
  except OSError:
    text = ''
  new = _defaults(text, on)
  if on:
    cfg.applications.mkdir(parents=True, exist_ok=True)
    if not entry.is_file() or entry.read_text(encoding='utf-8') != entry_text():
      entry.write_text(entry_text(), encoding='utf-8')
  else:
    entry.unlink(missing_ok=True)
  if new != text:
    cfg.mimeapps.parent.mkdir(parents=True, exist_ok=True)
    cfg.mimeapps.write_text(new, encoding='utf-8')
