-- Sandbox-only test loadout: Bellwether with a form swap (Roll <-> Crab/walker) on X, used to exercise the
-- Roll -> Crab momentum cutoff. sandboxOnly keeps it out of hub selection and Ringfall; F and Q stay unbound.
local base = require(script.Parent.Bellwether)
local def = table.clone(base)
def.id = "hero.bellwether.formtest"
def.displayName = "Bellwether (form test)"
def.sandboxOnly = true
def.order = 99
def.locomotion = { defaultForm = "Roll", forms = { "Roll", "Walk" } }
def.slots = table.clone(base.slots)
def.slots.Secondary = "kit.fold"
return def
