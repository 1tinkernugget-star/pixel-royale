-- Minimal event signal. Handlers run on their own thread via task.spawn,
-- so Fire never yields and one failing handler cannot stop the others.
-- API: Connect(fn) -> connection (:Disconnect()), Fire(...), Wait(), DestroyAll().
local Signal = {}
Signal.__index = Signal

local Connection = {}
Connection.__index = Connection

function Connection:Disconnect()
	if not self.Connected then
		return
	end
	self.Connected = false
	local list = self.Owner._handlers
	for i = #list, 1, -1 do
		if list[i] == self then
			table.remove(list, i)
			break
		end
	end
end

function Signal.new()
	return setmetatable({ _handlers = {} }, Signal)
end

function Signal:Connect(fn: (...any) -> ())
	local conn = setmetatable({ Owner = self, Fn = fn, Connected = true }, Connection)
	table.insert(self._handlers, conn)
	return conn
end

function Signal:Fire(...)
	-- Iterate over a copy so handlers may connect/disconnect during Fire.
	for _, conn in table.clone(self._handlers) do
		if conn.Connected then
			task.spawn(conn.Fn, ...)
		end
	end
end

-- Yields the current thread until the next Fire, then returns the fired args.
function Signal:Wait()
	local thread = coroutine.running()
	local conn
	conn = self:Connect(function(...)
		conn:Disconnect()
		task.spawn(thread, ...)
	end)
	return coroutine.yield()
end

-- Disconnects every handler.
function Signal:DestroyAll()
	for _, conn in self._handlers do
		conn.Connected = false
	end
	self._handlers = {}
end

return Signal
