-- Object pool. Pool.new(createFn, resetFn?) ; :Get() ; :Release(obj) ; :Clear()
-- Get reuses a released object or calls createFn. Release calls resetFn(obj) then keeps it.
-- Clear destroys pooled Instances (and tables with Destroy) and empties the pool.
local Pool = {}
Pool.__index = Pool

function Pool.new(createFn: () -> any, resetFn: ((any) -> ())?)
	return setmetatable({ _create = createFn, _reset = resetFn, _free = {} }, Pool)
end

function Pool:Get(): any
	local n = #self._free
	if n > 0 then
		local obj = self._free[n]
		self._free[n] = nil
		return obj
	end
	return self._create()
end

function Pool:Release(obj: any)
	if obj == nil then
		return
	end
	if self._reset then
		self._reset(obj)
	end
	table.insert(self._free, obj)
end

function Pool:Clear()
	for _, obj in ipairs(self._free) do
		if typeof(obj) == "Instance" then
			obj:Destroy()
		elseif typeof(obj) == "table" and typeof(obj.Destroy) == "function" then
			obj:Destroy()
		end
	end
	self._free = {}
end

return Pool
