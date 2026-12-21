-- StatBus (server, ARCHITECTURE section 63): one place where gameplay reports facts for statistics, quests and
-- achievements. Gameplay code calls StatBus.Report(player, stat, amount) once per fact and knows nothing about
-- progression; ProgressService listens. stat = an id of ProgressConfig.Stats.
-- Report never yields and never errors, so progression can never break a shot, a wall or a chest.
local StatBus = {}

local listeners: { (Player, string, number) -> () } = {}

function StatBus.Listen(fn: (Player, string, number) -> ())
	table.insert(listeners, fn)
end

function StatBus.Report(player: any, stat: string, amount: number?)
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return
	end
	local n = if amount == nil then 1 else amount
	if type(n) ~= "number" or n ~= n or n <= 0 or n == math.huge then
		return
	end
	for _, fn in listeners do
		task.spawn(fn, player, stat, n)
	end
end

return StatBus
