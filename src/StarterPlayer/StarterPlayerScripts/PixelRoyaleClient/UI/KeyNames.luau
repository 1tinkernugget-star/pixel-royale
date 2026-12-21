-- KeyNames (UI, ARCHITECTURE section 72): readable names for key hints. No side effects at require time.
--   KeyNames.Short(nameOrEnum) -> "R", "LMB", "RT", "SHIFT"   (fits a 150 px cell)
--   KeyNames.Long(nameOrEnum)  -> "R", "MOUSE 2", "RIGHT TRIGGER", "LEFT SHIFT"
-- Accepts an EnumItem (KeyCode or UserInputType) or its name as a string. Unknown input gives "?".
-- Letters and digits follow the keyboard layout (UserInputService:GetStringForKeyCode).
local UserInputService = game:GetService("UserInputService")

local KeyNames = {}

local SHORT = {
	MouseButton1 = "LMB", MouseButton2 = "RMB", MouseButton3 = "MMB",
	Left = "LEFT", Right = "RIGHT", Up = "UP", Down = "DOWN",
	LeftBracket = "[", RightBracket = "]",
	LeftShift = "SHIFT", RightShift = "RSHIFT", LeftControl = "CTRL", RightControl = "RCTRL", LeftAlt = "ALT", RightAlt = "RALT",
	PageUp = "PG UP", PageDown = "PG DN", Home = "HOME", End = "END", Insert = "INS", Delete = "DEL",
	Return = "ENTER", Space = "SPACE", Escape = "ESC", Tab = "TAB", Backspace = "BKSP", CapsLock = "CAPS",
	Minus = "-", Equals = "=", Comma = ",", Period = ".", Slash = "/", BackSlash = "\\", Semicolon = ";", Quote = "'", Backquote = "`",
	KeypadPlus = "N+", KeypadMinus = "N-", KeypadMultiply = "N*", KeypadDivide = "N/", KeypadPeriod = "N.", KeypadEnter = "NENTER", KeypadEquals = "N=",
	ButtonA = "A", ButtonB = "B", ButtonX = "X", ButtonY = "Y",
	ButtonL1 = "LB", ButtonR1 = "RB", ButtonL2 = "LT", ButtonR2 = "RT", ButtonL3 = "L3", ButtonR3 = "R3",
	ButtonStart = "START", ButtonSelect = "VIEW",
	DPadUp = "D-UP", DPadDown = "D-DN", DPadLeft = "D-LT", DPadRight = "D-RT",
	Thumbstick1 = "LS", Thumbstick2 = "RS",
	Thumbstick1Up = "LS UP", Thumbstick1Down = "LS DN", Thumbstick1Left = "LS LT", Thumbstick1Right = "LS RT",
	Thumbstick2Up = "RS UP", Thumbstick2Down = "RS DN", Thumbstick2Left = "RS LT", Thumbstick2Right = "RS RT",
	MouseLeftButton = "LMB", MouseRightButton = "RMB", MouseMiddleButton = "MMB", MouseBackButton = "MBACK", MouseWheel = "WHEEL",
	NumLock = "NUMLK", ScrollLock = "SCRLK", LeftMeta = "META", RightMeta = "RMETA", LeftSuper = "SUPER", RightSuper = "RSUP",
	SysReq = "SYSRQ", Compose = "CMP", Percent = "%", Ampersand = "&", Asterisk = "*", Question = "?", Underscore = "_",
	LeftCurly = "{", RightCurly = "}", LeftParenthesis = "(", RightParenthesis = ")", LessThan = "<", GreaterThan = ">", QuotedDouble = "\"",
}

