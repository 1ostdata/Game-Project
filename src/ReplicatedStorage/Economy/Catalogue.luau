-- Catalogue: the Curiosity Catalogue's data contract (Milestone 5, slice 2). Pure and shared: the client builds the
-- catalogue from the registries and its own snapshot; tests call it directly. It is a knowledge tool only: nothing
-- here grants, changes or proves ownership (the server's profile is the only authority).
--
-- Three separate things per Pit item:
--   definition    public data from Defs (name, rarity, tags, footprint, effects, modifier pool)
--   availability  where it can be obtained, DERIVED from loot tables, commissions and shops (never hand-written)
--   personal      discovered (persisted: first acquisition, snapshot.discovered) and owned (derived, live counts)
-- Visibility (spoiler rule, D-036):
--   full     commission or shop items, anything discovered or owned, and items with no source yet
--   hinted   drop-only items not yet discovered: silhouette, rarity and the authored hint only
--   hidden   dev-only items, unless owned or discovered (then full, labelled as a prototype)
local Cat = {}

Cat.RARE_BELOW = 0.10 -- chance per roll below which a drop is described as "rare"
Cat.UNCOMMON_BELOW = 0.30

local function chanceWord(p: number): string
	if p < Cat.RARE_BELOW then
		return "rare"
	elseif p < Cat.UNCOMMON_BELOW then
		return "uncommon"
	end
	return "common"
end

local function nameOf(R, id: string): string
	local d = R.Items:get(id) or R.Currencies:get(id)
	return d and d.name or id
end

function Cat.priceText(R, price): string
	local ids = {}
	for id in price or {} do
		table.insert(ids, id)
	end
	table.sort(ids, function(a, b) -- currencies first
		local ca, cb = R.Currencies:get(a) ~= nil, R.Currencies:get(b) ~= nil
		if ca ~= cb then
			return ca
		end
		return a < b
	end)
	local parts = {}
	for _, id in ids do
		table.insert(parts, price[id] .. " " .. nameOf(R, id))
	end
	return table.concat(parts, " + ")
end

-- Every registered way to obtain an item: { kind = "loot"|"commission"|"shop", text, chance = word?, shop, offer }
function Cat.sources(R, itemId: string)
	local out = {}
	-- loot: which spot types roll a table that can give this item
	local nodesByTable = {}
	for _, n in R.NodeTypes:list() do
		nodesByTable[n.loot] = nodesByTable[n.loot] or {}
		table.insert(nodesByTable[n.loot], n)
	end
	for _, t in R.LootTables:list() do
		local best = 0
		for _, pool in t.pools do
			local total = 0
			for _, e in pool.entries do
				total += e.weight
			end
			for _, e in pool.entries do
				if e.item == itemId and total > 0 then
					best = math.max(best, e.weight / total)
				end
			end
		end
		if best > 0 then
			for _, n in nodesByTable[t.id] or {} do
				local word = chanceWord(best)
				table.insert(out, { kind = "loot", chance = word, text = string.format("Drops at %s (%s)", n.name, word) })
			end
		end
	end
	for _, c in R.Commissions:list() do
		local n = 0
		for _, s in c.steps do
			for _, id in (s.rewards and s.rewards.items) or {} do
				if id == itemId then
					n += 1
				end
			end
		end
		if n > 0 then
			table.insert(out, { kind = "commission", text = string.format("%s (%s, once)", c.name, if n == 1 then "1 given" else n .. " given") })
		end
	end
	for _, s in R.Shops:list() do
		for _, o in s.offers do
			if o.item == itemId then
				table.insert(out, { kind = "shop", shop = s.id, offer = o.id, text = string.format("%s: %s%s", s.name, Cat.priceText(R, o.price),
					if #o.mods == 0 then ", no modifiers" else ", fixed modifiers") })
			end
		end
	end
	table.sort(out, function(a, b)
		return a.text < b.text
	end)
	return out
end

-- "prototype" | "available" (a reliable or not-rare source) | "rare" (only rare drops) | "none"
function Cat.availability(R, def, sources): string
	if def.devOnly then
		return "prototype"
	end
	if #sources == 0 then
		return "none"
	end
	for _, s in sources do
		if s.kind ~= "loot" or s.chance ~= "rare" then
			return "available"
		end
	end
	return "rare"
end

Cat.AVAILABILITY_TEXT = {
	available = "Obtainable",
	rare = "Rare find",
	none = "No known source yet",
	prototype = "Prototype: not obtainable in normal play",
}

-- Plain-language effect lines generated from the effect data (the same data PitEffects evaluates).
function Cat.effectLines(R, def)
	local out = {}
	for _, e in def.effects or {} do
		if e.kind == "produce" then
			local reward = string.gsub(e.stat, "^yield%.", "")
			table.insert(out, string.format("Produces +%g pp %s yield: extra %s from your Tea Garden pickups.", e.base, nameOf(R, reward), nameOf(R, reward)))
		elseif e.kind == "amplify" then
			local who = if e.tags then table.concat(e.tags, "/") .. " producers" else "producers"
			local where = ({
				self = "itself",
				adjacent = "touching " .. who .. " on the same layer",
				above = who .. " directly above",
				below = who .. " directly below",
				radius = who .. " within " .. tostring(e.radius) .. " cells",
				global = "every producer in your Pit (weak, capped)",
			})[e.target] or e.target
			local cond = if e.condition then string.format(" Only with %d %s neighbours.", e.condition.minNeighbors,
				if e.condition.tags then table.concat(e.condition.tags, "/") else "touching") else ""
			table.insert(out, string.format("Boosts %s by +%g%%.%s", where, e.percent, cond))
		end
	end
	if def.storage then
		table.insert(out, string.format("Stores %d items while installed in your Pit.", def.storage.slots))
	end
	if #out == 0 then
		table.insert(out, if def.tags and table.find(def.tags, "structure") then "No effect of its own: a base to build on." else "No effect of its own.")
	end
	return out
end

-- What each modifier in the item's pool does on THIS item (inactive ones say so and why).
function Cat.modifierLines(R, def)
	local out = {}
	local produces = false
	for _, e in def.effects or {} do
		if e.kind == "produce" then
			produces = true
		end
	end
	local hasEffects = def.effects ~= nil and #def.effects > 0
	for _, id in def.modifierPool or {} do
		local m = R.Modifiers:get(id)
		if m then
			local range = if m.unit == "percent" then string.format("+%g-%g%%", m.min, m.max) else string.format("+%g-%g", m.min, m.max)
			local note
			if m.stat == "discovery" or id == "mod.curious" then
				note = "inactive: discovery is not implemented yet"
			elseif id == "mod.bountiful" and not produces then
				note = "inactive: this item produces nothing"
			elseif id == "mod.swift" and not hasEffects then
				note = "inactive: this item has no effect to scale"
			elseif id == "mod.swift" then
				note = "scales this item's effect"
			elseif id == "mod.bountiful" then
				note = "adds to this item's production"
			else
				note = m.description or ""
			end
			table.insert(out, string.format("%s %s: %s", m.name, range, note))
		end
	end
	local slots = def.modifierSlots or { min = 0, max = 0 }
	if slots.max == 0 then
		table.insert(out, "Never has modifiers.")
	else
		table.insert(out, string.format("Found with %d-%d modifiers. Shop copies have none (or the fixed ones shown).", slots.min, slots.max))
	end
	return out
end

-- Live counts from the owner's snapshot instances.
function Cat.ownedCounts(snapshot, itemId: string)
	local c = { carried = 0, installed = 0, stored = 0, total = 0 }
	for _, i in (snapshot and snapshot.instances) or {} do
		if i.def == itemId then
			c.total += 1
			local kind = i.loc and i.loc.kind
			if kind == "pit" then
				c.installed += 1
			elseif kind == "stored" then
				c.stored += 1
			else
				c.carried += 1
			end
		end
	end
	return c
end

-- All catalogue entries for Pit items, sorted by the definition order then name.
function Cat.entries(R, snapshot)
	local discovered = (snapshot and snapshot.discovered) or {}
	local list = {}
	for _, def in R.Items:list() do
		if def.kind == "pitItem" then
			local sources = Cat.sources(R, def.id)
			local avail = Cat.availability(R, def, sources)
			local owned = Cat.ownedCounts(snapshot, def.id)
			local disc = discovered[def.id] ~= nil
			local reliable = false
			for _, s in sources do
				if s.kind ~= "loot" then
					reliable = true
				end
			end
			local visibility = "full"
			if def.devOnly then
				visibility = if disc or owned.total > 0 then "full" else "hidden"
			elseif avail ~= "none" and not reliable and not disc and owned.total == 0 then
				visibility = "hinted"
			end
			table.insert(list, {
				id = def.id, def = def, sources = sources, availability = avail, owned = owned,
				discovered = disc,
				ownedBeforeCatalogue = owned.total > 0 and not disc, -- derived for older profiles, labelled as such
				visibility = visibility,
				category = (def.tags and def.tags[1]) or "other",
			})
		end
	end
	table.sort(list, function(a, b)
		local oa, ob = a.def.order or 1e9, b.def.order or 1e9
		if oa ~= ob then
			return oa < ob
		end
		return a.def.name < b.def.name
	end)
	return list
end

-- The name shown for an entry (hinted entries never reveal theirs).
function Cat.displayName(e): string
	return if e.visibility == "hinted" then "???" else e.def.name
end

-- q = { text = string?, category = string?, rarity = string?, availability = string?, owned = boolean?,
--       showHidden = boolean? (developer view) }
function Cat.filter(entries, q)
	q = q or {}
	local text = q.text and string.lower(q.text) or ""
	local out = {}
	for _, e in entries do
		local ok = e.visibility ~= "hidden" or q.showHidden == true
		if ok and text ~= "" then
			-- hinted entries match on their hint, never on the hidden name
			local hay = if e.visibility == "hinted" then (e.def.catalogue and e.def.catalogue.hint or "") else e.def.name
			ok = string.find(string.lower(hay), text, 1, true) ~= nil
		end
		if ok and q.category and q.category ~= "" then
			ok = e.def.tags ~= nil and table.find(e.def.tags, q.category) ~= nil
		end
		if ok and q.rarity and q.rarity ~= "" then
			ok = e.def.rarity == q.rarity
		end
		if ok and q.availability and q.availability ~= "" then
			ok = e.availability == q.availability
		end
		if ok and q.owned ~= nil then
			ok = (e.owned.total > 0) == q.owned
		end
		if ok then
			table.insert(out, e)
		end
	end
	return out
end

-- Text summary of one owned instance's modifiers, marking inactive ones.
function Cat.instanceModLines(R, def, mods)
	local out = {}
	local produces = false
	for _, e in def.effects or {} do
		if e.kind == "produce" then
			produces = true
		end
	end
	for _, m in mods or {} do
		local md = R.Modifiers:get(m.id)
		if md then
			local v = if md.unit == "percent" then string.format("+%g%%", m.value) else string.format("+%g", m.value)
			local inactive = m.id == "mod.curious" or (m.id == "mod.bountiful" and not produces)
			table.insert(out, md.name .. " " .. v .. (if inactive then " (inactive)" else ""))
		end
	end
	if #out == 0 then
		table.insert(out, "no modifiers")
	end
	return out
end

return Cat
