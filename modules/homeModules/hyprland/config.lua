-- Hyprland config. Loaded by the home-manager-generated hyprland.lua, after the
-- plugins in `wayland.windowManager.hyprland.plugins`, or by nested.nix.

local mainMod = "SUPER"
local configHome = os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")

local function exec(cmd)
	return hl.dsp.exec_cmd(cmd)
end

hl.monitor({ output = "", mode = "preferred", position = "0x0", scale = 1 })

local function shellQuote(s)
	return "'" .. s:gsub("'", "'\\''") .. "'"
end

-- The nested test session points eww at the working tree's ./eww; eww keys its
-- daemon socket on the config dir, so it gets its own daemon.
local ewwDir = os.getenv("IGIX_EWW_DIR")
local eww = "eww" .. (ewwDir and (" --config " .. shellQuote(ewwDir)) or "")

-- Started here rather than as systemd user services: those bind to
-- graphical-session.target, which Plasma sessions also reach.
-- A nested test session (`nix run .#hyprland-<host>`) skips everything that
-- would act on, or clash over D-Bus with, the host session.
local nested = os.getenv("IGIX_HYPR_NESTED") ~= nil
hl.on("hyprland.start", function()
	hl.exec_cmd("waybar")
	hl.exec_cmd(eww .. " daemon")
	if nested then
		return
	end
	hl.exec_cmd("hypridle")
	hl.exec_cmd("nm-applet --indicator")
	hl.exec_cmd("swaync")
	hl.exec_cmd("kdeconnect-indicator")
	hl.exec_cmd("cryptomator")
end)

hl.config({
	input = {
		kb_layout = "us",
		numlock_by_default = true,
		follow_mouse = 2,
		touchpad = { natural_scroll = false },
		sensitivity = 1.0,
		accel_profile = "flat",
	},

	general = {
		allow_tearing = true,
		border_size = 8,
		col = {
			active_border = { colors = { "rgba(80ff80ff)", "rgba(ff80ffff)" }, angle = 45 },
			inactive_border = { colors = { "rgba(802020ff)", "rgba(202080ff)" }, angle = 135 },
		},
		gaps_in = 3,
		gaps_out = 3,
		gaps_workspaces = 32,
		layout = "master",
		resize_on_border = false,
		hover_icon_on_border = false,
		resize_corner = 3,
	},

	decoration = {
		rounding = 8,
		blur = { enabled = true, size = 3, passes = 1 },
		shadow = { enabled = true, range = 4, render_power = 3, color = 0xee1a1a1a },
	},

	animations = { enabled = true },

	dwindle = { preserve_split = true },
	master = { orientation = "left", mfact = 0.5 },

	binds = { scroll_event_delay = 0 },

	misc = {
		force_default_wallpaper = -1,
		disable_hyprland_logo = false,
		disable_splash_rendering = false,
		vrr = 0,
	},

	debug = { overlay = false, disable_logs = true },

	cursor = {
		zoom_rigid = true,
		zoom_detached_camera = false,
		hide_on_key_press = true,
	},
})

hl.curve("myBezier", { type = "bezier", points = { { 0.05, 0.9 }, { 0.1, 1.05 } } })
hl.animation({ leaf = "windows", enabled = true, speed = 7, bezier = "myBezier" })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 7, bezier = "default", style = "popin 80%" })
hl.animation({ leaf = "border", enabled = true, speed = 10, bezier = "default" })
hl.animation({ leaf = "borderangle", enabled = true, speed = 8, bezier = "default" })
hl.animation({ leaf = "fade", enabled = true, speed = 7, bezier = "default" })
hl.animation({ leaf = "workspaces", enabled = true, speed = 6, bezier = "default" })
hl.animation({ leaf = "zoomFactor", enabled = true, speed = 1, bezier = "default" })

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

local function notify(title, body)
	hl.exec_cmd(
		"notify-send -t 1500 -h string:x-canonical-private-synchronous:hypr-"
			.. title
			.. " "
			.. shellQuote(title)
			.. " "
			.. shellQuote(body)
	)
end

