-- Placeholder Pit items (EXPERIMENTAL). Each one is a unique instance with its own ID and modifiers.
-- footprint: Pit grid cells along x and z, plus height in levels (h). Effects are not simulated until the
-- Pit effects milestone; for now modifiers are data on each instance.
return {
	{ id = "pit.melting_clock", name = "Melting Clock", kind = "pitItem", stackable = false, tradable = true, rarity = "uncommon", order = 10,
		footprint = { x = 2, z = 2, h = 1 }, modifierSlots = { min = 0, max = 2 }, modifierPool = { "mod.swift", "mod.bountiful" },
		tags = { "industrial" }, description = "Drips time into whatever sits beneath it." },
	{ id = "pit.hatters_kettle", name = "Hatter's Kettle", kind = "pitItem", stackable = false, tradable = true, rarity = "common", order = 11,
		footprint = { x = 1, z = 1, h = 1 }, modifierSlots = { min = 0, max = 1 }, modifierPool = { "mod.swift", "mod.bountiful" },
		tags = { "agricultural" }, description = "Always brewing, never quite tea." },
	{ id = "pit.red_queen_tower", name = "Red Queen's Tower", kind = "pitItem", stackable = false, tradable = true, rarity = "rare", order = 12,
		footprint = { x = 1, z = 2, h = 3 }, modifierSlots = { min = 1, max = 3 }, modifierPool = { "mod.swift", "mod.bountiful", "mod.curious" },
		tags = { "commercial" }, description = "Runs as fast as it can to stay in the same place." },
	{ id = "pit.founders_lantern", name = "Founder's Lantern", kind = "pitItem", stackable = false, tradable = false, rarity = "common", order = 13,
		footprint = { x = 1, z = 1, h = 1 }, modifierSlots = { min = 0, max = 0 }, modifierPool = {},
		tags = {}, description = "Bound to its owner. Exists to exercise untradable items." },
}
