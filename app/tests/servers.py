"""Servers for the network drives' tests, on this machine alone: sshd as you,
with keys of its own (nothing in ~/.ssh is read or written), a way to it that
takes its time as the internet does, and a small FTP server with a password.
"""
import os
import socket
import subprocess
import threading
import time
from collections import deque
from pathlib import Path


def sshd(base: Path, port: int):
  base.mkdir(parents=True, exist_ok=True)
  for key in ('host', 'user'):
    subprocess.run(['ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-f', str(base / key)], check=True)
  (base / 'auth').write_text((base / 'user.pub').read_text())
  (base / 'auth').chmod(0o600)
  (base / 'sshd_config').write_text(f'''Port {port}
ListenAddress 127.0.0.1
HostKey {base}/host
AuthorizedKeysFile {base}/auth
PidFile {base}/pid
StrictModes no
UsePAM no
PasswordAuthentication no
Subsystem sftp /usr/lib/ssh/sftp-server
''')
  proc = subprocess.Popen(['/usr/bin/sshd', '-D', '-e', '-f', str(base / 'sshd_config')], stderr=(base / 'log').open('w'))
  for _ in range(50):
    try:
      socket.create_connection(('127.0.0.1', port)).close()
      break
    except OSError:
      time.sleep(.1)
  return proc


def slow_way(port: int, to: int, ms: float):
  """A port that leads to another, everything ms later in each direction."""
  listener = socket.create_server(('127.0.0.1', port))

  def pump(a, b):
    held, ready = deque(), threading.Condition()

    def read():
      while True:
        try:
          data = a.recv(262144)
        except OSError:
          data = b''
        with ready:
          held.append((time.monotonic() + ms / 1000, data))
          ready.notify()
        if not data:
          return
    threading.Thread(target=read, daemon=True).start()
    while True:
      with ready:
        while not held:
          ready.wait()
        due, data = held.popleft()
      time.sleep(max(0, due - time.monotonic()))
      try:
        if not data:
          b.shutdown(socket.SHUT_WR)
          return
        b.sendall(data)
      except OSError:
        return

  def accept():
    while True:
      client, _ = listener.accept()
      server = socket.create_connection(('127.0.0.1', to))
      for s in (client, server):
        s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
      for pair in ((client, server), (server, client)):
        threading.Thread(target=pump, args=pair, daemon=True).start()
  threading.Thread(target=accept, daemon=True).start()


