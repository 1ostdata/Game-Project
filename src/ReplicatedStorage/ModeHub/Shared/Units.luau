--!strict
-- Units: the single meters <-> studs boundary. 1 m = 3.57 studs.
-- Gameplay values are authored in SI (MovementConfig) and converted once into MovementConfig.S.
local Units = {}

Units.STUDS_PER_METER = 3.57

function Units.toStuds(meters: number): number
	return meters * Units.STUDS_PER_METER
end

function Units.toMeters(studs: number): number
	return studs / Units.STUDS_PER_METER
end

function Units.vecToMeters(v: Vector3): Vector3
	return v / Units.STUDS_PER_METER
end

-- Impulse (Roblox units) for a desired velocity change already expressed in studs/s.
-- impulse = target assembly mass x desired change in velocity
function Units.impulseFor(assemblyMass: number, deltaVStuds: Vector3): Vector3
	return deltaVStuds * assemblyMass
end

return table.freeze(Units)
