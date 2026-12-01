-- Validate: checks economy definitions. Registries assert these on load (a bad definition stops the server
-- in Studio instead of corrupting saves later); the tests call them directly with broken data.
-- Each check returns ok, errorMessage.
local Balance = require(script.Parent.Balance)

local V = {}
V.KINDS = table.freeze({ resource = true, pitItem = true, equipment = true })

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
	return true
end

return V
