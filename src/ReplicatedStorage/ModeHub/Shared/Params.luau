-- Params: builds a fighter's effective movement table (studs) from MovementConfig, the hero's
-- movement overrides (SI units), and rule scales. Pure and deterministic: the server and the
-- owning client build identical tables from the same inputs.
local Units = require(script.Parent.Units)
local Config = require(script.Parent.MovementConfig)

local Params = {}
local CONVERT = { dist = true, speed = true, accel = true }

Params.DefaultScales = table.freeze({ gravityScale = 1, jumpScale = 1, cooldownScale = 1 })

function Params.build(heroOverridesSI: { [string]: number }?, scales: { [string]: any }?)
	local P = table.clone(Config.S)
	if heroOverridesSI then
		for key, value in heroOverridesSI do
			local kind = Config.Kind[key]
			assert(kind, "unknown movement override " .. tostring(key))
			P[key] = if CONVERT[kind] then Units.toStuds(value) else value
		end
	end
	local sc = scales or Params.DefaultScales
	P.FighterGravity *= sc.gravityScale or 1
	P.JumpSpeed *= sc.jumpScale or 1
	P.CooldownScale = sc.cooldownScale or 1
	if sc.unlimitedGrapple then P.GrappleMaxTime = math.huge end
	return table.freeze(P)
end

return Params
