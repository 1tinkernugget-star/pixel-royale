-- AudioConfig (ARCHITECTURE section 75): every sound of the game. Pure data. All ids are uploads of the Roblox account or of the
-- libraries Roblox licenses for every experience (APM Music, Pro Sound Effects); see ASSET_MANIFEST section 7 for the titles.
local AudioConfig = {}

local function id(n: number): string
	return "rbxassetid://" .. n
end

-- Loudness of a volume setting (0 .. 100): squared, so half way sounds about half as loud.
function AudioConfig.Gain(percent: number): number
	local v = math.clamp(percent, 0, 100) / 100
	return v * v
end

-- One sound. ids: picked at random; volume; pitch { min, max }; voices: how many may play at once; gap: shortest time between two
-- starts (seconds); bus "Sfx" (default) or "Ui"; range: studs until it is silent when played at a position; at: start offset (seconds).
AudioConfig.Cues = {
	-- menu
	UiHover = { bus = "Ui", ids = { id(10066931761) }, volume = 1, voices = 2, gap = 0.04 },
	UiClick = { bus = "Ui", ids = { id(15675032796) }, volume = 1.2, voices = 2, gap = 0.03 },
	UiBack = { bus = "Ui", ids = { id(10066914500) }, volume = 2, voices = 1, gap = 0.08 },
	UiTab = { bus = "Ui", ids = { id(10128766965) }, volume = 2.5, voices = 1, gap = 0.08 },
	UiToggle = { bus = "Ui", ids = { id(9119717523) }, volume = 0.8, pitch = { 1.1, 1.1 }, voices = 2, gap = 0.05 },
	UiSlider = { bus = "Ui", ids = { id(10066936758) }, volume = 1.4, voices = 2, gap = 0.05 },
	UiError = { bus = "Ui", ids = { id(15930295572) }, volume = 0.6, voices = 1, gap = 0.2 },
	UiNotify = { bus = "Ui", ids = { id(9120417141) }, volume = 1, voices = 1, gap = 0.3 },
	UiPurchase = { bus = "Ui", ids = { id(10066947742) }, volume = 3, voices = 1, gap = 0.3 },
	UiReward = { bus = "Ui", ids = { id(16480562390) }, volume = 0.6, voices = 1, gap = 0.2 },
	UiQuest = { bus = "Ui", ids = { id(9120413351) }, volume = 1.3, voices = 1, gap = 0.4 },
	UiLevelUp = { bus = "Ui", ids = { id(16480563821) }, volume = 0.9, voices = 1, gap = 0.6 },
	UiTierUp = { bus = "Ui", ids = { id(16480561888) }, volume = 0.9, voices = 1, gap = 0.6 },
	UiAchievement = { bus = "Ui", ids = { id(16480562576) }, volume = 0.9, voices = 1, gap = 0.6 },
	UiChestCharge = { bus = "Ui", ids = { id(16480578169) }, volume = 0.45, voices = 1, gap = 0.5 },
	UiChestReveal = { bus = "Ui", ids = { id(16480561738) }, volume = 0.8, voices = 1, gap = 0.3 },
	QueueTick = { bus = "Ui", ids = { id(15930310141) }, volume = 0.35, voices = 1, gap = 0.4 },

	-- weapons ("Shot_" .. item id)
	Shot_PixelPistol = { ids = { id(15930291180) }, volume = 0.45, pitch = { 0.97, 1.04 }, voices = 3, range = 120 },
	Shot_RapidRepeater = { ids = { id(15930310141) }, volume = 0.45, pitch = { 0.96, 1.05 }, voices = 5, range = 110 },
	Shot_BurstBlaster = { ids = { id(15930311763) }, volume = 0.5, pitch = { 1.0, 1.08 }, voices = 5, range = 130 },
	Shot_ScatterCannon = { ids = { id(15930276280) }, volume = 1.1, pitch = { 0.95, 1.03 }, voices = 3, range = 120 },
	Shot_LongLaser = { ids = { id(15930279029) }, volume = 0.8, pitch = { 0.94, 1.0 }, voices = 2, range = 170 },
	Swing = { ids = { id(15675012262) }, volume = 0.8, pitch = { 0.95, 1.1 }, voices = 3, range = 60 },
	DryFire = { ids = { id(9119717523) }, volume = 0.7, pitch = { 1.4, 1.4 }, voices = 1, gap = 0.2 },
	ReloadStart = { ids = { id(9119717523) }, volume = 0.8, pitch = { 0.8, 0.8 }, voices = 1, gap = 0.3 },
	ReloadDone = { ids = { id(9119717523) }, volume = 0.9, pitch = { 1.2, 1.2 }, voices = 1, gap = 0.3 },
	HitPlayer = { ids = { id(15930308507) }, volume = 0.5, pitch = { 1.45, 1.55 }, voices = 4, gap = 0.03 },
	Hurt = { ids = { id(15930293952) }, volume = 0.8, pitch = { 0.95, 1.05 }, voices = 2, gap = 0.08 },
	Elimination = { ids = { id(16480579230) }, volume = 0.6, voices = 2, gap = 0.2 },
	PlayerOut = { ids = { id(15930283552) }, volume = 0.6, voices = 2, gap = 0.1, range = 130 },

	-- harvesting and walls ("Harvest_", "Break_", "Build_" .. Wood | Brick | Metal)
	Harvest_Wood = { ids = { id(9120888980), id(9120914570) }, volume = 1.5, pitch = { 0.92, 1.08 }, voices = 4, gap = 0.03, range = 70 },
	Harvest_Brick = { ids = { id(9118622414) }, volume = 1.6, pitch = { 0.92, 1.08 }, voices = 4, gap = 0.03, range = 70 },
	Harvest_Metal = { ids = { id(9119073323) }, volume = 1.1, pitch = { 0.92, 1.08 }, voices = 4, gap = 0.03, range = 70 },
	Break_Wood = { ids = { id(9120801590) }, volume = 0.6, pitch = { 0.95, 1.08 }, voices = 3, gap = 0.04, range = 100 },
	Break_Brick = { ids = { id(9119050283) }, volume = 1.2, pitch = { 0.95, 1.08 }, voices = 3, gap = 0.04, range = 100 },
	Break_Metal = { ids = { id(9116524438) }, volume = 0.7, pitch = { 0.95, 1.05 }, voices = 3, gap = 0.04, range = 100 },
	Build_Wood = { ids = { id(9120914570) }, volume = 1.7, pitch = { 0.78, 0.86 }, voices = 4, gap = 0.03, range = 90 },
	Build_Brick = { ids = { id(9118622414) }, volume = 1.7, pitch = { 0.76, 0.84 }, voices = 4, gap = 0.03, range = 90 },
	Build_Metal = { ids = { id(9119073323) }, volume = 1.1, pitch = { 0.76, 0.84 }, voices = 4, gap = 0.03, range = 90 },
	BuildMode = { ids = { id(9119717523) }, volume = 0.8, pitch = { 1.2, 1.2 }, voices = 1, gap = 0.1 },
	MaterialChange = { ids = { id(15930308507) }, volume = 0.35, pitch = { 0.9, 0.9 }, voices = 2, gap = 0.05 },

	-- items
	SlotChange = { ids = { id(15930308507) }, volume = 0.3, pitch = { 1.2, 1.2 }, voices = 2, gap = 0.05 },
	PickupItem = { ids = { id(15930306998) }, volume = 0.5, voices = 2, gap = 0.06 },
	PickupSupply = { ids = { id(15930266826) }, volume = 0.35, pitch = { 1.25, 1.35 }, voices = 2, gap = 0.08 },
	DropItem = { ids = { id(15675028888) }, volume = 0.5, pitch = { 0.8, 0.8 }, voices = 1, gap = 0.1 },
	ChestOpen = { ids = { id(15930298647) }, volume = 0.5, voices = 2, gap = 0.1, range = 80 },
	HealDone = { ids = { id(9119834248) }, volume = 1.4, voices = 1, gap = 0.2 },
	ShieldDone = { ids = { id(15930288995) }, volume = 0.4, voices = 1, gap = 0.2 },
	SupplyDrop = { ids = { id(16480563559) }, volume = 1, voices = 1, gap = 2 },

	-- movement
	Footstep = { ids = { id(15930308507) }, volume = 0.2, pitch = { 0.5, 0.62 }, voices = 6, gap = 0.02, range = 45 },
	Slide = { ids = { id(9120972444) }, volume = 2.2, pitch = { 0.95, 1.05 }, voices = 3, gap = 0.05, range = 60 },

	-- match
	MatchStart = { ids = { id(16480562133) }, volume = 1, voices = 1, gap = 2 },
	StormWarning = { ids = { id(16480579685) }, volume = 0.5, voices = 1, gap = 3 },
	StormHit = { ids = { id(15930295572) }, volume = 0.6, pitch = { 0.75, 0.8 }, voices = 1, gap = 0.4 },
	Thunder = { ids = { id(9126100173) }, volume = 0.7, pitch = { 0.9, 1.1 }, voices = 1, gap = 9, range = 160 }, -- bolts come every second; a rumble now and then is enough
	Defeat = { ids = { id(16480578737) }, volume = 0.6, voices = 1, gap = 2 },
}

-- Music (bus "Music"). A state plays its tracks in turn and crossfades to the next state. once = a sting that ends by itself.
AudioConfig.Music = {
	Lobby = { tracks = { id(1837768953), id(1837768352) }, volume = 0.9 },
	Match = { tracks = { id(1837768494) }, volume = 0.75 },
	Final = { tracks = { id(1837768323) }, volume = 0.9 }, -- the last players or the last storm phases
	Victory = { tracks = { id(1837769261) }, volume = 1.2, once = true },
}
AudioConfig.CrossfadeTime = 1.5
AudioConfig.FinalAlive = 3 -- Final music from this many players alive (when the match started with more)

-- Storm wind, a loop on the Sfx bus: silent farther than range studs inside the safe zone, full in the storm.
AudioConfig.Wind = { id = id(9120697823), volume = 1.2, range = 60 }

-- Footsteps: one step sound per this many studs walked; other players only within Footstep.range of the listener.
AudioConfig.StepStuds = 6.5

return AudioConfig
