-- PitEffects: deterministic evaluation of the effects of installed Pit items (Milestone 4, D-031).
-- Pure and shared: the server uses it for rewards (authoritative), the client for previews and explanations.
--
-- Stages (documented, all numbers from Balance.Effects, EXPERIMENTAL):
--   1. own    = (base + Bountiful) x (1 + Swift% / 100)                    per producer effect
--   2. local  = own x (1 + min(sum of local amplifier %, LocalCap) / 100)  self / adjacent / above / below / radius
--   3. final  = local x (1 + min(sum of global amplifier %, GlobalCap) / 100)
--   4. total  = min(sum of finals per stat, StatCap)                       percentage points of that gathering reward
-- Swift also scales an amplifier's percent. Curious has no effect until discovery exists (reported as inactive).
-- Amplifiers amplify producers only, never other amplifiers, so there is no recursion and no cycle.
-- Targets: "adjacent" = side faces on the same layers; "above"/"below" = directly on top / underneath;
--   "radius" = 3D Chebyshev distance in cells between the closest cells of two footprints, inclusive (<= radius);
--   "global" = every other installed item. A target touching several cells of a source counts once.
-- Order: everything is iterated in sorted UID order, so dictionary order and placement order never matter.
-- Only installed items emit or receive effects; carried and stored items do nothing.
local Balance = require(script.Parent.Balance)
local PitGrid = require(script.Parent.PitGrid)

local E = {}

local function sortedKeys(t)
	local k = {}
	for key in t do
		table.insert(k, key)
	end
	table.sort(k)
	return k
end
E.sortedKeys = sortedKeys

local function modsOf(inst, R)
	local swift, bountiful, curious = 0, 0, 0
	for _, m in (inst and inst.mods) or {} do
		local d = type(m) == "table" and R.Modifiers:get(m.id)
		local v = d and m.value
		if type(v) == "number" and v == v and math.abs(v) < 1e6 then
			if d.stat == "productionSpeed" then
				swift += v
			elseif d.stat == "outputBonus" then
				bountiful += v
			elseif d.stat == "discoveryChance" then
				curious += v
			end
		end
	end
	return swift, bountiful, curious
end

local function hasTag(def, tags): boolean
	if not tags then
		return true
	end
	for _, t in def.tags or {} do
		if table.find(tags, t) then
			return true
		end
	end
	return false
end

local function cellDistance(a, b): number
	local best = math.huge
	for _, ca in a.cells do
		for _, cb in b.cells do
			local d = math.max(math.abs(ca.x - cb.x), math.abs(ca.y - cb.y), math.abs(ca.z - cb.z))
			if d < best then
				best = d
			end
		end
	end
	return best
end
E.cellDistance = cellDistance

-- Display name of a stat, e.g. "yield.res.teacup_shard" -> "Teacup Shard yield".
function E.statName(stat: string, R): string
	local id = stat:match("^yield%.(.+)$")
	local d = id and (R.Items:get(id) or R.Currencies:get(id))
	return if d then d.name .. " yield" else stat
end

