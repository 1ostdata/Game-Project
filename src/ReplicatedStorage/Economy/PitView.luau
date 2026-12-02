-- PitView: pure helpers for the build-mode interface (Milestone 5, slice 2), shared by PitClient and the Tests.
-- Nothing here changes a layout: it filters the item list, keeps the selection stable, and reads influence links
-- from the authoritative PitEffects breakdown (so caps, layers, rotation, de-duplication and conditions always
-- match the totals; no second set of targeting rules).
local PitGrid = require(script.Parent.PitGrid)

local V = {}

V.TABS = { "carried", "installed", "stored" }

local function tabOf(loc): string
	if PitGrid.isPit(loc) then
		return "installed"
	elseif PitGrid.isStored(loc) then
		return "stored"
	end
	return "carried"
end
V.tabOf = tabOf

-- Short variant label for a row, e.g. "Swift +12%, Bountiful +2" or "plain".
function V.variantLabel(R, mods): string
	local parts = {}
	for _, m in mods or {} do
		local d = R.Modifiers:get(m.id)
		if d then
			table.insert(parts, d.name .. (if d.unit == "percent" then string.format(" +%g%%", m.value) else string.format(" +%g", m.value)))
		end
	end
	return if #parts > 0 then table.concat(parts, ", ") else "plain"
end

-- Rows for one tab, filtered by a search text (matches the item name or its variant), sorted stably.
-- instances: { [uid] = { def, loc, mods } }. Returns { { uid, def, mods, loc } }.
function V.listItems(instances, R, tab: string, query: string?)
	local q = string.lower(query or "")
	local rows = {}
	for uid, i in instances do
		local def = R.Items:get(i.def)
		if def and def.kind == "pitItem" and def.footprint and tabOf(i.loc) == tab then
			local hay = string.lower(def.name .. " " .. V.variantLabel(R, i.mods))
			if q == "" or string.find(hay, q, 1, true) then
				table.insert(rows, { uid = uid, def = def, mods = i.mods, loc = i.loc })
			end
		end
	end
	table.sort(rows, function(a, b)
		if a.def.order ~= b.def.order then
			return (a.def.order or 0) < (b.def.order or 0)
		end
		return a.uid < b.uid
	end)
	return rows
end

-- Keeps the highlighted row on the same item after the list changes (snapshot update, filter, tab switch).
function V.keepSelection(rows, prevUid: string?, prevIndex: number?): number
	if prevUid then
		for k, r in rows do
			if r.uid == prevUid then
				return k
			end
		end
	end
	return math.clamp(prevIndex or 1, 1, math.max(#rows, 1))
end

local function linkKey(h): string
	return h.source .. ">" .. h.target .. ">" .. h.stat .. ">" .. h.stage
end

-- Influence links for one installed item from an evaluation result:
--   outgoing = effects this item gives other items; incoming = effects other items give it.
-- Each link: { source, target, stat, stage ("local"|"global"), magnitude, active, reason }
-- Also returns idle = this item's amplifiers that currently reach nothing (with the reason).
function V.links(ev, uid: string)
	local out = { outgoing = {}, incoming = {}, idle = {} }
	if not ev or not ev.ok then
		return out
	end
	for _, h in ev.breakdown do
		if h.stage ~= "produce" and h.source ~= h.target then
			if h.source == uid then
				table.insert(out.outgoing, h)
			elseif h.target == uid then
				table.insert(out.incoming, h)
			end
		end
	end
	local item = ev.items[uid]
	for _, a in (item and item.outgoing) or {} do
		if a.hits == 0 then
			table.insert(out.idle, { target = a.target, percent = a.percent, active = a.active, condition = a.condition })
		end
	end
	local function byKey(a, b)
		return linkKey(a) < linkKey(b)
	end
	table.sort(out.outgoing, byKey)
	table.sort(out.incoming, byKey)
	return out
end

-- Links of one item gained and lost between two evaluations (e.g. before and after a previewed move).
function V.linkDiff(beforeEv, afterEv, uid: string)
	local function set(ev)
		local s = {}
		local l = V.links(ev, uid)
		for _, list in { l.outgoing, l.incoming } do
			for _, h in list do
				if h.active then
					s[linkKey(h)] = h
				end
			end
		end
		return s
	end
	local a, b = set(beforeEv), set(afterEv)
	local gained, lost = {}, {}
	for k, h in b do
		if not a[k] then
			table.insert(gained, h)
		end
	end
	for k, h in a do
		if not b[k] then
			table.insert(lost, h)
		end
	end
	local function byKey(x, y)
		return linkKey(x) < linkKey(y)
	end
	table.sort(gained, byKey)
	table.sort(lost, byKey)
	return gained, lost
end

-- The cells an amplifier's target rule covers around an item (same definitions as PitGrid.spatialContext and
-- PitEffects), clipped to the grid. Global effects cover the whole Pit and return nil (shown as text instead).
function V.regionCells(def, loc, effect, cfg)
	if effect.target == "global" or effect.target == "self" then
		return nil
	end
	local own = {}
	local cells = PitGrid.cells(def, loc)
	for _, c in cells do
		own[PitGrid.key(c.x, c.y, c.z)] = true
	end
	local out, seen = {}, {}
	local function add(x, y, z)
		local k = PitGrid.key(x, y, z)
		if own[k] or seen[k] then
			return
		end
		if x < 0 or z < 0 or y < 0 or x >= cfg.Size.x or z >= cfg.Size.z or y >= cfg.Size.layers then
			return
		end
		seen[k] = true
		table.insert(out, { x = x, y = y, z = z })
	end
	for _, c in cells do
		if effect.target == "adjacent" then
			for _, d in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
				add(c.x + d[1], c.y, c.z + d[2])
			end
		elseif effect.target == "above" then
			add(c.x, c.y + 1, c.z)
		elseif effect.target == "below" then
			add(c.x, c.y - 1, c.z)
		elseif effect.target == "radius" then
			local r = effect.radius or 1
			for dx = -r, r do
				for dy = -r, r do
					for dz = -r, r do
						add(c.x + dx, c.y + dy, c.z + dz)
					end
				end
			end
		end
	end
	table.sort(out, function(a, b)
		return PitGrid.key(a.x, a.y, a.z) < PitGrid.key(b.x, b.y, b.z)
	end)
	return out
end

return V
