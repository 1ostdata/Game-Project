-- Core rule: frozen or stunned fighters cannot activate abilities.
local Effects = require(script.Parent.Parent.Effects)

return {
	abilityEligibility = function(_entry, ctx)
		local s = ctx.subject
		if s and os.clock() < (s.knockUntil or 0) then
			return false, "knocked"
		end
		if s and Effects.active(s, "freeze") then
			return false, "frozen"
		end
		if s and Effects.active(s, "stun") then
			return false, "stunned"
		end
		return true
	end,
}