-- instances: { [uid] = { def = itemId, loc = ..., mods = ... } }
-- Returns {
--   ok, err,
--   totals = { [stat] = pp (capped) }, uncapped = { [stat] = pp },
--   items = { [uid] = { produces = { producer }, outgoing = { amplifier }, incoming = { hit }, notes = { text } } },
--   breakdown = { { source, target, stat, stage, magnitude, active, reason } }  -- stable order
-- }
function E.evaluate(instances, R, pitCfg, ecfg)
	ecfg = ecfg or Balance.Effects
	local ctx, err = PitGrid.spatialContext(instances, R, pitCfg)
	local result = { ok = ctx ~= nil, err = err, totals = {}, uncapped = {}, items = {}, breakdown = {} }
	if not ctx then
		return result
	end
	local uids = sortedKeys(ctx)
	local info = {}
	for _, uid in uids do
		local c = ctx[uid]
		local def = R.Items:get(c.def)
		local swift, bountiful, curious = modsOf(instances[uid], R)
		info[uid] = { def = def, ctx = c, cells = PitGrid.cells(def, c.loc), swift = swift, bountiful = bountiful }
		local entry = { produces = {}, outgoing = {}, incoming = {}, notes = {} }
		if curious > 0 then
			table.insert(entry.notes, string.format("Curious +%g%%: inactive (discovery is not implemented yet)", curious))
		end
		local produces = false
		for _, e in def.effects or {} do
			if e.kind == "produce" then
				produces = true
			end
		end
		if bountiful > 0 and not produces then
			table.insert(entry.notes, string.format("Bountiful +%g: inactive (this item produces nothing)", bountiful))
		end
		result.items[uid] = entry
	end

	-- 1. producers
	local producers, byUid = {}, {}
	for _, uid in uids do
		local it = info[uid]
		for i, e in it.def.effects or {} do
			if e.kind == "produce" then
				local p = {
					uid = uid, index = i, stat = e.stat, base = e.base, bountiful = it.bountiful, swift = it.swift,
					own = (e.base + it.bountiful) * (1 + it.swift / 100), localPct = 0, globalPct = 0,
				}
				table.insert(producers, p)
				byUid[uid] = byUid[uid] or {}
				table.insert(byUid[uid], p)
				table.insert(result.items[uid].produces, p)
			end
		end
	end

	-- 2. amplifiers (local and global sums; amplifiers never target amplifiers)
	local function touching(uid)
		local c = info[uid].ctx
		local set = {}
		for o in c.neighbors do
			set[o] = true
		end
		for o in c.above do
			set[o] = true
		end
		for o in c.below do
			set[o] = true
		end
		return set
	end
	for _, uid in uids do
		local it = info[uid]
		for i, e in it.def.effects or {} do
			if e.kind == "amplify" then
				local strength = e.percent * (1 + it.swift / 100)
				local active, condText = true, nil
				if e.condition then
					local n = 0
					for o in touching(uid) do
						if hasTag(info[o].def, e.condition.tags) then
							n += 1
						end
					end
					active = n >= e.condition.minNeighbors
					condText = string.format("needs %d %s neighbour%s, has %d", e.condition.minNeighbors,
						if e.condition.tags then table.concat(e.condition.tags, "/") else "", if e.condition.minNeighbors == 1 then "" else "s", n)
				end
				local targets = {}
				if e.target == "self" then
					targets[uid] = true
				elseif e.target == "adjacent" then
					for o in it.ctx.neighbors do
						targets[o] = true
					end
				elseif e.target == "above" then
					for o in it.ctx.above do
						targets[o] = true
					end
				elseif e.target == "below" then
					for o in it.ctx.below do
						targets[o] = true
					end
				elseif e.target == "radius" then
					for _, o in uids do
						if o ~= uid and cellDistance(it, info[o]) <= e.radius then
							targets[o] = true
						end
					end
				elseif e.target == "global" then
					for _, o in uids do
						if o ~= uid then
							targets[o] = true
						end
					end
				end
				local stage = if e.target == "global" then "global" else "local"
				local amp = { uid = uid, index = i, target = e.target, tags = e.tags, percent = strength, active = active, condition = condText, hits = 0 }
				table.insert(result.items[uid].outgoing, amp)
				for _, o in sortedKeys(targets) do
					if hasTag(info[o].def, e.tags) then
						for _, p in byUid[o] or {} do
							local hit = {
								source = uid, target = o, stat = p.stat, stage = stage, magnitude = strength, active = active,
								reason = string.format("%s %s +%.1f%% (%s)", it.def.name, e.target, strength, if active then "active" else "inactive: " .. tostring(condText)),
							}
							if active then
								if stage == "global" then
									p.globalPct += strength
								else
									p.localPct += strength
								end
							end
							amp.hits += 1
							table.insert(result.items[o].incoming, hit)
							table.insert(result.breakdown, hit)
						end
					end
				end
			end
		end
	end

	-- 3. finals and per-stat totals
	for _, p in producers do
		p.localApplied = math.min(p.localPct, ecfg.LocalCap)
		p.globalApplied = math.min(p.globalPct, ecfg.GlobalCap)
		p.final = p.own * (1 + p.localApplied / 100) * (1 + p.globalApplied / 100)
		result.uncapped[p.stat] = (result.uncapped[p.stat] or 0) + p.final
		table.insert(result.breakdown, {
			source = p.uid, target = p.uid, stat = p.stat, stage = "produce", magnitude = p.final, active = true,
			reason = string.format("%s base %g + Bountiful %g, Swift %+g%%, local %+.1f%%%s, global %+.1f%%%s = %.2f pp",
				info[p.uid].def.name, p.base, p.bountiful, p.swift, p.localApplied, if p.localPct > ecfg.LocalCap then " (capped)" else "",
				p.globalApplied, if p.globalPct > ecfg.GlobalCap then " (capped)" else "", p.final),
		})
	end
	for stat, v in result.uncapped do
		result.totals[stat] = math.min(v, ecfg.StatCap)
	end
	return result
end

-- Per-stat change between two evaluations: { [stat] = after - before } (only non-zero entries).
function E.diff(before, after)
	local out = {}
	for stat, v in after.totals do
		local d = v - (before.totals[stat] or 0)
		if math.abs(d) > 1e-9 then
			out[stat] = d
		end
	end
	for stat, v in before.totals do
		if after.totals[stat] == nil and math.abs(v) > 1e-9 then
			out[stat] = -v
		end
	end
	return out
end

-- Gathering bonus (D-033): bonus quantity = reward quantity x pp / 100, with the fractional part carried to
-- the player's next reward of the same id, so no randomness is added and nothing more than earned is ever
-- granted. carry: { [rewardId] = fraction } (mutated). Returns { currencies = {}, stacks = {}, items = {} }.
function E.gatherBonus(rewards, totals, carry)
	local bonus = { currencies = {}, stacks = {}, items = {} }
	local function apply(map, out)
		for _, id in sortedKeys(map) do
			local pp = totals["yield." .. id]
			if type(pp) == "number" and pp > 0 and pp == pp then
				local exact = map[id] * pp / 100 + (carry[id] or 0)
				local whole = math.floor(exact + 1e-9)
				carry[id] = math.max(0, exact - whole)
				if whole > 0 then
					out[id] = whole
				end
			end
		end
	end
	apply(rewards.currencies or {}, bonus.currencies)
	apply(rewards.stacks or {}, bonus.stacks)
	return bonus
end

return E
