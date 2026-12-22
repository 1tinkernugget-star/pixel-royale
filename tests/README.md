# Test scripts

Run by hand in Studio during a playtest (Command Bar or the Studio MCP). Nothing here is part of the game and nothing here is in the place.

| File | Where | What |
|---|---|---|
| `perf.luau` | Client | `PR_FT(title, seconds)` frame times, `PR_PROFILE(title, top)` most expensive engine and script timers |
| `remote_fuzz.luau` | Client | Sends malformed requests to every client → server remote. Take `state_snapshot.luau` on the server before and after and compare |
| `state_snapshot.luau` | Server | One line per player with everything a request could change |
| `movement.luau` | Client | Cheat movements against the player's own character: teleport, speed, hover, sink, wall crossing, long reach |

Robux prompts are never sent by the fuzzer.
