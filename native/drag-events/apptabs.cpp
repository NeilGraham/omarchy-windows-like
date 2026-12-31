// Tabs of a program's own, in the title bar.
//
// A tab is a window for most programs (tabs.cpp): right for a terminal, which
// is small and starts at once, and it works for programs that know nothing of
// it. One that has tabs itself, all in one window, sharing what it has loaded,
// says so here, and the title bar shows those: File Explorer's are.
//
// It connects to a socket beside Hyprland's own:
//   $XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.wl-tabs.sock
// (short, as a socket's path has to be), and both sides write lines, their fields apart by tabs (and \\, \t, \n in a
// field as \\\\, \\t, \\n). A window is told by the id of its wl_surface.
//
// From the title bar, first of all:
//   hello 1 <shown>                 shown: 1, or 0 where title bars have no tabs
//                                   (and again when that changes)
// From the program, whenever its tabs or the one in front change:
//   tabs <surface> <seen> <current> [<id> <label> <data>]...
//     seen     the serial of the last request it has acted on, 0 for none
//     current  the index of the tab in front
//     data     whatever it can open the tab from again, for "adopt"
//   none <surface>                  no tabs of its own any more
// From the title bar, each with a serial, to be answered with "tabs":
//   select <surface> <serial> <id>
//   close  <surface> <serial> <id>  (the last one: the window)
//   new    <surface> <serial>
//   move   <surface> <serial> <id> <index>
//   detach <surface> <serial> <id>  torn off: into a window of its own
//   adopt  <surface> <serial> <index> <data>    a tab from another window
//   leave  <surface> <serial>       its tabs went to another window: close
//
// app/src/titletabs.h is the program's side, for any of the apps here.

#define WLR_USE_UNSTABLE

#include "apptabs.hpp"

#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/protocols/core/Compositor.hpp>

#include <algorithm>
#include <cerrno>
#include <charconv>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <memory>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#include <utility>

namespace {

constexpr size_t MOST_TABS = 500, MOST_BUFFERED = 1 << 20;

struct SClient {
  int fd = -1;
  pid_t pid = -1;
  wl_event_source *source = nullptr;
  std::string in, out;
};

struct SEntry {
  SClient *client = nullptr;
  uint32_t surface = 0;
  PHLWINDOWREF window;
  uint64_t sent = 0;
  AppTabs::SWindow tabs;
};

int g_listen = -1;
std::string g_path;
wl_event_source *g_source = nullptr;
std::vector<std::unique_ptr<SClient>> g_clients;
std::vector<std::unique_ptr<SEntry>> g_entries;
std::function<void(PHLWINDOW)> g_changed;

std::string escaped(const std::string &s) {
  std::string out;
  for (const char c : s) {
    if (c == '\\')
      out += "\\\\";
    else if (c == '\t')
      out += "\\t";
    else if (c == '\n')
      out += "\\n";
    else
      out += c;
  }
  return out;
}

std::vector<std::string> fieldsOf(std::string_view line) {
  std::vector<std::string> out(1);
  for (size_t i = 0; i < line.size(); ++i) {
    if (line[i] == '\t')
      out.emplace_back();
    else if (line[i] == '\\' && i + 1 < line.size()) {
      const char c = line[++i];
      out.back() += c == 't' ? '\t' : c == 'n' ? '\n' : c;
    } else
      out.back() += line[i];
  }
  return out;
}

template <typename T> bool number(const std::string &s, T *out) {
  const auto [end, wrong] = std::from_chars(s.data(), s.data() + s.size(), *out);
  return wrong == std::errc() && end == s.data() + s.size();
}

PHLWINDOW windowOf(SEntry &e) {
  if (const auto w = e.window.lock())
    return w;
  for (const auto &w : Desktop::windowState()->windows())
    if (w && w->mapped() && w->backend().pid() == e.client->pid && w->resource() && w->resource()->id() == e.surface) {
      e.window = w;
      return w;
    }
  return nullptr;
}

int onClient(int fd, uint32_t mask, void *data);

bool g_shown = true;
std::string hello() { return std::string("hello\t1\t") + (g_shown ? "1" : "0") + "\n"; }

void drop(SClient *client) {
  std::vector<PHLWINDOW> had;
  std::erase_if(g_entries, [&](const auto &e) {
    if (e->client != client)
      return false;
    if (const auto w = e->window.lock())
      had.push_back(w);
    return true;
  });
  if (client->source)
    wl_event_source_remove(client->source);
  if (client->fd >= 0)
    close(client->fd);
  std::erase_if(g_clients, [&](const auto &c) { return c.get() == client; });
  for (const auto &w : had)
    if (g_changed)
      g_changed(w);
}

// What the socket takes now; the rest as it can.
bool flush(SClient *client) {
  while (!client->out.empty()) {
    const auto n = ::send(client->fd, client->out.data(), client->out.size(), MSG_NOSIGNAL | MSG_DONTWAIT);
    if (n > 0) {
      client->out.erase(0, n);
      continue;
    }
    if (n < 0 && errno == EINTR)
      continue;
    if (n < 0 && errno != EAGAIN)
      return false;
    break;
  }
  if (client->source)
    wl_event_source_fd_update(client->source, WL_EVENT_READABLE | (client->out.empty() ? 0 : WL_EVENT_WRITABLE));
  return client->out.size() < MOST_BUFFERED;
}

void take(SClient *client, std::string_view line) {
  const auto f = fieldsOf(line);
  uint32_t surface = 0;
  if (f.size() < 2 || !number(f[1], &surface))
    return;
  auto at = std::ranges::find_if(g_entries, [&](const auto &e) { return e->client == client && e->surface == surface; });
  if (f[0] == "none") {
    if (at == g_entries.end())
      return;
    const auto w = (*at)->window.lock();
    g_entries.erase(at);
    if (w && g_changed)
      g_changed(w);
    return;
  }
  uint64_t seen = 0;
  size_t current = 0;
  if (f[0] != "tabs" || f.size() < 7 || (f.size() - 4) % 3 != 0 || (f.size() - 4) / 3 > MOST_TABS || !number(f[2], &seen) || !number(f[3], &current))
    return;
  AppTabs::SWindow tabs;
  for (size_t i = 4; i + 2 < f.size(); i += 3) {
    AppTabs::STab t{.label = f[i + 1], .data = f[i + 2]};
    if (!number(f[i], &t.id))
      return;
    tabs.tabs.push_back(std::move(t));
  }
  tabs.current = std::min(current, tabs.tabs.size() - 1);
  if (at == g_entries.end()) {
    g_entries.push_back(std::make_unique<SEntry>());
    g_entries.back()->client = client;
    g_entries.back()->surface = surface;
    at = std::prev(g_entries.end());
  }
  auto &entry = **at;
  // From before it had seen what was last asked of it: the answer is to come.
  if (seen < entry.sent && !entry.tabs.tabs.empty())
    return;
  entry.tabs = std::move(tabs);
  if (const auto w = windowOf(entry); w && g_changed)
    g_changed(w);
}

int onClient(int, uint32_t mask, void *data) {
  const auto client = static_cast<SClient *>(data);
  if (mask & WL_EVENT_READABLE) {
    char buffer[16384];
    while (true) {
      const auto n = recv(client->fd, buffer, sizeof buffer, MSG_DONTWAIT);
      if (n > 0) {
        client->in.append(buffer, n);
        if (client->in.size() > MOST_BUFFERED) {
          drop(client);
          return 0;
        }
        continue;
      }
      if (n < 0 && errno == EINTR)
        continue;
      if (n < 0 && errno == EAGAIN)
        break;
      mask |= WL_EVENT_HANGUP;
      break;
    }
    size_t from = 0;
    for (size_t end; (end = client->in.find('\n', from)) != std::string::npos; from = end + 1)
      take(client, std::string_view(client->in).substr(from, end - from));
    client->in.erase(0, from);
  }
  if ((mask & (WL_EVENT_HANGUP | WL_EVENT_ERROR)) || !flush(client))
    drop(client);
  return 0;
}

int onListen(int fd, uint32_t, void *) {
  const int got = accept4(fd, nullptr, nullptr, SOCK_CLOEXEC | SOCK_NONBLOCK);
  if (got < 0)
    return 0;
  ucred who{};
  socklen_t size = sizeof who;
  if (getsockopt(got, SOL_SOCKET, SO_PEERCRED, &who, &size) != 0 || who.uid != getuid()) {
    close(got);
    return 0;
  }
  auto client = std::make_unique<SClient>();
  client->fd = got;
  client->pid = who.pid;
  client->out = hello();
  client->source = wl_event_loop_add_fd(g_pCompositor->m_wlEventLoop, got, WL_EVENT_READABLE, onClient, client.get());
  g_clients.push_back(std::move(client));
  if (!flush(g_clients.back().get()))
    drop(g_clients.back().get());
  return 0;
}

} // namespace

