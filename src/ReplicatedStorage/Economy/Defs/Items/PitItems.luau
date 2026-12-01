-- Placeholder Pit items (EXPERIMENTAL). Each one is a unique instance with its own ID and modifiers.
-- footprint: Pit grid cells along x and z, plus height in levels (h). Effects are not simulated until the
-- Pit effects milestone; for now modifiers are data on each instance.
-- storage = { slots = n }: the item is a container that holds n unique items while installed (Milestone 3).
-- effects: optional list reserved for the synergy engine ({ kind = "local"|"spatial"|"global"|"vertical"|
-- "conditional"|"transformative", ... }); validated for shape only, not evaluated yet.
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
	-- Milestone 3 prototypes (EXPERIMENTAL)
	{ id = "pit.looking_glass_cabinet", name = "Looking-Glass Cabinet", kind = "pitItem", stackable = false, tradable = true, rarity = "uncommon", order = 14,
		footprint = { x = 1, z = 1, h = 2 }, modifierSlots = { min = 0, max = 0 }, modifierPool = {}, storage = { slots = 6 },
		tags = { "storage" }, description = "Whatever goes in comes out the other way round. Holds 6 items." },
	{ id = "pit.checkerboard_slab", name = "Checkerboard Slab", kind = "pitItem", stackable = false, tradable = true, rarity = "common", order = 15,
		footprint = { x = 2, z = 2, h = 1 }, modifierSlots = { min = 0, max = 0 }, modifierPool = {},
		tags = { "structure" }, description = "A sturdy square of board to build upon." },
	{ id = "pit.mushroom_lamp", name = "Mushroom Lamp", kind = "pitItem", stackable = false, tradable = true, rarity = "common", order = 16,
		footprint = { x = 1, z = 1, h = 2 }, modifierSlots = { min = 0, max = 1 }, modifierPool = { "mod.curious" },
		tags = { "agricultural" }, description = "Glows brighter the more curious you are." },
}
