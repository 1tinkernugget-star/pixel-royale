-- OwnerAccess (server only): who gets the owner tools in the lobby Settings (UNLOCK EVERYTHING).
-- It lives in ServerScriptService, so clients never see this list, and CosmeticService re-checks it on every owner
-- request. To give someone else the same tools, add their Roblox user id to USER_IDS.
local OwnerAccess = {}

local USER_IDS = {
	[1200684522] = true, -- the game's owner
}

function OwnerAccess.IsOwner(player: any): boolean
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return false
	end
	local userId = player.UserId
	if USER_IDS[userId] == true then
		return true
	end
	-- Once the game is published under a user account, that account counts as the owner too.
	return game.CreatorType == Enum.CreatorType.User and game.CreatorId ~= 0 and userId == game.CreatorId
end

return OwnerAccess
