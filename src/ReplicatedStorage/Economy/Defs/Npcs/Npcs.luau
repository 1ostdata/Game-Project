-- Guide characters (Milestone 5). EXPERIMENTAL names and lines; placeholder art is built by
-- ServerStorage.WorldTools.StarterAreaBuilder. A part in Workspace.World with the attribute NpcId = <id> is where
-- the character stands; players talk to it with F while their ball is within talkRadius studs.
return {
	{ id = "npc.dormouse", name = "The Dormouse", talkRadius = 18,
		idle = {
			"Zzz... oh! Is it tea time? No? Then it's gathering time.",
			"The garden is east. Your Pit is west, under the big spout. I stay in the middle. It's the comfiest.",
			"Every ball builds a different Pit. That's the fun of it, I'm told. I mostly nap.",
		} },
}
