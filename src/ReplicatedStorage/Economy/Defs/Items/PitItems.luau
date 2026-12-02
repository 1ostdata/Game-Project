-- Placeholder Pit items (EXPERIMENTAL). Each one is a unique instance with its own ID and modifiers.
-- footprint: Pit grid cells along x and z, plus height in levels (h). Effects are not simulated until the
-- Pit effects milestone; for now modifiers are data on each instance.
-- storage = { slots = n }: the item is a container that holds n unique items while installed (Milestone 3).
-- effects (Milestone 4, evaluated by Economy.PitEffects while the item is installed; all numbers EXPERIMENTAL):
--   { kind = "produce", stat = "yield.<currency or resource id>", base = pp }
--       adds percentage points to that gathering reward (Bountiful adds flat pp, Swift scales it)
--   { kind = "amplify", target = "self"|"adjacent"|"above"|"below"|"radius"|"global", percent = n,
--     radius = cells (radius only), tags = { ... } (only targets with one of these tags),
--     condition = { minNeighbors = n, tags = { ... } } (only active with that many touching items) }
--       multiplies the output of eligible producers (never other amplifiers); Swift scales the percent
-- Curiosity Catalogue (Milestone 5, slice 2; texts EXPERIMENTAL):
--   devOnly = true      prototype or developer item: not obtainable in normal play (hidden from the catalogue
--                       unless owned, and then labelled as a prototype)
--   catalogue = { hint = "...", possibility = "..." }
--       hint: shown instead of details while a drop-only item is still undiscovered
--       possibility: a short line about what the item might be good for; must not promise missing mechanics
-- Where an item comes from is never written here: the catalogue derives it from loot tables, commissions and shops.
return {
	{ id = "pit.melting_clock", name = "Melting Clock", kind = "pitItem", stackable = false, tradable = true, rarity = "uncommon", order = 10,
		footprint = { x = 2, z = 2, h = 1 }, modifierSlots = { min = 0, max = 2 }, modifierPool = { "mod.swift", "mod.bountiful" },
		tags = { "industrial" }, description = "Drips time into whatever sits beneath it.",
		effects = { { kind = "amplify", target = "below", percent = 40 } },
		catalogue = { hint = "Something ticks where the garden's crowns float.", possibility = "Time drips downward. What sits beneath it matters." } },
	{ id = "pit.hatters_kettle", name = "Hatter's Kettle", kind = "pitItem", stackable = false, tradable = true, rarity = "common", order = 11,
		footprint = { x = 1, z = 1, h = 1 }, modifierSlots = { min = 0, max = 1 }, modifierPool = { "mod.swift", "mod.bountiful" },
		tags = { "agricultural" }, description = "Always brewing, never quite tea.",
		effects = { { kind = "produce", stat = "yield.res.teacup_shard", base = 10 } },
		catalogue = { possibility = "More kettles, more tea. Where they sit decides how much." } },
	{ id = "pit.red_queen_tower", name = "Red Queen's Tower", kind = "pitItem", stackable = false, tradable = true, rarity = "rare", order = 12,
		footprint = { x = 1, z = 2, h = 3 }, modifierSlots = { min = 1, max = 3 }, modifierPool = { "mod.swift", "mod.bountiful", "mod.curious" },
		tags = { "commercial" }, description = "Runs as fast as it can to stay in the same place.",
		effects = { { kind = "amplify", target = "global", percent = 10 } },
		catalogue = { hint = "A tall shape, glimpsed very rarely where the crowns float.", possibility = "Its reach is wide but thin." } },
	{ id = "pit.founders_lantern", name = "Founder's Lantern", kind = "pitItem", stackable = false, tradable = false, rarity = "common", order = 13,
		footprint = { x = 1, z = 1, h = 1 }, modifierSlots = { min = 0, max = 0 }, modifierPool = {},
		tags = {}, description = "Bound to its owner. Exists to exercise untradable items.", devOnly = true },
	-- Milestone 3 prototypes (EXPERIMENTAL)
	{ id = "pit.looking_glass_cabinet", name = "Looking-Glass Cabinet", kind = "pitItem", stackable = false, tradable = true, rarity = "uncommon", order = 14,
		footprint = { x = 1, z = 1, h = 2 }, modifierSlots = { min = 0, max = 0 }, modifierPool = {}, storage = { slots = 6 },
		tags = { "storage" }, description = "Whatever goes in comes out the other way round. Holds 6 items.",
		catalogue = { possibility = "Keeps spare variants in your Pit without taking up the grid they would." } },
	{ id = "pit.checkerboard_slab", name = "Checkerboard Slab", kind = "pitItem", stackable = false, tradable = true, rarity = "common", order = 15,
		footprint = { x = 2, z = 2, h = 1 }, modifierSlots = { min = 0, max = 0 }, modifierPool = {},
		tags = { "structure" }, description = "A sturdy square of board to build upon.",
		catalogue = { possibility = "Something to stand things on. Some pieces work best stacked." } },
	{ id = "pit.mushroom_lamp", name = "Mushroom Lamp", kind = "pitItem", stackable = false, tradable = true, rarity = "common", order = 16,
		footprint = { x = 1, z = 1, h = 2 }, modifierSlots = { min = 0, max = 1 }, modifierPool = { "mod.curious" },
		tags = { "agricultural" }, description = "Glows brighter the more curious you are.",
		effects = { { kind = "amplify", target = "adjacent", tags = { "agricultural" }, percent = 20 } },
		catalogue = { possibility = "Things that sleep in the dark might notice its glow, one day." } },
	-- Milestone 4 dev-grant-only prototypes (not in any loot table; EXPERIMENTAL)
	{ id = "pit.tick_tock_gearworks", name = "Tick-Tock Gearworks", kind = "pitItem", stackable = false, tradable = true, rarity = "uncommon", order = 17,
		footprint = { x = 2, z = 1, h = 1 }, modifierSlots = { min = 0, max = 1 }, modifierPool = { "mod.swift", "mod.bountiful" },
		tags = { "industrial" }, description = "Ticks harder in good company: +50 % with 2 industrial neighbours.", devOnly = true,
		effects = {
			{ kind = "produce", stat = "yield.res.clockwork_gear", base = 8 },
			{ kind = "amplify", target = "self", percent = 50, condition = { minNeighbors = 2, tags = { "industrial" } } },
		} },
	{ id = "pit.teacup_press", name = "Teacup Press", kind = "pitItem", stackable = false, tradable = true, rarity = "common", order = 18,
		footprint = { x = 1, z = 1, h = 1 }, modifierSlots = { min = 0, max = 1 }, modifierPool = { "mod.swift", "mod.bountiful" },
		tags = { "commercial" }, description = "Presses spare tea into coin.", devOnly = true,
		effects = { { kind = "produce", stat = "yield.cur.marks", base = 6 } } },
}
