#pragma once

#include <QString>

// Lua for `hyprctl eval`: the window matching a selector ("address:0x…",
// "class:^…$") gets the keyboard, the pointer staying where it is.
// The same wrapping as keepPointer in the taskbar's TaskbarModel.js.
inline QString hyprFocusLua(const QString &selector) {
    return QString("local c = hl.get_config('cursor.no_warps'); local s = hl.get_config('cursor.warp_on_change_workspace'); "
                   "hl.config({ cursor = { no_warps = true, warp_on_change_workspace = 0 } }); "
                   "local ok, err = pcall(function() hl.dispatch(hl.dsp.focus({ window = \"%1\" })) end); "
                   "hl.config({ cursor = { no_warps = c, warp_on_change_workspace = s } }); "
                   "if not ok then error(err) end").arg(selector);
}
