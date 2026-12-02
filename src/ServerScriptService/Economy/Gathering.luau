-- Gathering: server-authoritative collection of gathering spots ("nodes") in the open world (Milestone 2).
-- The server watches each player's ball (read-only: position, velocity and the Slamming attribute of the
-- fighter model) and decides every pickup itself. There is no client request to claim a spot.
--   touch  the ball's path this frame passes within (spot radius + ball radius) of the spot, arriving from outside
--          that reach (D-037: resting inside a spot never collects it again; roll out and back in)
--   speed  as touch, at or above the spot's minimum horizontal speed
--   slam   a Slam landed within the slam radius of the spot in the last Balance.Gather.SlamLandWindow seconds
-- Each spot has its own timer per player (D-030), and a player can collect at most
-- Balance.Gather.MaxPerMinute spots per 60 s. Rewards are rolled server-side and granted in one transaction.
-- Timers live in memory only (lost on rejoin); Validate caps respawn times at 10 minutes for that reason.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Economy = ReplicatedStorage:WaitForChild("Economy")
local R = require(Economy.Registries)
local Balance = require(Economy.Balance)
local Util = require(Economy.Util)
-- movement parameters are read, never changed (Fireball threshold, Slam radius and descent speed)
local Params = require(ReplicatedStorage:WaitForChild("ModeHub"):WaitForChild("Shared"):WaitForChild("Params"))
local Loot = require(script.Parent.Loot)
local DevCommands = require(script.Parent.DevCommands)
local PitEffects = require(Economy.PitEffects)
local PitService = require(script.Parent.PitService) -- authoritative, revision-cached Pit effects (Milestone 4)
local Commissions = require(script.Parent.Commissions) -- commission progress, counted in the same transaction (Milestone 5)

local G = {}
G.rng = Random.new()
G.P = Params.build(nil, nil)

---------------------------------------------------------------- pure checks (covered by Tests)
-- Shortest distance from point p to the segment a-b.
function G.segmentDistance(a: Vector3, b: Vector3, p: Vector3): number
	local ab = b - a
	local len2 = ab:Dot(ab)
	if len2 < 1e-9 then
		return (p - a).Magnitude
	end
	local t = math.clamp((p - a):Dot(ab) / len2, 0, 1)
	return (a + ab * t - p).Magnitude
end

-- Where this frame's swept path starts: the previous position, unless reaching here from it would be faster
-- than any real move (teleport, respawn, correction), in which case only the new position counts.
function G.sweepStart(prev: Vector3?, prevT: number?, pos: Vector3, now: number, maxSpeed: number): Vector3
	if not prev or not prevT then
		return pos
	end
	local elapsed = math.max(now - prevT, 1 / 60)
	if (pos - prev).Magnitude > maxSpeed * elapsed + 2 then
		return pos
	end
	return prev
end

-- obs: { prev, pos, vel, ballRadius, now, slamLand = { t, pos }? }. Returns ok, reason.
function G.gateOk(def, nodePos: Vector3, obs, P): (boolean, string?)
	if def.gate == "slam" then
		local land = obs.slamLand
		if not land or obs.now - land.t > Balance.Gather.SlamLandWindow then
			return false, "noSlam"
		end
		local flat = Vector3.new(land.pos.X - nodePos.X, 0, land.pos.Z - nodePos.Z).Magnitude
		if flat > P.SlamRadius + def.radius then
			return false, "slamTooFar"
		end
		return true
	end
	local reach = def.radius + obs.ballRadius
	if G.segmentDistance(obs.prev, obs.pos, nodePos) > reach then
		return false, "range"
	end
	-- D-037 (S-009): a spot only counts when the ball arrives, i.e. its previous position was outside the reach.
	-- A ball resting inside a spot no longer collects it again at every respawn; roll out and back in instead.
	if (obs.prev - nodePos).Magnitude <= reach then
		return false, "alreadyInside"
	end
	if def.gate == "speed" then
		local need = def.minSpeed or P[def.minSpeedParam]
		local h = Vector3.new(obs.vel.X, 0, obs.vel.Z).Magnitude
		if type(need) ~= "number" or h < need then
			return false, "tooSlow"
		end
	end
	return true
