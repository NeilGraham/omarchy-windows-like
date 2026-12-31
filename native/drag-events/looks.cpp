// The bar of a workspace, there with the workspace.
//
// A Windows workspace has the taskbar, one with another of Omarchy's layouts
// Omarchy's bar: one bar, which the shell lays out anew when the focused
// workspace goes from one to the other. That takes it a tenth of a second or
// so, with the bar of the workspace left still up, then none, and the windows
// laid out for the wrong one.
//
// So the bar's picture is taken as it is left, and the next time that look is
// wanted the picture stands in, in the same frame as the workspace, with the
// room the bar takes. The real one isn't drawn until it is in its place, and
// then takes over.

#define WLR_USE_UNSTABLE

#include <hyprland/src/desktop/state/ViewState.hpp>
#include <hyprland/src/desktop/view/LayerSurface.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/layout/LayoutManager.hpp>
#include <hyprland/src/managers/eventLoop/EventLoopManager.hpp>
#include <hyprland/src/managers/fullscreen/FullscreenController.hpp>
#include <hyprland/src/managers/input/InputManager.hpp>
#include <hyprland/src/protocols/core/Compositor.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/protocols/LayerShell.hpp>
#include <hyprland/src/protocols/types/Buffer.hpp>
#include <hyprland/src/render/Texture.hpp>
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/render/pass/TexPassElement.hpp>

extern "C" {
#include <lua.h>
}

#include "looks.hpp"

#include <chrono>
#include <map>
#include <string>

using namespace Render;

