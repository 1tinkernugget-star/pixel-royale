-- Argument validators for remote handlers. Each returns a boolean and never errors.
local Validate = {}

-- string with optional max length
function Validate.string(v: any, maxLen: number?): boolean
	if typeof(v) ~= "string" then
		return false
	end
	return maxLen == nil or #v <= maxLen
end

-- finite number (rejects NaN and inf) within optional bounds
function Validate.number(v: any, min: number?, max: number?): boolean
	if typeof(v) ~= "number" then
		return false
	end
	if v ~= v or v == math.huge or v == -math.huge then
		return false
	end
	if min ~= nil and v < min then
		return false
	end
	if max ~= nil and v > max then
		return false
	end
	return true
end

-- value must equal one of the entries of the list
function Validate.oneOf(v: any, list: { any }): boolean
	for _, allowed in ipairs(list) do
		if allowed == v then
			return true
		end
	end
	return false
end

function Validate.boolean(v: any): boolean
	return typeof(v) == "boolean"
end

return Validate
