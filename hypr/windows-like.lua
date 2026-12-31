-- omarchy-windows-like: the Hyprland side.
--
-- Loaded from ~/.config/hypr/windows-like.lua, which `omarchy-windows-like
-- setup` writes and requires from ~/.config/hypr/hyprland.lua.

-- The native plugin: drag events for snapping, side resizing, and tabs. It is
-- built for the running Hyprland by setup, and again after `omarchy update`
-- by the post-update hook. See native/drag-events/.
local home = os.getenv("HOME") or ""
-- OMARCHY_WINDOWS_LIKE_NATIVE points tests at a fresh build.
local native = os.getenv("OMARCHY_WINDOWS_LIKE_NATIVE") or (home .. "/.local/lib/omarchy-windows-like/drag-events.so")
local file = io.open(native, "r")
if file then
  file:close()
  hl.plugin.load(native)
end

-- Settings: ~/.config/omarchy-windows-like/settings.json, which
-- `omarchy-windows-like apply` (run by Windows-like Settings) turns into this
-- Lua table. Missing keys fall back to the defaults below.
-- OMARCHY_WINDOWS_LIKE_SETTINGS points tests at a settings file of their own.
local settings = {}
local settings_path = os.getenv("OMARCHY_WINDOWS_LIKE_SETTINGS") or (home .. "/.config/omarchy-windows-like/settings.lua")
local settings_file = io.open(settings_path, "r")
if settings_file then
  settings_file:close()
  local ok, loaded = pcall(dofile, settings_path)
  if ok and type(loaded) == "table" then
    settings = loaded
  end
end

-- setting("tabs.enabled", true)
local function setting(path, fallback)
  local value = settings
  for key in string.gmatch(path, "[^.]+") do
    if type(value) ~= "table" then
      return fallback
    end
    value = value[key]
  end
  if value == nil then
    return fallback
  end
  return value
end

