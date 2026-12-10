// Omarchy's title bar buttons, made right for a Windows workspace.
//
// Omarchy's titlebars plugin (omarchy-hyprland-titlebars) gives every title
// bar the same buttons, added from Omarchy's config before this plugin's: close,
// tile, maximize and minimize. On a Windows workspace two of them are wrong:
//
//   - Tile hands the window to the tiling layout, where it has no title bar
//     and nothing on a Windows workspace can bring it back: it is lost until
//     closed. Windows has no such button, so here there is none.
//   - Minimize runs omarchy-hyprland-window-minimize, which does nothing while
//     Omarchy's dock is off (since Omarchy 4.6): nothing would bring the
//     window back. Here the dock is off because the taskbar does that, so the
//     button runs this project's own minimize instead.
//
// The titlebars plugin can't be told any of this: it has hyprbars.add_button
// and no way to take one away or change it. Its buttons are one list, in its
// exported global state, which this edits in place (and puts back for
// Omarchy's own looks): hl.plugin.windows_like.titlebar(look, minimize).
//
// The list's layout is the titlebars plugin's (globals.hpp, v0.7.4), built
// against the same Hyprland as this; a list that doesn't look like one (a
// later version laid out otherwise) is left alone.

#define WLR_USE_UNSTABLE

#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/config/ConfigValue.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowPresentation.hpp>
#include <hyprland/src/render/decorations/IHyprWindowDecoration.hpp>
#include <hyprland/src/ipc/s1/S1.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/render/Texture.hpp>

extern "C" {
#include <lua.h>
}

#include <dlfcn.h>

#include <format>
#include <map>
#include <optional>
#include <string>
#include <vector>

#include "titlebar.hpp"

namespace {

HANDLE g_handle = nullptr;
const char *TITLEBARS = "/usr/lib/omarchy-hyprland-titlebars/titlebars.so";

// SOmarchyFloatingHyprButton, as the titlebars plugin has it.
struct SButton {
  std::string cmd = "";
  bool userfg = false;
  CHyprColor fgcol = CHyprColor(0, 0, 0, 0);
  CHyprColor bgcol = CHyprColor(0, 0, 0, 0);
  float size = 10;
  std::string icon = "";
  std::string shape = "";
  std::map<int, SP<Render::ITexture>> iconTex;
};

// The start of SOmarchyFloatingGlobalState: its buttons come first.
struct SStateHead {
  std::vector<SButton> buttons;
};

// The tile button while it is out, and where it was.
std::optional<SButton> g_tile;
size_t g_tileAt = 0;
// Omarchy's minimize, while this project's stands in for it.
std::string g_omarchyMinimize;
double g_trim = 0;

std::vector<SButton> *buttons() {
  void *lib = dlopen(TITLEBARS, RTLD_NOW | RTLD_NOLOAD);
  if (!lib)
    return nullptr;
  auto *state = static_cast<UP<SStateHead> *>(dlsym(lib, "g_pOmarchyFloatingGlobalState"));
  dlclose(lib); // only the reference RTLD_NOLOAD took: Hyprland's stays
  if (!state || !*state)
    return nullptr;
  auto &list = (*state)->buttons;
  // A list of this plugin's making: a few buttons of a sane size, each with a
  // command. Anything else is a layout this doesn't know.
  if (list.size() > 16)
    return nullptr;
  for (const auto &b : list)
    if (!(b.size >= 1 && b.size <= 512) || b.cmd.empty() || b.cmd.size() > 4096 || b.shape.size() > 64)
      return nullptr;
  return &list;
}

void redraw() {
  for (const auto &w : Desktop::windowState()->windows())
    if (w && w->mapped()) {
      for (const auto &deco : w->presentation().decorations())
        deco->damageEntire();
      g_pHyprRenderer->damageWindow(w);
    }
}

// hl.plugin.windows_like.titlebar(look, minimize): look "windows" takes the
// tile button out and has minimize run the command given (%WINDOW% is the
// window's address, as in Omarchy's); any other look puts Omarchy's back.
// False when the titlebars plugin isn't there or its buttons can't be read.
int luaTitlebar(lua_State *L) {
  const char *lookArg = lua_tostring(L, 1);
  const char *minimizeArg = lua_tostring(L, 2);
  auto *list = buttons();
  if (!list || !lookArg) {
    lua_pushboolean(L, false);
    return 1;
  }
  const bool windows = std::string{lookArg} == "windows";
  const std::string minimize = minimizeArg ? minimizeArg : "";
  bool changed = false;

  size_t tileAt = list->size();
  for (size_t i = 0; i < list->size(); ++i)
    if ((*list)[i].shape == "tile")
      tileAt = i;
  if (windows && tileAt < list->size()) {
    static auto PADDING = CConfigValue<Config::INTEGER>("plugin:hyprbars:bar_button_padding");
    g_tile = std::move((*list)[tileAt]);
    g_tileAt = tileAt;
    g_trim = g_tile->size + *PADDING;
    list->erase(list->begin() + tileAt);
    changed = true;
  } else if (!windows && g_tile) {
    // After a config reload the list is Omarchy's afresh, tile and all.
    if (tileAt == list->size()) {
      list->insert(list->begin() + std::min(g_tileAt, list->size()), std::move(*g_tile));
      changed = true;
    }
    g_tile.reset();
    g_trim = 0;
  } else if (tileAt < list->size()) {
    g_trim = 0;
  }

  for (auto &b : *list) {
    if (b.shape != "minimize")
      continue;
    if (windows && !minimize.empty() && b.cmd != minimize) {
      g_omarchyMinimize = b.cmd;
      b.cmd = minimize;
    } else if (!windows && !g_omarchyMinimize.empty() && b.cmd == minimize) {
      b.cmd = g_omarchyMinimize;
    }
  }

  if (changed)
    redraw();
  lua_pushboolean(L, true);
  return 1;
}

std::string jsonString(const std::string &s) {
  std::string out = "\"";
  for (const char c : s) {
    if (c == '"' || c == '\\')
      out += '\\';
    if (static_cast<unsigned char>(c) >= 0x20)
      out += c;
  }
  return out + "\"";
}

// hyprctl windowslike-titlebar: the title bar's buttons, right to left, as
// JSON (for tests); null when they can't be read.
IPC::Socket1::SResponse titlebarJson(const IPC::Socket1::SRequest &) {
  const auto *list = buttons();
  if (!list)
    return std::string{"null"};
  std::string out = "[";
  for (const auto &b : *list)
    out += std::format("{}{{\"shape\":{},\"size\":{},\"cmd\":{}}}", out.size() > 1 ? "," : "", jsonString(b.shape), b.size, jsonString(b.cmd));
  return out + "]";
}
SP<IPC::Socket1::SCommand> g_titlebarCommand;

} // namespace

namespace Titlebar {

void init(HANDLE handle) {
  g_handle = handle;
  HyprlandAPI::addLuaFunction(handle, "windows_like", "titlebar", luaTitlebar);
  g_titlebarCommand = HyprlandAPI::registerHyprCtlCommand(
      handle, IPC::Socket1::SCommand{.name = "windowslike-titlebar", .match = IPC::Socket1::COMMAND_MATCH_EXACT, .handler = titlebarJson});
}

void exit() {
  if (g_titlebarCommand)
    HyprlandAPI::unregisterHyprCtlCommand(g_handle, g_titlebarCommand);
  g_titlebarCommand.reset();
}

double buttonsTrim() {
  return g_trim;
}

} // namespace Titlebar
