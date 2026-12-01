-- Placeholder stackable resources (EXPERIMENTAL names and rarities). Stackable items are stored as counts
-- and never carry modifiers.
return {
	{ id = "res.teacup_shard", name = "Teacup Shard", kind = "resource", stackable = true, tradable = true, rarity = "common", order = 1,
		description = "A chipped piece of a never-ending tea party." },
	{ id = "res.clockwork_gear", name = "Clockwork Gear", kind = "resource", stackable = true, tradable = true, rarity = "common", order = 2,
		description = "Still ticking, slightly late." },
	{ id = "res.looking_glass_sand", name = "Looking-Glass Sand", kind = "resource", stackable = true, tradable = true, rarity = "uncommon", order = 3,
		description = "Falls upward when nobody is watching." },
}
