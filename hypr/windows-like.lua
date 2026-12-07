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

-- On a floating workspace, windows are focused as on Windows: by a click,
-- which also raises, never by the pointer passing over them; and scrolling
-- reaches whatever window is under the pointer, focused or not. That is
-- follow_mouse = 2. Tiled workspaces keep the user's own follow_mouse.
--
-- Which workspaces float is Omarchy's choice (Appearance > Workspace
-- Layout), saved as calls to o.workspace_mode in its state folder. They are
-- read here with only that call defined, recording what each one says.
local function floating_layouts()
  local found = { default = nil, modes = {} }
  local dir = (os.getenv("XDG_STATE_HOME") or (home .. "/.local/state")) .. "/omarchy/workspace-layouts"
  local list = io.popen("ls -1 '" .. dir:gsub("'", "'\\''") .. "' 2>/dev/null")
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
      local chunk = loadfile(dir .. "/" .. name, "t", sandbox)
      if chunk then
        pcall(chunk)
      end
    end
  end
  list:close()
  return found
end

if setting("general.scrollUnfocused", true) then
  local layouts = floating_layouts()
  local function floats(id)
    id = tonumber(id)
    if not id or id < 1 then
      return false
    end
    local mode = layouts.modes[tostring(id)]
    if mode then
      return mode == "floating"
    end
    return layouts.default == "floating"
  end
  -- The user's own follow_mouse, as their config left it, for tiled ones.
  local own = nil
  local function scroll_unfocused()
    local current = hl.get_config("input.follow_mouse")
    if own == nil and current ~= 2 then
      own = current
    end
    local focused = hl.get_active_workspace()
    local want = (focused and floats(focused.id)) and 2 or own
    if want ~= nil and current ~= want then
      hl.config({ input = { follow_mouse = want } })
    end
  end
  -- After Omarchy's own handler for the same event, whichever runs first.
  local function soon()
    hl.timer(scroll_unfocused, { type = "oneshot", timeout = 1 })
  end
  hl.on("workspace.active", soon)
  hl.on("monitor.focused", soon)
  hl.timer(scroll_unfocused, { type = "oneshot", timeout = 150 })
end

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
  local address = tostring(window.address or "")
  if address == "" then
    return
  end
  if address:sub(1, 2) ~= "0x" then
    address = "0x" .. address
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
hl.on("window.active", function()
  hl.timer(function()
    if hl.get_config("input.follow_mouse") ~= 1 then
      __windows_like_fullscreen_front(hl.get_active_window())
    end
  end, { type = "oneshot", timeout = 1 })
end)

-- A game doesn't take the keyboard back by itself. Wine's fullscreen windows ask
-- for it as they lose it, and the window just picked on the taskbar would go
-- straight back under the game.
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

if setting("taskbar.enabled", true) then
  -- Tapping Super alone opens Start, like Windows. As a release bind on the
  -- key that is itself the modifier, Hyprland fires it only when nothing else
  -- was pressed in between: Super + anything else shadows it.
  if setting("start.superOpens", true) then
    hl.bind("SUPER + Super_L", hl.dsp.event("windows-like-start"), { release = true, description = "Start menu" })
  end
  -- Omarchy's app grid lives in its dock, which the taskbar replaces: its key
  -- opens Start's All apps instead.
  o.rebind("SUPER + ALT + SPACE", "All apps", hl.dsp.event("windows-like-start-apps"))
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
        ["col.text_inactive"] = rgb("dark_foreground", "98989d"),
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
