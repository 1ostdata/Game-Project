-- Shops (Milestone 5, slice 2; approved as a prototype on 2026-12-01, D-036; prices EXPERIMENTAL).
-- A shop belongs to a guide character (Defs/Npcs: shop = "<shop id>"); players browse it with F near that character.
-- Each offer sells one unique item with a FIXED, disclosed modifier list (mods = {} means no modifiers): what the
-- player sees is exactly what they get, never a paid random roll.
--   { id = "offer id", item = itemId, mods = { { id = modifierId, value = n }, ... }, price = { [currency or stackable
--     resource id] = n, ... }, why = "one line on what it is good for" }
-- To add an offer: add a line here; the server (ShopService), the catalogue's "where to get it" and the shop panel
-- all read this file. Prices are checked again by the server on every purchase.
return {
	{ id = "shop.tea_cart", name = "The March Hare's Tea Cart", keeper = "npc.march_hare",
		offers = {
			{ id = "lamp", item = "pit.mushroom_lamp", mods = {}, price = { ["cur.marks"] = 25, ["res.teacup_shard"] = 10 },
				why = "Boosts agricultural pieces it touches. A second Lamp lets two Kettles share light." },
			{ id = "kettle", item = "pit.hatters_kettle", mods = {}, price = { ["cur.marks"] = 30, ["res.teacup_shard"] = 15 },
				why = "Another producer: more Teacup Shards from every pickup, more for Lamps to boost." },
			{ id = "slab", item = "pit.checkerboard_slab", mods = {}, price = { ["cur.marks"] = 15, ["res.teacup_shard"] = 10 },
				why = "A 2x2 base to build upward on. Pieces on upper layers need something under them." },
			{ id = "cabinet", item = "pit.looking_glass_cabinet", mods = {}, price = { ["cur.marks"] = 40 },
				why = "Stores 6 items inside your Pit, so spare variants stay safe and out of the way." },
		} },
}
