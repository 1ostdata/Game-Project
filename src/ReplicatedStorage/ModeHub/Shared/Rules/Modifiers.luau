-- Rule modifiers. Ordering: lower priority runs first, ties keep application order.
-- Priority bands: 0 core rules, 100 hero passives, 200 match modifiers, 300 round modifiers.
-- Stacking: scales multiply in order; the result is clamped to the mode's bounds before it is committed.
-- Cancellation: gate hooks (abilityEligibility, elimination) stop at the first refusal; a knockback hook
-- may set info.cancel to drop the effect. Cleanup: round modifiers are removed at round end, match
-- modifiers at match end, fighter modifiers on despawn (each calls its onRemove).
return {
	{ id = "core.status", displayName = "Status effects", description = "Frozen or stunned fighters can't use abilities.", priority = 0, scope = "global", hooks = "CoreStatus" },
	{ id = "mod.heavyTide", displayName = "Heavy Tide", description = "All knockback x1.6.", priority = 200, scope = "match", effects = { knockbackScale = 1.6 } },
	{ id = "mod.longWatch", displayName = "Long Watch", description = "Grapples stay attached until released or interrupted.", priority = 200, scope = "match", effects = { unlimitedGrapple = true } },
	{ id = "mod.quickBells", displayName = "Quick Bells", description = "Ability cooldowns x0.5.", priority = 200, scope = "match", effects = { cooldownScale = 0.5 } },
	{ id = "mod.stunningToll", displayName = "Stunning Toll", description = "Toll Drop impacts stun for 0.75 s.", priority = 210, scope = "match", effects = { stunOnSlamHit = 0.75 } },
	{ id = "mod.lowTide", displayName = "Low Tide", description = "Gravity x0.6 and jumps x1.2 this round.", priority = 300, scope = "round", effects = { gravityScale = 0.6, jumpScale = 1.2 } },
	{ id = "mod.safeVents", displayName = "Safe Vents", description = "Hazards stun for 1 s and push you out instead of eliminating.", priority = 310, scope = "round", effects = { hazardEffect = "stunPush" } },
	{ id = "hero.bellwether.bankedToll", displayName = "Banked Toll", description = "Bellwether passive.", priority = 100, scope = "fighter", hooks = "BankedToll" },
	{ id = "hero.bellwether.harborChime", displayName = "Harbor Chime", description = "Bellwether ultimate effect.", priority = 110, scope = "fighter", hooks = "HarborChime" },
}
