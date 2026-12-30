// Minimize and maximize in the title bars apps draw themselves (Chrome's beside
// its tabs, a GTK app's), which do nothing on Hyprland as it is:
//
//   - Minimize: Hyprland takes the request and does nothing with it, and tells
//     apps it has no minimizing, so GTK greys the button out. Here apps are
//     told there is, and a request goes out as Hyprland's own window.minimize
//     event, which hypr/windows-like.lua minimizes the window on.
//   - Maximize: Omarchy has Hyprland drop these requests, since apps ask on
//     their own too: a browser as it opens, if it was maximized when last
//     closed, and as it leaves fullscreen. Those are told apart here, and the
//     rest go to the shell, as a click on Omarchy's maximize button does.
//
//   - Dragging by the title bar, for X11 apps (Amazon WorkSpaces): Hyprland
//     tells them it moves windows on request (_NET_WM_MOVERESIZE), then drops
//     the message. It is caught on its way in and goes where Wayland apps'
//     requests do. Without that hook (another Hyprland), app_buttons returns
//     false and X11 apps keep Omarchy's title bar.
//
// The buttons only for windows without a title bar of Omarchy's: one that has it has
// working buttons, and a game that asks to be minimized as it loses the
// keyboard is left alone.

#define WLR_USE_UNSTABLE

#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowBackend.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/ipc/s2/S2.hpp>
#include <hyprland/src/managers/eventLoop/EventLoopManager.hpp>
#include <hyprland/src/managers/fullscreen/FullscreenController.hpp>
#include <hyprland/src/protocols/ServerDecorationKDE.hpp>
#include <hyprland/src/protocols/XDGShell.hpp>
#include <hyprland/src/protocols/core/Compositor.hpp>
#include <hyprland/src/xwayland/XWM.hpp>
#include <hyprland/src/xwayland/XWayland.hpp>

extern "C" {
#include <lua.h>
}

#include <chrono>
#include <cstring>
#include <format>
#include <map>

#include "appbuttons.hpp"
#include "frames.hpp"

