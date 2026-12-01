--!strict
-- Types: the typed contracts for heroes, abilities, modes, and rule modifiers.
-- Definitions are immutable data (frozen on registration). Runtime state such as cooldowns,
-- charges, and effects lives on the server's per-fighter session, never in these tables.

export type SlotName = "Primary" | "Secondary" | "Mobility" | "Utility" | "Ultimate"

export type AbilityDefinition = {
	id: string, -- stable ID, e.g. "kit.mooringLine"
	displayName: string,
	description: string,
	handler: string, -- registered handler ID (server AbilityHandlers; optional client predictor)
	cooldown: number, -- seconds, before rule scaling (0 = none)
	charges: number?, -- default 1
	passive: boolean?, -- passives have no input
	input: string?, -- input label for UI
	params: { [string]: any }?,
	order: number?,
}

export type CosmeticPart = {
	name: string,
	form: "Roll" | "Walk" | "Both",
	shape: "Ball" | "Block" | "Cylinder",
	size: Vector3, -- meters
	offset: CFrame, -- meters, relative to the collider centre (or to RollShell when spin = true)
	color: Color3,
	material: Enum.Material,
	spinRoot: boolean?, -- the rolling shell other spinning parts attach to (named "RollShell")
	spin: boolean?, -- rotates with the shell
}

export type HeroDefinition = {
	id: string, -- stable ID, e.g. "hero.bellwether"
	displayName: string,
	title: string,
	lore: string,
	identity: {
		silhouette: string,
		palette: { [string]: Color3 },
		cosmetics: { CosmeticPart },
	},
	stats: { health: number, movementOverrides: { [string]: number }? }, -- overrides in SI units
	locomotion: { defaultForm: "Roll" | "Walk", forms: { string } }?, -- default: walker spawn, both forms
	passives: { string }, -- ability IDs
	slots: { Primary: string?, Secondary: string?, Mobility: string?, Utility: string?, Ultimate: string? },
	ultimate: { chargeMax: number, perBoop: number, perSlamHit: number, perSecond: number }?,
	ruleHooks: { string }?, -- rule modifier IDs applied to this fighter (fighter scope)
	order: number?,
}

export type ModeRules = {
	teams: "ffa",
	minPlayers: number,
	maxPlayers: number,
	livesPerRound: number,
	roundsToWin: number,
	maxRounds: number,
	lobbyCountdown: number,
	freezeSeconds: number,
	roundEndSeconds: number,
	matchEndSeconds: number,
	elimination: { ringOut: boolean, hazard: boolean },
	hazardDefault: string,
	simultaneousFinal: "draw",
	disconnect: "eliminate",
	lateJoin: "nextMatch",
	insufficientPlayers: "endMatch",
}

export type HubEntry = { id: string, label: string, preset: string?, studioOnly: boolean? }

export type ModeDefinition = {
	id: string,
	displayName: string,
	tagline: string,
	arena: string, -- Workspace.ModeHub.Arenas child name
	defaultHero: string,
	allowedHeroes: { string },
	rules: ModeRules,
	modifiers: { string }, -- match-scope rule modifier IDs
	roundModifiers: { [number]: { string } },
	presets: { [string]: { modifiers: { string }?, roundModifiers: { [number]: { string } }? } }?,
	bounds: { [string]: any },
	hubEntries: { HubEntry },
	order: number?,
}

-- Rule hook points (server-owned). Value hooks transform and return a value; gate hooks return
-- (allowed, reason); notify hooks return nothing.
--   onRoundStart, onRoundEnd, onSpawn, impact            -> notify
--   abilityEligibility, elimination                       -> gate (first false cancels)
--   movementParams, cooldown, knockback, hazardEntry      -> value pipeline
export type ModifierDefinition = {
	id: string,
	displayName: string,
	description: string?,
	priority: number, -- lower runs first; ties keep application order
	scope: "global" | "match" | "round" | "fighter",
	effects: { [string]: any }?, -- data effects: knockbackScale, gravityScale, jumpScale, cooldownScale, stunOnSlamHit, hazardEffect
	hooks: string?, -- server RuleHooks module name for code hooks
}

return {}