end

-- state: { ready = { [nodeId] = time }, recent = { time, ... } }. Returns ok, reason.
function G.canCollect(state, nodeId: string, now: number, maxPerMinute: number): (boolean, string?)
	if now < (state.ready[nodeId] or -math.huge) then
		return false, "cooldown"
	end
	local recent = state.recent
	while recent[1] and now - recent[1] >= 60 do
		table.remove(recent, 1)
	end
	if #recent >= maxPerMinute then
		return false, "cap"
	end
	return true
end

---------------------------------------------------------------- runtime
local Service
local remote
local nodes = {} -- { { id, def, pos } }
local states = {} -- [Player] = per-player state
local fighters = {} -- [userId] = fighter model (cache)

local function newState(now: number)
	return {
		ready = {},
		recent = {},
		prev = nil,
		slamOn = false,
		slamMinVy = 0,
		slamLand = nil,
		capNoticeT = -math.huge,
		nextFighterSearch = 0,
		stats = { t0 = now, gathers = 0, currency = 0, resources = 0, items = 0, bonus = 0 },
		carry = {}, -- fractional Pit bonus carried to the next reward of the same id (D-033)
	}
end

local function loadNodes()
	table.clear(nodes)
	local world = workspace:FindFirstChild("World")
	if not world then
		warn("[Gathering] Workspace.World not found: no gathering spots")
		return
	end
	local seen = {}
	for _, inst in world:GetDescendants() do
		local typeId = inst:GetAttribute("NodeType")
		if typeId then
			local id = inst:GetAttribute("NodeId")
			local def = R.NodeTypes:get(typeId)
			if not def then
				warn("[Gathering] unknown NodeType " .. tostring(typeId) .. " on " .. inst:GetFullName())
			elseif type(id) ~= "string" or seen[id] then
				warn("[Gathering] missing or duplicate NodeId on " .. inst:GetFullName())
			else
				seen[id] = true
				local pos = if inst:IsA("Model") then inst:GetPivot().Position elseif inst:IsA("BasePart") then inst.Position else nil
				if pos then
					table.insert(nodes, { id = id, def = def, pos = pos })
				end
			end
		end
	end
end

local function fighterOf(player: Player, ps, now: number)
	local m = fighters[player.UserId]
	if m and m.Parent then
		return m
	end
	fighters[player.UserId] = nil
	if now < ps.nextFighterSearch then
		return nil
	end
	ps.nextFighterSearch = now + 0.5
	local hub = workspace:FindFirstChild("ModeHub")
	local folder = hub and hub:FindFirstChild("Fighters")
	if not folder then
		return nil
	end
	for _, c in folder:GetChildren() do
		if c:GetAttribute("OwnerUserId") == player.UserId then
			fighters[player.UserId] = c
			return c
		end
	end
	return nil
end

local function send(player: Player, msg)
	if player.Parent then
		remote:FireClient(player, msg)
	end
end

local function collect(player: Player, ps, profile, n, now: number)
	local ok, why = G.canCollect(ps, n.id, now, Balance.Gather.MaxPerMinute)
	if not ok then
		if why == "cap" and now - ps.capNoticeT > 5 then
			ps.capNoticeT = now
			send(player, { kind = "capped" })
		end
		return
	end
	local rewards = Loot.roll(R.LootTables:get(n.def.loot), G.rng)
	local reason = "gather:" .. n.def.id
	-- Pit bonus (Milestone 4): extra quantity of the same rewards; drop odds, gates and timers are unchanged
	local carryBefore = table.clone(ps.carry)
	local bonus = PitEffects.gatherBonus(rewards, PitService.effectsFor(profile).totals, ps.carry)
	if not Loot.isEmpty(rewards) then
		local okTx, res = Service.transact(reason, function(tx)
			Loot.apply(tx, profile, rewards, reason)
			Loot.apply(tx, profile, bonus, reason .. ":pit") -- separate ledger lines for the bonus
			Commissions.gatherOps(tx, profile, rewards, bonus) -- base and Pit quantities counted separately
		end)
		if not okTx then
			ps.carry = carryBefore -- nothing was granted, so nothing is carried either
			ps.ready[n.id] = now + 2 -- brief back-off, then it may be tried again
			send(player, { kind = "failed", nodeId = n.id, reason = tostring(res) })
			return
		end
	end
	ps.ready[n.id] = now + n.def.respawn
	table.insert(ps.recent, now)
	local st = ps.stats
	st.gathers += 1
	for _, v in rewards.currencies do
		st.currency += v
	end
	for _, v in rewards.stacks do
		st.resources += v
	end
	st.items += #rewards.items
	for _, v in bonus.currencies do
		st.bonus += v
	end
	for _, v in bonus.stacks do
		st.bonus += v
	end
	send(player, { kind = "collected", nodeId = n.id, readyAt = ps.ready[n.id], rewards = rewards, bonus = bonus, name = n.def.name })
