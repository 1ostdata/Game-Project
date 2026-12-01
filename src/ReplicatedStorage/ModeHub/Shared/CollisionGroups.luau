-- CollisionGroups: group names, the explicit collision matrix, and query filters.
-- Query filters are defined separately from physical collision so cosmetics never block
-- ground probes, grapple casts, or swap clearance checks.
local PhysicsService = game:GetService("PhysicsService")

local CG = {}
CG.Arena = "Arena"
CG.Fighter = "Fighter"
CG.Sensor = "Sensor"
CG.Cosmetic = "Cosmetic"
CG.Names = { "Arena", "Fighter", "Sensor", "Cosmetic" }

-- Pairs that physically collide. Sensor and Cosmetic collide with nothing.
CG.Matrix = {
	{ "Arena", "Arena", true },
	{ "Arena", "Fighter", true },
	{ "Fighter", "Fighter", false }, -- boops are resolved by server queries, never by contact bounce
	{ "Default", "Arena", true },
	{ "Default", "Fighter", true },
}

-- Server / Edit only.
function CG.ensure()
	for _, n in CG.Names do
		if not PhysicsService:IsCollisionGroupRegistered(n) then
			PhysicsService:RegisterCollisionGroup(n)
		end
	end
	local all = { "Default", "Arena", "Fighter", "Sensor", "Cosmetic" }
	for _, a in { "Sensor", "Cosmetic" } do
		for _, b in all do
			PhysicsService:CollisionGroupSetCollidable(a, b, false)
		end
	end
	for _, row in CG.Matrix do
		PhysicsService:CollisionGroupSetCollidable(row[1], row[2], row[3])
	end
end

-- World query: behaves like a Fighter, so it only hits Arena (and Default) geometry that can collide.
function CG.worldRayParams(): RaycastParams
	local p = RaycastParams.new()
	p.FilterType = Enum.RaycastFilterType.Exclude
	p.FilterDescendantsInstances = {}
	p.CollisionGroup = CG.Fighter
	p.RespectCanCollide = true
	p.IgnoreWater = true
	return p
end

function CG.worldOverlapParams(): OverlapParams
	local o = OverlapParams.new()
	o.FilterType = Enum.RaycastFilterType.Exclude
	o.FilterDescendantsInstances = {}
	o.CollisionGroup = CG.Fighter
	o.RespectCanCollide = true
	return o
end

function CG.applyCosmetic(part: BasePart)
	part.CollisionGroup = CG.Cosmetic
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Massless = true
end

return CG
