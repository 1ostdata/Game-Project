-- Context: shared server state, world references, and helpers. Late-bound hooks avoid circular requires.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ModeHub = ReplicatedStorage:WaitForChild("ModeHub")
local Shared = ModeHub:WaitForChild("Shared")

local Ctx = {}
Ctx.Shared = Shared
Ctx.Remotes = ModeHub:WaitForChild("Remotes")
Ctx.Units = require(Shared.Units)
Ctx.Config = require(Shared.MovementConfig)
Ctx.S = Ctx.Config.S
Ctx.M = Ctx.Config.M
Ctx.Logic = require(Shared.MovementLogic)
Ctx.Net = require(Shared.Net)
Ctx.CG = require(Shared.CollisionGroups)
Ctx.Params = require(Shared.Params)
Ctx.Registries = require(Shared.Registries)
Ctx.DEFAULT_HERO = "hero.bellwether"

Ctx.sessions = {} -- [Player or "bot:<name>"] = session
Ctx.hooks = {} -- late-bound: slamPulse, creditUlt, refundCooldown, knockSession
Ctx.match = nil
Ctx.slamCounter = 0
Ctx.log = {}
Ctx.logIndex = 0
Ctx.quiet = { Move = true }

function Ctx.now(): number
	return workspace:GetServerTimeNow()
end

function Ctx.markerFloorCF(marker: BasePart, radius: number): CFrame
	local floorY = marker.Position.Y - marker.Size.Y / 2
	return CFrame.new(marker.Position.X, floorY + radius + 0.05, marker.Position.Z) * marker.CFrame.Rotation
end

function Ctx.init()
	local root = workspace:WaitForChild("ModeHub")
	Ctx.workspaceRoot = root
	Ctx.sandbox = root:WaitForChild("Sandbox")
	Ctx.hub = root:WaitForChild("Hub")
	Ctx.fighters = root:WaitForChild("Fighters")
	Ctx.testActors = root:WaitForChild("TestActors")
	Ctx.runtime = root:WaitForChild("Runtime")
	Ctx.floorY = Ctx.sandbox:GetAttribute("FloorY") or 0
	Ctx.killY = Ctx.floorY - Ctx.S.KillDepth -- every area's floor sits at the same height
	Ctx.locations = {
		hub = { marker = Ctx.hub.Markers.HubSpawn },
		sandbox = { marker = Ctx.sandbox.Markers.RecoverySpawn },
	}
	Ctx.arenas = {}
	for _, arena in root:WaitForChild("Arenas"):GetChildren() do
		local spawns, hazards = {}, {}
		for _, m in arena.Markers:GetChildren() do
			if string.sub(m.Name, 1, 6) == "Spawn_" then
				table.insert(spawns, m)
			end
		end
		table.sort(spawns, function(a, b)
			return a.Name < b.Name
		end)
		for _, h in arena.Hazards:GetChildren() do
			if h:GetAttribute("HazardId") then
				table.insert(hazards, h)
			end
		end
		local cam = arena.Markers:FindFirstChild("SpectateCamera")
		Ctx.arenas[arena.Name] = { model = arena, spawns = spawns, hazards = hazards, spectateCF = cam and cam.CFrame }
	end
end

local function fmt(v: any, depth: number?): string
	local dpt = depth or 0
	local t = typeof(v)
	if t == "number" then
		if v % 1 == 0 then
			return tostring(v)
		end
		return string.format("%.3f", v)
	elseif t == "Vector3" then
		return string.format("(%.2f,%.2f,%.2f)", v.X, v.Y, v.Z)
	elseif t == "table" and dpt < 3 then
		local parts = {}
		for k, x in v do
			table.insert(parts, tostring(k) .. "=" .. fmt(x, dpt + 1))
		end
		table.sort(parts)
		return "{" .. table.concat(parts, " ") .. "}"
	end
	return tostring(v)
end
Ctx.fmt = fmt

function Ctx.event(kind: string, data: { [string]: any }?)
	Ctx.logIndex += 1
	local e = { i = Ctx.logIndex, t = os.clock(), kind = kind, data = data or {} }
	table.insert(Ctx.log, e)
	if #Ctx.log > 800 then
		table.remove(Ctx.log, 1)
	end
	if not Ctx.quiet[kind] then
		print("[MH]", kind, fmt(e.data))
	end
end

-- Send to a session's owning client (no-op for server test participants).
function Ctx.send(s, kind: string, data: any)
	if s.player and s.player.Parent then
		Ctx.Remotes.StateUpdate:FireClient(s.player, kind, data)
	end
end

function Ctx.ack(s, seq: number, action: string, data: { [string]: any }?)
	Ctx.send(s, "Ack", { gen = s.gen, seq = seq, action = action, data = data or {} })
end

function Ctx.reject(s, seq: number, action: string, reason: string, data: { [string]: any }?)
	Ctx.send(s, "Reject", { gen = s.gen, seq = seq, action = action, reason = reason, data = data or {} })
	Ctx.event("Reject", { player = s.name, action = action, reason = reason, seq = seq, detail = data })
end

return Ctx
