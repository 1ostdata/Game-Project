-- Bellwether: launch hero for Ringfall. Original character, cosmetics built from primitives.
local BRASS = Color3.fromRGB(196, 150, 72)
local BRASS_DARK = Color3.fromRGB(130, 96, 48)
local PATINA = Color3.fromRGB(70, 168, 150)
local ROPE = Color3.fromRGB(206, 182, 132)
local LAMP = Color3.fromRGB(255, 214, 120)
local IRON = Color3.fromRGB(52, 54, 60)

local function ring(y: number): CFrame
	return CFrame.new(0, y, 0) * CFrame.Angles(0, 0, math.rad(90))
end

return {
	id = "hero.bellwether",
	displayName = "Bellwether",
	title = "The Fog-Bell of Saltmere",
	lore = "Cast to ring fog warnings over the drowned harbor of Saltmere, Bellwether outlived the keepers who tuned it. "
		.. "It taught itself to fold shut and roll the coast road, and found that the faster it rolls, the louder it rings. "
		.. "Now it rolls the pier circuits, tolling rivals off the edge.",
	identity = {
		silhouette = "A squat brass bell standing on its lip on two iron feet, a single lamp eye and a coil of mooring rope around its waist; it folds shut into a sphere banded in sea-green patina.",
		palette = { brass = BRASS, patina = PATINA, rope = ROPE, lamp = LAMP },
		cosmetics = {
			-- walker form: a bell standing on its lip
			{ name = "WalkerBody", form = "Walk", shape = "Ball", size = Vector3.new(1.5, 1.5, 1.5), offset = CFrame.new(0, 0.05, 0), color = BRASS, material = Enum.Material.Metal },
			{ name = "WalkerLip", form = "Walk", shape = "Cylinder", size = Vector3.new(0.2, 1.72, 1.72), offset = ring(-0.42), color = BRASS_DARK, material = Enum.Material.Metal },
			{ name = "WalkerRope", form = "Walk", shape = "Cylinder", size = Vector3.new(0.14, 1.58, 1.58), offset = ring(0.18), color = ROPE, material = Enum.Material.Fabric },
			{ name = "WalkerCrown", form = "Walk", shape = "Block", size = Vector3.new(0.34, 0.34, 0.2), offset = CFrame.new(0, 0.82, 0), color = BRASS_DARK, material = Enum.Material.Metal },
			{ name = "WalkerLamp", form = "Walk", shape = "Ball", size = Vector3.new(0.36, 0.36, 0.36), offset = CFrame.new(0, 0.22, -0.66), color = LAMP, material = Enum.Material.Neon },
			{ name = "WalkerFootL", form = "Walk", shape = "Block", size = Vector3.new(0.26, 0.3, 0.42), offset = CFrame.new(-0.36, -0.62, -0.06), color = IRON, material = Enum.Material.Metal },
			{ name = "WalkerFootR", form = "Walk", shape = "Block", size = Vector3.new(0.26, 0.3, 0.42), offset = CFrame.new(0.36, -0.62, -0.06), color = IRON, material = Enum.Material.Metal },
			-- roll form: the bell folded shut
			{ name = "RollShell", form = "Roll", shape = "Ball", size = Vector3.new(2.16, 2.16, 2.16), offset = CFrame.identity, color = BRASS, material = Enum.Material.Metal, spinRoot = true },
			{ name = "RollBand", form = "Roll", shape = "Cylinder", size = Vector3.new(0.34, 2.19, 2.19), offset = CFrame.identity, color = PATINA, material = Enum.Material.SmoothPlastic, spin = true },
			{ name = "RollLamp", form = "Roll", shape = "Ball", size = Vector3.new(0.42, 0.42, 0.42), offset = CFrame.new(0, 0, -0.98), color = LAMP, material = Enum.Material.Neon, spin = true },
		},
	},
	-- movementOverrides is empty: Bellwether's feel lives in MovementConfig (BELLWETHER FEEL section)
	stats = { health = 100, movementOverrides = {} },
	-- Bellwether is always the bell: it spawns rolled up and has no form swap. Other heroes can declare
	-- { defaultForm = "Walk", forms = { "Walk", "Roll" } } and put kit.fold in a slot.
	locomotion = { defaultForm = "Roll", forms = { "Roll" } },
	passives = { "bellwether.resonance", "bellwether.bankedToll" },
	slots = {
		-- Primary is intentionally empty (Ringfall has no weapons); Secondary is empty because
		-- Bellwether never leaves ball form.
		Mobility = "kit.mooringLine",
		Utility = "kit.tollDrop",
	},
	ruleHooks = { "hero.bellwether.bankedToll" },
	order = 1,
}
