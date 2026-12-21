-- Arena and lobby layout. Seed nil means a random map every server.
return {
	ArenaCenter = Vector3.new(0, 0, 0),
	ArenaSize = 640,
	GroundY = 0,
	TileSize = 8,
	LobbyCenter = Vector3.new(0, 0, -520),
	LobbySize = 96,
	MinSpawnSeparation = 40,
	PropCounts = { Tree = 140, PineTree = 60, Rock = 90, MetalScrap = 50, Bush = 110, Crate = 40, Chest = 30 },
	Seed = nil,
}
