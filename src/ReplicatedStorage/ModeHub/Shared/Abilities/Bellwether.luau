-- Bellwether's own abilities. Behaviour lives in registered handlers and rule hooks;
-- these entries are the data the server and client agree on.
return {
	{
		id = "bellwether.resonance",
		displayName = "Resonance",
		description = "Rolling at 15 m/s or faster sets your bell Ringing. Touching an enemy while Ringing lands a Peal that knocks them away.",
		handler = "passive.empowered",
		cooldown = 0,
		passive = true,
	},
	{
		id = "bellwether.bankedToll",
		displayName = "Banked Toll",
		description = "Toll Drop spends your rolling speed: each m/s above 10 when you drop adds 0.5 m/s of upward launch to the impact. Keep your speed for a Peal, or cash it in from above.",
		handler = "passive.none",
		cooldown = 0,
		passive = true,
		params = { perMs = 0.5 },
	},
	{
		id = "bellwether.harborChime",
		displayName = "Harbor Chime",
		description = "For 5 s your Peals hit 50% harder, and every Peal rings the bell, cutting 1 s off Mooring Line's cooldown.",
		handler = "ult.chime",
		cooldown = 0,
		input = "Q",
		params = { duration = 5, knockbackScale = 1.5, grappleRefund = 1 },
	},
}
