// Popups over every window, as on Windows.
//
// Hyprland draws a floating window together with its popups (tooltips, menus,
// a browser's hover text), so the window stacked above it covers them: the
// tooltip of a title in the window beside the focused one goes behind the
// focused one. On Windows a tooltip or menu is a window of its own, above all
// the others. Tiled windows already have something like it: Hyprland draws
// their popups after all tiled windows, but still under the floating ones.
//
// This holds back the popups while a workspace's windows are drawn (a
// floating window is drawn without them, a tiled window's popup pass is
// skipped) and draws them all once the windows are done, in the order the
// windows were drawn: the focused window's still come out on top.
//
// A window with a decoration on the overlay layer, which Hyprland draws over
// the window's popups, keeps them where they were: the overlay belongs above
// the window itself only, not above the windows in front of it.

#define WLR_USE_UNSTABLE

#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowPresentation.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/render/WindowRenderPresentation.hpp>
#include <hyprland/src/render/decorations/IHyprWindowDecoration.hpp>

#include "popups.hpp"

#include <vector>

using namespace Render;

namespace {

using RenderWorkspaceWindowsFn = void (*)(IHyprRenderer *, CRenderContext &, PHLMONITOR, PHLWORKSPACE, const Time::steady_tp &, eSceneMode);
using RenderWindowFn = void (*)(IHyprRenderer *, CRenderContext &, PHLWINDOW, PHLMONITOR, const SWindowRenderPresentation &, const Time::steady_tp &, bool,
                                eRenderPassMode, bool, bool);

CFunctionHook *g_workspaceHook = nullptr;
CFunctionHook *g_windowHook = nullptr;

struct SHeldPopups {
  PHLWINDOWREF window;
  PHLMONITORREF monitor;
  SWindowRenderPresentation presentation;
  Time::steady_tp time;
  bool decorate = false;
};

// Inside renderWorkspaceWindows (it can be entered again, for another
// workspace's picture, while one is being drawn: each keeps its own list).
std::vector<SHeldPopups> *g_held = nullptr;

bool hasOverlayDecoration(const PHLWINDOW &w) {
  for (const auto &d : w->presentation().decorations())
    if (d && d->getDecorationLayer() == DECORATION_LAYER_OVERLAY)
      return true;
  return false;
}

void hkRenderWindow(IHyprRenderer *self, CRenderContext &ctx, PHLWINDOW w, PHLMONITOR monitor, const SWindowRenderPresentation &presentation,
                    const Time::steady_tp &time, bool decorate, eRenderPassMode mode, bool ignorePosition, bool standalone) {
  const auto original = reinterpret_cast<RenderWindowFn>(g_windowHook->m_original);
  const bool hold = g_held && w && !ignorePosition && !standalone && mode != RENDER_PASS_MAIN && (mode == RENDER_PASS_POPUP || w->isFloating()) &&
                    !hasOverlayDecoration(w);
  if (!hold) {
    original(self, ctx, w, monitor, presentation, time, decorate, mode, ignorePosition, standalone);
    return;
  }
  if (mode == RENDER_PASS_ALL)
    original(self, ctx, w, monitor, presentation, time, decorate, RENDER_PASS_MAIN, ignorePosition, standalone);
  g_held->push_back({.window = w, .monitor = monitor, .presentation = presentation, .time = time, .decorate = decorate});
}

void hkRenderWorkspaceWindows(IHyprRenderer *self, CRenderContext &ctx, PHLMONITOR monitor, PHLWORKSPACE workspace, const Time::steady_tp &time,
                              eSceneMode mode) {
  std::vector<SHeldPopups> held;
  const auto outer = g_held;
  g_held = &held;
  reinterpret_cast<RenderWorkspaceWindowsFn>(g_workspaceHook->m_original)(self, ctx, monitor, workspace, time, mode);
  g_held = outer;

  const auto renderWindow = reinterpret_cast<RenderWindowFn>(g_windowHook->m_original);
  for (const auto &h : held) {
    const auto w = h.window.lock();
    const auto m = h.monitor.lock();
    if (w && m)
      renderWindow(self, ctx, w, m, h.presentation, h.time, h.decorate, RENDER_PASS_POPUP, false, false);
  }
}

CFunctionHook *hook(HANDLE handle, const std::string &name, const std::string &signature, void *destination) {
  for (const auto &match : HyprlandAPI::findFunctionsByName(handle, name))
    if (match.demangled.find(signature) != std::string::npos) {
      const auto h = HyprlandAPI::createFunctionHook(handle, match.address, destination);
      if (h && h->hook())
        return h;
      if (h)
        HyprlandAPI::removeFunctionHook(handle, h);
      return nullptr;
    }
  return nullptr;
}

} // namespace

namespace Popups {

void init(HANDLE handle) {
  // Both or neither: popups held back and never drawn would be lost.
  g_windowHook = hook(handle, "renderWindow", "IHyprRenderer::renderWindow(", reinterpret_cast<void *>(&hkRenderWindow));
  if (g_windowHook)
    g_workspaceHook = hook(handle, "renderWorkspaceWindows", "eSceneMode)", reinterpret_cast<void *>(&hkRenderWorkspaceWindows));
  if (g_windowHook && !g_workspaceHook) {
    HyprlandAPI::removeFunctionHook(handle, g_windowHook);
    g_windowHook = nullptr;
  }
  if (!g_workspaceHook)
    HyprlandAPI::addNotification(handle, "[windows-like] popups: couldn't hook the renderer; tooltips stay under the windows in front", CHyprColor{1.0, 0.6, 0.2, 1.0},
                                 8000);
}

} // namespace Popups