-- ---------- Workspace layouts: Windows, a fourth one ----------
--
-- Omarchy gives each workspace a layout, cycled with Super + L: tiling
-- (Hyprland's dwindle), floating and scrolling. Windows is a fourth: a
-- floating workspace with the taskbar and Start in place of Omarchy's bar and
-- dock, windows focused by a click, and Super alone opening Start. The other
-- three are Omarchy's own, as it has them; snapping, tabs and the rest work
-- wherever windows float.
--
-- Under the hood a Windows workspace is floating to Omarchy (its saved modes,
-- o.workspace_mode). What tells it from plain floating is kept here: the
-- default (general.defaultLayout), and the workspaces whose floating is the
-- other one, in workspace-layouts.lua in this project's state folder.
--
-- Whenever the focused workspace turns from one look to the other, the shell
-- hears it (custom event windows-like-layout:windows or :omarchy) and swaps
-- the bar (WindowsLike.qml). Everything here runs inside Hyprland, so neither
-- Super + L nor a workspace switch starts a program on the way.
local state_home = os.getenv("XDG_STATE_HOME")
if not state_home or state_home == "" then
  state_home = home .. "/.local/state"
end
local omarchy_layouts_dir = state_home .. "/omarchy/workspace-layouts"
local own_layouts_file = state_home .. "/omarchy-windows-like/workspace-layouts.lua"

-- Omarchy's saved modes, read with only o.workspace_mode defined, recording
-- what each file says. Kept current from then on by watching the calls.
local function omarchy_saved_layouts()
  local found = { default = nil, modes = {} }
  local list = io.popen("ls -1 '" .. omarchy_layouts_dir:gsub("'", "'\\''") .. "' 2>/dev/null")
  if not list then
    return found
  end
  local sandbox = {
    tostring = tostring,
    o = {
      workspace_mode = function(spec)
        if type(spec) ~= "table" then
          return
        end
        if spec.default then
          found.default = spec.default
        elseif spec.workspace ~= nil then
          found.modes[tostring(spec.workspace)] = spec.mode
        end
      end,
    },
  }
  for name in list:lines() do
    if name:match("%.lua$") then
      local chunk = loadfile(omarchy_layouts_dir .. "/" .. name, "t", sandbox)
      if chunk then
        pcall(chunk)
      end
    end
  end
  list:close()
  return found
end

local omarchy_layouts = omarchy_saved_layouts()

local function load_own_layouts()
  local ok, loaded = pcall(dofile, own_layouts_file)
  return (ok and type(loaded) == "table") and loaded or {}
end

-- Workspace id -> "windows" or "floating", for floating workspaces that
-- aren't the default kind of floating.
local floating_kinds = load_own_layouts()

local function save_own_layouts()
  local ids = {}
  for id in pairs(floating_kinds) do
    ids[#ids + 1] = id
  end
  table.sort(ids, function(a, b) return (tonumber(a) or 0) < (tonumber(b) or 0) end)
  local lines = { "-- Written by omarchy-windows-like (hypr/windows-like.lua): floating workspaces", "-- that aren't the default kind of floating.", "return {" }
  for _, id in ipairs(ids) do
    lines[#lines + 1] = string.format("  [%q] = %q,", id, floating_kinds[id])
  end
  lines[#lines + 1] = "}"
  os.execute("mkdir -p '" .. (state_home .. "/omarchy-windows-like"):gsub("'", "'\\''") .. "'")
  local out = io.open(own_layouts_file .. ".new", "w")
  if out then
    out:write(table.concat(lines, "\n") .. "\n")
    out:close()
    os.rename(own_layouts_file .. ".new", own_layouts_file)
  end
end

-- The default layout: general.defaultLayout, or from the older switch.
local default_layout = setting("general.defaultLayout", setting("general.floatingDefault", true) and "windows" or "dwindle")
local windows_layout_on = setting("taskbar.enabled", true)
if not windows_layout_on and default_layout == "windows" then
  default_layout = "floating"
end

-- Omarchy's mode for a workspace, and its default for the ones without.
local function omarchy_default()
  return omarchy_layouts.default or hl.get_config("general.layout") or "dwindle"
end

local function omarchy_mode(id)
  return omarchy_layouts.modes[tostring(id)] or omarchy_default()
end

-- "windows", "dwindle", "floating" or "scrolling"; nil for a special or named
-- workspace, which keeps whatever look was showing.
local function layout_of(id)
  id = tonumber(id)
  if not id or id < 1 then
    return nil
  end
  local mode = omarchy_mode(id)
  if mode ~= "floating" then
    return mode
  end
  if not windows_layout_on then
    return "floating"
  end
  return floating_kinds[tostring(id)] or (default_layout == "windows" and "windows" or "floating")
end

-- The look the focused workspace wants, and the one the shell was last told.
local announced = nil
local own_follow_mouse = nil

local function focus_follows_look(look)
  if not setting("general.scrollUnfocused", true) then
    return
  end
  -- On a Windows workspace, windows are focused as on Windows: by a click,
  -- which also raises, never by the pointer passing over them; and scrolling
  -- reaches whatever window is under the pointer, focused or not. That is
  -- follow_mouse = 2. Elsewhere the user's own follow_mouse.
  local current = hl.get_config("input.follow_mouse")
  if own_follow_mouse == nil and current ~= 2 then
    own_follow_mouse = current
  end
  local want = look == "windows" and 2 or own_follow_mouse
  if want ~= nil and current ~= want then
    hl.config({ input = { follow_mouse = want } })
  end
end

-- Omarchy's title bar buttons follow the look (native/drag-events/titlebar.cpp):
-- on Windows no tile button, which would take the window where nothing here
-- brings it back, and a minimize that works with Omarchy's dock off.
local minimize_command = "'" .. (home .. "/.local/bin/omarchy-windows-like"):gsub("'", "'\\''") .. "' minimize %WINDOW%"

local function titlebar_follows_look(look)
  local plugin = hl.plugin.windows_like
  if plugin and plugin.titlebar then
    plugin.titlebar(look, minimize_command)
  end
end

-- On a Windows workspace the pointer stays where it is, as on Windows: a
-- window that opens or is focused (by a key, a click on the taskbar) doesn't
-- carry it to its middle, and nor does leaving for another workspace.
-- Elsewhere the user's own cursor settings, as they were.
local own_warps = nil

local function pointer_follows_look(look)
  if not setting("general.keepPointer", true) then
    return
  end
  local no_warps = hl.get_config("cursor.no_warps")
  local on_change = hl.get_config("cursor.warp_on_change_workspace")
  if own_warps == nil and not (no_warps == true and on_change == 0) then
    own_warps = { no_warps = no_warps, on_change = on_change }
  end
  local want = look == "windows" and { no_warps = true, on_change = 0 } or own_warps
  if want ~= nil and (no_warps ~= want.no_warps or on_change ~= want.on_change) then
    hl.config({ cursor = { no_warps = want.no_warps, warp_on_change_workspace = want.on_change } })
  end
end

-- A Glassy taskbar has what is behind it blurred, as Omarchy's Glassy bar has,
-- but by rules that are always here: Omarchy puts its own in and takes them out
-- as the bar changes, and reloads this whole configuration each time (see
-- Layouts.js). Only the blur itself follows the look.
local glassy_taskbar = false
do
  local bar = io.open(state_home .. "/omarchy-windows-like/bar-windows.json", "r")
  if bar then
    glassy_taskbar = bar:read("a"):find('"background"%s*:%s*"glassy"') ~= nil
    bar:close()
  end
end
local own_blur = hl.get_config("decoration.blur.enabled")
local glass_blur = own_blur
if glassy_taskbar then
  local ok, glass = pcall(require, "default.hypr.glass")
  if ok and type(glass) == "function" and pcall(glass) then
    glass_blur = hl.get_config("decoration.blur.enabled")
    hl.layer_rule({ match = { namespace = "^omarchy-bar$" }, blur = true, ignore_alpha = 0.3 })
  end
end

local function blur_follows_look(look)
  local want = look == "windows" and glass_blur or own_blur
  if want ~= nil and glass_blur ~= own_blur and hl.get_config("decoration.blur.enabled") ~= want then
    hl.config({ decoration = { blur = { enabled = want } } })
  end
end

local function announce(force)
  local focused = hl.get_active_workspace()
  local layout = focused and layout_of(focused.id)
  if not layout then
    return
  end
  local look = layout == "windows" and "windows" or "omarchy"
  titlebar_follows_look(look)
  if force or look ~= announced then
    announced = look
    -- The bar's stand-in, in the same frame as the workspace
    -- (native/drag-events/looks.cpp), until the shell has the real one there.
    local plugin = hl.plugin.windows_like
    if plugin and plugin.look then
      plugin.look(look)
    end
    hl.dispatch(hl.dsp.event("windows-like-layout:" .. look))
  end
  -- After Omarchy's own handlers for the same event, whichever runs first.
  hl.timer(function()
    focus_follows_look(look)
    blur_follows_look(look)
    pointer_follows_look(look)
  end, { type = "oneshot", timeout = 1 })
end

-- What the focused workspace looks like, for the shell as it starts:
-- hyprctl eval 'windows_like_announce()'.
function windows_like_announce()
  announce(true)
end

function windows_like_layout(id)
  return layout_of(id or (hl.get_active_workspace() or {}).id)
end

-- Omarchy's own ways of changing a mode (its bar's layout button, the dock's
-- menu, Appearance > Workspace Layout) go through o.workspace_mode: kept in
-- step from here. They know only Omarchy's three, so a workspace they float
-- gets Omarchy's floating; one given the mode it has (as a change of default
-- saves busy workspaces' own) stays the kind it was.
local setting_layout = false
if o and type(o.workspace_mode) == "function" then
  local omarchy_workspace_mode = o.workspace_mode
  o.workspace_mode = function(spec)
    omarchy_workspace_mode(spec)
    if type(spec) ~= "table" then
      return
    end
    if spec.default then
      omarchy_layouts.default = spec.default
    elseif spec.workspace ~= nil then
      local id = tostring(spec.workspace)
      local was = omarchy_mode(id)
      omarchy_layouts.modes[id] = spec.mode
      if not setting_layout and spec.mode ~= was then
        local kind = nil
        if spec.mode == "floating" and windows_layout_on and default_layout == "windows" then
          kind = "floating"
        end
        if floating_kinds[id] ~= kind then
          floating_kinds[id] = kind
          save_own_layouts()
        end
      end
    end
    if not setting_layout then
      hl.timer(function() announce() end, { type = "oneshot", timeout = 1 })
    end
  end
end

-- Where each floating window was, so a workspace tiled for a while and
-- floated again puts them back (Omarchy would cascade them).
local floating_places = {}

local function remember_places(id)
  for _, window in ipairs(hl.get_workspace_windows(tostring(id)) or {}) do
    if window.floating and (window.fullscreen or 0) == 0 and window.at and window.size then
      floating_places[window.address] = { x = window.at.x, y = window.at.y, w = window.size.x, h = window.size.y }
    end
  end
end

local function restore_places(id)
  for _, window in ipairs(hl.get_workspace_windows(tostring(id)) or {}) do
    local place = floating_places[window.address]
    if place and window.floating and (window.fullscreen or 0) == 0 then
      local selector = "address:" .. window.address
      hl.dispatch(hl.dsp.window.resize({ x = place.w, y = place.h, relative = false, window = selector }))
      hl.dispatch(hl.dsp.window.move({ x = place.x, y = place.y, relative = false, window = selector }))
    end
    floating_places[window.address] = nil
  end
end

-- Omarchy's saved mode file for a workspace, as its own layout command
-- writes it: none when the workspace follows the default.
local function save_omarchy_mode(id, mode)
  local path = omarchy_layouts_dir .. "/" .. id .. ".lua"
  if mode == omarchy_default() then
    os.remove(path)
    return
  end
  os.execute("mkdir -p '" .. omarchy_layouts_dir:gsub("'", "'\\''") .. "'")
  local out = io.open(path .. ".new", "w")
  if out then
    out:write(string.format('o.workspace_mode({ workspace = "%s", mode = "%s" })\n', id, mode))
    out:close()
    os.rename(path .. ".new", path)
  end
end

local notify_command = home .. "/.local/bin/omarchy-windows-like"

local function set_layout(id, layout)
  id = tostring(id)
  local from = layout_of(id)
  if not from or from == layout then
    return
  end
  local mode = layout == "windows" and "floating" or layout
  local floated = from == "windows" or from == "floating"
  local floats = mode == "floating"

  if floated and not floats then
    remember_places(id)
  end
  if mode ~= omarchy_mode(id) then
    setting_layout = true
    local ok, err = pcall(function()
      if o and type(o.workspace_mode) == "function" then
        o.workspace_mode({ workspace = id, mode = mode })
      else
        omarchy_layouts.modes[id] = mode
        if mode ~= "floating" then
          hl.workspace_rule({ workspace = id, layout = mode })
        end
      end
    end)
    setting_layout = false
    if not ok then
      hl.exec_cmd("notify-send 'Windows-like' 'Could not change the layout'")
      return
    end
    save_omarchy_mode(id, mode)
  end

  -- Which floating it is, when it isn't the default kind.
  local default_kind = default_layout == "windows" and "windows" or "floating"
  local kind = floats and layout ~= default_kind and layout or nil
  if floating_kinds[id] ~= kind then
    floating_kinds[id] = kind
    save_own_layouts()
  end

  announce()
  if floats and not floated then
    hl.timer(function() restore_places(id) end, { type = "oneshot", timeout = 1 })
  end
  -- Omarchy's notice, its bar's layout button and its dock catch up after.
  hl.exec_cmd("'" .. notify_command:gsub("'", "'\\''") .. "' layout-changed " .. layout)
end

local cycle_order = windows_layout_on and { "windows", "dwindle", "floating", "scrolling" } or { "dwindle", "floating", "scrolling" }

function windows_like_cycle(step)
  local focused = hl.get_active_workspace()
  local current = focused and layout_of(focused.id)
  if not current then
    return
  end
  local at = 1
  for i, layout in ipairs(cycle_order) do
    if layout == current then
      at = i
    end
  end
  set_layout(focused.id, cycle_order[(at - 1 + (step or 1)) % #cycle_order + 1])
end

function windows_like_set_layout(layout, id)
  local focused = hl.get_active_workspace()
  set_layout(id or (focused and focused.id), layout)
end

if windows_layout_on then
  local forward = function() windows_like_cycle(1) end
  local back = function() windows_like_cycle(-1) end
  if o and type(o.bind_expressions) == "table" then
    o.bind_expressions[forward] = "windows_like_cycle(1)"
    o.bind_expressions[back] = "windows_like_cycle(-1)"
  end
  o.rebind("SUPER + L", "Cycle workspace layout", forward)
  o.rebind("SUPER + ALT + L", "Cycle workspace layout back", back)
end

hl.on("workspace.active", function() announce() end)
hl.on("monitor.focused", function() announce() end)
-- A display going or coming back can leave the focused workspace with another
-- layout without a workspace.active: Omarchy's per-monitor workspaces renumber
-- the one shown (1 -> 11 on the stand-in monitor, then 11 -> 2 when Hyprland
-- has parked the returning display on 1), and a number keeps its own layout.
-- Checked once Omarchy's reconcile (on a 1 ms timer after a removal) is done.
local function announce_soon()
  hl.timer(function() announce() end, { type = "oneshot", timeout = 300 })
end
hl.on("monitor.added", announce_soon)
hl.on("monitor.removed", announce_soon)
hl.on("workspace.move_to_monitor", announce_soon)
hl.on("workspace.removed", announce_soon)

-- Workspaces keep their numbers through standby. When the only display goes,
-- Omarchy's per-monitor workspaces (monitor-workspaces.lua) give Hyprland's
-- stand-in monitor a block of its own and renumber what it holds (1 -> 11);
-- when the display comes back, Hyprland has already parked it on 1, the
-- lowest free number, so Omarchy brings 11 back as 2. The windows of
-- workspace 1 wake up on 2, with workspace 2's layout. So: as the last real
-- display goes, where each window is is written down (in a file, as Omarchy
-- may reload the config on the way back), and once a display is back and
-- Omarchy is done, a workspace whose windows all came from another number
-- that is free again gets that number back. A second monitor going while
-- another stays is Omarchy's to merge, and left as it does it.
local away_file = state_home .. "/omarchy-windows-like/display-away.lua"

local function real_monitors(gone)
  local count = 0
  for _, monitor in ipairs(hl.get_monitors() or {}) do
    if monitor.name ~= gone and monitor.name ~= "FALLBACK" and not monitor.is_mirror then
      count = count + 1
    end
  end
  return count
end

local function regular(workspace)
  return workspace and not workspace.special and tonumber(workspace.id) and tonumber(workspace.id) > 0
end

local function note_where_windows_are()
  local lines = { "-- Written by omarchy-windows-like as the last display went (hypr/windows-like.lua).", "return {" }
  for _, workspace in ipairs(hl.get_workspaces() or {}) do
    if regular(workspace) and (workspace.windows or 0) > 0 then
      for _, window in ipairs(hl.get_workspace_windows(tostring(workspace.id)) or {}) do
        lines[#lines + 1] = string.format("  [%q] = %d,", tostring(window.address), workspace.id)
      end
    end
  end
  lines[#lines + 1] = "}"
  os.execute("mkdir -p '" .. (state_home .. "/omarchy-windows-like"):gsub("'", "'\\''") .. "'")
  local out = io.open(away_file .. ".new", "w")
  if out then
    out:write(table.concat(lines, "\n") .. "\n")
    out:close()
    os.rename(away_file .. ".new", away_file)
  end
end

local function give_numbers_back(tries)
  local ok, away = pcall(dofile, away_file)
  if not ok or type(away) ~= "table" then
    return
  end
  if real_monitors() == 0 then
    return -- still away: kept for when a display comes
  end
  -- Each workspace with windows, and the numbers its windows had.
  local from = {}
  for address, id in pairs(away) do
    local window = hl.get_window("address:" .. address)
    local workspace = window and window.workspace
    if regular(workspace) then
      local now = tonumber(workspace.id)
      from[now] = from[now] or {}
      from[now][id] = true
    end
  end
  local now_ids = {}
  for now in pairs(from) do
    now_ids[#now_ids + 1] = now
  end
  table.sort(now_ids)
  local waiting = false
  for _, now in ipairs(now_ids) do
    local origins = {}
    for id in pairs(from[now]) do
      origins[#origins + 1] = id
    end
    local was = origins[1]
    if #origins == 1 and was ~= now then
      local there = hl.get_workspace(was)
      if not there then
        hl.dispatch(hl.dsp.workspace.change_id({ workspace = tostring(now), id = was }))
      elseif (there.windows or 0) == 0 then
        waiting = true -- the empty one Hyprland parked the display on, about to go
      end
    end
  end
  if waiting and (tries or 0) < 5 then
    hl.timer(function() give_numbers_back((tries or 0) + 1) end, { type = "oneshot", timeout = 400 })
    return
  end
  os.remove(away_file)
  announce_soon()
end

hl.on("monitor.removed", function(monitor)
  if real_monitors(monitor and monitor.name) ~= 0 then
    return
  end
  local noted = io.open(away_file, "r")
  if noted then
    noted:close() -- the first note stands, if displays come and go in a row
  else
    note_where_windows_are()
  end
end)
hl.on("monitor.added", function(monitor)
  if monitor and monitor.name ~= "FALLBACK" then
    hl.timer(function() give_numbers_back(0) end, { type = "oneshot", timeout = 500 })
  end
end)
-- A config reload on the way back (Omarchy reloads for a display that came
-- back without a mode) starts this file afresh: the note is still there.
hl.timer(function() give_numbers_back(0) end, { type = "oneshot", timeout = 600 })
hl.timer(function() announce(true) end, { type = "oneshot", timeout = 150 })

-- Windows programs under Wine name their windows after the program
-- ("notepad++.exe"). They float on their own account, so a floating workspace
-- leaves them the size they ask for (a dialog stays a dialog) instead of the
-- size it gives a window it floats itself. Under Proton they are
-- steam_app_<id>, which Omarchy already leaves alone as games.
if setting("compatibility.enabled", true) then
  o.window("^.+\\.[eE][xX][eE]$", { float = true })
end

-- The blank window beside an installer. Programs made with Delphi (Inno Setup's
-- installers, GOG's among them) keep a window of no size in the middle of the
-- screen that stands for the program. Windows shows nothing of it; Hyprland
-- gives a window of no size one, and it is an empty white square. It is put
-- on a workspace that is never shown: closed, it would take the program along.
--
-- Hyprland doesn't tell what size was asked for, but the one it gives an X11
-- window of none is 800 x 800 pixels. So it is a window with no title of
-- exactly that size, or of that size less a frame whose corner is the very
-- middle of a screen, where Delphi puts it; and the program has another
-- window.
if setting("compatibility.enabled", true) then
  local BLANK = "windows-like-blank"
  o.window({ tag = BLANK }, { no_focus = true, focus_on_activate = false })

  local function from_windows(window)
    local class = string.lower(tostring(window.initial_class or ""))
    return window.xwayland and (class:match("^steam_app_") or class:match("%.exe$") or class:match("%.tmp$"))
  end

  local function in_the_middle(window)
    for _, monitor in ipairs(hl.get_monitors()) do
      local scale = monitor.scale or 1
      local width, height = monitor.width / scale, monitor.height / scale
      local x, y = window.at.x - monitor.x, window.at.y - monitor.y
      -- Its frame moves it a few pixels right, and a title bar down. On a
      -- small screen it doesn't fit there, and opens against the edges first.
      local function at(left, top)
        return x - left >= -1 and x - left <= 6 and y - top >= -1 and y - top <= 36
      end
      if at(width / 2, height / 2) or at(math.min(width / 2, width - window.size.x), math.min(height / 2, height - window.size.y)) then
        return true
      end
    end
    return false
  end

  -- "yes", "maybe" (the size fits, the place doesn't yet), or nil. In pixels,
  -- which a scaled display has more of than Hyprland's units.
  local function blank(window, scales)
    local size_fits = false
    for _, scale in ipairs(scales) do
      local w = math.floor(window.size.x * scale + 0.5)
      local h = math.floor(window.size.y * scale + 0.5)
      if w == 800 and h == 800 and tostring(window.title or "") == "" then
        return "yes"
      end
      size_fits = size_fits or (w >= 780 and w <= 800 and h >= 700 and h <= 800)
    end
    return size_fits and (in_the_middle(window) and "yes" or "maybe") or nil
  end

  local function has_another(window)
    for _, other in ipairs(hl.get_windows()) do
      if other.pid == window.pid and other.address ~= window.address and other.mapped then
        return true
      end
    end
    return false
  end

  -- Put away as it opens, before it is ever drawn, and brought back if it
  -- turns out to be a real window: one of nearly that size elsewhere, after
  -- a moment, or a program's only window, after a little longer.
  hl.on("window.open", function(opened)
    if not from_windows(opened) or (opened.fullscreen or 0) ~= 0 then
      return
    end
    local scales = { 1, opened.monitor and opened.monitor.scale or 1 }
    local home = opened.workspace and opened.workspace.name
    if not home or not blank(opened, scales) then
      return
    end
    local selector = "address:" .. tostring(opened.address)
    hl.dispatch(hl.dsp.window.tag({ tag = "+" .. BLANK, window = opened }))
    hl.dispatch(hl.dsp.window.move({ workspace = "special:" .. BLANK, follow = false, window = opened }))

    local function look(last)
      local window = hl.get_window(selector)
      if not window or not window.mapped then
        return
      end
      local verdict = blank(window, scales)
      if verdict == "yes" and (has_another(window) or not last) then
        if not last then
          hl.timer(function() look(true) end, { type = "oneshot", timeout = 2000 })
        end
        return
      end
      hl.dispatch(hl.dsp.window.tag({ tag = "-" .. BLANK, window = window }))
      hl.dispatch(hl.dsp.window.move({ workspace = home, follow = false, window = window }))
      hl.dispatch(hl.dsp.focus({ window = window }))
    end
    hl.timer(function() look(false) end, { type = "oneshot", timeout = 400 })
  end)
end

-- Games: only what is turned on is set; off leaves the user's own settings.
if setting("games.vrr", false) then
  hl.config({ misc = { vrr = 2 } })
end
if setting("games.tearing", false) then
  hl.config({ general = { allow_tearing = true } })
  o.window("^steam_app_.*$", { immediate = true })
end

-- ---------- Apps' own title bars ----------
--
-- An app that draws its own title bar, with minimize, maximize and close in
-- it (Chrome beside its tabs, GTK apps), has no second one from Omarchy over
-- it, as on Windows (general.appButtons; apply has those apps show the
-- buttons, which Omarchy turns off). Which apps do is told by what they run
-- on: GTK 4 always draws its own, GTK 3 does when it says so: on Wayland by
-- not asking for one (FileZilla, whose windows are plain, does), on X11 by
-- asking for no decorations. Chromium browsers are Omarchy's own rule.
--
-- Electron apps load GTK too, and one that draws its own frame may have no
-- buttons in it, so only those known to have all three count, and only while
-- they ask to draw their own (each has a setting for the system's). Whatever
-- else is in general.ownTitleBars (window classes) never has Omarchy's.
-- Everything else keeps it.
local own_frames = setting("general.appButtons", true)
local OWN_FRAME_TAG = "windows-like-own-frame"
local OWN_BUTTONS = {
  -- VS Code and the editors made from it.
  ["com.microsoft.vscode"] = true, ["code"] = true, ["code-url-handler"] = true, ["code-insiders"] = true, ["code-oss"] = true,
  ["code - oss"] = true, ["codium"] = true, ["vscodium"] = true, ["cursor"] = true, ["windsurf"] = true,
  ["md.obsidian.obsidian"] = true, ["obsidian"] = true,
  -- With its integrated title bar (window.titleBar in its config.json).
  ["teams-for-linux"] = true,
  ["steam"] = true,
}

local function full_address(window)
  local address = tostring(window and window.address or "")
  if address ~= "" and address:sub(1, 2) ~= "0x" then
    address = "0x" .. address
  end
  return address
end

-- Whether the native plugin has X11 windows dragged by their own title bars;
-- Hyprland doesn't, and without it they would have nothing to be dragged by.
local x11_drags = false

local function draws_own_frame(window)
  -- On X11 an app says so by asking for no decorations (GTK 4 always does).
  local bare = false
  if window.xwayland then
    local plugin = hl.plugin.windows_like
    if not x11_drags then
      return false
    end
    bare = plugin.x11_undecorated ~= nil and plugin.x11_undecorated(full_address(window)) == true
  end
  if OWN_BUTTONS[tostring(window.class or ""):lower()] then
    return bare or not window.xwayland
  end
  local pid = tonumber(window.pid) or 0
  local maps = pid > 0 and io.open("/proc/" .. math.floor(pid) .. "/maps", "r")
  if not maps then
    return false
  end
  local text = maps:read("a") or ""
  maps:close()
  if text:find("icudtl.dat", 1, true) then -- Chromium and Electron
    return false
  end
  if text:find("/libgtk-4.so", 1, true) then
    return true
  end
  if not text:find("/libgtk-3.so", 1, true) then
    return false
  end
  if window.xwayland then
    return bare
  end
  local plugin = hl.plugin.windows_like
  return not (plugin and plugin.asks_for_title_bar and plugin.asks_for_title_bar(full_address(window)) == true)
end

local function tag_own_frame(window)
  local address = full_address(window)
  if address == "" then
    return
  end
  -- (Taken off again too: one marked before this could tell.)
  if draws_own_frame(window) then
    hl.dispatch(hl.dsp.window.tag({ tag = "+" .. OWN_FRAME_TAG, window = "address:" .. address }))
  elseif o.has_tag(window, OWN_FRAME_TAG) then
    hl.dispatch(hl.dsp.window.tag({ tag = "-" .. OWN_FRAME_TAG, window = "address:" .. address }))
  end
end

-- The native plugin says what the buttons ask for, which Hyprland and Omarchy
-- drop (native/drag-events/appbuttons.cpp): maximize goes to the shell, as
-- the title bar's does, and minimize comes here.
if hl.plugin.windows_like and hl.plugin.windows_like.app_buttons then
  x11_drags = hl.plugin.windows_like.app_buttons(own_frames) == true
end
if own_frames then
  hl.window_rule({ match = { tag = OWN_FRAME_TAG }, ["hyprbars:no_bar"] = "csd" })
  for _, class in ipairs(setting("general.ownTitleBars", {})) do
    if type(class) == "string" and class ~= "" then
      hl.window_rule({ match = { class = class }, ["hyprbars:no_bar"] = true })
    end
  end
  hl.on("window.open", tag_own_frame)
  for _, window in ipairs(hl.get_windows()) do
    tag_own_frame(window)
  end
  hl.on("window.minimize", function(window, minimized)
    local workspace = window and window.workspace
    if minimized ~= false and workspace and layout_of(workspace.id) == "windows" then
      hl.exec_cmd((minimize_command:gsub("%%WINDOW%%", full_address(window))))
    end
  end)
end

-- Maximize, as on Windows: the window fills the screen and stays an ordinary
-- window, so one brought forward over it is on top and takes the clicks.
-- Hyprland's "maximized" is a kind of fullscreen that keeps the pointer to
-- itself whatever is drawn over it, so on a floating window it is taken back
-- at once and the shell places the window instead (WindowsLike.qml's
-- toggleMaximize). This catches every way of asking: the title bar's button,
-- a double click on the title bar, a key. Real fullscreen is left alone.
hl.on("window.fullscreen", function(window)
  if not window or not window.floating or (window.fullscreen or 0) ~= 1 then
    return
  end
  local address = full_address(window)
  if address == "" then
    return
  end
  hl.dispatch(hl.dsp.window.fullscreen({ mode = "maximized", action = "unset", window = window }))
  hl.dispatch(hl.dsp.event("windows-like-maximize:" .. address))
end)

-- Going back to a fullscreen window, as on Windows: it covers the windows that
-- were brought forward over it. Hyprland keeps those above it, focused or not,
-- until each is sent to the bottom; from the top down, which keeps their
-- order. The fullscreen program's own windows (its dialogs) and pinned ones
-- stay. Called by the taskbar too (Taskbar.qml's bringForward).
function __windows_like_fullscreen_front(window)
  if not window or (window.fullscreen or 0) < 2 or not window.workspace then
    return
  end
  local others, over = {}, false
  for _, other in ipairs(hl.get_workspace_windows(window.workspace)) do
    if other.address ~= window.address and other.floating and not other.pinned and (other.fullscreen or 0) == 0 and other.pid ~= window.pid then
      table.insert(others, other)
      over = over or other.allowed_over_fullscreen
    end
  end
  if not over then
    return
  end
  for i = #others, 1, -1 do
    hl.dispatch(hl.dsp.window.alter_zorder({ mode = "bottom", window = others[i] }))
  end
end

-- Only where windows are focused by a click: where the pointer passing over
-- the fullscreen window focuses it, the window in front would be lost to that.
--
-- And on a Windows workspace the active window is the one in front, as on
-- Windows, however it became active: a click raises it by itself, but a
-- browser handed a link, or Settings asked for a page, only got the keyboard
-- and stayed behind. Under a fullscreen window it stays where it is.
local function raise_active(window)
  local workspace = window and window.workspace
  if not workspace or not window.floating or (window.fullscreen or 0) ~= 0 or layout_of(workspace.id) ~= "windows" then
    return
  end
  for _, other in ipairs(hl.get_workspace_windows(workspace)) do
    if (other.fullscreen or 0) >= 2 then
      return
    end
  end
  hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = "address:" .. window.address }))
end

hl.on("window.active", function()
  hl.timer(function()
    if hl.get_config("input.follow_mouse") ~= 1 then
      local window = hl.get_active_window()
      raise_active(window)
      __windows_like_fullscreen_front(window)
    end
  end, { type = "oneshot", timeout = 1 })
end)

-- A game doesn't take the keyboard back by itself. Wine's fullscreen windows ask
-- for it as they lose it, and the window just picked on the taskbar would go
-- straight back under the game.
-- File Explorer's Get Info windows ("Report.pdf Info") float on every
-- workspace, narrow and tall as on a Mac (a floating workspace would give
-- them its own 16:9 size otherwise). o.window, as Omarchy's own app rules,
-- so floating workspaces leave their floating to it.
o.window({ class = "^windows-like-file-explorer$", title = "^.* Info$" },
  { float = true, center = true, size = { 400, "(monitor_h*7/10)" } })
-- A copy, a move or a delete under way ("21% complete", FeTransfer.qml): the
-- size it asks for, and its own title bar, as Windows draws it.
o.window({ class = "^windows-like-file-explorer$", title = "^(Paused - )?[0-9]+% complete$" }, { float = true })
if hl.plugin and hl.plugin.hyprbars then
  hl.window_rule({ name = "windows-like-transfer-bar", match = { class = "^windows-like-file-explorer$", title = "^(Paused - )?[0-9]+% complete$" }, ["hyprbars:no_bar"] = true })
end
-- Every app's Open and Save As dialog (File Explorer as the portal's file
-- chooser) floats in the middle, dialog-sized, as Windows' do.
o.window({ class = "^windows-like-file-chooser$" }, { float = true, center = true, size = { 900, 600 } })
-- The apps' own questions and dialogs (app/src/AppDialog.qml): each has its
-- title inside, so no title bar. They come up in the middle of their app's
-- window, or of the screen for the desktop's, which is no window. Not
-- o.window, which would have floating workspaces leave the whole app alone;
-- they leave modal windows alone already.
hl.window_rule({ name = "windows-like-dialogs", match = { class = "^windows-like-.*$", modal = true }, float = true })
if hl.plugin and hl.plugin.hyprbars then
  hl.window_rule({ name = "windows-like-dialogs-bar", match = { class = "^windows-like-.*$", modal = true }, ["hyprbars:no_bar"] = true })
end
-- Nor is the window it belongs to darkened, as Hyprland does for every modal
-- dialog, and Windows for none (no window rule has a say in it).
hl.config({ decoration = { dim_modal = false } })
hl.window_rule({ name = "windows-like-desktop-dialogs", match = { class = "^windows-like-desktop$", modal = true }, center = true })
hl.window_rule({ name = "windows-like-fullscreen-focus", match = { fullscreen = true, xwayland = true }, focus_on_activate = false })

-- The taskbar going back under a fullscreen window (Taskbar.qml), once its move
-- off the overlay layer has reached Hyprland.
function __windows_like_cover_bar(monitor, tries)
  local plugin = hl.plugin.windows_like
  if not plugin or not plugin.cover_layer or plugin.cover_layer("omarchy-bar", monitor) or (tries or 0) >= 15 then
    return
  end
  hl.timer(function() __windows_like_cover_bar(monitor, (tries or 0) + 1) end, { type = "oneshot", timeout = 20 })
end

-- Super + Z: the snap layout picker for the focused window, like Win + Z.
if setting("general.superZ", true) then
  o.bind("SUPER + Z", "Snap layouts", hl.dsp.event("windows-like-toggle"))
end

-- Ctrl + Shift + Esc: Task Manager, as on Windows. It comes with Settings
-- and This PC (omarchy-windows-like install-app); until that package has it,
-- the key opens Omarchy's Activity instead. Pressed again, it brings the Task
-- Manager already open to the front.
if setting("general.taskManager", true) then
  o.bind(
    "CTRL + SHIFT + ESCAPE",
    "Task Manager",
    hl.dsp.exec_cmd(
      "test -e /usr/share/applications/windows-like-task-manager.desktop && exec uwsm-app -- windows-like-settings --task-manager || exec omarchy-launch-tui btop"
    )
  )
end

-- ---------- Start menu ----------

local function on_windows_workspace()
  local focused = hl.get_active_workspace()
  return focused ~= nil and layout_of(focused.id) == "windows"
end

if windows_layout_on then
  -- Tapping Super alone opens Start, like Windows, on a Windows workspace. As
  -- a release bind on the key that is itself the modifier, Hyprland fires it
  -- only when nothing else was pressed in between: Super + anything else
  -- shadows it.
  if setting("start.superOpens", true) then
    hl.bind("SUPER + Super_L", function()
      if on_windows_workspace() then
        hl.dispatch(hl.dsp.event("windows-like-start"))
      end
    end, { release = true, description = "Start menu" })
  end
  -- Omarchy's app grid lives in its dock, which the taskbar replaces: on a
  -- Windows workspace its key opens Start's All apps instead.
  o.rebind("SUPER + ALT + SPACE", "All apps", function()
    if on_windows_workspace() then
      hl.dispatch(hl.dsp.event("windows-like-start-apps"))
    else
      hl.dispatch(hl.dsp.exec_cmd("omarchy-shell omarchy.dock apps"))
    end
  end)
end

-- ---------- Windows keys ----------

-- Keys Windows has, on a Windows workspace. Elsewhere each does what Omarchy
-- binds it to (given as a dispatcher, a command or a function), or, for a key
-- Omarchy leaves free, goes on to the app.
local cli = "'" .. (home .. "/.local/bin/omarchy-windows-like"):gsub("'", "'\\''") .. "'"

local function run_dispatcher(dispatcher)
  if type(dispatcher) == "string" then
    hl.exec_cmd(dispatcher)
  elseif type(dispatcher) == "function" then
    dispatcher()
  elseif dispatcher ~= nil then
    hl.dispatch(dispatcher)
  end
end

local function windows_key(keys, description, on_windows, ...)
  local otherwise = { ... } -- a nil one (Omarchy without it) leaves the key to the app
  o.rebind(keys, description, function()
    if on_windows_workspace() then
      on_windows()
    elseif #otherwise == 0 then
      return { pass_event = true }
    else
      for _, dispatcher in ipairs(otherwise) do
        run_dispatcher(dispatcher)
      end
    end
  end)
end

-- What Omarchy has on a key that depends on the region the machine was
-- installed for (Super + Shift + S is Google Maps, or Amap in China): its file
-- of them gone through again, keeping the one asked for and binding none.
local function regional_key(keys)
  if _G.omarchy_default_bindings == false or not o.region or not o.preinstalled_bindings_enabled() then
    return nil
  end
  local file = package.searchpath("default.hypr.bindings.regions." .. o.region(), package.path)
  local found, bind = nil, hl.bind
  if file then
    hl.bind = function(bound, dispatcher)
      if bound == keys then
        found = dispatcher
      end
    end
    pcall(dofile, file)
    hl.bind = bind
  end
  return found
end

local function shell_event(name)
  return function()
    hl.dispatch(hl.dsp.event(name))
  end
end

-- Show the desktop: every window on the workspace minimized, and the same
-- ones back, as they stood, on the next press. Windows already brought back
-- by hand are left where they are.
local desktop_shown = {}

local function show_desktop()
  local workspace = hl.get_active_workspace()
  if not workspace then
    return
  end
  local id = tostring(workspace.id)
  local kept = desktop_shown[id]
  desktop_shown[id] = nil
  if kept then
    local back = false
    for _, address in ipairs(kept.windows) do
      local window = hl.get_window("address:" .. address)
      if window and window.workspace and window.workspace.name == "special:minimized" then
        hl.dispatch(hl.dsp.window.move({ workspace = id, follow = false, window = "address:" .. address }))
        back = true
      end
    end
    if kept.focused and hl.get_window("address:" .. kept.focused) then
      hl.dispatch(hl.dsp.focus({ window = "address:" .. kept.focused }))
      hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = "address:" .. kept.focused }))
    end
    if back then
      return
    end
  end
  local active = hl.get_active_window()
  local windows = {}
  for _, window in ipairs(hl.get_workspace_windows(id) or {}) do
    if window.address then
      windows[#windows + 1] = tostring(window.address)
    end
  end
  if #windows == 0 then
    return
  end
  for _, address in ipairs(windows) do
    local selector = "address:" .. address
    hl.dispatch(hl.dsp.window.tag({ tag = "+omarchy-minimized-from-" .. id, window = selector }))
    hl.dispatch(hl.dsp.window.move({ workspace = "special:minimized", follow = false, window = selector }))
  end
  desktop_shown[id] = { windows = windows, focused = active and tostring(active.address) or nil }
end

-- For Desktop in Start's right-click menu (Taskbar.qml).
__windows_like_show_desktop = show_desktop

if windows_layout_on then
  -- Super + M minimizes to the taskbar (Omarchy's minimize does nothing while
  -- its dock is off, as it is under the taskbar).
  if setting("keys.superM", true) then
    windows_key("SUPER + M", "Minimize window", function() hl.exec_cmd(cli .. " minimize") end,
      "omarchy-hyprland-window-minimize")
  end
  -- Super + arrows snap the focused window: halves, quarters, maximized and
  -- back (WindowsLike.qml); Super + Shift + Left/Right move it to the screen
  -- beside. Omarchy's looks keep moving focus and swapping windows with them.
  if setting("keys.superArrows", true) then
    windows_key("SUPER + LEFT", "Snap window left", shell_event("windows-like-key:left"), hl.dsp.focus({ direction = "l" }))
    windows_key("SUPER + RIGHT", "Snap window right", shell_event("windows-like-key:right"), hl.dsp.focus({ direction = "r" }))
    windows_key("SUPER + UP", "Maximize or snap window up", shell_event("windows-like-key:up"), hl.dsp.focus({ direction = "u" }))
    windows_key("SUPER + DOWN", "Restore, snap down or minimize window", shell_event("windows-like-key:down"), hl.dsp.focus({ direction = "d" }))
    windows_key("SUPER + SHIFT + LEFT", "Move window to the screen on the left", shell_event("windows-like-key:monitor-left"),
      hl.dsp.window.swap({ direction = "l" }))
    windows_key("SUPER + SHIFT + RIGHT", "Move window to the screen on the right", shell_event("windows-like-key:monitor-right"),
      hl.dsp.window.swap({ direction = "r" }))
  end
  -- Super + D shows the desktop, and the windows again.
  if setting("keys.superD", true) then
    windows_key("SUPER + D", "Show desktop", show_desktop)
  end
  -- Super + V: clipboard history (Omarchy's clipboard manager), as Windows has
  -- it; Omarchy's looks keep it as their universal paste.
  if setting("keys.superV", true) then
    windows_key("SUPER + V", "Clipboard history", function() hl.exec_cmd("omarchy-shell shell toggle omarchy.clipboard") end,
      o.universal_paste)
  end
  -- Super + N opens the notification centre behind the clock
  -- (NotificationCentre.qml), as on Windows.
  if setting("keys.superN", true) and setting("taskbar.notificationCentre", true) then
    windows_key("SUPER + N", "Notification center", shell_event("windows-like-notifications"))
  end
  -- Super + X: Start's right-click menu, as Win + X (Taskbar.qml). Omarchy's
  -- layouts keep it as their universal cut, sent as Omarchy sends it.
  if setting("keys.quickMenu", true) then
    windows_key("SUPER + X", "Quick menu", shell_event("windows-like-quick"), function()
      hl.dispatch(hl.dsp.send_key_state({ mods = "CTRL", key = "X", state = "down" }))
      hl.timer(function()
        hl.dispatch(hl.dsp.send_key_state({ mods = "CTRL", key = "X", state = "up" }))
      end, { timeout = 50, type = "oneshot" })
    end)
  end
  -- Super + R: the Run box, which comes with Settings; without it, and on
  -- Omarchy's layouts, which leave the key free, it is the app's.
  if setting("keys.run", true) then
    local app = io.open("/usr/share/applications/windows-like-settings.desktop", "r")
    if app then
      app:close()
      windows_key("SUPER + R", "Run", function() hl.exec_cmd("uwsm-app -- windows-like-settings --run") end)
    end
  end
  -- Super + . is Windows' emoji panel: Omarchy's own, which its Super + Ctrl +
  -- E opens. Omarchy leaves the key free, so its layouts leave it to the app.
  if setting("keys.emoji", true) then
    local found, keyboard = pcall(require, "default.hypr.keyboard")
    windows_key("SUPER + " .. (found and keyboard.key("PERIOD") or "PERIOD"), "Emojis",
      function() hl.exec_cmd("omarchy-shell shell toggle omarchy.emojis") end)
  end
  -- Super + Shift + S: a snip (Snip.qml), as Windows has it.
  if setting("keys.snip", true) then
    windows_key("SUPER + SHIFT + S", "Snip the screen", shell_event("windows-like-snip"), regional_key("SUPER + SHIFT + S"))
  end
  -- Alt + Tab: the switcher, with a picture of each window (WindowsLike.qml),
  -- while Alt is held; letting go of Alt picks. Omarchy's looks keep cycling.
  if setting("keys.altTab", true) then
    local switching = false
    windows_key("ALT + TAB", "Switch windows", function()
      hl.dispatch(hl.dsp.event(switching and "windows-like-switch:next" or "windows-like-switch:open"))
      switching = true
    end, hl.dsp.window.cycle_next(), hl.dsp.window.bring_to_top())
    windows_key("ALT + SHIFT + TAB", "Switch windows back", function()
      hl.dispatch(hl.dsp.event(switching and "windows-like-switch:prev" or "windows-like-switch:open-back"))
      switching = true
    end, hl.dsp.window.alter_zorder({ mode = "bottom" }), hl.dsp.window.cycle_next({ next = false }))
    -- Alt let go, whatever else was pressed with it, and left to the app too.
    for _, alt in ipairs({ "Alt_L", "Alt_R" }) do
      hl.bind("ALT + " .. alt, function()
        if switching then
          switching = false
          hl.dispatch(hl.dsp.event("windows-like-switch:pick"))
        end
      end, { release = true, transparent = true, ignore_mods = true, non_consuming = true, description = "Switch windows: pick" })
    end
  end
end

-- Super + E: File Explorer (it comes with Settings: omarchy-windows-like
-- install-app) unless Files is picked to open folders (files.fileManager);
-- Files at This PC (the plugin), or at home, otherwise.
if setting("keys.superE", true) then
  o.bind("SUPER + E", "File Explorer", function()
    local explorer = setting("files.fileManager", "explorer") == "explorer"
      and io.open("/usr/share/applications/windows-like-file-explorer.desktop", "r")
    if explorer then
      explorer:close()
      hl.exec_cmd("uwsm-app -- windows-like-settings --file-explorer")
      return
    end
    local plugin = io.open("/usr/share/folio/plugins/windows-like/manifest.json", "r")
      or io.open(home .. "/.local/share/folio/plugins/windows-like/manifest.json", "r")
    if plugin then
      plugin:close()
      hl.exec_cmd("uwsm-app -- folio plugin:windows-like")
    else
      hl.exec_cmd("uwsm-app -- folio")
    end
  end)
end

-- Omarchy's own keys for the file manager (Super + Shift + F, and with Alt
-- in the focused terminal's folder, as omarchy-launch-files-cwd finds it)
-- open File Explorer too while it is the one picked to open folders.
if setting("files.fileManager", "explorer") == "explorer" then
  local entry = io.open("/usr/share/applications/windows-like-file-explorer.desktop", "r")
  if entry then
    entry:close()
    o.rebind("SUPER + SHIFT + F", "File manager", function()
      hl.exec_cmd("uwsm-app -- windows-like-settings --file-explorer")
    end)
    o.rebind("SUPER + ALT + SHIFT + F", "File manager (cwd)", function()
      hl.exec_cmd('uwsm-app -- windows-like-settings --file-explorer "$(omarchy-cmd-terminal-cwd)"')
    end)
  end
end

-- Alt + Enter: the focused window full screen, without borders or bars, and
-- back, as games and many programs on Windows have it. On a Windows workspace;
-- on Omarchy's looks the key is the app's. A Windows program under Wine gets
-- it too: it goes full screen on Alt + Enter itself, as on Windows, and the
-- two would undo each other.
if windows_layout_on and setting("general.altEnter", true) then
  hl.bind("ALT + RETURN", function()
    local window = hl.get_active_window()
    local class = window and string.lower(tostring(window.initial_class or "")) or ""
    local windows_program = window and window.xwayland and (class:match("^steam_app_") or class:match("%.exe$"))
    if not window or windows_program or not on_windows_workspace() then
      return { pass_event = true }
    end
    hl.dispatch(hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle", window = "address:" .. window.address }))
  end, { description = "Full screen" })
end

-- A minimized window that asks for the keyboard (a chat app with a message,
-- a browser handed a link) is focused by Hyprland (focus_on_activate), which
-- shows the whole of special:minimized over the workspace, dimmed behind it:
-- no other window can be had until it is closed or minimized again. On a
-- Windows workspace it comes back to the workspace instead, in front, as a
-- window that comes forward on Windows; the minimized ones stay out of sight.
-- Omarchy's looks keep it as Omarchy has it.
if windows_layout_on then
  -- Which special workspace each monitor shows, as Hyprland says (a monitor
  -- doesn't say it itself here).
  local special_shown = {}
  hl.on("workspace.special_active", function(workspace, monitor)
    local name = monitor and monitor.name or ""
    special_shown[name] = workspace and workspace.name or nil
    if special_shown[name] ~= "special:minimized" then
      return
    end
    hl.timer(function()
      local on = hl.get_monitor(name) or hl.get_active_monitor()
      local shown = on and on.active_workspace
      if not shown or layout_of(shown.id) ~= "windows" or special_shown[name] ~= "special:minimized" then
        return
      end
      local window = hl.get_active_window()
      hl.dispatch(hl.dsp.workspace.toggle_special("minimized"))
      if window and window.workspace and window.workspace.name == "special:minimized" then
        local selector = "address:" .. window.address
        hl.dispatch(hl.dsp.window.move({ workspace = tostring(shown.id), follow = false, window = selector }))
        hl.dispatch(hl.dsp.focus({ window = selector }))
        hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = selector }))
      end
    end, { type = "oneshot", timeout = 1 })
  end)
end

-- ---------- Animations ----------

-- Snapped windows glide into their zone, as on Windows. Hyprland animates a
-- window's move and resize (windowsMove) itself, every frame at the monitor's
-- refresh rate; this makes that a short deceleration (220 ms, Windows'
-- "decelerate" curve) in place of Omarchy's longer ease. With
-- animations.enabled off, windows land at once. Omarchy's own switch
-- (animations off everywhere) turns this off too.
if setting("animations.enabled", true) then
  hl.curve("windowsLikeDecelerate", { type = "bezier", points = { { 0.1, 0.9 }, { 0.2, 1 } } })
  hl.animation({ leaf = "windowsMove", enabled = true, speed = 2.2, bezier = "windowsLikeDecelerate" })
else
  hl.animation({ leaf = "windowsMove", enabled = false })
end

-- The snap preview, layout picker and snap assist (WindowsLike.qml) fade
-- themselves; Hyprland's layer fade would run on top of that.
hl.layer_rule({ match = { namespace = "^windows-like$" }, no_anim = true, animation = "none" })
-- The snip's bar is gone at once: fading, it would be in the picture.
hl.layer_rule({ match = { namespace = "^windows-like-snip$" }, no_anim = true, animation = "none" })

-- ---------- Tabs ----------

-- Tabs are Hyprland groups drawn by the plugin's own tab bar, so Hyprland's
-- group bar stays off. Windows only join a group when asked to (a new tab,
-- or a tab dropped on the tabs, which the plugin handles): not as they open,
-- and not when dropped on one by the title bar (Hyprland's drag_into_group
-- would merge a window carried over another into its tabs). A new tab goes
-- to the end, like on a Mac.
hl.config({
  group = { auto_group = false, drag_into_group = 0, insert_after_current = false, groupbar = { enabled = false } },
})

-- The tabs follow the Omarchy theme. They sit in the title bar (in its
-- color, laid over its title), and the active tab takes the window's own
-- background so it reads as one with the content under it.
local function theme_colors()
  local colors = {}
  local theme = io.open(home .. "/.local/state/omarchy/current/theme/colors.toml", "r")
  if theme then
    for line in theme:lines() do
      local key, value = line:match('^%s*([%w_]+)%s*=%s*"#(%x%x%x%x%x%x)"')
      if key then
        colors[key] = value
      end
    end
    theme:close()
  end
  return colors
end

-- How much of the title bar's right end the tabs leave to Omarchy's title
-- bar buttons: each `size` px wide, `bar_button_padding` apart,
-- `bar_padding` in from the edge, and 8 px of bar to drag the window by.
-- The titlebars plugin can't be asked how many buttons it has, so they are
-- counted where Omarchy lists them (its workspace-modes.lua), and the sizes
-- read from there too; 4.6 added a fourth (tile). Four if it can't be read.
local function titlebar_buttons_width()
  local count, size, gap, pad = 4, 20, 8, 10
  local file = io.open((os.getenv("OMARCHY_PATH") or "/usr/share/omarchy") .. "/default/hypr/workspace-modes.lua", "r")
  if file then
    local text = file:read("*a") or ""
    file:close()
    local list = text:match("for _, button in ipairs%(%{(.-)%}%) do")
    if list then
      local _, shapes = list:gsub("shape%s*=", "")
      local _, icons = list:gsub("icon%s*=", "")
      local n = math.max(shapes, icons)
      if n > 0 then
        count = n
      end
    end
    size = tonumber(text:match("add_button%(%{.-size%s*=%s*(%d+)")) or size
    gap = tonumber(text:match("bar_button_padding%s*=%s*(%d+)")) or gap
    pad = tonumber(text:match("[^_]bar_padding%s*=%s*(%d+)")) or pad
  end
  return count * size + (count - 1) * gap + pad + 8
end

if hl.plugin.windows_like then
  local c = theme_colors()
  local function rgb(name, fallback)
    return "rgb(" .. (c[name] or fallback) .. ")"
  end
  local titlebar = c.lighter_background
  if not titlebar or titlebar == c.background then
    titlebar = c.selection
  end
  local foreground = c.foreground or "f5f5f7"
  -- Inactive tab titles: the theme's muted text when it can be read on the
  -- title bar (a contrast of 3.5 or more), else the text color mixed toward
  -- the bar, so it reads as quieter on any theme (Everforest's dark_foreground
  -- all but disappears on its own title bar).
  local function channels(hex)
    hex = tostring(hex or ""):gsub("^#", "")
    if not hex:match("^%x%x%x%x%x%x") then return nil end
    return { tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16) }
  end
  local function luminance(rgb3)
    local sum = 0
    for i, w in ipairs({ 0.2126, 0.7152, 0.0722 }) do
      local v = rgb3[i] / 255
      v = v <= 0.03928 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
      sum = sum + w * v
    end
    return sum
  end
  local function contrast(a, b)
    local la, lb = luminance(a), luminance(b)
    return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05)
  end
  local function inactive_text()
    local bar, fg = channels(titlebar or "2c2c2e"), channels(foreground)
    if not bar or not fg then return "98989d" end
    for _, name in ipairs({ "light_foreground", "dark_foreground" }) do
      local muted = channels(c[name])
      if muted and contrast(muted, bar) >= 3.5 and contrast(muted, bar) < contrast(fg, bar) then
        return tostring(c[name]):gsub("^#", ""):sub(1, 6)
      end
    end
    local mixed = {}
    for i = 1, 3 do
      mixed[i] = math.floor(fg[i] * 0.65 + bar[i] * 0.35 + 0.5)
    end
    return string.format("%02x%02x%02x", mixed[1], mixed[2], mixed[3])
  end
  hl.config({
    plugin = {
      windows_like = {
        tab_height = 28,
        tab_font = "monospace",
        tab_font_size = 12,
        -- Room for Omarchy's title bar buttons (titlebar_buttons_width).
        tab_buttons_width = titlebar_buttons_width(),
        ["col.titlebar"] = "rgb(" .. (titlebar or "2c2c2e") .. ")",
        ["col.bar"] = "rgb(" .. (titlebar or "2c2c2e") .. ")",
        ["col.active"] = rgb("background", "1c1c1e"),
        ["col.hover"] = "rgba(" .. foreground .. "14)",
        ["col.text"] = "rgb(" .. foreground .. ")",
        ["col.text_inactive"] = "rgb(" .. inactive_text() .. ")",
        ["col.separator"] = rgb("selection", "3a3a3c"),
        ["col.button_hover"] = "rgba(" .. foreground .. "26)",
        tabs = setting("tabs.enabled", true) and 1 or 0,
        terminal_names = setting("tabs.terminalNames", true) and 1 or 0,
        side_resize = setting("resizing.sides", true) and 1 or 0,
        joint_resize = setting("resizing.joint", true) and 1 or 0,
      },
    },
  })
end

-- Mac Terminal's tab shortcuts, with Ctrl for Cmd. They act only in the apps
-- matching plugin:windows_like:tab_apps (foot for now); everywhere else the
-- key goes on to the app untouched, so Ctrl + T still opens a browser tab.
local function tab(action, n)
  return function()
    local plugin = hl.plugin.windows_like
    if plugin and plugin.tab(action, n) then
      return
    end
    return { pass_event = true }
  end
end

if setting("tabs.enabled", true) and setting("tabs.terminalShortcuts", true) then
  hl.bind("CTRL + T", tab("new"), { description = "New tab" })
  hl.bind("CTRL + W", tab("close"), { description = "Close tab" })
  for n = 1, 9 do
    hl.bind("CTRL + " .. n, tab("select", n), { description = n == 9 and "Last tab" or ("Tab " .. n) })
  end
  hl.bind("CTRL + TAB", tab("next"), { description = "Next tab" })
  hl.bind("CTRL + SHIFT + TAB", tab("prev"), { description = "Previous tab" })
  hl.bind("CTRL + SHIFT + bracketright", tab("next"), { description = "Next tab" })
  hl.bind("CTRL + SHIFT + bracketleft", tab("prev"), { description = "Previous tab" })
end
