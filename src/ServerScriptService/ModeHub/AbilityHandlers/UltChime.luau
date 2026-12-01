-- Handler ult.chime: spends full ultimate charge to start a timed per-fighter effect. The effect's
-- gameplay (stronger Peals, cooldown refunds) lives in the HarborChime rule hooks.
local H = { id = "ult.chime", actions = { Ability = "activate" } }

function H.onAction(api, s, ability, action, seq, _payload)
	local Ctx = api.Ctx
	local cfg = s.hero.ultimate
	if not cfg then
		return Ctx.reject(s, seq, action, "noUltimate")
	end
	if s.ultCharge < cfg.chargeMax then
		return Ctx.reject(s, seq, action, "charging", { charge = math.floor(s.ultCharge) })
	end
	s.ultCharge = 0
	if s.model then
		s.model:SetAttribute("UltCharge", 0)
	end
	api.Effects.apply(s, "chime", ability.params.duration)
	Ctx.ack(s, seq, action, { abilityId = ability.id, untilT = Ctx.now() + ability.params.duration })
	Ctx.event("Ultimate", { player = s.name, ability = ability.id })
end

return H
