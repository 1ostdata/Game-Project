-- Handler kit.grapple: server-validated anchor (range, line of sight, claimed origin vs history).
-- The owning client models rope tension; the server owns the accepted anchor and the cooldown.
local H = { id = "kit.grapple", actions = { GrappleFire = "activate", GrappleRelease = "release" } }

function H.reset(_api, s)
	s.grapple = nil
end

function H.release(api, s, reason: string)
	if not s.grapple then
		return
	end
	local Ctx = api.Ctx
	local g = s.grapple
	s.grapple = nil
	-- an already-lit, attached tether keeps Fireball for PostReleaseFireball (same rule as the client)
	if s.empowered and api.Ctx.now() >= (g.attachAt or 0) then
		api.Ctx.Logic.fireballRelease(s, os.clock(), s.P)
	end
	local ability = s.kit.byHandler["kit.grapple"]
	local endsAt = api.Service.startCooldown(s, ability)
	if s.model then
		s.model:SetAttribute("Grappling", false)
	end
	Ctx.send(s, "GrappleReleased", { gen = s.gen, reason = reason, cooldownEnd = endsAt, abilityId = ability.id })
	local v = if s.root then s.root.AssemblyLinearVelocity else Vector3.zero
	Ctx.event("GrappleRelease", { player = s.name, reason = reason, speed_ms = Ctx.Units.toMeters(v.Magnitude) })
end

function H.onAction(api, s, ability, action, seq, payload)
	local Ctx, Net, Units = api.Ctx, api.Ctx.Net, api.Ctx.Units
	if action == "GrappleRelease" then
		return H.release(api, s, "input")
	end
	local P = s.P
	if s.form ~= "Roll" then
		return Ctx.reject(s, seq, action, "form")
	end
	if s.slam then
		return Ctx.reject(s, seq, action, "slamming")
	end
	if s.grapple then
		return Ctx.reject(s, seq, action, "active")
	end
	if not api.Service.ready(s, ability) then
		return Ctx.reject(s, seq, action, "cooldown")
	end
	local origin, anchor = payload.origin, payload.anchor
	if not (Net.vec(origin, Net.WORLD_LIMIT) and Net.vec(anchor, Net.WORLD_LIMIT)) then
		return Ctx.reject(s, seq, action, "bad")
	end
	if not api.Authority.claimOk(s, origin) then
		return Ctx.reject(s, seq, action, "claim")
	end
	local delta = anchor - origin
	local dist = delta.Magnitude
	-- the claimed origin is already validated against history, so the range check is exact (client and
	-- server agree at the 35 m boundary); GrappleRangeSlack only extends the confirming ray below
	if dist > P.GrappleRange + 1e-3 then
		return Ctx.reject(s, seq, action, "range", { dist_m = Units.toMeters(dist) })
	end
	if dist < P.GrappleAttachMin then
		return Ctx.reject(s, seq, action, "tooClose")
	end
	local hit = workspace:Raycast(origin, delta.Unit * (dist + P.GrappleRangeSlack), api.rayParams)
	if not hit or (hit.Position - anchor).Magnitude > P.GrappleSurfaceSlack then
		return Ctx.reject(s, seq, action, "los")
	end
	local accepted = hit.Position
	local okSurface, surface = Ctx.Logic.classifyGrappleSurface(hit.Position, hit.Normal, hit.Instance, delta, api.rayParams, P)
	if not okSurface then
		return Ctx.reject(s, seq, action, "surface", { kind = surface })
	end
	local len = (accepted - origin).Magnitude
	local floor = Ctx.Logic.castFloor(len, Ctx.Logic.formRadius(s.form, P), P)
	local attachAt = Ctx.now() + len / P.GrappleClawSpeed
	s.grapple = { anchor = accepted, len = len, floor = floor, t0 = Ctx.now(), attachAt = attachAt, deadline = attachAt + P.GrappleMaxTime, seq = seq, surface = surface }
	if s.model then
		s.model:SetAttribute("GrappleAnchor", accepted)
		s.model:SetAttribute("Grappling", true)
	end
	Ctx.ack(s, seq, action, { anchor = accepted, len = len, floor = floor, abilityId = ability.id })
	Ctx.event("GrappleAccept", { player = s.name, seq = seq, anchor = accepted, surface = surface, len_m = Units.toMeters(len), clientDelta_m = Units.toMeters((accepted - anchor).Magnitude) })
end

function H.step(api, s, _ability, _now)
	if s.grapple and api.Effects.active(s, "stun") then
		H.release(api, s, "stunned")
	elseif s.grapple and api.Ctx.now() >= s.grapple.deadline + 0.1 then -- client releases at its deadline; server backstop
		H.release(api, s, "timeout")
	end
end

function H.onDespawn(api, s, _ability, reason: string)
	H.release(api, s, reason)
end

return H
