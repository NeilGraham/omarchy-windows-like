#pragma once

#include <hyprland/src/desktop/DesktopTypes.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>

#include <functional>
#include <string>
#include <vector>

// Tabs a program has within one window of its own, told to the title bar's
// tab strip (tabs.cpp). See apptabs.cpp.
namespace AppTabs {

struct STab {
  int id = 0;
  std::string label;
  std::string data; // the program's own, for another window of it to take the tab over
};

struct SWindow {
  std::vector<STab> tabs;
  size_t current = 0;
};

// changed: a window's tabs are others now.
void init(std::function<void(PHLWINDOW)> changed);
void exit();

// Whether the title bars show tabs (plugin:windows_like:tabs): a program shows
// its own where they don't.
void show(bool shown);

// What a window has, or null: it has none of its own.
SWindow *of(PHLWINDOW w);

// To the program: a verb and what goes with it. What was done here already
// (the tab picked shows as picked at once) holds until the program has seen it.
void send(PHLWINDOW w, const std::string &verb, const std::vector<std::string> &with = {});

} // namespace AppTabs
