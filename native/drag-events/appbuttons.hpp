#pragma once

#include <hyprland/src/plugins/PluginAPI.hpp>

// The buttons in title bars apps draw themselves (appbuttons.cpp).
namespace AppButtons {
void init(HANDLE handle);
void exit();
} // namespace AppButtons
