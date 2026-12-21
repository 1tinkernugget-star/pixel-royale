-- SettingsConfig (ARCHITECTURE section 71): every player setting, in menu order. Pure data, safe on server and client.
-- The server accepts only what is listed here (SettingsCore checks it), and the settings menu is drawn from this list,
-- so a setting can never be shown without a rule or saved without being shown.
local SettingsConfig = {}

SettingsConfig.Version = 1

SettingsConfig.Categories = {
	{ id = "Audio", name = "AUDIO" },
	{ id = "Graphics", name = "GRAPHICS" },
	{ id = "Gameplay", name = "GAMEPLAY" },
	{ id = "Controls", name = "CONTROLS" },
}

-- kind: "slider" (whole number, min..max in steps), "toggle" (boolean), "choice" (one of options[i].id).
-- hint: one line under the name. touch = true: only shown on touch devices; kb = true: hidden there.
SettingsConfig.Settings = {
	{ key = "MasterVolume", cat = "Audio", kind = "slider", name = "MASTER VOLUME", min = 0, max = 100, step = 5, default = 80, suffix = "%", hint = "Everything you hear." },
	{ key = "MusicVolume", cat = "Audio", kind = "slider", name = "MUSIC", min = 0, max = 100, step = 5, default = 50, suffix = "%", hint = "Lobby and match music." },
	{ key = "SfxVolume", cat = "Audio", kind = "slider", name = "SOUND EFFECTS", min = 0, max = 100, step = 5, default = 80, suffix = "%", hint = "Shots, walls, loot, footsteps and the storm." },
	{ key = "UiVolume", cat = "Audio", kind = "slider", name = "MENU SOUNDS", min = 0, max = 100, step = 5, default = 70, suffix = "%", hint = "Buttons, messages and rewards." },

	{ key = "PerformanceMode", cat = "Graphics", kind = "toggle", name = "PERFORMANCE MODE", default = false, hint = "For slow devices. Lowers the three settings below and turns light effects off." },
	{ key = "PixelArt", cat = "Graphics", kind = "choice", name = "PIXEL ART EFFECTS", default = "High", options = { { id = "Low", name = "LOW" }, { id = "Medium", name = "MEDIUM" }, { id = "High", name = "HIGH" } }, hint = "Animated skins and icons, storm wall detail, floating loot." },
	{ key = "Particles", cat = "Graphics", kind = "choice", name = "PARTICLES", default = "High", options = { { id = "Off", name = "OFF" }, { id = "Low", name = "LOW" }, { id = "Medium", name = "MEDIUM" }, { id = "High", name = "HIGH" } }, hint = "Dust, sparks, wall pieces and effects." },
	{ key = "Shadows", cat = "Graphics", kind = "toggle", name = "SHADOWS", default = true, hint = "Ground shadows under players, trees and rocks." },
	{ key = "ScreenShake", cat = "Graphics", kind = "toggle", name = "SCREEN SHAKE", default = true, motionDefault = false, hint = "The camera shakes on heavy shots." },
	{ key = "ReducedFlashing", cat = "Graphics", kind = "toggle", name = "REDUCED FLASHING", default = false, motionDefault = true, hint = "No red hit flash, lightning, white flashes or blinking." },

	{ key = "CameraSensitivity", cat = "Gameplay", kind = "slider", name = "CAMERA SENSITIVITY", min = 50, max = 200, step = 10, default = 100, suffix = "%", hint = "How fast the camera follows you and zooms." },
	{ key = "CameraZoom", cat = "Gameplay", kind = "slider", name = "CAMERA ZOOM", min = 50, max = 110, step = 5, default = 75, suffix = "", hint = "How far you see. Low is close, high is far." },
	{ key = "AutoPickup", cat = "Gameplay", kind = "choice", name = "AUTOMATIC PICKUP", default = "Supplies", options = { { id = "Off", name = "OFF" }, { id = "Supplies", name = "AMMO + MATERIALS" }, { id = "All", name = "EVERYTHING" } }, hint = "Picks up what you walk over. Never swaps your items." },
	{ key = "BuildPreview", cat = "Gameplay", kind = "toggle", name = "BUILDING PREVIEW", default = true, hint = "Shows where the next wall goes." },
	{ key = "DamageNumbers", cat = "Gameplay", kind = "toggle", name = "DAMAGE NUMBERS", default = true, hint = "Shows the damage of every hit." },
	{ key = "HudScale", cat = "Gameplay", kind = "slider", name = "HUD SIZE", min = 80, max = 120, step = 10, default = 100, suffix = "%", phoneMax = 100, hint = "Size of the match display." },

	{ key = "SprintMode", cat = "Controls", kind = "choice", name = "SPRINT KEY", default = "Hold", options = { { id = "Hold", name = "HOLD" }, { id = "Toggle", name = "PRESS ONCE" } }, kb = true, hint = "Hold the key to sprint, or press it once." },
	{ key = "WheelAction", cat = "Controls", kind = "choice", name = "MOUSE WHEEL", default = "Zoom", options = { { id = "Zoom", name = "ZOOM" }, { id = "Slots", name = "SWITCH ITEMS" } }, kb = true, hint = "What the mouse wheel does in a match." },
	{ key = "TouchSize", cat = "Controls", kind = "slider", name = "TOUCH BUTTON SIZE", min = 80, max = 140, step = 10, default = 100, suffix = "%", touch = true, hint = "Size of the aim stick and the buttons." },
	{ key = "TouchOpacity", cat = "Controls", kind = "slider", name = "TOUCH BUTTON OPACITY", min = 30, max = 100, step = 10, default = 100, suffix = "%", touch = true, hint = "How solid the touch buttons look." },
}