end

local function step()
	local now = workspace:GetServerTimeNow()
	local P = G.P
	for player, ps in states do
		local profile = Service.getProfile(player)
		local model = profile and fighterOf(player, ps, now)
		local root = model and model:FindFirstChild("Root")
		if not (root and root:IsA("BasePart")) then
			ps.prev, ps.prevT = nil, nil
			continue
		end
		local pos, vel = root.Position, root.AssemblyLinearVelocity
		local prev = G.sweepStart(ps.prev, ps.prevT, pos, now, Balance.Gather.MaxSweepSpeed)
		ps.prev, ps.prevT = pos, now
		-- a Slam "lands" when the server ends it after a real descent (Slamming true -> false, fast fall seen)
		if model:GetAttribute("Slamming") == true then
			ps.slamOn = true
			ps.slamMinVy = math.min(ps.slamMinVy, vel.Y)
		elseif ps.slamOn then
			ps.slamOn = false
			if ps.slamMinVy <= P.SlamDescentSpeed * 0.5 then
				ps.slamLand = { t = now, pos = pos }
			end
			ps.slamMinVy = 0
		end
		local obs = { prev = prev, pos = pos, vel = vel, ballRadius = root.Size.X * 0.5, now = now, slamLand = ps.slamLand }
		for _, n in nodes do
			if now >= (ps.ready[n.id] or -math.huge) and G.gateOk(n.def, n.pos, obs, P) then
				collect(player, ps, profile, n, now)
			end
		end
		if ps.slamLand and now - ps.slamLand.t > Balance.Gather.SlamLandWindow then
			ps.slamLand = nil
		end
	end
end

local function initMessage(ps)
	return { kind = "init", ready = ps.ready }
end

function G.start(service)
	Service = service
	local folder = Economy:WaitForChild("Remotes")
	remote = folder:FindFirstChild("Gather")
	if not remote then
		remote = Instance.new("RemoteEvent")
		remote.Name = "Gather"
		remote.Parent = folder
	end
	loadNodes()
	local function added(player: Player)
		local ps = newState(workspace:GetServerTimeNow())
		states[player] = ps
		send(player, initMessage(ps))
	end
	Players.PlayerAdded:Connect(added)
	Players.PlayerRemoving:Connect(function(player)
		states[player] = nil
		fighters[player.UserId] = nil
	end)
	for _, p in Players:GetPlayers() do
		added(p)
	end
	RunService.Heartbeat:Connect(step)

	-- dev panel line and command
	Service.addSnapshotField("gathering", function(player)
		local ps = states[player]
		if not ps then
			return nil
		end
		local st = ps.stats
		local minutes = math.max((workspace:GetServerTimeNow() - st.t0) / 60, 1 / 60)
		return {
			spots = #nodes,
			gathers = st.gathers,
			currencyPerMin = st.currency / minutes,
			resourcesPerMin = st.resources / minutes,
			items = st.items,
			pitBonus = st.bonus, -- actual extra quantity granted by Pit effects this session
			minutes = minutes,
		}
	end)
	DevCommands.register("resetGatherTimers", function(_api, player)
		local ps = states[player]
		if not ps then
			return { ok = false, err = "noGatherState" }
		end
		ps.ready, ps.recent = {}, {}
		send(player, initMessage(ps))
		return { ok = true }
	end)
	print("[Economy] GatheringReady", Util.count(nodes) .. " spots")
end

return G
