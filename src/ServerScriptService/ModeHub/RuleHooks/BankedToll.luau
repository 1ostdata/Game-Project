-- Bellwether passive "Banked Toll": Toll Drop impacts gain upward launch from the rolling speed
-- the fighter carried into the drop (speed the slam itself spends).
local Ctx = require(script.Parent.Parent.Context)

return {
	knockback = function(entry, _ctx, info)
		if info.kind == "slam" and info.attacker == entry.owner and info.bank then
			local params = Ctx.Registries.Abilities:get("bellwether.bankedToll").params
			local bankedM = math.max(0, Ctx.Units.toMeters(info.bank) - Ctx.M.RollCap)
			if bankedM > 0 then
				local extra = params.perMs * bankedM
				info.dv += Vector3.yAxis * Ctx.Units.toStuds(extra)
				info.notes = (info.notes or "") .. string.format("bankedToll+%.2f ", extra)
			end
		end
		return info
	end,
}
