-- Storm (shrinking circle) tuning.
-- wait = seconds before the circle starts closing, shrink = seconds it takes to close.
-- Rule of thumb: the storm edge must never outrun a walking player (WalkSpeed 16). On the default map (radius 480)
-- the edge moves (old radius - new radius) / shrink studs per second, and up to twice that on the far side because
-- the new circle's centre can shift. Shown per phase below as "avg / worst".
return {
	-- live servers: about 7.5 minutes in total
	Phases = {
		{ wait = 75, shrink = 60, radiusFraction = 0.6, dps = 1 }, -- 3.2 / 6.4 studs/s
		{ wait = 60, shrink = 50, radiusFraction = 0.35, dps = 2 }, -- 2.4 / 4.8
		{ wait = 45, shrink = 40, radiusFraction = 0.18, dps = 3 }, -- 2.0 / 4.1
		{ wait = 35, shrink = 35, radiusFraction = 0.07, dps = 5 }, -- 1.5 / 3.0
		{ wait = 25, shrink = 30, radiusFraction = 0, dps = 8 }, -- 1.1 / 2.3
	},
	-- Studio playtests (MatchConfig.FastTimersInStudio): quicker, about 2.5 minutes, but still slower than walking
	StudioPhases = {
		{ wait = 20, shrink = 30, radiusFraction = 0.6, dps = 1 }, -- 6.4 / 12.8 studs/s
		{ wait = 15, shrink = 22, radiusFraction = 0.35, dps = 2 }, -- 5.5 / 10.9
		{ wait = 12, shrink = 16, radiusFraction = 0.18, dps = 4 }, -- 5.1 / 10.3
		{ wait = 10, shrink = 12, radiusFraction = 0.07, dps = 6 }, -- 4.4 / 8.8
		{ wait = 8, shrink = 10, radiusFraction = 0, dps = 10 }, -- 3.4 / 6.8
	},
	TickSeconds = 0.5,
	WallSegments = 40, -- wall pieces drawn along the stretch of ring the camera can see (StormController)
	WallHeight = 18, -- studs, tallest flame tip; the bands below scale with it
	Color = Color3.fromRGB(170, 60, 220), -- base storm colour: the wall's bright, glow and deep tones derive from it
}
