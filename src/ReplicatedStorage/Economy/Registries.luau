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

R.Currencies:loadFolder(Defs:WaitForChild("Currencies"))
R.Items:loadFolder(Defs:WaitForChild("Items"))
R.Modifiers:loadFolder(Defs:WaitForChild("Modifiers"))
R.LootTables:loadFolder(Defs:WaitForChild("LootTables"))
R.NodeTypes:loadFolder(Defs:WaitForChild("NodeTypes"))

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

return R