namespace {

constexpr const char *BAR = "omarchy-bar";
// From the bar being in its place to it being drawn there: the shell shows it
// only once a frame at the new size is up.
constexpr auto SETTLES = std::chrono::milliseconds(70);
// And to the last of its widgets being there (Omarchy's weather asks for its
// icon again): waited for while nobody does anything that would show on it.
constexpr auto WHOLE = std::chrono::milliseconds(500);
// A shell that is gone, or a bar that stays: the real one, whatever it is.
constexpr auto AT_MOST = std::chrono::milliseconds(1200);

HANDLE g_handle = nullptr;
CFunctionHook *g_layerHook = nullptr;
CFunctionHook *g_arrangeHook = nullptr;

struct SPicture {
  // As the shell drew it last, held so that it isn't drawn into again. (Not a
  // snapshot by Hyprland: on an HDR monitor those come out too dark.)
  SP<ITexture> texture;
  CHLBufferReference buffer;
  CBox geometry; // on the layout
  Vector2D pixels; // the monitor's, as it was taken
  double scale = 1;
  Desktop::CReservedArea reserved;
  bool blur = false;
};

struct SCover {
  std::string look;
  Time::steady_tp since;
  std::optional<Time::steady_tp> inPlace;
  bool touched = false; // the pointer is on it, or another window was picked
};

std::string g_look;
std::map<std::string, bool> g_fullscreenLeft; // monitor: as its last frame was
std::map<std::string, std::map<std::string, SPicture>> g_pictures; // monitor, look
std::map<std::string, SCover> g_covers;                            // monitor
SP<CEventLoopTimer> g_timer;
CHyprSignalListener g_stage, g_reload, g_removed, g_active;

using RenderLayerFn = void (*)(IHyprRenderer *, CRenderContext &, PHLLS, PHLMONITOR, const Time::steady_tp &, bool, bool, bool);
using ArrangeFn = void (*)(IHyprRenderer *, const MONITORID &);

PHLLS barOn(const PHLMONITOR &monitor) {
  for (const auto &ls : Desktop::viewState()->layers())
    if (ls && ls->mapped() && ls->m_namespace == BAR && ls->m_monitor.lock() == monitor && ls->m_layerSurface)
      return ls;
  return nullptr;
}

// A game or a video over the whole screen has no bar over it, and the bar under
// it is no picture to keep.
bool underFullscreen(const PHLMONITOR &monitor) {
  const auto full = Fullscreen::controller()->getFullscreenWindow(monitor);
  return full && Fullscreen::controller()->isFullscreen(full, Fullscreen::FSMODE_FULLSCREEN);
}

const SPicture *covering(const PHLMONITOR &monitor) {
  const auto cover = monitor ? g_covers.find(monitor->m_name) : g_covers.end();
  if (cover == g_covers.end())
    return nullptr;
  const auto looks = g_pictures.find(monitor->m_name);
  if (looks == g_pictures.end())
    return nullptr;
  const auto picture = looks->second.find(cover->second.look);
  return picture == looks->second.end() ? nullptr : &picture->second;
}

void reserve(const PHLMONITOR &monitor, const SPicture &picture) {
  monitor->m_reservedArea = picture.reserved;
  if (g_layoutManager)
    g_layoutManager->recalculateMonitor(monitor);
}

void hkRenderLayer(IHyprRenderer *self, CRenderContext &ctx, PHLLS ls, PHLMONITOR monitor, const Time::steady_tp &now, bool popups, bool lockscreen, bool scene) {
  if (ls && !popups && ls->m_namespace == BAR && covering(monitor))
    return;
  reinterpret_cast<RenderLayerFn>(g_layerHook->m_original)(self, ctx, ls, monitor, now, popups, lockscreen, scene);
}

void hkArrange(IHyprRenderer *self, const MONITORID &id) {
  reinterpret_cast<ArrangeFn>(g_arrangeHook->m_original)(self, id);
  if (g_covers.empty())
    return;
  for (const auto &ls : Desktop::viewState()->layers()) {
    const auto monitor = ls ? ls->m_monitor.lock() : nullptr;
    if (!monitor || monitor->m_id != id)
      continue;
    if (const auto picture = covering(monitor); picture && !(monitor->m_reservedArea == picture->reserved))
      reserve(monitor, *picture);
    return;
  }
}

void uncover(const std::string &name) {
  g_covers.erase(name);
  for (const auto &ls : Desktop::viewState()->layers()) {
    const auto monitor = ls ? ls->m_monitor.lock() : nullptr;
    if (!monitor || monitor->m_name != name)
      continue;
    g_pHyprRenderer->arrangeLayersForMonitor(monitor->m_id);
    g_pHyprRenderer->damageMonitor(monitor);
    return;
  }
}

void look(SP<CEventLoopTimer> self, void *) {
  const auto now = Time::steadyNow();
  std::vector<std::string> done;
  for (auto &[name, cover] : g_covers) {
    bool there = false;
    for (const auto &ls : Desktop::viewState()->layers()) {
      const auto monitor = ls ? ls->m_monitor.lock() : nullptr;
      if (!monitor || monitor->m_name != name || ls->m_namespace != BAR)
        continue;
      const auto picture = covering(monitor);
      there = picture && ls->m_geometry == picture->geometry;
      if (picture && picture->geometry.containsPoint(g_pInputManager->getMouseCoordsInternal()))
        cover.touched = true;
      // Not drawn, it is sent no frame events, and the shell waits for them to
      // go on with changing its size.
      if (ls->resource())
        ls->resource()->frame(now);
    }
    if (!there)
      cover.inPlace.reset();
    else if (!cover.inPlace)
      cover.inPlace = now;
    if ((cover.inPlace && now - *cover.inPlace >= (cover.touched ? SETTLES : WHOLE)) || now - cover.since >= AT_MOST)
      done.push_back(name);
  }
  for (const auto &name : done)
    uncover(name);
  self->updateTimeout(g_covers.empty() ? std::nullopt : std::optional<Time::steady_dur>(std::chrono::milliseconds(8)));
}

// hl.plugin.windows_like.look("windows" | "omarchy"): the look the focused
// workspace wants from here on.
int luaLook(lua_State *L) {
  const char *wanted = lua_tostring(L, 1);
  if (!wanted || !g_layerHook || !g_arrangeHook || g_look == wanted) {
    lua_pushboolean(L, false);
    return 1;
  }
  const std::string left = std::exchange(g_look, wanted);
  std::vector<PHLMONITOR> monitors;
  for (const auto &ls : Desktop::viewState()->layers()) {
    const auto monitor = ls ? ls->m_monitor.lock() : nullptr;
    if (monitor && ls->m_namespace == BAR && ls->mapped() && std::ranges::find(monitors, monitor) == monitors.end())
      monitors.push_back(monitor);
  }
  bool any = false;
  for (const auto &monitor : monitors) {
    const auto bar = barOn(monitor);
    // Not of one on its way still (gone back and forth quickly): the last
    // picture of it holds.
    if (bar && !left.empty() && !g_covers.contains(monitor->m_name) && !g_fullscreenLeft[monitor->m_name]) {
      if (const auto surface = bar->resource(); surface && surface->m_current.texture)
        g_pictures[monitor->m_name][left] = {surface->m_current.texture, surface->m_current.buffer, bar->m_geometry, monitor->m_pixelSize, monitor->m_scale,
                                             monitor->m_reservedArea, bar->shouldBlur()};
    }
    g_covers.erase(monitor->m_name);
    const auto &looks = g_pictures[monitor->m_name];
    const auto next = looks.find(g_look);
    if (next == looks.end() || next->second.pixels != monitor->m_pixelSize || next->second.scale != monitor->m_scale)
      continue;
    g_covers[monitor->m_name] = {.look = g_look, .since = Time::steadyNow()};
    reserve(monitor, next->second);
    g_pHyprRenderer->damageMonitor(monitor);
    any = true;
  }
  if (any && g_timer)
    g_timer->updateTimeout(std::chrono::milliseconds(8));
  lua_pushboolean(L, any);
  return 1;
}

void draw(const Event::SRenderStageEvent &e) {
  if (e.stage != RENDER_POST_WINDOWS || !e.context || !e.monitor)
    return;
  g_fullscreenLeft[e.monitor->m_name] = underFullscreen(e.monitor);
  if (g_covers.empty())
    return;
  const auto picture = covering(e.monitor);
  if (!picture || !picture->texture || underFullscreen(e.monitor))
    return;
  CTexPassElement::SRenderData d;
  d.tex = picture->texture;
  d.box = picture->geometry.copy().translate(-e.monitor->m_position).scale(e.monitor->m_scale).round();
  d.blur = picture->blur;
  if (picture->blur)
    d.ignoreAlpha = 0.3F;
  IHyprRenderer::addPassElement(e.context->get(), makeUnique<CTexPassElement>(std::move(d)));
}

CFunctionHook *hook(const std::string &name, const std::string &signature, void *destination) {
  for (const auto &match : HyprlandAPI::findFunctionsByName(g_handle, name))
    if (match.demangled.find(signature) != std::string::npos) {
      const auto h = HyprlandAPI::createFunctionHook(g_handle, match.address, destination);
      if (h && h->hook())
        return h;
      if (h)
        HyprlandAPI::removeFunctionHook(g_handle, h);
      return nullptr;
    }
  return nullptr;
}

} // namespace

