-- Validate: checks economy definitions. Registries assert these on load (a bad definition stops the server
-- in Studio instead of corrupting saves later); the tests call them directly with broken data.
-- Each check returns ok, errorMessage.
local Balance = require(script.Parent.Balance)

local V = {}
V.KINDS = table.freeze({ resource = true, pitItem = true, equipment = true })
-- effect scopes reserved for the synergy engine (D-009); shape-checked only in Milestone 3
V.EFFECT_KINDS = table.freeze({ ["local"] = true, spatial = true, global = true, vertical = true, conditional = true, transformative = true })

local RARITY = {}
for _, r in Balance.Rarities do
	RARITY[r] = true
end

local function isId(s): boolean
	return type(s) == "string" and s:match("^[%w_]+%.[%w_]+$") ~= nil
end

local function posWhole(n): boolean
	return type(n) == "number" and n >= 1 and n % 1 == 0
end

function V.currency(def): (boolean, string?)
	if type(def) ~= "table" or not isId(def.id) then
		return false, "currency: bad id"
	end
	if type(def.name) ~= "string" then
		return false, def.id .. ": missing name"
	end
	return true
end

function V.modifier(def): (boolean, string?)
	if type(def) ~= "table" or not isId(def.id) then
		return false, "modifier: bad id"
	end
	local id = def.id
	if type(def.min) ~= "number" or type(def.max) ~= "number" or def.min > def.max then
		return false, id .. ": bad range"
	end
	if type(def.step) ~= "number" or def.step <= 0 then
		return false, id .. ": bad step"
	end
	local k = (def.max - def.min) / def.step
	if math.abs(k - math.round(k)) > 1e-9 then
		return false, id .. ": range is not a multiple of step"
	end
	if type(def.weight) ~= "number" or def.weight <= 0 then
		return false, id .. ": bad weight"
	end
	if type(def.appliesTo) ~= "table" or #def.appliesTo == 0 then
		return false, id .. ": appliesTo is empty"
	end
	for _, kind in def.appliesTo do
		if not V.KINDS[kind] then
			return false, id .. ": unknown item kind " .. tostring(kind)
		end
	end
	return true
end

-- modifiers: the modifier registry, used to check each item's modifierPool
function V.item(def, modifiers): (boolean, string?)
	if type(def) ~= "table" or not isId(def.id) then
		return false, "item: bad id"
	end
	local id = def.id
	if type(def.name) ~= "string" then
		return false, id .. ": missing name"
	end
	if not V.KINDS[def.kind] then
		return false, id .. ": unknown kind " .. tostring(def.kind)
	end
	if not RARITY[def.rarity] then
		return false, id .. ": unknown rarity " .. tostring(def.rarity)
	end
	if type(def.stackable) ~= "boolean" or type(def.tradable) ~= "boolean" then
		return false, id .. ": stackable and tradable must be true or false"
	end
	if def.kind == "pitItem" then
		if def.stackable then
			return false, id .. ": Pit items must be unique instances"
		end
		local f = def.footprint
		if type(f) ~= "table" or not posWhole(f.x) or not posWhole(f.z) or not posWhole(f.h) then
			return false, id .. ": footprint needs whole x, z and h of at least 1"
		end
	end
	if def.stackable then
		if def.modifierPool and #def.modifierPool > 0 then
			return false, id .. ": stackable items cannot roll modifiers"
		end
		return true
	end
	local slots = def.modifierSlots or { min = 0, max = 0 }
	if type(slots.min) ~= "number" or type(slots.max) ~= "number" or slots.min < 0 or slots.min > slots.max
		or slots.min % 1 ~= 0 or slots.max % 1 ~= 0 then
		return false, id .. ": bad modifierSlots"
	end
	local pool = def.modifierPool or {}
	for _, modId in pool do
		local m = modifiers and modifiers:get(modId)
		if not m then
			return false, id .. ": unknown modifier " .. tostring(modId)
		end
		if not table.find(m.appliesTo, def.kind) then
			return false, id .. ": modifier " .. modId .. " does not apply to " .. def.kind
		end
	end
	if slots.max > #pool then
		return false, id .. ": modifierSlots.max is larger than the modifier pool"
	end
	if def.storage ~= nil then
		if def.kind ~= "pitItem" or type(def.storage) ~= "table" or not posWhole(def.storage.slots) then
			return false, id .. ": storage needs a Pit item with whole slots >= 1"
		end
	end
	if def.effects ~= nil then
		if type(def.effects) ~= "table" then
			return false, id .. ": effects must be a list"
		end
		for _, e in def.effects do
			if type(e) ~= "table" or not V.EFFECT_KINDS[e.kind] then
				return false, id .. ": unknown effect kind " .. tostring(type(e) == "table" and e.kind)
			end
		end
	end
	return true
