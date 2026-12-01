-- Handler kit.form: walker/roll swap with an exact clearance check; velocity is preserved
-- (the owning client keeps writing its own velocity, the server only changes the collider).
local H = { id = "kit.form", actions = { Form = "activate" } }

function H.apply(api, s, form: string)
	local P = s.P
	local root = s.root
	root.Size = Vector3.one * (if form == "Roll" then P.RollDiameter else P.WalkDiameter)
	root.CustomPhysicalProperties = api.Ctx.Logic.formPhysics(form, P)
	s.form = form
	if s.model then
		s.model:SetAttribute("Form", form)
	end
end

function H.onAction(api, s, ability, action, seq, payload)
	local Ctx, Logic, Net = api.Ctx, api.Ctx.Logic, api.Ctx.Net
	local P = s.P
	local target = payload.form
	if target ~= "Roll" and target ~= "Walk" then
		return Ctx.reject(s, seq, action, "bad")
	end
	local allowed = s.hero and s.hero.locomotion and s.hero.locomotion.forms
	if allowed and not table.find(allowed, target) then
		return Ctx.reject(s, seq, action, "unavailableForm")
	end
	if target == s.form then
		return Ctx.reject(s, seq, action, "same")
	end
	if not api.Service.ready(s, ability) then
		return Ctx.reject(s, seq, action, "cooldown")
	end
	if s.slam then
		return Ctx.reject(s, seq, action, "slamming")
	end
	if not Net.vec(payload.pos, Net.WORLD_LIMIT) then
		return Ctx.reject(s, seq, action, "bad")
	end
	local rNew, rOld = Logic.formRadius(target, P), Logic.formRadius(s.form, P)
	if not api.Authority.claimOk(s, payload.pos, math.abs(rNew - rOld)) then
		return Ctx.reject(s, seq, action, "claim")
	end
	if not Logic.fits(payload.pos, rNew, api.fitProbe, api.overlapParams, P) then
		return Ctx.reject(s, seq, action, "clearance")
	end
	local from = s.form
	if target ~= "Roll" then
		Logic.fireballCancel(s, "form") -- same-step cutoff as the client: no Fireball, no post-release carry
		s.empowered = false
		if s.model then
			s.model:SetAttribute("Empowered", false)
		end
	end
	H.apply(api, s, target)
	if target ~= "Roll" and s.grapple then
		local g = api.Service.handler("kit.grapple")
		if g then
			g.release(api, s, "form")
		end
	end
	local endsAt = api.Service.startCooldown(s, ability)
	Ctx.ack(s, seq, action, { form = target, cooldownEnd = endsAt, abilityId = ability.id })
	Ctx.event("Form", { player = s.name, from = from, to = target, seq = seq })
end

return H
