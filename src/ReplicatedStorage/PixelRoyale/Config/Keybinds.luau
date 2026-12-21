-- Default key bindings: each action lists its accepted KeyCodes. Players change them in the settings menu (Config.SettingsConfig
-- .ActionGroups, SettingsCore.BuildBindings), so show key hints from InputController.ActionKeys, never from this table.
return {
	ZoomIn = { Enum.KeyCode.Equals, Enum.KeyCode.KeypadPlus, Enum.KeyCode.DPadUp },
	ZoomOut = { Enum.KeyCode.Minus, Enum.KeyCode.KeypadMinus, Enum.KeyCode.DPadDown },
	SpectateNext = { Enum.KeyCode.Right, Enum.KeyCode.ButtonR1 },
	SpectatePrev = { Enum.KeyCode.Left, Enum.KeyCode.ButtonL1 },
	ToggleQueue = { Enum.KeyCode.Return, Enum.KeyCode.ButtonA },
	Fire = { Enum.UserInputType.MouseButton1, Enum.KeyCode.ButtonR2 },
	Reload = { Enum.KeyCode.R, Enum.KeyCode.ButtonX },
	Interact = { Enum.KeyCode.E, Enum.KeyCode.ButtonY },
	Drop = { Enum.KeyCode.G },
	Slot1 = { Enum.KeyCode.One },
	Slot2 = { Enum.KeyCode.Two },
	Slot3 = { Enum.KeyCode.Three },
	Slot4 = { Enum.KeyCode.Four },
	Slot5 = { Enum.KeyCode.Five },
	Slot6 = { Enum.KeyCode.Six },
	NextSlot = { Enum.KeyCode.ButtonR1 },
	PrevSlot = { Enum.KeyCode.ButtonL1 },
	BuildToggle = { Enum.KeyCode.Q, Enum.KeyCode.ButtonB },
	MaterialNext = { Enum.KeyCode.F, Enum.KeyCode.DPadRight },
	MaterialPrev = { Enum.KeyCode.DPadLeft },
	Emote = { Enum.KeyCode.B, Enum.KeyCode.ButtonR3 },
	-- Movement (MovementController): hold Shift to sprint (gamepad: click L3 to toggle), C / Ctrl / L2 to slide.
	Sprint = { Enum.KeyCode.LeftShift, Enum.KeyCode.ButtonL3 },
	Slide = { Enum.KeyCode.C, Enum.KeyCode.LeftControl, Enum.KeyCode.ButtonL2 },
	OpenSettings = { Enum.KeyCode.P, Enum.KeyCode.ButtonSelect },
}
