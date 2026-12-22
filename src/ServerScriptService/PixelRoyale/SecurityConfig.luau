-- Server-only limits of the movement and reach checks (ARCHITECTURE section 82). Never put these in a replicated place.
-- Rule modes: "enforce" = refuse, put the character back and log; "log" = only log; "off" = not checked.
return {
	Rules = {
		Bounds = "enforce", -- position is not a number, or far outside the arena
		Speed = "enforce", -- moved farther than the distance budget allows
		Hover = "enforce", -- off the ground (or under it) for too long
		Noclip = "enforce", -- crossed a wall
		Reach = "log", -- asked for something impossibly far away (the handlers refuse it anyway)
	},
	CheckEvery = 0.1, -- seconds between two checks of a player
	HitchTime = 0.75, -- a server pause longer than this is not judged

	-- Speed. Sprint is 1.36 x walk, sprint + slide back to back averages 1.5 x, the first moment of a slide is 2.3 x.
	SpeedFactor = 1.75, -- distance budget refill, x GameConfig.WalkSpeed
	BurstStuds = 24, -- budget kept in reserve (slide start, network bursts)
	PingMax = 0.5, -- seconds of ping that may add to the reserve

	HoverHeight = 3.4, -- root centre above the floor (standing = 2)
	HoverTime = 0.6,
	SinkDepth = 1, -- root centre below the ground by this much

	BoundsMargin = 12, -- studs outside the arena square

	WallAge = 1, -- seconds (+ ping) before a new wall counts
	WallSlack = 3, -- studs added to the way a player can have walked (a slide starts faster than the average speed)

	SettleRadius = 14, -- arrived after a server move
	SettleTime = 3, -- seconds to arrive, then moved again

	ReachFactor = 2,
	ReachSlack = 10,

	LogEvery = 5, -- seconds between two log lines of one player and rule
	ScoreHalfLife = 60, -- seconds until a score has halved
	Weights = { Bounds = 5, Speed = 3, Hover = 3, Noclip = 2, Reach = 1 },

	FxRadius = 260, -- combat effects are sent to players this close (widest view: 110 x 196 studs, sounds up to 160)
}
