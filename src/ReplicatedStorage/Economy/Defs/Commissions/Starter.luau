-- Starter commission (Milestone 5, approved as a prototype on 2026-12-01; counts and rewards are EXPERIMENTAL).
-- A commission is a short list of steps. The server (Economy.Commissions) checks the current step and, when it is
-- done, claims it and pays its rewards in one transaction, so each step pays exactly once per profile.
--   autoStart = true   starts for every profile when it loads (talking to the giver is optional)
-- verify kinds:
--   { kind = "gathered", item = id, source = "base"|"pit", count = n }
--       quantity of that reward gathered while this step is current: "base" = what the player picked up
--       themselves, "pit" = the extra quantity their Pit added (counted inside the gathering transaction)
--   { kind = "installed", item = pitItemId, count = n }   that many of the item installed in the Pit right now
--   { kind = "effectLink", source = pitItemId, target = pitItemId }
--       the live Pit evaluation shows an active effect from a source item on a target item
-- rewards = { items = { id, ... }, currencies = { [id] = n }, stacks = { [id] = n } }
-- talk is what the giver says while the step is current; hint is the short tracker line.
return {
	{ id = "com.starter", name = "The Dormouse's Commission", giver = "npc.dormouse", autoStart = true,
		intro = "Mm? Oh, a new ball. The Hatter keeps losing his teacups in the garden. Help me tidy up and I'll see you get something to brew with.",
		outro = "Splendid. That's all I needed. What next is up to you: the March Hare's cart sells basic pieces, the garden's higher places hide rarer things, and something under glass won't wake up. Afraid of the dark, I think. Press K for your catalogue.",
		-- optional directions shown after the commission (Milestone 5 slice 2); none is a requirement or a waypoint
		ideas = {
			"Visit the March Hare's Tea Cart (striped canopy, a short roll from the spawn) for basic pieces.",
			"Reach the Tea Garden's higher spots: rarer finds live up there.",
			"Look at the sleeping mushrooms under glass. Nothing wakes them yet.",
			"Open the catalogue (K) to see what you've found and where things come from.",
		},
		steps = {
			{ id = "gather", title = "Gather Teacup Shards",
				hint = "Roll into the teacup tokens in the Tea Garden: east, over the bridge. Tokens come back after a short while.",
				talk = "The Tea Garden is east, over the bridge. Roll into the little teacup tokens. Eight shards of your own gathering, and I'll send you one of the Hatter's spare kettles.",
				verify = { kind = "gathered", item = "res.teacup_shard", source = "base", count = 8 },
				rewards = { items = { "pit.hatters_kettle" } } },
			{ id = "install", title = "Install your Kettle",
				hint = "Go to the Pit Hall (west, under the spout). Roll into your bay, press B, pick the Kettle, click a cell.",
				talk = "A kettle won't brew in your pocket. Your Pit is west, under the big spout. Roll into your bay and press B to build.",
				verify = { kind = "installed", item = "pit.hatters_kettle", count = 1 } },
			{ id = "bonus", title = "See your Pit at work",
				hint = "Gather in the Tea Garden again. A shard marked \"+1 Pit\" came from your Kettle, not from you.",
				talk = "Now gather again. Every so often you'll get a shard you didn't pick up yourself. That's your Pit working while you roll.",
				verify = { kind = "gathered", item = "res.teacup_shard", source = "pit", count = 1 },
				rewards = { items = { "pit.mushroom_lamp", "pit.hatters_kettle" } } },
			{ id = "arrange", title = "Light up a Kettle",
				hint = "Lamps like company. Try spots in build mode: the preview shows the change before you click. P shows totals.",
				talk = "Here, a lamp and another kettle. A lamp's glow only reaches so far. Where you put things matters more than having them.",
				verify = { kind = "effectLink", source = "pit.mushroom_lamp", target = "pit.hatters_kettle" },
				rewards = { currencies = { ["cur.marks"] = 20 } } },
		} },
}
