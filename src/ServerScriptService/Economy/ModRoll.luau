-- ModRoll: rolls and checks per-instance modifiers from an item's modifierPool (server only).
-- A rolled modifier is { id = modifierId, value = number }. Values already saved on items are kept as rolled
-- even if a modifier's range is rebalanced later.
local Util = require(game:GetService("ReplicatedStorage"):WaitForChild("Economy"):WaitForChild("Util"))

local M = {}

local function eligible(def, R)
	local list = {}
	for _, id in def.modifierPool or {} do
		local m = R.Modifiers:get(id)
		if m and table.find(m.appliesTo, def.kind) then
			table.insert(list, m)
		end
	end
	return list
end

function M.roll(def, R, rng: Random)
	local out = {}
	if def.stackable then
		return out
	end
	local slots = def.modifierSlots or { min = 0, max = 0 }
	local pool = eligible(def, R)
	local n = math.min(rng:NextInteger(slots.min, slots.max), #pool)
	for _ = 1, n do
		local total = 0
		for _, m in pool do
			total += m.weight
		end
		local pick = rng:NextNumber() * total
		local idx = #pool
		for i, m in pool do
			pick -= m.weight
			if pick <= 0 then
				idx = i
				break
			end
		end
		local m = table.remove(pool, idx)
		local steps = math.round((m.max - m.min) / m.step)
		table.insert(out, { id = m.id, value = m.min + m.step * rng:NextInteger(0, steps) })
	end
	return out
end

-- Checks a modifier list supplied from outside a roll (developer grants, future crafting or trades).
function M.validate(def, mods, R): (boolean, string?)
	if type(mods) ~= "table" or #mods ~= Util.count(mods) then
		return false, "modifiers must be a list"
	end
	local slots = def.modifierSlots or { min = 0, max = 0 }
	if #mods < slots.min or #mods > slots.max then
		return false, "modifier count out of range"
	end
	local seen = {}
	for _, mod in mods do
		if type(mod) ~= "table" then
			return false, "bad modifier entry"
		end
		local m = R.Modifiers:get(mod.id)
		if not m or not table.find(def.modifierPool or {}, mod.id) or not table.find(m.appliesTo, def.kind) then
			return false, "modifier not allowed: " .. tostring(mod.id)
		end
		if seen[mod.id] then
			return false, "duplicate modifier " .. mod.id
		end
		seen[mod.id] = true
		local v = mod.value
		if type(v) ~= "number" or v ~= v or v < m.min or v > m.max then
			return false, "modifier value out of range"
		end
		local k = (v - m.min) / m.step
		if math.abs(k - math.round(k)) > 1e-9 then
			return false, "modifier value is off-step"
		end
	end
	return true
end

return M
