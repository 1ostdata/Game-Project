-- Ringfall (development label: "Wrecking Sumo Ball").
-- Default rules, read top to bottom:
--   free-for-all, 2 to 6 players, one life per round, last fighter on the ring wins the round;
--   falling off the ring or touching the Brine Vent eliminates you;
--   if the last fighters are all eliminated in the same server tick, the round is a draw (no point);
--   first to 2 round wins, at most 3 rounds, then everyone returns to the Pier;
--   leaving or disconnecting mid-round counts as an elimination (scored once) and removes you
--   from later rounds; if fewer than 2 fighters remain, the match ends and the survivor wins by forfeit;
--   players who queue while a match is running join the next match.
local Config = require(script.Parent.Parent.MovementConfig)
return {
	id = "mode.ringfall",
	displayName = "Ringfall",
	tagline = "Knock everyone off the ring. Last bell rolling wins.",
	arena = "RingfallArena",
	defaultHero = "hero.bellwether",
	allowedHeroes = { "hero.bellwether" },
	rules = Config.RingfallRules,
	modifiers = {}, -- default Ringfall runs with no modifiers
	roundModifiers = {},
	presets = {
		-- test preset: two composable modifiers; Low Tide is round-scoped so it must reset after round 2
		squall = { modifiers = { "mod.heavyTide" }, roundModifiers = { [2] = { "mod.lowTide" } } },
	},
	bounds = Config.RuleBounds,
	hubEntries = {
		{ id = "ringfall", label = "Ringfall" },
		{ id = "ringfall.squall", label = "Ringfall: Squall (test preset)", preset = "squall", studioOnly = true },
	},
	order = 1,
}
