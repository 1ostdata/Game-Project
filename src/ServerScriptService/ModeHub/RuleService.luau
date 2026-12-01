-- RuleService: server-owned rule hooks and modifier composition.
-- Hook points:
--   gate   (first refusal cancels): abilityEligibility, elimination
--   value  (pipeline, in order):    movementParams, cooldown, knockback, hazardEntry
--   notify (no return):             onRoundStart, onRoundEnd, onSpawn, impact
-- Ordering: priority ascending, then application order. Data effects and code hooks of one
-- modifier run together at its position. Values are clamped to the active mode's bounds by the
-- caller before the authoritative effect is committed (see clampScale / bounds).
local Ctx = require(script.Parent.Context)

local RuleService = {}
local active = {}
local counter = 0
local hookModules = {}

local DEFAULT_BOUNDS = Ctx.Config.RuleBounds

local function activeMatchFor(s)
	local m = Ctx.match
	local p = m and s and m.participants[s]
	return if p and not p.left and s.location == "match" then m else nil
end

function RuleService.init()
	for _, m in script.Parent.RuleHooks:GetChildren() do
		if m:IsA("ModuleScript") then
			hookModules[m.Name] = require(m)
		end
	end
	for _, def in Ctx.Registries.Rules:list() do
		assert(def.hooks == nil or hookModules[def.hooks], ("rule %s: missing hook module %s"):format(def.id, tostring(def.hooks)))
		if def.scope == "global" then
			RuleService.add(def.id, "global")
		end
	end
end

local function sortActive()
	table.sort(active, function(a, b)
		if a.def.priority ~= b.def.priority then
			return a.def.priority < b.def.priority
		end
		return a.order < b.order
	end)
end

function RuleService.add(id: string, scope: string, owner: any?)
	local def = Ctx.Registries.Rules:get(id)
	assert(def, "unknown rule " .. tostring(id))
	counter += 1
	local entry = { def = def, scope = scope, owner = owner, order = counter, hooks = def.hooks and hookModules[def.hooks] or nil }
	table.insert(active, entry)
	sortActive()
	if entry.hooks and entry.hooks.onApply then
		entry.hooks.onApply(entry)
	end
	if scope ~= "fighter" then
		Ctx.event("RuleAdded", { id = id, scope = scope })
	end
	return entry
end

function RuleService.removeWhere(pred: (any) -> boolean, reason: string)
	for i = #active, 1, -1 do
		local e = active[i]
		if pred(e) then
			table.remove(active, i)
			if e.hooks and e.hooks.onRemove then
				e.hooks.onRemove(e)
			end
			if e.scope ~= "fighter" then
				Ctx.event("RuleRemoved", { id = e.def.id, scope = e.scope, reason = reason })
			end
		end
	end
end

function RuleService.removeScope(scope: string, reason: string)
	RuleService.removeWhere(function(e)
		return e.scope == scope
	end, reason)
end

function RuleService.removeOwner(owner: any, reason: string)
	RuleService.removeWhere(function(e)
		return e.owner == owner
	end, reason)
end

-- Fighter-scope modifiers only see contexts that involve their owner.
local function applies(entry, ctx): boolean
	if entry.scope == "match" or entry.scope == "round" then
		return Ctx.match ~= nil and (ctx.match == Ctx.match or activeMatchFor(ctx.subject or ctx.attacker or ctx.victim) ~= nil)
	end
	if entry.scope ~= "fighter" then
		return true
	end
	local o = entry.owner
	return ctx.subject == o or ctx.attacker == o or ctx.victim == o
end

-- Built-in interpretation of data effects (keeps common modifiers legible as plain data).
local function dataValue(hook: string, effects, value)
	if hook == "movementParams" then
		if effects.unlimitedGrapple then value.unlimitedGrapple = true end
		if effects.gravityScale then
			value.gravityScale *= effects.gravityScale
		end
		if effects.jumpScale then
			value.jumpScale *= effects.jumpScale
		end
	elseif hook == "cooldown" then
		if effects.cooldownScale then
			value *= effects.cooldownScale
		end
	elseif hook == "knockback" then
		if effects.knockbackScale then
			value.scale *= effects.knockbackScale
		end
		if effects.stunOnSlamHit and value.kind == "slam" then
			value.stun = math.max(value.stun or 0, effects.stunOnSlamHit)
		end
	elseif hook == "hazardEntry" then
		if effects.hazardEffect then
			value.effect = effects.hazardEffect
		end
	end
	return value
end

function RuleService.value(hook: string, ctx, value)
	for _, e in active do
		if applies(e, ctx) then
			if e.def.effects then
				value = dataValue(hook, e.def.effects, value)
			end
			local fn = e.hooks and e.hooks[hook]
			if fn then
				local r = fn(e, ctx, value)
				if r ~= nil then
					value = r
				end
			end
			if type(value) == "table" and value.cancel then
				break
			end
		end
	end
	return value
end

function RuleService.gate(hook: string, ctx): (boolean, string?)
	for _, e in active do
		if applies(e, ctx) then
			local fn = e.hooks and e.hooks[hook]
			if fn then
				local ok, reason = fn(e, ctx)
				if ok == false then
					return false, reason or e.def.id
				end
			end
		end
	end
	return true, nil
end

function RuleService.notify(hook: string, ctx)
	for _, e in active do
		if applies(e, ctx) then
			local fn = e.hooks and e.hooks[hook]
			if fn then
				fn(e, ctx)
			end
		end
	end
end

function RuleService.bounds(subject)
	local m = activeMatchFor(subject)
	return (m and m.mode.bounds) or DEFAULT_BOUNDS
end

function RuleService.clampScale(name: string, v: number, subject): number
	local b = RuleService.bounds(subject)[name] or DEFAULT_BOUNDS[name]
	if b then
		return math.clamp(v, b[1], b[2])
	end
	return v
end

function RuleService.list()
	local out = {}
	for _, e in active do
		table.insert(out, { id = e.def.id, displayName = e.def.displayName, scope = e.scope, priority = e.def.priority, owner = e.owner and e.owner.name })
	end
	return out
end

return RuleService
