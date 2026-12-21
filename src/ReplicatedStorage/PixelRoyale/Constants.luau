-- Shared tag, attribute and enum names. Contract: ARCHITECTURE.md section 2.
return {
	Tags = { Prop = "PR_Prop", Harvestable = "PR_Harvestable", Loot = "PR_Loot", Wall = "PR_Wall" },
	-- Player attributes (server-set, replicate to everyone)
	PlayerAttr = {
		Queued = "Queued",           -- bool: clicked PLAY in lobby
		ModeVote = "ModeVote",       -- "Solo"|"Duo"|"Squad"
		InMatch = "InMatch",         -- bool: participant of current match
		Alive = "Alive",             -- bool: in match and not eliminated
		TeamId = "TeamId",           -- number, 0 = none
		Shield = "Shield",           -- number 0..MaxShield
		MaxShield = "MaxShield",     -- number (100)
		Eliminations = "Eliminations",
		Placement = "Placement",     -- number, 0 = not placed yet
		SkinId = "SkinId",           -- string, default "Default"
	},
	-- Prop attributes (on parts tagged PR_Prop)
	PropAttr = {
		SpriteId = "SpriteId", PaletteId = "PaletteId", PixelSize = "PixelSize",
		Opened = "Opened", -- chests / supply drops, server-set bool
		Landed = "Landed", -- supply drops, server-set bool
		ResourceType = "ResourceType", ResourceHP = "ResourceHP", MaxResourceHP = "MaxResourceHP", -- Phase 4 (section 23)
		Destroyed = "Destroyed",
	},
	-- State folder attributes (ReplicatedStorage.PixelRoyale.State)
	StateAttr = {
		Phase = "Phase",                 -- "Waiting"|"Countdown"|"InProgress"|"Ending"
		PhaseEndsAt = "PhaseEndsAt",     -- server time (workspace:GetServerTimeNow()), 0 if none
		Mode = "Mode",                   -- "Solo"|"Duo"|"Squad"
		MatchId = "MatchId",             -- number, increments each match
		AliveCount = "AliveCount",       -- alive players
		AliveTeams = "AliveTeams",
		QueuedCount = "QueuedCount",
		MinPlayers = "MinPlayers",
		MaxPlayers = "MaxPlayers",
		StormPhase = "StormPhase",       -- 0 = not started, 1..N
		StormCenterX = "StormCenterX", StormCenterZ = "StormCenterZ", StormRadius = "StormRadius", -- circle at shrink start
		StormTargetX = "StormTargetX", StormTargetZ = "StormTargetZ", StormTargetRadius = "StormTargetRadius", -- circle at shrink end
		StormShrinkStart = "StormShrinkStart", StormShrinkEnd = "StormShrinkEnd", -- server times
		StormDamage = "StormDamage",     -- dps outside the circle
		WinnerText = "WinnerText",
	},
	Phases = { Waiting = "Waiting", Countdown = "Countdown", InProgress = "InProgress", Ending = "Ending" },
	Modes = { Solo = "Solo", Duo = "Duo", Squad = "Squad" },
	-- Phase 3 additions (ARCHITECTURE.md section 14)
	CharAttr = {
		EquippedItem = "EquippedItem", EquippedRarity = "EquippedRarity",
		AimAngle = "AimAngle", Using = "Using",
		MoveState = "MoveState", -- "Sprint" | "Slide" | nil (walking), from RequestMoveState
	}, -- on the character Model, server-set
	LootAttr = { ItemId = "ItemId", Rarity = "Rarity", Count = "Count", Mag = "Mag", DropId = "DropId" },
	-- Phase 4 (section 23): wall attributes on parts tagged PR_Wall, server-set
	WallAttr = {
		Material = "Material", SkinId = "SkinId", HP = "HP", MaxHP = "MaxHP",
		OwnerUserId = "OwnerUserId", BuiltAt = "BuiltAt", BuildTime = "BuildTime", Edge = "Edge",
	},
	-- Phase 6 (section 40): cosmetics. Player attributes, server-set from the saved profile.
	--   "Cos_" .. CategoryId = equipped cosmetic id (every category), plus the render attributes
	--   SkinId (palette key), BlasterSkin, PickaxeSkin, WallSkin_Wood/Brick/Metal (palette keys).
	CosmeticAttr = {
		Prefix = "Cos_", BlasterSkin = "BlasterSkin", PickaxeSkin = "PickaxeSkin", WallSkinPrefix = "WallSkin_",
		SaveMode = "PR_SaveMode", -- "datastore" | "studio" | "off" (read by the locker's save badge)
		ProfileReady = "PR_ProfileReady", -- bool, true once the profile is loaded and the attributes are applied
		IsOwner = "PR_IsOwner", -- bool, server-set for the game's owner only (shows the owner tools in Settings)
		OwnerUnlockAll = "PR_OwnerUnlockAll", -- bool, the owner's UNLOCK EVERYTHING switch is on
	},
	-- Phase 7 (section 50): wallet attributes on the Player, server-set for display only. The server never reads them
	-- back: balances live in the profile. nil until the profile is loaded, and when it failed to load.
	EconomyAttr = { Coins = "Coins", Gems = "Gems", Vip = "PR_Vip" },
	-- Phase 8 (section 63): progression on the Player, server-set for display only.
	ProgressAttr = { Level = "Level", XP = "XP", XPToNext = "XPToNext", PassTier = "PR_PassTier", Premium = "PR_PassPremium" },
}