namespace {

using Clock = std::chrono::steady_clock;
constexpr auto OPENING = std::chrono::milliseconds(1500);
constexpr auto LEAVING_FULLSCREEN = std::chrono::milliseconds(700);

struct SWatched {
  PHLWINDOWREF window;
  CHyprSignalListener request;
  Clock::time_point quietUntil;
};
std::map<const void *, SWatched> g_watched;
CHyprSignalListener g_open, g_close;
bool g_enabled = false;
HANDLE g_handle = nullptr;

// xdg_toplevel's wm_capabilities with minimize among them; Hyprland sends
// maximize and fullscreen. The app takes it in with the next configure.
void offerMinimize(PHLWINDOW w) {
  const auto surface = w->resource();
  if (w->backend().isX11() || !surface)
    return;
  wl_client_for_each_resource(
      surface->client(),
      [](wl_resource *r, void *data) {
        if (std::strcmp(wl_resource_get_class(r), "xdg_toplevel") != 0 || wl_resource_get_version(r) < 5)
          return WL_ITERATOR_CONTINUE;
        const auto toplevel = CXDGToplevelResource::fromResource(r);
        if (!toplevel || toplevel->m_window.lock().get() != data)
          return WL_ITERATOR_CONTINUE;
        wl_array caps;
        wl_array_init(&caps);
        for (const uint32_t cap : {XDG_TOPLEVEL_WM_CAPABILITIES_MAXIMIZE, XDG_TOPLEVEL_WM_CAPABILITIES_FULLSCREEN, XDG_TOPLEVEL_WM_CAPABILITIES_MINIMIZE})
          if (auto *p = static_cast<uint32_t *>(wl_array_add(&caps, sizeof(uint32_t))))
            *p = cap;
        constexpr uint32_t WM_CAPABILITIES = 3; // the event's number in xdg_toplevel
        wl_resource_post_event(r, WM_CAPABILITIES, &caps);
        wl_array_release(&caps);
        if (const auto owner = toplevel->m_owner.lock())
          owner->scheduleConfigure();
        return WL_ITERATOR_STOP;
      },
      w.get());
}

void onRequest(PHLWINDOW w, const Desktop::View::SBackendStateRequest &request) {
  const auto it = g_watched.find(w.get());
  if (!g_enabled || it == g_watched.end())
    return;
  const auto now = Clock::now();
  if (request.fullscreen.has_value())
    it->second.quietUntil = std::max(it->second.quietUntil, now + LEAVING_FULLSCREEN);
  const bool minimize = request.minimized.value_or(false);
  const bool maximize = request.maximized.has_value() && now >= it->second.quietUntil;
  if ((!minimize && !maximize) || !g_pEventLoopManager)
    return;
  // Once Hyprland is done with the request.
  g_pEventLoopManager->doLater([ref = PHLWINDOWREF{w}, minimize] {
    const auto w = ref.lock();
    if (!validMapped(w) || !w->isFloating() || frameHeight(w) > 0 || Fullscreen::controller()->isFullscreen(w))
      return;
    if (minimize)
      Event::bus()->m_events.window.minimize.emit(w, true);
    else if (IPC::Socket2::sock())
      IPC::Socket2::sock()->postEvent(
          IPC::Socket2::SEvent{"custom", std::format("windows-like-maximize:0x{:x}", reinterpret_cast<uintptr_t>(w.get()))});
  });
}

void watch(PHLWINDOW w, bool opening) {
  if (!w || g_watched.contains(w.get()))
    return;
  auto &entry = g_watched[w.get()];
  entry.window = w;
  entry.quietUntil = opening ? Clock::now() + OPENING : Clock::time_point{};
  entry.request = w->backend().m_events.stateRequest.listen([ref = PHLWINDOWREF{w}](const Desktop::View::SBackendStateRequest &request) {
    if (const auto w = ref.lock())
      onRequest(w, request);
  });
  offerMinimize(w);
}

// ---------- X11 apps' own title bars, dragged ----------

CFunctionHook *g_messageHook = nullptr;
using ClientMessageFn = void (*)(void *, xcb_client_message_event_t *);

void startX11Drag(uint32_t xid, uint32_t direction) {
  using enum Desktop::View::eBackendResizeEdge;
  // _NET_WM_MOVERESIZE's directions: the sides clockwise from the top left, then move.
  constexpr Desktop::View::eBackendResizeEdge EDGES[] = {BACKEND_RESIZE_EDGE_TOP_LEFT,     BACKEND_RESIZE_EDGE_TOP,    BACKEND_RESIZE_EDGE_TOP_RIGHT,
                                                         BACKEND_RESIZE_EDGE_RIGHT,        BACKEND_RESIZE_EDGE_BOTTOM_RIGHT, BACKEND_RESIZE_EDGE_BOTTOM,
                                                         BACKEND_RESIZE_EDGE_BOTTOM_LEFT,  BACKEND_RESIZE_EDGE_LEFT};
  constexpr uint32_t MOVE = 8;
  // The button may be up again by the time the message is here: a drag begun
  // then would hold on to the pointer.
  if (direction > MOVE || !mouseButtonHeld())
    return;
  for (const auto &w : Desktop::windowState()->windows()) {
    if (!validMapped(w) || !w->backend().isX11() || w->backend().clientID().id != xid)
      continue;
    if (!w->isFloating() || Fullscreen::controller()->isFullscreen(w))
      return;
    if (direction == MOVE)
      w->backend().m_events.moveRequest.emit();
    else
      w->backend().m_events.resizeRequest.emit(EDGES[direction]);
    return;
  }
}

void onClientMessage(void *xwm, xcb_client_message_event_t *e) {
  if (g_enabled && e && e->format == 32 && g_pEventLoopManager) {
    const auto atom = HYPRATOMS.find("_NET_WM_MOVERESIZE");
    if (atom != HYPRATOMS.end() && atom->second != 0 && e->type == atom->second)
      g_pEventLoopManager->doLater([xid = e->window, direction = e->data.data32[2]] { startX11Drag(xid, direction); });
  }
  reinterpret_cast<ClientMessageFn>(g_messageHook->m_original)(xwm, e);
}

void hookClientMessages(HANDLE handle) {
  for (const auto &match : HyprlandAPI::findFunctionsByName(handle, "handleClientMessage")) {
    if (!match.demangled.contains("CXWM::handleClientMessage"))
      continue;
    g_messageHook = HyprlandAPI::createFunctionHook(handle, match.address, reinterpret_cast<void *>(&onClientMessage));
    if (g_messageHook && !g_messageHook->hook()) {
      HyprlandAPI::removeFunctionHook(handle, g_messageHook);
      g_messageHook = nullptr;
    }
    return;
  }
}

// Hyprland's own connection to Xwayland, which it keeps private: an explicit
// instantiation may name a private member.
template <auto Member> struct SConnectionOf {
  friend xcb_connection_t *connectionOf(CXWM &wm) { return wm.*Member ? static_cast<xcb_connection_t *>(*(wm.*Member)) : nullptr; }
};
template struct SConnectionOf<&CXWM::m_connection>;
xcb_connection_t *connectionOf(CXWM &wm);

// hl.plugin.windows_like.x11_undecorated(address): whether an X11 window asks
// for no decorations (_MOTIF_WM_HINTS), as one that draws its own does.
int luaX11Undecorated(lua_State *L) {
  const char *arg = lua_tostring(L, 1);
  const auto address = arg ? std::strtoull(arg, nullptr, 16) : 0;
  bool bare = false;
  for (const auto &w : Desktop::windowState()->windows()) {
    if (reinterpret_cast<uintptr_t>(w.get()) != address || !w->backend().isX11())
      continue;
    const auto atom = HYPRATOMS.find("_MOTIF_WM_HINTS");
    auto *conn = g_pXWayland && g_pXWayland->m_wm ? connectionOf(*g_pXWayland->m_wm) : nullptr;
    if (!conn || atom == HYPRATOMS.end() || atom->second == 0)
      break;
    const auto cookie = xcb_get_property(conn, 0, w->backend().clientID().id, atom->second, XCB_ATOM_ANY, 0, 5);
    if (auto *reply = xcb_get_property_reply(conn, cookie, nullptr)) {
      // flags, functions, decorations, ...; the second flag says decorations is set.
      const auto *hints = static_cast<const uint32_t *>(xcb_get_property_value(reply));
      bare = reply->format == 32 && xcb_get_property_value_length(reply) >= 12 && (hints[0] & 2) && hints[2] == 0;
      free(reply);
    }
    break;
  }
  lua_pushboolean(L, bare);
  return 1;
}

// The windows Hyprland was told about by org_kde_kwin_server_decoration, which
// it keeps private too.
template <auto Member> struct SDecosOf {
  friend const std::vector<UP<CServerDecorationKDE>> &decosOf(CServerDecorationKDEProtocol &p) { return p.*Member; }
};
template struct SDecosOf<&CServerDecorationKDEProtocol::m_decos>;
const std::vector<UP<CServerDecorationKDE>> &decosOf(CServerDecorationKDEProtocol &p);

// hl.plugin.windows_like.asks_for_title_bar(address): whether a Wayland window
// asks for one of the system's. GTK 3 does for each of its windows without a
// header bar (FileZilla), and says it draws its own for one with.
int luaAsksForTitleBar(lua_State *L) {
  constexpr uint32_t SERVER = 2;
  const char *arg = lua_tostring(L, 1);
  const auto address = arg ? std::strtoull(arg, nullptr, 16) : 0;
  bool asks = false;
  for (const auto &w : Desktop::windowState()->windows()) {
    if (reinterpret_cast<uintptr_t>(w.get()) != address || w->backend().isX11() || !PROTO::serverDecorationKDE)
      continue;
    const auto surface = w->resource();
    for (const auto &deco : decosOf(*PROTO::serverDecorationKDE))
      if (deco && surface && deco->m_surf == surface)
        asks = deco->m_mostRecentlyRequested == SERVER;
    break;
  }
  lua_pushboolean(L, asks);
  return 1;
}

// hl.plugin.windows_like.app_buttons(on): whether X11 windows can be dragged
// by their own title bars.
int luaAppButtons(lua_State *L) {
  g_enabled = lua_toboolean(L, 1);
  if (g_enabled)
    for (const auto &w : Desktop::windowState()->windows())
      if (validMapped(w))
        watch(w, false);
  lua_pushboolean(L, g_messageHook != nullptr);
  return 1;
}

} // namespace

namespace AppButtons {

void init(HANDLE handle) {
  g_handle = handle;
  hookClientMessages(handle);
  g_open = Event::bus()->m_events.window.openLate.listen([](PHLWINDOW w) {
    if (g_enabled)
      watch(w, true);
  });
  g_close = Event::bus()->m_events.window.close.listen([](PHLWINDOW w) { g_watched.erase(w.get()); });
  HyprlandAPI::addLuaFunction(handle, "windows_like", "app_buttons", luaAppButtons);
  HyprlandAPI::addLuaFunction(handle, "windows_like", "x11_undecorated", luaX11Undecorated);
  HyprlandAPI::addLuaFunction(handle, "windows_like", "asks_for_title_bar", luaAsksForTitleBar);
}

void exit() {
  if (g_messageHook)
    HyprlandAPI::removeFunctionHook(g_handle, g_messageHook);
  g_messageHook = nullptr;
  g_open.reset();
  g_close.reset();
  g_watched.clear();
}

} // namespace AppButtons