-- Performance mode forces these values while it is on. The player's own choices stay saved underneath.
SettingsConfig.Performance = { PixelArt = "Low", Particles = "Off", Shadows = false }

-- Multipliers used by the effects code.
SettingsConfig.ParticleScale = { Off = 0, Low = 0.35, Medium = 0.65, High = 1 }
SettingsConfig.SpriteRate = { Low = 0, Medium = 0.5, High = 1 } -- animation speed of animated pixel art

-- Actions the player can rebind, in menu order. ctx: where the action works; two actions may share a key only when they
-- have no context in common. need = true: the action must always keep a key on that device. pad = false: fixed on the
-- controller. The default keys live in Config.Keybinds.
SettingsConfig.ActionGroups = {
	{ name = "COMBAT", actions = {
		{ id = "Fire", name = "FIRE / PLACE WALL", ctx = { "Match" }, need = true },
		{ id = "Reload", name = "RELOAD", ctx = { "Match" } },
		{ id = "Interact", name = "PICK UP / OPEN", ctx = { "Match" }, need = true },
		{ id = "Emote", name = "EMOTE", ctx = { "Match" } },
	} },
	{ name = "INVENTORY", actions = {
		{ id = "Slot1", name = "ITEM 1", ctx = { "Match" } },
		{ id = "Slot2", name = "ITEM 2", ctx = { "Match" } },
		{ id = "Slot3", name = "ITEM 3", ctx = { "Match" } },
		{ id = "Slot4", name = "ITEM 4", ctx = { "Match" } },
		{ id = "Slot5", name = "ITEM 5", ctx = { "Match" } },
		{ id = "Slot6", name = "ITEM 6", ctx = { "Match" } },
		{ id = "NextSlot", name = "NEXT ITEM", ctx = { "Match" } },
		{ id = "PrevSlot", name = "PREVIOUS ITEM", ctx = { "Match" } },
		{ id = "Drop", name = "DROP ITEM", ctx = { "Match" } },
	} },
	{ name = "BUILDING", actions = {
		{ id = "BuildToggle", name = "BUILD MODE", ctx = { "Match" }, need = true },
		{ id = "MaterialNext", name = "NEXT MATERIAL", ctx = { "Match" } },
		{ id = "MaterialPrev", name = "PREVIOUS MATERIAL", ctx = { "Match" } },
	} },
	{ name = "MOVEMENT", actions = {
		{ id = "Sprint", name = "SPRINT", ctx = { "Match" } },
		{ id = "Slide", name = "SLIDE", ctx = { "Match" } },
	} },
	{ name = "CAMERA", actions = {
		{ id = "ZoomIn", name = "ZOOM IN", ctx = { "Match", "Spectate" } },
		{ id = "ZoomOut", name = "ZOOM OUT", ctx = { "Match", "Spectate" } },
	} },
	{ name = "MENUS", actions = {
		{ id = "ToggleQueue", name = "PLAY / CANCEL", ctx = { "Lobby" } },
		{ id = "SpectateNext", name = "SPECTATE NEXT", ctx = { "Spectate" } },
		{ id = "SpectatePrev", name = "SPECTATE PREVIOUS", ctx = { "Spectate" } },
		{ id = "OpenSettings", name = "OPEN SETTINGS", ctx = { "Match", "Spectate", "Lobby" }, need = true, pad = false },
	} },
}

SettingsConfig.MaxKeysPerAction = 3

-- Keys the game or Roblox needs. They can never be bound.
SettingsConfig.ReservedKeys = {
	"Unknown", "Escape", "W", "A", "S", "D", "Up", "Down", "Space", "Slash", "Tab", "Backquote", "F1", "F2", "F5", "F8", "F9", "F10", "F11", "F12",
	"Print", "SysReq", "Break", "Pause", "Menu", "Power", "CapsLock", "NumLock", "ScrollLock", "LeftMeta", "RightMeta", "LeftSuper", "RightSuper",
	"ButtonStart", "ButtonSelect", "Thumbstick1", "Thumbstick2",
}

-- Controller buttons that can be bound, and the mouse buttons. Every other KeyCode counts as a keyboard key.
SettingsConfig.PadKeys = {
	"ButtonA", "ButtonB", "ButtonX", "ButtonY", "ButtonL1", "ButtonR1", "ButtonL2", "ButtonR2", "ButtonL3", "ButtonR3",
	"DPadUp", "DPadDown", "DPadLeft", "DPadRight", "ButtonStart", "ButtonSelect", "Thumbstick1", "Thumbstick2",
}
SettingsConfig.MouseKeys = { "MouseButton1", "MouseButton2", "MouseButton3" }

-- Touch controls that can be moved (names as in UI.TouchControls). Saved as whole px from the bottom-right corner to the centre.
SettingsConfig.TouchControls = { "AimStick", "Build", "Material", "Reload", "Use", "Slide" }
SettingsConfig.TouchMaxOffset = 3000

SettingsConfig.SaveRate = 2 -- save requests per second and player
SettingsConfig.SaveBurst = 4
SettingsConfig.MaxEntries = 40 -- top-level entries accepted in one request

return SettingsConfig
