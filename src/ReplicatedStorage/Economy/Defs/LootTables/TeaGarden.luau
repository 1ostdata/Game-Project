-- Loot tables for the Tea Garden (Milestone 2). EXPERIMENTAL: every weight and amount here is a placeholder
-- until the creative director approves the economy numbers.
-- A table has pools; each pool is rolled `rolls` times and picks one entry by weight. An entry gives exactly one
-- of: currency (min..max), stack (a stackable item, min..max), item (one unique Pit item), or nothing.
-- Harder spots (higher tier) roll better tables.
return {
	{ id = "loot.tg_ground", pools = {
		{ rolls = 1, entries = {
			{ weight = 70, stack = "res.teacup_shard", min = 1, max = 2 },
			{ weight = 30, currency = "cur.marks", min = 1, max = 3 },
		} },
	} },
	{ id = "loot.tg_hop", pools = {
		{ rolls = 1, entries = {
			{ weight = 50, stack = "res.teacup_shard", min = 2, max = 3 },
			{ weight = 40, currency = "cur.marks", min = 3, max = 5 },
			{ weight = 10, stack = "res.clockwork_gear", min = 1, max = 1 },
		} },
	} },
	{ id = "loot.tg_ledge", pools = {
		{ rolls = 2, entries = {
			{ weight = 50, stack = "res.clockwork_gear", min = 1, max = 2 },
			{ weight = 40, currency = "cur.marks", min = 4, max = 8 },
			{ weight = 10, stack = "res.teacup_shard", min = 2, max = 4 },
		} },
	} },
	{ id = "loot.tg_tower", pools = {
		{ rolls = 2, entries = {
			{ weight = 30, stack = "res.looking_glass_sand", min = 1, max = 1 },
			{ weight = 40, stack = "res.clockwork_gear", min = 2, max = 3 },
			{ weight = 30, currency = "cur.marks", min = 8, max = 12 },
		} },
		{ rolls = 1, entries = {
			{ weight = 5, item = "pit.hatters_kettle" },
			{ weight = 95, nothing = true },
		} },
	} },
	{ id = "loot.tg_island", pools = {
		{ rolls = 2, entries = {
			{ weight = 40, stack = "res.looking_glass_sand", min = 1, max = 2 },
			{ weight = 30, stack = "res.clockwork_gear", min = 2, max = 4 },
			{ weight = 30, currency = "cur.marks", min = 12, max = 20 },
		} },
		{ rolls = 1, entries = {
			{ weight = 8, item = "pit.melting_clock" },
			{ weight = 2, item = "pit.red_queen_tower" },
			{ weight = 90, nothing = true },
		} },
	} },
	{ id = "loot.tg_cocoon", pools = {
		{ rolls = 1, entries = {
			{ weight = 100, currency = "cur.marks", min = 15, max = 25 },
		} },
		{ rolls = 1, entries = {
			{ weight = 50, stack = "res.looking_glass_sand", min = 1, max = 1 },
			{ weight = 50, nothing = true },
		} },
	} },
	{ id = "loot.tg_burrow", pools = {
		{ rolls = 1, entries = {
			{ weight = 100, stack = "res.clockwork_gear", min = 2, max = 4 },
		} },
		{ rolls = 1, entries = {
			{ weight = 10, item = "pit.hatters_kettle" },
			{ weight = 90, nothing = true },
		} },
	} },
}
