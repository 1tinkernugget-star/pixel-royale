-- AudioCue (client, ARCHITECTURE section 75): play a sound from anywhere without knowing AudioController.
--   AudioCue.Play("UiClick")                                   no position: same loudness everywhere
--   AudioCue.Play("Break_Wood", worldPosition)                 fades with the distance, heard from its side of the screen
--   AudioCue.Play("HitPlayer", nil, { volume = 0.5, pitch = 1.2 })   multipliers on the values in Config.AudioConfig.Cues
-- Never yields and never errors: a call before AudioController runs, or with an unknown name, does nothing.
local AudioCue = {}

local handler: ((string, Vector3?, any?) -> ())? = nil

-- AudioController only.
function AudioCue.SetHandler(fn: ((string, Vector3?, any?) -> ())?)
	handler = fn
end

function AudioCue.Play(name: string, position: Vector3?, opts: { volume: number?, pitch: number? }?)
	local fn = handler
	if fn then
		pcall(fn, name, position, opts)
	end
end

return AudioCue