def ftp(port: int, root: Path, user: str, password: str, rate: int = 0):
  """rate: bytes a second, or 0 for as fast as it goes."""
  listener = socket.create_server(('127.0.0.1', port))

  def serve(control):
    lines = control.makefile('r', encoding='utf-8', newline='\r\n')
    state = {'cwd': '/', 'user': '', 'in': False, 'data': None, 'rest': 0, 'from': None}

    def say(text):
      control.sendall((text + '\r\n').encode())

    def where(name):
      path = os.path.normpath(os.path.join(state['cwd'], name or ''))
      return path, root / path.lstrip('/')

    def data():
      connection, _ = state['data'].accept()
      state['data'].close()
      return connection

    def fact(p):
      s = p.lstat()
      kind = 'd' if p.is_dir() else '-'
      return f'{kind}rw-r--r-- 1 me me {s.st_size} {time.strftime("%b %d %H:%M", time.localtime(s.st_mtime))} {p.name}'
    say('220 ready')
    for line in lines:
      verb, _, rest = line.strip().partition(' ')
      verb = verb.upper()
      try:
        if verb == 'USER':
          state['user'] = rest
          say('331 password?')
        elif verb == 'PASS':
          state['in'] = state['user'] == user and rest == password
          say('230 in' if state['in'] else '530 no')
        elif verb == 'QUIT':
          say('221 bye')
          return
        elif verb == 'FEAT':
          say('211-Features:\r\n UTF8\r\n EPSV\r\n SIZE\r\n REST STREAM\r\n211 End')
        elif verb in ('OPTS', 'NOOP', 'TYPE', 'MODE', 'STRU'):
          say('200 fine')
        elif not state['in']:
          say('530 not in')
        elif verb == 'SYST':
          say('215 UNIX Type: L8')
        elif verb == 'PWD':
          say(f'257 "{state["cwd"]}"')
        elif verb in ('CWD', 'CDUP'):
          shown, real = where('..' if verb == 'CDUP' else rest)
          if real.is_dir():
            state['cwd'] = shown
            say('250 there')
          else:
            say('550 no such folder')
        elif verb in ('PASV', 'EPSV'):
          state['data'] = socket.create_server(('127.0.0.1', 0))
          at = state['data'].getsockname()[1]
          say(f'229 ok (|||{at}|)' if verb == 'EPSV' else f'227 ok (127,0,0,1,{at >> 8},{at & 255})')
        elif verb == 'LIST':
          name = ' '.join(w for w in rest.split(' ') if not w.startswith('-'))
          _, real = where(name)
          say('150 coming')
          with data() as d:
            if real.is_dir():
              d.sendall(''.join(fact(p) + '\r\n' for p in sorted(real.iterdir())).encode())
            elif real.exists():
              d.sendall((fact(real) + '\r\n').encode())
          say('226 done')
        elif verb == 'SIZE':
          _, real = where(rest)
          say(f'213 {real.stat().st_size}' if real.is_file() else '550 no')
        elif verb == 'REST':
          state['rest'] = int(rest)
          say('350 from there')
        elif verb == 'RETR':
          _, real = where(rest)
          with real.open('rb') as f:
            f.seek(state['rest'])
            state['rest'] = 0
            say('150 coming')
            with data() as d:
              while chunk := f.read(65536):
                d.sendall(chunk)
                if rate:
                  time.sleep(len(chunk) / rate)
          say('226 done')
        elif verb in ('STOR', 'APPE'):
          _, real = where(rest)
          with real.open('ab' if verb == 'APPE' else 'wb') as f:
            say('150 send')
            with data() as d:
              while chunk := d.recv(65536):
                f.write(chunk)
                if rate:
                  time.sleep(len(chunk) / rate)
          say('226 done')
        elif verb == 'DELE':
          where(rest)[1].unlink()
          say('250 gone')
        elif verb == 'MKD':
          where(rest)[1].mkdir()
          say('257 made')
        elif verb == 'RMD':
          where(rest)[1].rmdir()
          say('250 gone')
        elif verb == 'RNFR':
          state['from'] = where(rest)[1]
          say('350 to?')
        elif verb == 'RNTO':
          state['from'].rename(where(rest)[1])
          say('250 moved')
        else:
          say('502 no')
      except BrokenPipeError:
        return
      except OSError as error:
        say(f'550 {error.strerror}')

  def accept():
    while True:
      client, _ = listener.accept()
      threading.Thread(target=serve, args=(client,), daemon=True).start()
  threading.Thread(target=accept, daemon=True).start()


def place(base: Path, env: dict, hosts: dict) -> dict:
  """An environment whose ssh knows these hosts (name: port) and nothing of
  yours: ssh goes by the user's real home, so it is given its settings."""
  # Reached by a command: gvfs has ssh trust this machine's own address, and an
  # unknown server is to be asked about.
  (base / 'reach').write_text('''import os, socket, sys, threading
s = socket.create_connection(('127.0.0.1', int(sys.argv[1])))
s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
def out():
  while data := s.recv(262144):
    while data:
      data = data[os.write(1, data):]
  os._exit(0)
threading.Thread(target=out, daemon=True).start()
while data := os.read(0, 262144):
  s.sendall(data)
''')
  config = ''.join(f'Host {name}\n  HostName {name}.example\n  IdentityFile {base}/ssh/user\n  ProxyCommand /usr/bin/python3 -I {base}/reach {port}\n' for name, port in hosts.items())
  home = Path(env['HOME'])
  (home / '.ssh').mkdir(parents=True, exist_ok=True)
  (home / '.ssh/config').write_text(config)
  (base / 'ssh_config').write_text(config + f'Host *\n  UserKnownHostsFile {base}/known\n  GlobalKnownHostsFile /dev/null\n  IdentitiesOnly yes\n  IdentityFile {base}/ssh/user\n')
  bin_ = base / 'bin'
  bin_.mkdir(exist_ok=True)
  (bin_ / 'ssh').write_text(f'#!/bin/sh\nexec /usr/bin/ssh -F {base}/ssh_config "$@"\n')
  (bin_ / 'ssh').chmod(0o755)
  out = dict(env, PATH=f'{bin_}:{env["PATH"]}')
  for name in ('DBUS_SESSION_BUS_ADDRESS', 'SSH_AUTH_SOCK', 'GNOME_KEYRING_CONTROL'):
    out.pop(name, None)
  return out