namespace Looks {

void init(HANDLE handle) {
  g_handle = handle;
  g_layerHook = hook("renderLayer", "IHyprRenderer::renderLayer(", reinterpret_cast<void *>(&hkRenderLayer));
  g_arrangeHook = hook("arrangeLayersForMonitor", "IHyprRenderer::arrangeLayersForMonitor(", reinterpret_cast<void *>(&hkArrange));
  g_timer = makeShared<CEventLoopTimer>(std::nullopt, look, nullptr);
  g_pEventLoopManager->addTimer(g_timer);
  g_stage = Event::bus()->m_events.render.stage.listen([](const Event::SRenderStageEvent &e) { draw(e); });
  // Another theme, or other settings: the pictures are of the bars before.
  g_reload = Event::bus()->m_events.config.reloaded.listen([] { g_pictures.clear(); });
  g_removed = Event::bus()->m_events.monitor.removed.listen([](PHLMONITOR m) {
    if (m) {
      g_covers.erase(m->m_name);
      g_pictures.erase(m->m_name);
      g_fullscreenLeft.erase(m->m_name);
    }
  });
  // (The one focused with the workspace isn't one picked.)
  g_active = Event::bus()->m_events.window.active.listen([](PHLWINDOW, Desktop::eFocusReason) {
    for (auto &[name, cover] : g_covers)
      if (Time::steadyNow() - cover.since > SETTLES)
        cover.touched = true;
  });
  HyprlandAPI::addLuaFunction(handle, "windows_like", "look", luaLook);
}

void exit() {
  g_stage.reset();
  g_reload.reset();
  g_removed.reset();
  g_active.reset();
  g_covers.clear();
  g_pictures.clear();
  if (g_timer)
    g_pEventLoopManager->removeTimer(g_timer);
  g_timer.reset();
  if (g_layerHook)
    HyprlandAPI::removeFunctionHook(g_handle, g_layerHook);
  if (g_arrangeHook)
    HyprlandAPI::removeFunctionHook(g_handle, g_arrangeHook);
  g_layerHook = g_arrangeHook = nullptr;
}

} // namespace Looks
