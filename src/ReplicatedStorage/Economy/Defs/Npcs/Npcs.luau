-- Guide characters (Milestone 5). EXPERIMENTAL names and lines; placeholder art is built by
-- ServerStorage.WorldTools.StarterAreaBuilder. A part in Workspace.World with the attribute NpcId = <id> is where
-- the character stands; players talk to it with F while their ball is within talkRadius studs.
-- shop = "<shop id>" makes F open that shop (Defs/Shops) instead of a conversation.
-- after = { ... } lines replace idle once every commission this character gives is finished.
return {
	{ id = "npc.dormouse", name = "The Dormouse", talkRadius = 18,
		idle = {
			"Zzz... oh! Is it tea time? No? Then it's gathering time.",
			"The garden is east. Your Pit is west, under the big spout. I stay in the middle. It's the comfiest.",
			"Every ball builds a different Pit. That's the fun of it, I'm told. I mostly nap.",
		},
		after = {
			"The March Hare's cart is the striped one, a short roll from here. Basic pieces, fair prices, no surprises in the box.",
			"The higher parts of the garden have rarer things. You'll need to bounce, or swing, to reach them.",
			"Those mushrooms under glass... they only stir in the light, I think. Nothing wakes them yet. Not yet.",
			"Press K for the catalogue. It tells you what you've found and where things come from. Not everything, mind.",
		} },
	{ id = "npc.march_hare", name = "The March Hare", talkRadius = 18, shop = "shop.tea_cart",
		idle = { "Clean cups, move down! Everything on this cart is exactly what it says. Mad, isn't it?" } },
}
