#pragma once

#include <hyprland/src/desktop/DesktopTypes.hpp>

// What a window has above its content, without the border (main.cpp).
long frameHeight(PHLWINDOW w);

// Whether a mouse button is down (main.cpp).
bool mouseButtonHeld();
