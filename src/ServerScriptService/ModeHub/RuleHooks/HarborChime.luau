-- Bellwether ultimate effect "Harbor Chime": while active, outgoing Peals hit harder and each
-- landed Peal refunds part of Mooring Line's cooldown.
local Ctx = require(script.Parent.Parent.Context)
local Effects = require(script.Parent.Parent.Effects)

local function params()
	return Ctx.Registries.Abilities:get("bellwether.harborChime").params
end

return {
	knockback = function(entry, _ctx, info)
		if info.kind == "boop" and info.attacker == entry.owner and Effects.active(entry.owner, "chime") then
			info.scale *= params().knockbackScale
			info.notes = (info.notes or "") .. "chime "
		end
		return info
	end,
	impact = function(entry, ctx)
		local info = ctx.info
		if info and info.kind == "boop" and info.attacker == entry.owner and Effects.active(entry.owner, "chime") then
			Ctx.hooks.refundCooldown(entry.owner, "kit.mooringLine", params().grappleRefund)
		end
	end,
}
