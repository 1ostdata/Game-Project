-- PitGrid: pure rules for The Pit (Milestone 3), shared by the server (authority) and the client (preview).
--
-- Every unique item has one location, instances[uid].loc:
--   nil                                   carried (in the player's inventory)
--   { kind = "pit", x, z, y, rot }         installed: (x, z) is the cell of its min corner, y its bottom layer,
--                                         rot 0..3 quarter turns (odd turns swap the footprint's x and z)
--   { kind = "stored", ["in"] = uid }        inside an installed container (def.storage)
-- One field means an item can never be carried, installed and stored at the same time.
--
-- validate() checks a whole layout: bounds, overlap, support (cfg.Support) and storage. Callers validate the
-- layout that WOULD result from a change, so a change either fits completely or is refused.
local Balance = require(script.Parent.Balance)

local PG = {}

assert(Balance.Pit.Size.x <= Balance.Pit.MaxSize.x and Balance.Pit.Size.z <= Balance.Pit.MaxSize.z
	and Balance.Pit.Size.layers <= Balance.Pit.MaxSize.layers, "Balance.Pit.Size exceeds MaxSize")

function PG.config()
	return Balance.Pit
end

local function key(x: number, y: number, z: number): string
	return x .. "," .. y .. "," .. z
end
PG.key = key

local function whole(n): boolean
	return type(n) == "number" and n == n and math.abs(n) < 1e6 and n % 1 == 0
end

function PG.isPit(loc): boolean
	return type(loc) == "table" and loc.kind == "pit"
end

function PG.isStored(loc): boolean
	return type(loc) == "table" and loc.kind == "stored"
end

-- Shape check for a location from outside (client arguments, saved data). nil (carried) is valid.
function PG.validLoc(loc): boolean
	if loc == nil then
		return true
	end
	if type(loc) ~= "table" then
		return false
	end
	if loc.kind == "pit" then
		return whole(loc.x) and whole(loc.y) and whole(loc.z) and whole(loc.rot) and loc.rot >= 0 and loc.rot <= 3
	end
	if loc.kind == "stored" then
		return type(loc["in"]) == "string"
	end
	return false
end

function PG.describe(loc): string
	if loc == nil then
		return "carried"
	elseif loc.kind == "pit" then
		return string.format("pit(%d,%d,L%d,r%d)", loc.x, loc.z, loc.y, loc.rot)
	elseif loc.kind == "stored" then
		return "stored in " .. tostring(loc["in"])
	end
	return "?"
end

-- Footprint after rotation: cells along x, cells along z, layers tall.
function PG.footprint(def, rot: number): (number, number, number)
	local f = def.footprint
	if rot % 2 == 1 then
		return f.z, f.x, f.h
end
	return f.x, f.z, f.h
end

function PG.cells(def, loc)
	local fx, fz, h = PG.footprint(def, loc.rot)
	local out = {}
	for dx = 0, fx - 1 do
		for dz = 0, fz - 1 do
			for dy = 0, h - 1 do
				table.insert(out, { x = loc.x + dx, y = loc.y + dy, z = loc.z + dz })
			end
		end
	end
	return out
end

-- instances: { [uid] = { def = itemId, loc = ... } }; R: registries (Items); cfg: Balance.Pit-shaped.
-- Returns ok, err, index { cells = { [key] = uid }, items = { [uid] = { def, loc } }, stored = { [containerUid] = n } }.
function PG.validate(instances, R, cfg)
	cfg = cfg or Balance.Pit
	local size = cfg.Size
	local occ, installed, stored = {}, {}, {}
	for uid, inst in instances do
		local loc = inst.loc
		if loc ~= nil then
			if not PG.validLoc(loc) then
				return false, "bad location for " .. tostring(uid)
			end
			if loc.kind == "pit" then
				local def = R.Items:get(inst.def)
				if not def or def.kind ~= "pitItem" or type(def.footprint) ~= "table" then
					return false, tostring(inst.def) .. " cannot be installed in the Pit"
				end
				local fx, fz, h = PG.footprint(def, loc.rot)
				if loc.x < 0 or loc.z < 0 or loc.y < 0 or loc.x + fx > size.x or loc.z + fz > size.z or loc.y + h > size.layers then
					return false, def.name .. " would be outside the Pit"
				end
				for _, c in PG.cells(def, loc) do
					local k = key(c.x, c.y, c.z)
					if occ[k] then
						local other = installed[occ[k]]
						return false, def.name .. " would overlap " .. (if other then other.def.name else "another item")
							.. string.format(" at cell %d,%d layer %d", c.x, c.z, c.y)
					end
					occ[k] = uid
				end
				installed[uid] = { def = def, loc = loc }
			end
		end
	end
	if cfg.Support ~= "none" then
		for _, it in installed do
			if it.loc.y > 0 then
				local fx, fz = PG.footprint(it.def, it.loc.rot)
				local supported = 0
				for dx = 0, fx - 1 do
					for dz = 0, fz - 1 do
						if occ[key(it.loc.x + dx, it.loc.y - 1, it.loc.z + dz)] then
							supported += 1
						end
					end
				end
				if (cfg.Support == "full" and supported < fx * fz) or (cfg.Support == "any" and supported == 0) then
					return false, it.def.name .. " would not be supported (support rule: " .. cfg.Support .. ")"
				end
			end
		end
	end
	for uid, inst in instances do
		local loc = inst.loc
		if PG.isStored(loc) then
			local c = installed[loc["in"]]
			if not c then
				return false, "a container must be installed in the Pit to hold items"
			end
			local slots = c.def.storage and c.def.storage.slots
			if not slots then
				return false, c.def.name .. " is not a container"
			end
			local def = R.Items:get(inst.def)
			if def and def.storage then
				return false, "containers cannot be stored inside containers"
			end
			stored[loc["in"]] = (stored[loc["in"]] or 0) + 1
			if stored[loc["in"]] > slots then
				return false, c.def.name .. " is full"
			end
		end
	end
	return true, nil, { cells = occ, items = installed, stored = stored }
end

-- Load-time repair: if a saved layout no longer validates (rules or definitions changed), return the fewest
-- items needed to carried, keeping lower layers first. Nothing is ever deleted. Returns the moved uids.
function PG.repair(instances, R, cfg)
	local moved = {}
	for uid, inst in instances do
		if not PG.validLoc(inst.loc) then
			inst.loc = nil
			table.insert(moved, uid)
		end
	end
	if PG.validate(instances, R, cfg) then
		return moved
	end
	local pending = {}
	for uid, inst in instances do
		if inst.loc ~= nil then
			table.insert(pending, uid)
		end
	end
	local function rank(uid)
		local loc = instances[uid].loc
		return if loc.kind == "pit" then loc.y else 1e6
	end
	table.sort(pending, function(a, b)
		local ra, rb = rank(a), rank(b)
		if ra ~= rb then
			return ra < rb
		end
		return a < b
	end)
	local saved = {}
	for _, uid in pending do
		saved[uid] = instances[uid].loc
		instances[uid].loc = nil
	end
	for _, uid in pending do
		instances[uid].loc = saved[uid]
		if not PG.validate(instances, R, cfg) then
			instances[uid].loc = nil
			table.insert(moved, uid)
		end
	end
	return moved
end

-- Interface for the later synergy engine (D-009): for each installed item, the items touching it on the same
-- layer (face neighbours), directly above and directly below, and how many items it stores. No effects are
-- evaluated in Milestone 3.
function PG.spatialContext(instances, R, cfg)
	local ok, err, idx = PG.validate(instances, R, cfg)
	if not ok then
		return nil, err
	end
	local ctx = {}
	for uid, it in idx.items do
		local nb, above, below = {}, {}, {}
		for _, c in PG.cells(it.def, it.loc) do
			for _, d in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
				local o = idx.cells[key(c.x + d[1], c.y, c.z + d[2])]
				if o and o ~= uid then
					nb[o] = true
				end
			end
			local up = idx.cells[key(c.x, c.y + 1, c.z)]
			if up and up ~= uid then
				above[up] = true
			end
			local dn = idx.cells[key(c.x, c.y - 1, c.z)]
			if dn and dn ~= uid then
				below[dn] = true
			end
		end
		ctx[uid] = { def = it.def.id, loc = it.loc, neighbors = nb, above = above, below = below, stored = idx.stored[uid] or 0 }
	end
	return ctx
end

---------------------------------------------------------------- world mapping (bay origin = floor corner of cell 0,0)
function PG.worldCFrame(origin: CFrame, def, loc, cfg): CFrame
	cfg = cfg or Balance.Pit
	local fx, fz, h = PG.footprint(def, loc.rot)
	local c, l = cfg.CellStuds, cfg.LayerStuds
	local offset = Vector3.new((loc.x + fx / 2) * c, (loc.y + h / 2) * l, (loc.z + fz / 2) * c)
	return origin * CFrame.new(offset) * CFrame.Angles(0, loc.rot * math.pi / 2, 0)
end

-- Part size before rotation (the rotation lives in worldCFrame).
function PG.worldSize(def, cfg): Vector3
	cfg = cfg or Balance.Pit
	local f = def.footprint
	return Vector3.new(f.x * cfg.CellStuds - 0.3, f.h * cfg.LayerStuds - 0.15, f.z * cfg.CellStuds - 0.3)
end

-- Would a ball (centre p in bay-local studs, radius r) intersect the cells an item at loc would fill?
function PG.ballHitsItem(def, loc, p: Vector3, r: number, cfg): boolean
	cfg = cfg or Balance.Pit
	local fx, fz, h = PG.footprint(def, loc.rot)
	local c, l = cfg.CellStuds, cfg.LayerStuds
	local minV = Vector3.new(loc.x * c, loc.y * l, loc.z * c)
	local maxV = Vector3.new((loc.x + fx) * c, (loc.y + h) * l, (loc.z + fz) * c)
	local q = p:Max(minV):Min(maxV) -- closest point of the box to the ball centre
	return (q - p).Magnitude < r
end

-- The cell under a world point (may be outside the Pit).
function PG.cellAt(origin: CFrame, worldPos: Vector3, cfg): (number, number)
	cfg = cfg or Balance.Pit
	local p = origin:PointToObjectSpace(worldPos)
	return math.floor(p.X / cfg.CellStuds), math.floor(p.Z / cfg.CellStuds)
end

return PG
