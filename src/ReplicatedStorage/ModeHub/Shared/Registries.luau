-- Registries: loads every definition from the Abilities, Heroes, Modes, and Rules folders and
-- cross-checks references. To add a hero, mode, ability, or modifier, drop a ModuleScript into
-- the matching folder (plus a server handler/hook module if it needs new behaviour).
local Shared = script.Parent
local Registry = require(Shared.Registry)

local R = {}
R.Abilities = Registry.new("Ability")
R.Heroes = Registry.new("Hero")
R.Modes = Registry.new("Mode")
R.Rules = Registry.new("Rule")

R.Abilities:loadFolder(Shared:WaitForChild("Abilities"))
R.Heroes:loadFolder(Shared:WaitForChild("Heroes"))
R.Modes:loadFolder(Shared:WaitForChild("Modes"))
R.Rules:loadFolder(Shared:WaitForChild("Rules"))

local SLOTS = { Primary = true, Secondary = true, Mobility = true, Utility = true, Ultimate = true }

-- Spawn form for a hero ("Walk" unless its locomotion says otherwise).
function R.defaultForm(hero): string
	return (hero and hero.locomotion and hero.locomotion.defaultForm) or "Walk"
end

for _, hero in R.Heroes:list() do
	local df = R.defaultForm(hero)
	assert(df == "Walk" or df == "Roll", ("hero %s: bad defaultForm %s"):format(hero.id, tostring(df)))
	for slot, abilityId in hero.slots do
		assert(SLOTS[slot], ("hero %s: unknown slot %s"):format(hero.id, tostring(slot)))
		assert(R.Abilities:get(abilityId), ("hero %s: slot %s references unknown ability %s"):format(hero.id, slot, abilityId))
	end
	for _, abilityId in hero.passives do
		assert(R.Abilities:get(abilityId), ("hero %s: unknown passive %s"):format(hero.id, abilityId))
	end
	for _, ruleId in hero.ruleHooks or {} do
		local rule = R.Rules:get(ruleId)
		assert(rule and rule.scope == "fighter", ("hero %s: rule hook %s must be a fighter-scope modifier"):format(hero.id, ruleId))
	end
end

for _, mode in R.Modes:list() do
	assert(R.Heroes:get(mode.defaultHero), ("mode %s: unknown default hero %s"):format(mode.id, mode.defaultHero))
	local function checkMods(list, scope)
		for _, id in list or {} do
			local rule = R.Rules:get(id)
			assert(rule, ("mode %s: unknown modifier %s"):format(mode.id, id))
			assert(rule.scope == scope, ("mode %s: modifier %s is %s-scope, expected %s"):format(mode.id, id, rule.scope, scope))
		end
	end
	checkMods(mode.modifiers, "match")
	for _, list in mode.roundModifiers or {} do
		checkMods(list, "round")
	end
	for _, preset in mode.presets or {} do
		checkMods(preset.modifiers, "match")
		for _, list in preset.roundModifiers or {} do
			checkMods(list, "round")
		end
	end
end

return R
