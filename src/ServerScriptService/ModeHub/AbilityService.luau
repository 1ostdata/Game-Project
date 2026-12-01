-- AbilityService: resolves a fighter's kit from its hero definition, owns runtime cooldowns,
-- charges and ultimate charge per fighter, runs the abilityEligibility rule gate, and dispatches to
-- registered handlers by ID. Adding an ability = a definition + (if new behaviour) a handler module
-- in AbilityHandlers. The match and combat loops are never edited for it.
local Ctx = require(script.Parent.Context)
local Authority = require(script.Parent.Authority)
local Effects = require(script.Parent.Effects)
local RuleService = require(script.Parent.RuleService)
local Factory = require(script.Parent.FighterFactory)

local AbilityService = {}
local handlers = {}
local actionRoutes = {}
local api = {}

function AbilityService.init()
	api.Ctx = Ctx
	api.Authority = Authority
	api.Effects = Effects
	api.RuleService = RuleService
	api.Factory = Factory
	api.Service = AbilityService
	api.rayParams = Ctx.CG.worldRayParams()
	api.overlapParams = Ctx.CG.worldOverlapParams()
	local probe = Instance.new("Part")
	probe.Name = "ServerFitProbe"
	probe.Shape = Enum.PartType.Ball
	probe.Anchored = true
	probe.CanCollide = false
	probe.CanQuery = false
	probe.CanTouch = false
	probe.Transparency = 1
	probe.CollisionGroup = Ctx.CG.Sensor
	probe.Parent = Ctx.runtime
	api.fitProbe = probe
	for _, m in script.Parent.AbilityHandlers:GetChildren() do
		if m:IsA("ModuleScript") then
			local h = require(m)
			assert(type(h.id) == "string", "ability handler without id: " .. m.Name)
			assert(handlers[h.id] == nil, "duplicate ability handler " .. h.id)
			handlers[h.id] = h
			for action in h.actions or {} do
				if action ~= "Ability" then
					assert(actionRoutes[action] == nil, "action routed twice: " .. action)
					actionRoutes[action] = h
				end
			end
		end
	end
	for _, ability in Ctx.Registries.Abilities:list() do
		assert(handlers[ability.handler], ("ability %s references missing handler %s"):format(ability.id, ability.handler))
	end
	Ctx.hooks.refundCooldown = AbilityService.refund
	Ctx.hooks.creditUlt = AbilityService.creditUlt
end

function AbilityService.handler(id: string)
	return handlers[id]
end

function AbilityService.setupFighter(s, hero)
	s.hero = hero
	s.kit = { slots = {}, byHandler = {}, list = {} }
	for slot, abilityId in hero.slots do
		local a = Ctx.Registries.Abilities:get(abilityId)
		s.kit.slots[slot] = a
		s.kit.byHandler[a.handler] = a
		table.insert(s.kit.list, a)
	end
	for _, abilityId in hero.passives do
		local a = Ctx.Registries.Abilities:get(abilityId)
		s.kit.byHandler[a.handler] = s.kit.byHandler[a.handler] or a
		table.insert(s.kit.list, a)
	end
	s.cooldowns = {}
	s.charges = {}
	s.abilityState = {}
	s.ultCharge = 0
	s.lastUltT = nil
	for _, a in s.kit.list do
		local h = handlers[a.handler]
		if h.reset then
			h.reset(api, s, a)
		end
	end
end

function AbilityService.cooldownFor(s, ability): number
	if ability.cooldown <= 0 then
		return 0
	end
	local v = RuleService.value("cooldown", { subject = s, ability = ability }, ability.cooldown)
	return ability.cooldown * RuleService.clampScale("cooldownScale", v / ability.cooldown, s)
end

function AbilityService.ready(s, ability): boolean
	return Ctx.now() >= (s.cooldowns[ability.id] or 0)
end

function AbilityService.startCooldown(s, ability): number
	local endsAt = Ctx.now() + AbilityService.cooldownFor(s, ability)
	s.cooldowns[ability.id] = endsAt
	return endsAt
end

function AbilityService.refund(s, abilityId: string, seconds: number)
	local cur = s.cooldowns and s.cooldowns[abilityId]
	if not cur then
		return
	end
	local endsAt = math.max(Ctx.now(), cur - seconds)
	s.cooldowns[abilityId] = endsAt
	Ctx.send(s, "Cooldown", { gen = s.gen, abilityId = abilityId, endsAt = endsAt })
	Ctx.event("CooldownRefund", { player = s.name, ability = abilityId, seconds = seconds })
end

function AbilityService.creditUlt(s, reason: string, count: number?)
	local cfg = s and s.hero and s.hero.ultimate
	if not cfg then
		return
	end
	local per = if reason == "boop" then cfg.perBoop elseif reason == "slamHit" then cfg.perSlamHit else 0
	s.ultCharge = math.min(cfg.chargeMax, s.ultCharge + per * (count or 1))
	if s.model then
		s.model:SetAttribute("UltCharge", math.floor(s.ultCharge))
	end
end

function AbilityService.onAction(s, action: string, seq: number, payload)
	if not s.kit then
		return Ctx.reject(s, seq, action, "noKit")
	end
	local h, ability
	if action == "Ability" then
		local slot = payload.slot
		ability = if type(slot) == "string" then s.kit.slots[slot] else nil
		if not ability then
			return Ctx.reject(s, seq, action, "emptySlot")
		end
		h = handlers[ability.handler]
		if not (h.actions and h.actions.Ability) then
			return Ctx.reject(s, seq, action, "notGeneric")
		end
	else
		h = actionRoutes[action]
		if not h then
			return Ctx.reject(s, seq, action, "unknown")
		end
		ability = s.kit.byHandler[h.id]
		if not ability then
			return Ctx.reject(s, seq, action, "notInKit")
		end
	end
	if h.actions[action] == "activate" then
		local ok, reason = RuleService.gate("abilityEligibility", { subject = s, ability = ability, action = action })
		if not ok then
			return Ctx.reject(s, seq, action, reason or "ineligible")
		end
	end
	h.onAction(api, s, ability, action, seq, payload)
end

function AbilityService.step(s, now: number)
	if not s.kit then
		return
	end
	for _, a in s.kit.list do
		local h = handlers[a.handler]
		if h.step then
			h.step(api, s, a, now)
		end
	end
	local cfg = s.hero and s.hero.ultimate
	if cfg and cfg.perSecond > 0 then
		local dt = now - (s.lastUltT or now)
		s.lastUltT = now
		local before = math.floor(s.ultCharge)
		s.ultCharge = math.min(cfg.chargeMax, s.ultCharge + cfg.perSecond * dt)
		if math.floor(s.ultCharge) ~= before and s.model then
			s.model:SetAttribute("UltCharge", math.floor(s.ultCharge))
		end
	end
end

function AbilityService.despawn(s, reason: string)
	if not s.kit then
		return
	end
	for _, a in s.kit.list do
		local h = handlers[a.handler]
		if h.onDespawn then
			h.onDespawn(api, s, a, reason)
		end
	end
end

function AbilityService.cooldownSnapshot(s)
	return table.clone(s.cooldowns or {})
end

return AbilityService