end

-- R: registries with Currencies and Items (used to check every reward id)
function V.lootTable(def, R): (boolean, string?)
	if type(def) ~= "table" or not isId(def.id) then
		return false, "loot table: bad id"
	end
	local id = def.id
	if type(def.pools) ~= "table" or #def.pools == 0 then
		return false, id .. ": needs at least one pool"
	end
	for i, pool in def.pools do
		local where = id .. " pool " .. i .. ": "
		if type(pool) ~= "table" or not posWhole(pool.rolls) then
			return false, where .. "rolls must be a whole number of at least 1"
		end
		if type(pool.entries) ~= "table" or #pool.entries == 0 then
			return false, where .. "needs entries"
		end
		for j, e in pool.entries do
			local w = where .. "entry " .. j .. ": "
			if type(e) ~= "table" or type(e.weight) ~= "number" or not (e.weight > 0) or e.weight == math.huge then
				return false, w .. "weight must be a positive number"
			end
			local kinds = (if e.currency ~= nil then 1 else 0) + (if e.stack ~= nil then 1 else 0)
				+ (if e.item ~= nil then 1 else 0) + (if e.nothing then 1 else 0)
			if kinds ~= 1 then
				return false, w .. "needs exactly one of currency, stack, item or nothing"
			end
			if e.currency ~= nil or e.stack ~= nil then
				if not posWhole(e.min) or not posWhole(e.max) or e.min > e.max then
					return false, w .. "min and max must be whole numbers with 1 <= min <= max"
				end
			end
			if e.currency ~= nil and not R.Currencies:get(e.currency) then
				return false, w .. "unknown currency " .. tostring(e.currency)
			end
			if e.stack ~= nil then
				local d = R.Items:get(e.stack)
				if not d or not d.stackable then
					return false, w .. "stack needs a stackable item: " .. tostring(e.stack)
				end
			end
			if e.item ~= nil then
				local d = R.Items:get(e.item)
				if not d or d.stackable then
					return false, w .. "item needs a unique (non-stackable) item: " .. tostring(e.item)
				end
			end
		end
	end
	return true
end

V.GATES = table.freeze({ touch = true, speed = true, slam = true })
V.MAX_RESPAWN = 600 -- seconds; spot timers are not saved, so long timers could be skipped by rejoining

-- R: registries with LootTables
function V.nodeType(def, R): (boolean, string?)
	if type(def) ~= "table" or not isId(def.id) then
		return false, "node type: bad id"
	end
	local id = def.id
	if type(def.name) ~= "string" then
		return false, id .. ": missing name"
	end
	if not V.GATES[def.gate] then
		return false, id .. ": unknown gate " .. tostring(def.gate)
	end
	if type(def.tier) ~= "number" or def.tier < 0 or def.tier % 1 ~= 0 then
		return false, id .. ": tier must be a whole number >= 0"
	end
	if type(def.radius) ~= "number" or not (def.radius > 0 and def.radius <= 20) then
		return false, id .. ": radius must be in (0, 20]"
	end
	if type(def.respawn) ~= "number" or not (def.respawn >= 1 and def.respawn <= V.MAX_RESPAWN) then
		return false, id .. ": respawn must be 1.." .. V.MAX_RESPAWN .. " seconds"
	end
	if type(def.loot) ~= "string" or not R.LootTables:get(def.loot) then
		return false, id .. ": unknown loot table " .. tostring(def.loot)
	end
	if def.gate == "speed" and not ((type(def.minSpeed) == "number" and def.minSpeed > 0) or type(def.minSpeedParam) == "string") then
		return false, id .. ": speed gate needs minSpeed or minSpeedParam"
	end
	return true
end

return V
