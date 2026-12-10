#pragma once

#include <hyprland/src/plugins/PluginAPI.hpp>

// Omarchy's title bar buttons on Windows workspaces: no tile button, and a
// minimize that works with the dock off. See titlebar.cpp.

namespace Titlebar {
  void init(HANDLE handle);
  void exit();
  // Room the tab strip gets back while a button is out of the title bar.
  double buttonsTrim();
}
