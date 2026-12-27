-- Hyprland config. Loaded by the home-manager-generated hyprland.lua, after the
-- plugins in `wayland.windowManager.hyprland.plugins`, or by nested.nix.

local mainMod = "SUPER"
local configHome = os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")

local function exec(cmd)
	return hl.dsp.exec_cmd(cmd)
end

hl.monitor({ output = "", mode = "preferred", position = "0x0", scale = 1 })

-- Started here rather than as systemd user services: those bind to
-- graphical-session.target, which Plasma sessions also reach.
-- A nested test session (`nix run .#hyprland-<host>`) skips everything that
-- would act on, or clash over D-Bus with, the host session.
local nested = os.getenv("IGIX_HYPR_NESTED") ~= nil
hl.on("hyprland.start", function()
	hl.exec_cmd("waybar")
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

local layouts = { "master", "dwindle", "scrolling", "monocle" }
local function cycleLayout()
	local current = hl.get_config("general.layout")
	local nextLayout = layouts[1]
	for i, l in ipairs(layouts) do
		if l == current then
			nextLayout = layouts[i % #layouts + 1]
			break
		end
	end
	hl.config({ general = { layout = nextLayout } })
	hl.exec_cmd(
		"notify-send -t 1500 -h string:x-canonical-private-synchronous:hypr-layout 'Layout' '" .. nextLayout .. "'"
	)
end

local invertShader = configHome .. "/hypr/shaders/invert.frag"
local function toggleScreenInvert()
	local on = hl.get_config("decoration.screen_shader") ~= ""
	hl.config({ decoration = { screen_shader = on and "" or invertShader } })
end

---------------------------------------------------------------------------
-- Binds
---------------------------------------------------------------------------

-- Session
hl.bind(mainMod .. " + CTRL + ALT + Q", hl.dsp.exit())
hl.bind("CTRL + ALT + Q", hl.dsp.exit())
hl.bind(mainMod .. " + CTRL + ALT + L", exec("loginctl lock-session"))
hl.bind("CTRL + ALT + Delete", exec("power-menu"))

-- Launchers
hl.bind(mainMod .. " + T", exec("alacritty"))
hl.bind(mainMod .. " + SHIFT + Return", exec("alacritty"))
hl.bind(mainMod .. " + space", exec("anyrun"))
hl.bind("CTRL + space", exec("tofi-drun --drun-launch=true"))
hl.bind(mainMod .. " + F", focusOrLaunch("firefox", "firefox"))
hl.bind("CTRL + ALT + P", exec("gnome-pomodoro --start-stop"))
hl.bind(mainMod .. " + SHIFT + C", exec("hyprpicker -a"))
hl.bind(mainMod .. " + V", exec("swaync-client -t -sw"))

-- Screenshots to the clipboard
hl.bind(mainMod .. " + SHIFT + S", exec([[grim -g "$(slurp)" - | wl-copy]]))
hl.bind(mainMod .. " + CTRL + S", exec("grim - | wl-copy"))

-- Text to speech; the same keys as in Plasma
hl.bind("CTRL + " .. mainMod .. " + C", exec("tts-selection"))
hl.bind("CTRL + ALT + " .. mainMod .. " + C", exec("tts-screen-hypr"))
hl.bind("CTRL + SHIFT + " .. mainMod .. " + C", exec("tts-region-hypr"))
hl.bind("CTRL + ALT + SHIFT + " .. mainMod .. " + C", exec("tts-stop"))

-- Zoom and inversion; Ctrl+Alt+I and Meta+Ctrl+I as in Plasma
hl.bind("CTRL + " .. mainMod .. " + mouse_up", zoom(0.25))
hl.bind("CTRL + " .. mainMod .. " + mouse_down", zoom(-0.25))
hl.bind(mainMod .. " + minus", zoom(-0.5))
hl.bind(mainMod .. " + equal", zoom(0.5))
hl.bind(mainMod .. " + escape", zoom(-100))
hl.bind(mainMod .. " + CTRL + I", toggleScreenInvert)
if hl.plugin.darkwindow ~= nil then
	-- Repeating the same shader on a window removes it, so this toggles.
	hl.bind("CTRL + ALT + I", hl.plugin.darkwindow.dsp_shade({ shader = "invert" }))
end

-- Windows
hl.bind(mainMod .. " + Q", hl.dsp.window.close())
hl.bind(mainMod .. " + SHIFT + F", hl.dsp.window.float({ action = "toggle" }))
hl.bind(mainMod .. " + M", hl.dsp.window.fullscreen({ action = "toggle" }))
hl.bind("CTRL + ALT + C", hl.dsp.window.center())
hl.bind(mainMod .. " + SHIFT + M", hl.dsp.window.move({ workspace = "special", follow = false }))
hl.bind(mainMod .. " + SHIFT + P", hl.dsp.workspace.toggle_special(""))

hl.bind(mainMod .. " + h", hl.dsp.focus({ direction = "left" }))
hl.bind(mainMod .. " + l", hl.dsp.focus({ direction = "right" }))
hl.bind(mainMod .. " + k", hl.dsp.focus({ direction = "up" }))
hl.bind(mainMod .. " + j", hl.dsp.focus({ direction = "down" }))

hl.bind(mainMod .. " + ALT + h", hl.dsp.window.swap({ direction = "left" }))
hl.bind(mainMod .. " + ALT + l", hl.dsp.window.swap({ direction = "right" }))
hl.bind(mainMod .. " + ALT + k", hl.dsp.window.swap({ direction = "up" }))
hl.bind(mainMod .. " + ALT + j", hl.dsp.window.swap({ direction = "down" }))

hl.bind(mainMod .. " + SHIFT + h", hl.dsp.window.resize({ x = -50, y = 0, relative = true }))
hl.bind(mainMod .. " + SHIFT + l", hl.dsp.window.resize({ x = 50, y = 0, relative = true }))
hl.bind(mainMod .. " + SHIFT + k", hl.dsp.window.resize({ x = 0, y = -50, relative = true }))
hl.bind(mainMod .. " + SHIFT + j", hl.dsp.window.resize({ x = 0, y = 50, relative = true }))

hl.bind(mainMod .. " + mouse:272", hl.dsp.window.drag(), { mouse = true })
hl.bind(mainMod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })

-- Layouts
hl.bind(mainMod .. " + CTRL + L", cycleLayout)
hl.bind(mainMod .. " + n", hl.dsp.layout("swapwithmaster"))
hl.bind(mainMod .. " + Return", hl.dsp.layout("swapwithmaster"))
hl.bind(mainMod .. " + R", hl.dsp.layout("orientationcycle"))

-- Workspaces: Meta+1..9 and Meta+0 for 10, with Shift to take the focused window
-- along.
for i = 1, 10 do
	local key = tostring(i % 10)
	hl.bind(mainMod .. " + " .. key, hl.dsp.focus({ workspace = i }))
	hl.bind(mainMod .. " + SHIFT + " .. key, hl.dsp.window.move({ workspace = i }))
end

-- Audio
local held = { locked = true, repeating = true }
hl.bind("XF86AudioRaiseVolume", exec("pamixer --increase 10"), held)
hl.bind("XF86AudioLowerVolume", exec("pamixer --decrease 10"), held)
hl.bind("XF86AudioMute", exec("pamixer --toggle-mute"), { locked = true })
hl.bind("XF86AudioMicMute", exec("pamixer --default-source --toggle-mute"), { locked = true })
hl.bind("SHIFT + XF86AudioRaiseVolume", exec("pamixer --increase 10 --default-source"), held)
hl.bind("SHIFT + XF86AudioLowerVolume", exec("pamixer --decrease 10 --default-source"), held)
