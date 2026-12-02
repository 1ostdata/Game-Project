-- Economy registries: currencies, items and modifiers loaded from the Defs folders and validated on load.
-- To add content, drop a ModuleScript that returns one definition or a list into the matching Defs folder.
-- Reuses the movement project's append-only Registry (frozen definitions keyed by string id).
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Registry = require(ReplicatedStorage:WaitForChild("ModeHub"):WaitForChild("Shared"):WaitForChild("Registry"))
local Validate = require(script.Parent:WaitForChild("Validate"))
local Defs = script.Parent:WaitForChild("Defs")

local R = {}
R.Currencies = Registry.new("Currency")
R.Items = Registry.new("Item")
R.Modifiers = Registry.new("Modifier")
R.LootTables = Registry.new("LootTable")
R.NodeTypes = Registry.new("NodeType")
R.Npcs = Registry.new("Npc") -- Milestone 5: guide characters
R.Commissions = Registry.new("Commission") -- Milestone 5: short, data-driven guided tasks
R.Shops = Registry.new("Shop") -- Milestone 5 slice 2: fixed-offer guide shops

R.Currencies:loadFolder(Defs:WaitForChild("Currencies"))
R.Items:loadFolder(Defs:WaitForChild("Items"))
R.Modifiers:loadFolder(Defs:WaitForChild("Modifiers"))
R.LootTables:loadFolder(Defs:WaitForChild("LootTables"))
R.NodeTypes:loadFolder(Defs:WaitForChild("NodeTypes"))
R.Npcs:loadFolder(Defs:WaitForChild("Npcs"))
R.Commissions:loadFolder(Defs:WaitForChild("Commissions"))
R.Shops:loadFolder(Defs:WaitForChild("Shops"))

for _, def in R.Currencies:list() do
	assert(Validate.currency(def))
end
for _, def in R.Modifiers:list() do
	assert(Validate.modifier(def))
end
for _, def in R.Items:list() do
	assert(Validate.item(def, R.Modifiers))
	assert(Validate.effects(def, R))
end
for _, def in R.LootTables:list() do
	assert(Validate.lootTable(def, R))
end
for _, def in R.NodeTypes:list() do
	assert(Validate.nodeType(def, R))
end
for _, def in R.Npcs:list() do
	assert(Validate.npc(def))
end
for _, def in R.Commissions:list() do
	assert(Validate.commission(def, R))
end
for _, def in R.Shops:list() do
	assert(Validate.shop(def, R))
end

return R
