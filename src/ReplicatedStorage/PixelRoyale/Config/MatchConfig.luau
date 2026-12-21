-- Match flow tuning. Studio overrides apply when FastTimersInStudio is true.
return {
	MinPlayers = 1,
	MaxPlayers = 24,
	CountdownSeconds = 15,
	EndingSeconds = 10,
	DefaultMode = "Solo",
	TeamSizes = { Solo = 1, Duo = 2, Squad = 4 },
	FastTimersInStudio = true,
	Studio = { CountdownSeconds = 5, EndingSeconds = 6 },
}
