-- Roller kit: the shared movement affordances (form swap, grapple, height-checked slam).
-- Cooldowns come from MovementConfig so tuning stays in one place.
local Config = require(script.Parent.Parent.MovementConfig)
local M = Config.M

return {
	{
		id = "kit.fold",
		displayName = "Fold",
		description = "Fold into a rolling sphere or unfold onto your feet. Keeps your velocity; needs headroom.",
		handler = "kit.form",
		cooldown = M.FormCooldown,
		input = "X",
	},
	{
		id = "kit.mooringLine",
		displayName = "Mooring Line",
		description = string.format("Hold to hook a surface within %g m and swing on the line. Let go to keep your momentum.", M.GrappleRange),
		handler = "kit.grapple",
		cooldown = M.GrappleCooldown,
		input = "RMB",
	},
	{
		id = "kit.tollDrop",
		displayName = "Toll Drop",
		description = "From at least 3.5 m up, rise, then steer with movement input as you drop. The impact launches anyone nearby.",
		handler = "kit.slam",
		cooldown = M.SlamCooldown,
		input = "Ctrl",
	},
}