local LONG = {
	MouseButton1 = "MOUSE 1", MouseButton2 = "MOUSE 2", MouseButton3 = "MOUSE 3",
	Left = "LEFT", Right = "RIGHT", Up = "UP", Down = "DOWN",
	LeftBracket = "[", RightBracket = "]",
	LeftShift = "LEFT SHIFT", RightShift = "RIGHT SHIFT", LeftControl = "LEFT CTRL", RightControl = "RIGHT CTRL", LeftAlt = "LEFT ALT", RightAlt = "RIGHT ALT",
	PageUp = "PAGE UP", PageDown = "PAGE DOWN", Home = "HOME", End = "END", Insert = "INSERT", Delete = "DELETE",
	Return = "ENTER", Space = "SPACE", Escape = "ESCAPE", Tab = "TAB", Backspace = "BACKSPACE", CapsLock = "CAPS LOCK",
	Minus = "-", Equals = "=", Comma = ",", Period = ".", Slash = "/", BackSlash = "\\", Semicolon = ";", Quote = "'", Backquote = "`",
	KeypadPlus = "NUM +", KeypadMinus = "NUM -", KeypadMultiply = "NUM *", KeypadDivide = "NUM /", KeypadPeriod = "NUM .", KeypadEnter = "NUM ENTER", KeypadEquals = "NUM =",
	ButtonA = "A BUTTON", ButtonB = "B BUTTON", ButtonX = "X BUTTON", ButtonY = "Y BUTTON",
	ButtonL1 = "LEFT BUMPER", ButtonR1 = "RIGHT BUMPER", ButtonL2 = "LEFT TRIGGER", ButtonR2 = "RIGHT TRIGGER",
	ButtonL3 = "LEFT STICK CLICK", ButtonR3 = "RIGHT STICK CLICK",
	ButtonStart = "START", ButtonSelect = "VIEW",
	DPadUp = "D-PAD UP", DPadDown = "D-PAD DOWN", DPadLeft = "D-PAD LEFT", DPadRight = "D-PAD RIGHT",
	Thumbstick1 = "LEFT STICK", Thumbstick2 = "RIGHT STICK",
}

-- Keypad digits and the top row digits.
local DIGITS = { "Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine" }
for i, word in DIGITS do
	SHORT["Keypad" .. word] = "N" .. tostring(i - 1)
	LONG["Keypad" .. word] = "NUM " .. tostring(i - 1)
	SHORT[word] = tostring(i - 1)
	LONG[word] = tostring(i - 1)
end

-- Enum item from a name or an EnumItem, or nil.
local function itemOf(value: any): EnumItem?
	if typeof(value) == "EnumItem" then
		return value
	end
	if type(value) ~= "string" then
		return nil
	end
	local ok, item = pcall(function()
		return Enum.KeyCode[value]
	end)
	if ok and typeof(item) == "EnumItem" then
		return item
	end
	ok, item = pcall(function()
		return Enum.UserInputType[value]
	end)
	if ok and typeof(item) == "EnumItem" then
		return item
	end
	return nil
end

-- The letter a key types in the current keyboard layout, or nil.
local function layoutLetter(item: EnumItem): string?
	if item.EnumType ~= Enum.KeyCode or string.match(item.Name, "^%u$") == nil then
		return nil
	end
	local ok, str = pcall(function()
		return UserInputService:GetStringForKeyCode(item)
	end)
	if ok and type(str) == "string" and #str == 1 then
		return string.upper(str)
	end
	return nil
end

-- CamelCase name split into words: "PixelThing" -> "PIXEL THING".
local function words(name: string): string
	local spaced = string.gsub(name, "(%l)(%u)", "%1 %2")
	return string.upper(spaced)
end

local function label(value: any, table_: { [string]: string }): string
	local item = itemOf(value)
	if item == nil then
		return "?"
	end
	local letter = layoutLetter(item)
	if letter then
		return letter
	end
	return table_[item.Name] or words(item.Name)
end

-- Short label: fits a 150 px cell.
function KeyNames.Short(value: any): string
	return label(value, SHORT)
end

-- Full label for the settings menu and hints that have room.
function KeyNames.Long(value: any): string
	return label(value, LONG)
end

return KeyNames
