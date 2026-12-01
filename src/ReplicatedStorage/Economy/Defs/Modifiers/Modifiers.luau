-- Placeholder instance modifiers (EXPERIMENTAL ranges and weights). A value rolls as min + step * k.
-- weight: relative chance of being picked from an item's modifierPool.
return {
	{ id = "mod.swift", name = "Swift", stat = "productionSpeed", unit = "percent", min = 5, max = 15, step = 1, weight = 10, appliesTo = { "pitItem" } },
	{ id = "mod.bountiful", name = "Bountiful", stat = "outputBonus", unit = "flat", min = 1, max = 3, step = 1, weight = 6, appliesTo = { "pitItem" } },
	{ id = "mod.curious", name = "Curious", stat = "discoveryChance", unit = "percent", min = 2, max = 6, step = 1, weight = 2, appliesTo = { "pitItem" } },
}
