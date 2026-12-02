-- Validate: checks economy definitions. Registries assert these on load (a bad definition stops the server
-- in Studio instead of corrupting saves later); the tests call them directly with broken data.
-- Each check returns ok, errorMessage.
local Balance = require(script.Parent.Balance)

local V = {}
V.KINDS = table.freeze({ resource = true, pitItem = true, equipment = true })
-- Pit effects (Milestone 4): kinds and amplifier targets the engine understands
V.EFFECT_KINDS = table.freeze({ produce = true, amplify = true })
V.AMPLIFY_TARGETS = table.freeze({ self = true, adjacent = true, above = true, below = true, radius = true, global = true })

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
		if def.kind ~= "pitItem" or type(def.effects) ~= "table" or #def.effects ~= (function()
			local n = 0
			for _ in def.effects do
				n += 1
			end
			return n
		end)() then
			return false, id .. ": effects must be a list on a Pit item"
		end
		for _, e in def.effects do
			if type(e) ~= "table" or not V.EFFECT_KINDS[e.kind] then
				return false, id .. ": unknown effect kind " .. tostring(type(e) == "table" and e.kind)
			end
		end
	end
	-- Curiosity Catalogue fields (Milestone 5, slice 2)
	if def.devOnly ~= nil and type(def.devOnly) ~= "boolean" then
		return false, id .. ": devOnly must be true or false"
	end
	if def.catalogue ~= nil then
		local c = def.catalogue
		if type(c) ~= "table" then
			return false, id .. ": catalogue must be a table"
		end
		for _, k in { "hint", "possibility" } do
			if c[k] ~= nil and (type(c[k]) ~= "string" or #c[k] == 0 or #c[k] > 200) then
				return false, id .. ": catalogue." .. k .. " must be 1-200 characters"
			end
		end
	end
	return true
end

local function finite(n): boolean
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function knownTags(tags): (boolean, string?)
	if tags == nil then
		return true
	end
	if type(tags) ~= "table" or #tags == 0 then
		return false, "tags must be a non-empty list"
	end
	for _, t in tags do
		if not table.find(Balance.Effects.Tags, t) then
			return false, "unknown tag " .. tostring(t)
		end
	end
	return true
end

-- Semantic check of an item's effects (needs the full registries: produced stats must be real rewards).
function V.effects(def, R): (boolean, string?)
	if def.effects == nil then
		return true
	end
	local id = def.id
	for i, e in def.effects do
		local where = id .. " effect " .. i .. ": "
		if e.kind == "produce" then
			local reward = type(e.stat) == "string" and e.stat:match("^yield%.(.+)$")
			local item = reward and R.Items:get(reward)
			if not reward or not (R.Currencies:get(reward) or (item and item.stackable)) then
				return false, where .. "stat must be yield.<currency or stackable resource>"
			end
			if not finite(e.base) or e.base <= 0 or e.base > 100 then
				return false, where .. "base must be in (0, 100] pp"
			end
		elseif e.kind == "amplify" then
			if not V.AMPLIFY_TARGETS[e.target] then
				return false, where .. "unknown target " .. tostring(e.target)
			end
			if not finite(e.percent) or e.percent <= 0 or e.percent > 200 then
				return false, where .. "percent must be in (0, 200]"
			end
			if e.target == "radius" then
				if not posWhole(e.radius) or e.radius > Balance.Effects.MaxRadius then
					return false, where .. "radius must be a whole number 1.." .. Balance.Effects.MaxRadius
				end
			end
			local ok, err = knownTags(e.tags)
			if not ok then
				return false, where .. err
			end
			if e.condition ~= nil then
				local c = e.condition
				if type(c) ~= "table" or not posWhole(c.minNeighbors) or c.minNeighbors > 12 then
					return false, where .. "condition needs minNeighbors 1..12"
				end
				local okT, errT = knownTags(c.tags)
				if not okT then
					return false, where .. "condition " .. errT
				end
			end
		else
			return false, where .. "unknown kind"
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

-- Guides and commissions (Milestone 5) ------------------------------------------------------------------------
V.VERIFY_KINDS = table.freeze({ gathered = true, installed = true, effectLink = true })

local function shortText(s, max): boolean
	return type(s) == "string" and #s > 0 and #s <= max
end

function V.npc(def): (boolean, string?)
	if type(def) ~= "table" or not isId(def.id) then
		return false, "npc: bad id"
	end
	if not shortText(def.name, 40) then
		return false, def.id .. ": missing name"
	end
	if type(def.talkRadius) ~= "number" or not (def.talkRadius > 0 and def.talkRadius <= 40) then
		return false, def.id .. ": talkRadius must be in (0, 40]"
	end
	if def.shop ~= nil and not isId(def.shop) then
		return false, def.id .. ": bad shop id"
	end
	return true
end

-- A fixed modifier list for an offer: allowed by the item's slots and pool, each value in range and on step.
function V.fixedMods(def, mods, modifiers): (boolean, string?)
	if type(mods) ~= "table" then
		return false, "mods must be a list"
	end
	local slots = def.modifierSlots or { min = 0, max = 0 }
	if #mods < slots.min or #mods > slots.max then
		return false, "needs " .. slots.min .. "-" .. slots.max .. " modifiers"
	end
	local seen = {}
	for _, m in mods do
		local md = type(m) == "table" and modifiers:get(m.id)
		if not md or not table.find(def.modifierPool or {}, m.id) or seen[m.id] then
			return false, "modifier not allowed: " .. tostring(type(m) == "table" and m.id)
		end
		seen[m.id] = true
		local k = type(m.value) == "number" and (m.value - md.min) / md.step
		if not k or m.value < md.min or m.value > md.max or math.abs(k - math.round(k)) > 1e-9 then
			return false, "modifier value out of range: " .. m.id
		end
	end
	return true
end

-- R: registries with Items, Currencies, Modifiers and Npcs
function V.shop(def, R): (boolean, string?)
	if type(def) ~= "table" or not isId(def.id) then
		return false, "shop: bad id"
	end
	local id = def.id
	if not shortText(def.name, 60) then
		return false, id .. ": missing name"
	end
	local keeper = R.Npcs:get(def.keeper)
	if not keeper or keeper.shop ~= id then
		return false, id .. ": keeper must be a guide whose shop is " .. id
	end
	if type(def.offers) ~= "table" or #def.offers == 0 or #def.offers > 40 then
		return false, id .. ": needs 1-40 offers"
	end
	local seen = {}
	for i, o in def.offers do
		local where = id .. " offer " .. i .. ": "
		if type(o) ~= "table" or type(o.id) ~= "string" or not o.id:match("^[%w_]+$") or #o.id > 24 or seen[o.id] then
			return false, where .. "missing or repeated offer id"
		end
		seen[o.id] = true
		local item = R.Items:get(o.item)
		if not item or item.stackable then
			return false, where .. "must sell a unique item"
		end
		if item.devOnly then
			return false, where .. "cannot sell a dev-only item"
		end
		local okMods, err = V.fixedMods(item, o.mods, R.Modifiers)
		if not okMods then
			return false, where .. err
		end
		if type(o.price) ~= "table" or next(o.price) == nil then
			return false, where .. "needs a price"
		end
		for cid, n in o.price do
			local res = R.Items:get(cid)
			if not (R.Currencies:get(cid) or (res and res.stackable)) or not posWhole(n) then
				return false, where .. "bad price entry " .. tostring(cid)
			end
		end
		if not shortText(o.why, 200) then
			return false, where .. "needs a 'why' line"
		end
	end
	return true
end

local function pitItem(R, id): boolean
	local d = type(id) == "string" and R.Items:get(id)
	return d ~= nil and d ~= false and d.kind == "pitItem"
end

-- R: registries with Items, Currencies and Npcs
function V.commission(def, R): (boolean, string?)
	if type(def) ~= "table" or not isId(def.id) then
		return false, "commission: bad id"
	end
	local id = def.id
	if not shortText(def.name, 60) then
		return false, id .. ": missing name"
	end
	if def.giver ~= nil and not R.Npcs:get(def.giver) then
		return false, id .. ": unknown giver " .. tostring(def.giver)
	end
	if type(def.steps) ~= "table" or #def.steps == 0 or #def.steps > 12 then
		return false, id .. ": needs 1-12 steps"
	end
	for _, line in def.ideas or {} do
		if not shortText(line, 160) then
			return false, id .. ": each idea must be 1-160 characters"
		end
	end
	local seen = {}
	for i, s in def.steps do
		local where = id .. " step " .. i .. ": "
		if type(s) ~= "table" or type(s.id) ~= "string" or not s.id:match("^[%w_]+$") or seen[s.id] then
			return false, where .. "missing or repeated step id"
		end
		seen[s.id] = true
		if #(id .. "." .. s.id) > 50 then
			return false, where .. "id too long"
		end
		if not shortText(s.title, 60) or not shortText(s.hint, 300) then
			return false, where .. "needs a title and a hint"
		end
		local v = s.verify
		if type(v) ~= "table" or not V.VERIFY_KINDS[v.kind] then
			return false, where .. "unknown verify kind " .. tostring(v and v.kind)
		end
		if v.kind == "gathered" then
			local known = type(v.item) == "string" and (R.Items:get(v.item) or R.Currencies:get(v.item))
			if not known then
				return false, where .. "unknown gathered item " .. tostring(v.item)
			end
			if v.source ~= "base" and v.source ~= "pit" then
				return false, where .. "source must be base or pit"
			end
			if not posWhole(v.count) then
				return false, where .. "count must be a whole number >= 1"
			end
		elseif v.kind == "installed" then
			if not pitItem(R, v.item) or not posWhole(v.count) then
				return false, where .. "installed needs a Pit item and a count"
			end
		elseif v.kind == "effectLink" then
			if not pitItem(R, v.source) or not pitItem(R, v.target) then
				return false, where .. "effectLink needs two Pit items"
			end
		end
		local rw = s.rewards or {}
		if type(rw) ~= "table" then
			return false, where .. "bad rewards"
		end
		for _, itemId in rw.items or {} do
			local d = R.Items:get(itemId)
			if not d or d.stackable then
				return false, where .. "reward item must be a unique item: " .. tostring(itemId)
			end
		end
		for cid, n in rw.currencies or {} do
			if not R.Currencies:get(cid) or not posWhole(n) then
				return false, where .. "bad currency reward " .. tostring(cid)
			end
		end
		for sid, n in rw.stacks or {} do
			local d = R.Items:get(sid)
			if not d or not d.stackable or not posWhole(n) then
				return false, where .. "bad stack reward " .. tostring(sid)
			end
		end
	end
	return true
end

return V
