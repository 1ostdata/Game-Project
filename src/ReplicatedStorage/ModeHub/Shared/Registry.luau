-- Registry: an append-only registry of immutable definitions keyed by stable string IDs.
-- Registering a new hero, mode, ability, or rule never requires editing the core loops.
local Registry = {}
Registry.__index = Registry

function Registry.new(kind: string)
	return setmetatable({ kind = kind, items = {} }, Registry)
end

function Registry:register(def)
	assert(type(def) == "table", self.kind .. ": definition must be a table")
	assert(type(def.id) == "string" and def.id ~= "", self.kind .. ": definition needs a string id")
	assert(self.items[def.id] == nil, self.kind .. ": duplicate id " .. def.id)
	self.items[def.id] = table.freeze(def)
end

function Registry:get(id: string)
	return self.items[id]
end

function Registry:list()
	local out = {}
	for _, def in self.items do
		table.insert(out, def)
	end
	table.sort(out, function(a, b)
		local oa, ob = a.order or 100, b.order or 100
		if oa ~= ob then
			return oa < ob
		end
		return a.id < b.id
	end)
	return out
end

-- Each ModuleScript in the folder returns one definition (has .id) or a list of definitions.
function Registry:loadFolder(folder: Instance)
	for _, child in folder:GetChildren() do
		if child:IsA("ModuleScript") then
			local result = require(child)
			if type(result) == "table" and type(result.id) == "string" then
				self:register(result)
			elseif type(result) == "table" then
				for _, def in result do
					self:register(def)
				end
			end
		end
	end
end

return Registry