-- Focus the app's window, cycling if one is already focused; launch it if none is
-- open.
local function focusOrLaunch(class, cmd)
	return function()
		local matches = {}
		for _, w in ipairs(hl.get_windows()) do
			if w.class == class then
				table.insert(matches, w)
			end
		end
		if #matches == 0 then
			hl.exec_cmd(cmd)
			return
		end
		local active = hl.get_active_window()
		local target = matches[1]
		for i, w in ipairs(matches) do
			if active and w.address == active.address then
				target = matches[i % #matches + 1]
				break
			end
		end
		hl.dispatch(hl.dsp.focus({ window = target }))
	end
end

local function zoom(delta)
	return function()
		local z = hl.get_config("cursor.zoom_factor") + delta
		hl.config({ cursor = { zoom_factor = math.min(math.max(z, 1.0), 10.0) } })
	end
end

local invertShader = configHome .. "/hypr/shaders/invert.frag"
local function toggleScreenInvert()
	local on = hl.get_config("decoration.screen_shader") ~= ""
	hl.config({ decoration = { screen_shader = on and "" or invertShader } })
end

---------------------------------------------------------------------------
-- Per-workspace layouts
---------------------------------------------------------------------------

-- Set as runtime workspace rules, which a config reload drops, so the choices are
-- kept in the instance's runtime dir and re-applied on load.
local layouts = { "master", "dwindle", "scrolling", "monocle" }
local layoutsFile = string.format(
	"%s/hypr/%s/igix-layouts",
	os.getenv("XDG_RUNTIME_DIR") or "/tmp",
	os.getenv("HYPRLAND_INSTANCE_SIGNATURE") or "none"
)
local workspaceLayouts = {}

local function workspaceSelector(ws)
	if ws.id ~= nil then
		return tostring(ws.id)
	end
	if ws.special then
		return ws.addressable_name
	end
	return "name:" .. ws.name
end

local function saveLayouts()
	local f = io.open(layoutsFile, "w")
	if not f then
		return
	end
	for sel, layout in pairs(workspaceLayouts) do
		f:write(sel, "\t", layout, "\n")
	end
	f:close()
end

local function loadLayouts()
	local f = io.open(layoutsFile, "r")
	if not f then
		return
	end
	for line in f:lines() do
		local sel, layout = line:match("^(.-)\t(.+)$")
		if sel then
			workspaceLayouts[sel] = layout
			hl.workspace_rule({ workspace = sel, layout = layout })
		end
	end
	f:close()
end

local function setLayout(layout)
	local ws = hl.get_active_workspace()
	if not ws then
		return
	end
	local sel = workspaceSelector(ws)
	workspaceLayouts[sel] = layout
	hl.workspace_rule({ workspace = sel, layout = layout })
	-- Workspace rules don't re-pick layouts; setting general.layout, even to its
	-- current value, does.
	hl.config({ general = { layout = hl.get_config("general.layout") } })
	saveLayouts()
	notify("Layout", ws.name .. ": " .. layout)
end

local function layoutSetter(layout)
	return function()
		setLayout(layout)
	end
end

local function cycleLayout()
	local ws = hl.get_active_workspace()
	if not ws then
		return
	end
	local nextLayout = layouts[1]
	for i, l in ipairs(layouts) do
		if l == ws.tiled_layout then
			nextLayout = layouts[i % #layouts + 1]
			break
		end
	end
	setLayout(nextLayout)
end

loadLayouts()

---------------------------------------------------------------------------
-- Binds
---------------------------------------------------------------------------

-- Each entry is { key, description, action, [opts = hl.bind opts],
-- [when = false to skip] }. An action that is a plain table is a group: `key`
-- enters a submap holding those entries, shown in the which-key overlay. Group
-- keys are bare (Meta may still be held); a group returns to the normal binds
-- after any action unless it has `sticky = true`. In every group Escape or any
-- unbound key leaves, BackSpace goes up a level.
local held = { locked = true, repeating = true }
local darkwindowInvert = hl.plugin.darkwindow and hl.plugin.darkwindow.dsp_shade({ shader = "invert" })

local binds = {
	-- Direct
	{ mainMod .. " + h", "focus left", hl.dsp.focus({ direction = "left" }) },
	{ mainMod .. " + j", "focus down", hl.dsp.focus({ direction = "down" }) },
	{ mainMod .. " + k", "focus up", hl.dsp.focus({ direction = "up" }) },
	{ mainMod .. " + l", "focus right", hl.dsp.focus({ direction = "right" }) },
	{ mainMod .. " + ALT + h", "swap left", hl.dsp.window.swap({ direction = "left" }) },
	{ mainMod .. " + ALT + j", "swap down", hl.dsp.window.swap({ direction = "down" }) },
	{ mainMod .. " + ALT + k", "swap up", hl.dsp.window.swap({ direction = "up" }) },
	{ mainMod .. " + ALT + l", "swap right", hl.dsp.window.swap({ direction = "right" }) },
	{ mainMod .. " + SHIFT + h", "shrink width", hl.dsp.window.resize({ x = -50, y = 0, relative = true }) },
	{ mainMod .. " + SHIFT + j", "grow height", hl.dsp.window.resize({ x = 0, y = 50, relative = true }) },
	{ mainMod .. " + SHIFT + k", "shrink height", hl.dsp.window.resize({ x = 0, y = -50, relative = true }) },
	{ mainMod .. " + SHIFT + l", "grow width", hl.dsp.window.resize({ x = 50, y = 0, relative = true }) },
	{ mainMod .. " + mouse:272", "drag window", hl.dsp.window.drag(), opts = { mouse = true } },
	{ mainMod .. " + mouse:273", "resize window", hl.dsp.window.resize(), opts = { mouse = true } },
	{ "CTRL + " .. mainMod .. " + mouse_up", "zoom in", zoom(0.25) },
	{ "CTRL + " .. mainMod .. " + mouse_down", "zoom out", zoom(-0.25) },
	{ mainMod .. " + equal", "zoom in", zoom(0.5), opts = { repeating = true } },
	{ mainMod .. " + minus", "zoom out", zoom(-0.5), opts = { repeating = true } },
	{ mainMod .. " + escape", "reset zoom", zoom(-100) },

	{ mainMod .. " + Q", "close window", hl.dsp.window.close() },
	{ mainMod .. " + T", "terminal", exec("alacritty") },
	{ "CTRL + space", "app launcher (tofi)", exec("tofi-drun --drun-launch=true") },
	{ "CTRL + ALT + Delete", "power menu", exec("power-menu") },

	-- Same keys as in Plasma
	{ "CTRL + " .. mainMod .. " + C", "speak selection", exec("tts-selection") },
	{ "CTRL + ALT + " .. mainMod .. " + C", "speak screen", exec("tts-screen-hypr") },
	{ "CTRL + SHIFT + " .. mainMod .. " + C", "speak region", exec("tts-region-hypr") },
	{ "CTRL + ALT + SHIFT + " .. mainMod .. " + C", "stop speech", exec("tts-stop") },
	{ mainMod .. " + CTRL + I", "invert screen", toggleScreenInvert },
	{ "CTRL + ALT + I", "invert window", darkwindowInvert, when = darkwindowInvert ~= nil },

	{ "XF86AudioRaiseVolume", "volume up", exec("pamixer --increase 10"), opts = held },
	{ "XF86AudioLowerVolume", "volume down", exec("pamixer --decrease 10"), opts = held },
	{ "XF86AudioMute", "mute", exec("pamixer --toggle-mute"), opts = { locked = true } },
	{ "XF86AudioMicMute", "mute mic", exec("pamixer --default-source --toggle-mute"), opts = { locked = true } },
	{ "SHIFT + XF86AudioRaiseVolume", "mic up", exec("pamixer --increase 10 --default-source"), opts = held },
	{ "SHIFT + XF86AudioLowerVolume", "mic down", exec("pamixer --decrease 10 --default-source"), opts = held },

	-- Leader
	{
		mainMod .. " + space",
		"leader",
		{
			{ "space", "run (anyrun)", exec("anyrun") },
			{
				"a",
				"apps",
				{
					{ "t", "terminal", exec("alacritty") },
					{ "f", "firefox", focusOrLaunch("firefox", "firefox") },
					{ "d", "app launcher (tofi)", exec("tofi-drun --drun-launch=true") },
					{ "c", "colour picker", exec("hyprpicker -a") },
					{ "n", "notifications", exec("swaync-client -t -sw") },
					{ "p", "pomodoro start/stop", exec("gnome-pomodoro --start-stop") },
				},
			},
			{
				"w",
				"window",
				{
					{ "q", "close", hl.dsp.window.close() },
					{ "f", "float toggle", hl.dsp.window.float({ action = "toggle" }) },
					{ "m", "fullscreen toggle", hl.dsp.window.fullscreen({ action = "toggle" }) },
					{ "c", "center", hl.dsp.window.center() },
					{ "s", "send to scratchpad", hl.dsp.window.move({ workspace = "special", follow = false }) },
					{ "p", "show scratchpad", hl.dsp.workspace.toggle_special("") },
					{ "i", "invert colours", darkwindowInvert, when = darkwindowInvert ~= nil },
				},
			},
			{
				"l",
				"layout (this workspace)",
				{
					{ "m", "master", layoutSetter("master") },
					{ "d", "dwindle", layoutSetter("dwindle") },
					{ "s", "scrolling", layoutSetter("scrolling") },
					{ "o", "monocle", layoutSetter("monocle") },
					{ "n", "next layout", cycleLayout },
					{ "Return", "master: swap with master", hl.dsp.layout("swapwithmaster") },
					{ "r", "master: rotate master side", hl.dsp.layout("orientationcycle") },
					{ "t", "dwindle: toggle split", hl.dsp.layout("togglesplit") },
					{ "w", "dwindle: swap split", hl.dsp.layout("swapsplit") },
				},
			},
			{
				"c",
				"columns (scrolling)",
				sticky = true,
				{
					{ "h", "scroll left", hl.dsp.layout("move -col") },
					{ "l", "scroll right", hl.dsp.layout("move +col") },
					{ "SHIFT + h", "move column left", hl.dsp.layout("swapcol l") },
					{ "SHIFT + l", "move column right", hl.dsp.layout("swapcol r") },
					{ "bracketleft", "window into/out of left", hl.dsp.layout("consume_or_expel prev") },
					{ "bracketright", "window into/out of right", hl.dsp.layout("consume_or_expel next") },
					{ "equal", "wider", hl.dsp.layout("colresize +conf") },
					{ "minus", "narrower", hl.dsp.layout("colresize -conf") },
					{ "c", "center column", hl.dsp.layout("center") },
					{ "f", "fit visible", hl.dsp.layout("fit visible") },
					{ "a", "fit all", hl.dsp.layout("fit all") },
				},
			},
			{
				"r",
				"resize",
				sticky = true,
				{
					{ "h", "shrink width", hl.dsp.window.resize({ x = -50, y = 0, relative = true }) },
					{ "j", "grow height", hl.dsp.window.resize({ x = 0, y = 50, relative = true }) },
					{ "k", "shrink height", hl.dsp.window.resize({ x = 0, y = -50, relative = true }) },
					{ "l", "grow width", hl.dsp.window.resize({ x = 50, y = 0, relative = true }) },
				},
			},
			{
				"s",
				"screenshot to clipboard",
				{
					{ "s", "region", exec([[grim -g "$(slurp)" - | wl-copy]]) },
					{ "f", "full screen", exec("grim - | wl-copy") },
				},
			},
			{
				"t",
				"speech",
				{
					{ "s", "selection", exec("tts-selection") },
					{ "w", "whole screen", exec("tts-screen-hypr") },
					{ "r", "region", exec("tts-region-hypr") },
					{ "x", "stop", exec("tts-stop") },
				},
			},
			{
				"z",
				"colours",
				{
					{ "i", "invert screen", toggleScreenInvert },
					{ "w", "invert window", darkwindowInvert, when = darkwindowInvert ~= nil },
				},
			},
			{
				"x",
				"session",
				{
					{ "l", "lock", exec("loginctl lock-session") },
					{ "p", "power menu", exec("power-menu") },
					{ "r", "reload config", hl.dsp.reload_config() },
					{ "SHIFT + q", "exit Hyprland", hl.dsp.exit() },
				},
			},
		},
	},
}

-- Meta+1..9 and Meta+0 for 10; with Shift the window moves too.
for i = 1, 10 do
	local key = tostring(i % 10)
	table.insert(binds, { mainMod .. " + " .. key, "workspace " .. i, hl.dsp.focus({ workspace = i }) })
	table.insert(
		binds,
		{ mainMod .. " + SHIFT + " .. key, "move to workspace " .. i, hl.dsp.window.move({ workspace = i }) }
	)
end

---------------------------------------------------------------------------
-- Which-key overlay (eww, see ./eww)
---------------------------------------------------------------------------

local keyLabels = {
	space = "SPC",
	Return = "RET",
	escape = "ESC",
	BackSpace = "BS",
	Tab = "TAB",
	bracketleft = "[",
	bracketright = "]",
	minus = "-",
	equal = "=",
	comma = ",",
	period = ".",
	slash = "/",
	semicolon = ";",
}
local modLabels = { SUPER = "M", CTRL = "C", CONTROL = "C", ALT = "A" }

local function keyLabel(key)
	local parts = {}
	for p in key:gmatch("[^+%s]+") do
		table.insert(parts, p)
	end
	local base = table.remove(parts)
	local name = keyLabels[base] or base
	local mods = {}
	for _, m in ipairs(parts) do
		m = m:upper()
		if m == "SHIFT" and #name == 1 then
			name = name:upper()
		else
			table.insert(mods, modLabels[m] or m)
		end
	end
	table.insert(mods, name)
	return table.concat(mods, "-")
end

local function toJson(v)
	local t = type(v)
	if t == "string" then
		return '"' .. v:gsub('[%c"\\]', function(c)
			return string.format("\\u%04x", c:byte())
		end) .. '"'
	elseif t == "table" then
		local out = {}
		if #v > 0 then
			for _, x in ipairs(v) do
				table.insert(out, toJson(x))
			end
			return "[" .. table.concat(out, ",") .. "]"
		end
		for k, x in pairs(v) do
			table.insert(out, toJson(k) .. ":" .. toJson(x))
		end
		return "{" .. table.concat(out, ",") .. "}"
	end
	return tostring(v)
end

local overlayRows = 10
local overlay = {} -- submap name -> overlay JSON

local function overlayJson(title, items)
	local cols = {}
	for i, item in ipairs(items) do
		local c = math.floor((i - 1) / overlayRows) + 1
		cols[c] = cols[c] or {}
		table.insert(cols[c], item)
	end
	return toJson({ title = title, cols = cols })
end

---------------------------------------------------------------------------
-- Bind registration
---------------------------------------------------------------------------

local bindEntries

local function defineGroup(name, title, entries, sticky, parent)
	hl.define_submap(name, sticky and "" or "reset", function()
		local items = bindEntries(entries, name, title)
		for _, k in ipairs({ "escape", mainMod .. " + escape" }) do
			hl.bind(k, hl.dsp.submap("reset"))
		end
		for _, k in ipairs({ "BackSpace", mainMod .. " + BackSpace" }) do
			hl.bind(k, hl.dsp.submap(parent or "reset"))
		end
		hl.bind("catchall", hl.dsp.submap("reset"))
		overlay[name] = overlayJson(title, items)
	end)
end

-- Binds `entries` in the current submap (nil: the normal binds) and returns the
-- overlay items for them.
function bindEntries(entries, submap, title)
	local items = {}
	for _, e in ipairs(entries) do
		if e.when ~= false then
			local key, desc, action = e[1], e[2], e[3]
			local isGroup = type(action) == "table"
			if isGroup then
				local child = (submap or "") .. "/" .. keyLabel(key)
				defineGroup(child, title and (title .. " › " .. desc) or desc, action, e.sticky, submap)
				action = hl.dsp.submap(child)
			end
			hl.bind(key, action, e.opts)
			if submap then
				hl.bind(mainMod .. " + " .. key, action, e.opts)
			end
			table.insert(items, { key = keyLabel(key), desc = desc, group = isGroup })
		end
	end
	return items
end

bindEntries(binds, nil, nil)

local overlayOpen = false
hl.on("keybinds.submap", function(name)
	local data = overlay[name]
	if not data then
		if overlayOpen then
			hl.exec_cmd(eww .. " close whichkey")
			overlayOpen = false
		end
		return
	end
	local cmd = eww .. " update wk=" .. shellQuote(data)
	if not overlayOpen then
		local mon = hl.get_active_monitor()
		cmd = cmd .. " && " .. eww .. " open whichkey" .. (mon and (" --screen " .. shellQuote(mon.name)) or "")
		overlayOpen = true
	end
	hl.exec_cmd(cmd)
end)
