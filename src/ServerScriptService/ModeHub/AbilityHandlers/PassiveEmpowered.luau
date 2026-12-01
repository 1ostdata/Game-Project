-- Handler passive.empowered: speed-triggered empowered roll with hysteresis, evaluated only from
-- accepted motion. Fighters without this passive can never boop.
local H = { id = "passive.empowered" }

function H.reset(_api, s)
	s.fireballDirection, s.fireballUntil = nil, nil
	s.empowered = false
	s.airLatch = nil
end

function H.step(api, s, _ability, _now)
	local Logic, Units = api.Ctx.Logic, api.Ctx.Units
	local vRef = if s.lastGood then s.lastGood.vel else Vector3.zero
	local h = Logic.horizontal(vRef).Magnitude
	local enabled = os.clock() >= (s.knockUntil or 0) and not api.Effects.active(s, "freeze") and not api.Effects.active(s, "stun")
	if not enabled then s.fireballDirection, s.fireballUntil = nil, nil end
	local e, why = false, if enabled then "noHistory" else "disabled"
	-- compare against the value BEFORE evaluation: wallFireball clears state.empowered itself when the
	-- post-release window expires, which would otherwise hide that transition from the attribute/event
	local was = s.empowered
	-- airborne re-ignition latch (same rules as the client): supported landing from accepted motion, attachment
	-- identity = the server-accepted grapple's seq once its claw has attached
	local supported = false
	if s.lastGood ~= nil then
		local P = s.P
		local gp = Logic.groundProbe(s.lastGood.pos, Logic.formRadius(s.form, P), api.rayParams, P.GroundProbeExtra)
		supported = gp ~= nil and gp.gap <= P.GroundProbeExtra and gp.normal.Y >= math.cos(math.rad(P.MaxWalkSlopeDeg))
	end
	local g = s.grapple
	local attachId = if g and api.Ctx.now() >= (g.attachAt or 0) then g.seq else nil
	local latchedBefore = s.airLatch ~= nil
	Logic.fireballAirLatchUpdate(s, supported, attachId, s.P)
	if enabled and s.lastGood ~= nil then
		e, why = Logic.wallFireball(s, vRef, s.lastGood.pos, s.form, s.P, api.rayParams, os.clock())
	end
	Logic.fireballAirLatchNote(s, was, e, supported, attachId, g and g.attachAt, api.Ctx.now(), s.P)
	if (s.airLatch ~= nil) ~= latchedBefore then
		if s.model then
			s.model:SetAttribute("FireballAirLatch", s.airLatch ~= nil)
		end
		api.Ctx.event("AirLatch", { player = s.name, on = s.airLatch ~= nil, attachId = attachId, h_ms = Units.toMeters(h) })
	end
	if e ~= was then
		-- one stored transition + reason; combat eligibility and the replicated aura read s.empowered
		s.empowered = e
		s.fireballReason = why
		if s.model then
			s.model:SetAttribute("Empowered", e)
			s.model:SetAttribute("FireballReason", why)
		end
		api.Ctx.event("Empowered", { player = s.name, on = e, reason = why, h_ms = Units.toMeters(h) })
	end
end

function H.onDespawn(_api, s)
	s.empowered = false
end

return H