namespace AppTabs {

void init(std::function<void(PHLWINDOW)> changed) {
  g_changed = std::move(changed);
  const char *runtime = getenv("XDG_RUNTIME_DIR"), *signature = getenv("HYPRLAND_INSTANCE_SIGNATURE");
  if (!runtime || !signature)
    return;
  g_path = std::string(runtime) + "/hypr/" + signature + "/.wl-tabs.sock";
  sockaddr_un address{.sun_family = AF_UNIX};
  if (g_path.size() >= sizeof address.sun_path)
    return;
  std::strcpy(address.sun_path, g_path.c_str());
  g_listen = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
  unlink(g_path.c_str());
  if (g_listen < 0 || bind(g_listen, reinterpret_cast<sockaddr *>(&address), sizeof address) != 0 || listen(g_listen, 64) != 0) {
    if (g_listen >= 0)
      close(g_listen);
    g_listen = -1;
    return;
  }
  g_source = wl_event_loop_add_fd(g_pCompositor->m_wlEventLoop, g_listen, WL_EVENT_READABLE, onListen, nullptr);
}

void exit() {
  g_changed = nullptr;
  while (!g_clients.empty())
    drop(g_clients.back().get());
  if (g_source)
    wl_event_source_remove(g_source);
  g_source = nullptr;
  if (g_listen >= 0) {
    close(g_listen);
    unlink(g_path.c_str());
  }
  g_listen = -1;
}

void show(bool shown) {
  if (shown == std::exchange(g_shown, shown))
    return;
  for (const auto &c : g_clients) {
    c->out += hello();
    flush(c.get());
  }
}

SWindow *of(PHLWINDOW w) {
  if (!w || g_entries.empty())
    return nullptr;
  for (const auto &e : g_entries)
    if (!e->tabs.tabs.empty() && windowOf(*e) == w)
      return &e->tabs;
  return nullptr;
}

void send(PHLWINDOW w, const std::string &verb, const std::vector<std::string> &with) {
  for (const auto &e : g_entries) {
    if (e->window.lock() != w)
      continue;
    std::string line = verb + "\t" + std::to_string(e->surface) + "\t" + std::to_string(++e->sent);
    for (const auto &field : with)
      line += "\t" + escaped(field);
    e->client->out += line + "\n";
    // (One that is gone is let go of as its socket says so.)
    flush(e->client);
    return;
  }
}

} // namespace AppTabs
