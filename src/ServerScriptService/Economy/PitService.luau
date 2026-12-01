-- PitService: The Pit on the server (Milestone 3).
-- * Bays: the Pit Hall (Workspace.World.PitHall) has a few bays. Each player in the server is given one bay
--   that displays THEIR Pit. A bay is a display slot, not a plot: the Pit itself lives in the profile
--   (data.pit + each item's loc), with a scope field for a future shared co-op Pit (D-016).
-- * Build commands arrive on Remotes.PitCommand (place / move / unplace / store / retrieve). Each one is
--   rate-limited and checked for profile, ownership, layout revision (stale edits are refused) and access
--   (your ball must be in your bay), then applied as one Transactions `locate` operation, which validates the
--   whole resulting layout with PitGrid. A refused command changes nothing.
-- * Rendering: the bay's Installed folder is rebuilt from profile data after every change (placeholder blocks).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Economy = ReplicatedStorage:WaitForChild("Economy")
local R = require(Economy.Registries)
local Balance = require(Economy.Balance)
local PitGrid = require(Economy.PitGrid)
local PitEffects = require(Economy.PitEffects)
local Util = require(Economy.Util)
local DevCommands = require(script.Parent.DevCommands)

local P = {}
P.CMDS = table.freeze({ place = true, move = true, unplace = true, store = true, retrieve = true })

---------------------------------------------------------------- command handling (pure; covered by Tests)
-- api: { profileOf(player), transact(reason, build), inPit(player) -> bool, rateOk(player) -> bool,
--        ballBlocks(player, def, loc) -> bool (optional: a ball would intersect the new cells) }
-- args: { uid, rev, x, y, z, rot, container }
function P.handle(api, player, cmd, args)
	if type(cmd) ~= "string" or not P.CMDS[cmd] then
		return { ok = false, err = "badCommand" }
	end
	if not api.rateOk(player) then
		return { ok = false, err = "rateLimited" }
	end
	if type(args) ~= "table" then
		return { ok = false, err = "badArgs" }
	end
	local profile = api.profileOf(player)
	if not profile then
		return { ok = false, err = "noProfile" }
	end
	if not api.inPit(player) then
		return { ok = false, err = "notInYourPit" }
	end
	local pit = profile.data.pit
	if args.rev ~= pit.rev then
		return { ok = false, err = "stale", rev = pit.rev }
	end
	local uid = args.uid
	if type(uid) ~= "string" then
		return { ok = false, err = "badArgs" }
	end
	local inst = profile.data.instances[uid]
	if not inst then
		return { ok = false, err = "notOwned" }
	end
	local loc
	if cmd == "place" or cmd == "move" then
		loc = { kind = "pit", x = args.x, y = args.y, z = args.z, rot = args.rot }
		if not PitGrid.validLoc(loc) then
			return { ok = false, err = "badArgs" }
		end
		if cmd == "place" and inst.loc ~= nil then
			return { ok = false, err = "notCarried" }
		end
		if cmd == "move" and not PitGrid.isPit(inst.loc) then
			return { ok = false, err = "notInstalled" }
		end
		-- a solid item must never appear inside a ball (it would push the player); refuse instead
		if api.ballBlocks and api.ballBlocks(player, R.Items:get(inst.def), loc) then
			return { ok = false, err = "ballInTheWay" }
		end
	elseif cmd == "unplace" then
		if not PitGrid.isPit(inst.loc) then
			return { ok = false, err = "notInstalled" }
		end
		for _, other in profile.data.instances do
			if PitGrid.isStored(other.loc) and other.loc["in"] == uid then
				return { ok = false, err = "containerNotEmpty" } -- clearer than the layout error; nothing is deleted
			end
		end
	elseif cmd == "store" then
		if inst.loc ~= nil then
			return { ok = false, err = "notCarried" }
		end
		if type(args.container) ~= "string" then
			return { ok = false, err = "badArgs" }
		end
		loc = { kind = "stored", ["in"] = args.container }
	elseif cmd == "retrieve" then
		if not PitGrid.isStored(inst.loc) then
			return { ok = false, err = "notStored" }
		end
	end
	local ok, res = api.transact("pit:" .. cmd, function(tx)
		tx:locate(profile, uid, loc)
	end)
	if not ok then
		return { ok = false, err = tostring(res), rev = pit.rev }
	end
	return { ok = true, rev = profile.data.pit.rev }
end

-- Text views for the dev panel.
function P.layoutText(profile): string
	local lines = {}
	for uid, inst in profile.data.instances do
		if inst.loc ~= nil then
			local def = R.Items:get(inst.def)
			table.insert(lines, string.format("%s %s %s", def and def.name or inst.def, PitGrid.describe(inst.loc), uid:sub(1, 8)))
		end
	end
	table.sort(lines)
	return if #lines > 0 then table.concat(lines, "\n") else "(empty Pit)"
end

function P.occupancyText(profile, cfg): string
	cfg = cfg or Balance.Pit
	local ok, err, idx = PitGrid.validate(profile.data.instances, R, cfg)
	if not ok then
		return "layout invalid: " .. tostring(err)
	end
	local letters, n = {}, 0
	local out = {}
	for y = cfg.Size.layers - 1, 0, -1 do
		table.insert(out, "layer " .. y .. ":")
		for z = 0, cfg.Size.z - 1 do
			local row = {}
			for x = 0, cfg.Size.x - 1 do
				local uid = idx.cells[PitGrid.key(x, y, z)]
				if uid and not letters[uid] then
					n += 1
					letters[uid] = string.char(64 + ((n - 1) % 26) + 1)
				end
				table.insert(row, if uid then letters[uid] else ".")
			end
			table.insert(out, "  " .. table.concat(row, " "))
		end
	end
	return table.concat(out, "\n")
end

---------------------------------------------------------------- bays with a waiting line (pure; D-034)
-- state = { bays = { bay }, bayOf = { [player] = bay }, waiting = { player } }
function P.claimBay(state, player)
	if state.bayOf[player] then
		return state.bayOf[player]
	end
	local used = {}
	for _, b in state.bayOf do
		used[b] = true
	end
	for _, bay in state.bays do
		if not used[bay] then
			state.bayOf[player] = bay
			local i = table.find(state.waiting, player)
			if i then
				table.remove(state.waiting, i)
			end
			return bay
		end
	end
	if not table.find(state.waiting, player) then
		table.insert(state.waiting, player)
	end
	return nil
end

-- Frees the player's bay (or place in line). Returns the freed bay and the waiting player it went to.
function P.releaseBay(state, player)
	local i = table.find(state.waiting, player)
	if i then
		table.remove(state.waiting, i)
	end
	local bay = state.bayOf[player]
	state.bayOf[player] = nil
	if not bay then
		return nil, nil
	end
	local nextPlayer = table.remove(state.waiting, 1)
	if nextPlayer then
		state.bayOf[nextPlayer] = bay
	end
	return bay, nextPlayer
end

---------------------------------------------------------------- effects cache (server authority for rewards)
local effectsCache = setmetatable({}, { __mode = "k" }) -- [profile] = { rev, result }

-- The profile's Pit effects, recomputed only when the layout revision changes.
function P.effectsFor(profile)
	local rev = profile.data.pit and profile.data.pit.rev or 0
	local c = effectsCache[profile]
	if c and c.rev == rev then
		return c.result
	end
	local result = PitEffects.evaluate(profile.data.instances, R, Balance.Pit, Balance.Effects)
	effectsCache[profile] = { rev = rev, result = result }
	return result
end

---------------------------------------------------------------- layout comparison (dev tool; grants nothing)
-- Standard simulated workload (EXPERIMENTAL): 100 Tea Garden gathers split across spot types.
P.WORKLOAD = table.freeze({
	["node.teacup_token"] = 40, ["node.floating_saucer"] = 20, ["node.ledge_teapot"] = 12, ["node.tower_clock"] = 10,
	["node.island_crown"] = 6, ["node.glass_cocoon"] = 6, ["node.buried_burrow"] = 6,
})

-- Expected base reward quantities for a workload, from the loot tables' weights and ranges.
function P.expectedBase(workload)
	local out = {}
	for nodeId, count in workload do
		local nd = R.NodeTypes:get(nodeId)
		local lt = nd and R.LootTables:get(nd.loot)
		for _, pool in if lt then lt.pools else {} do
			local total = 0
			for _, e in pool.entries do
				total += e.weight
			end
			for _, e in pool.entries do
				local id = e.currency or e.stack
				if id then
					out[id] = (out[id] or 0) + count * pool.rolls * (e.weight / total) * (e.min + e.max) / 2
				end
			end
		end
	end
	return out
end

function P.simulate(instances)
	local ev = PitEffects.evaluate(instances, R, Balance.Pit, Balance.Effects)
	local base = P.expectedBase(P.WORKLOAD)
	local bonus, cells = {}, 0
	for id, q in base do
		local pp = ev.totals["yield." .. id]
		if pp then
			bonus[id] = q * pp / 100
		end
	end
	for _, inst in instances do
		local d = R.Items:get(inst.def)
		if d and PitGrid.isPit(inst.loc) then
			local fx, fz, h = PitGrid.footprint(d, inst.loc.rot)
			cells += fx * fz * h
		end
	end
	return { ok = ev.ok, err = ev.err, totals = ev.totals, base = base, bonus = bonus, cells = cells, eval = ev }
end

local function fx(def, x, z, y, rot)
	return { def = def, loc = { kind = "pit", x = x, z = z, y = y or 0, rot = rot or 0 }, mods = {} }
end
-- Same item set in every fixture: 4 Hatter's Kettles, Melting Clock, Mushroom Lamp, Red Queen's Tower, Slab.
P.FIXTURES = {
	{ name = "A. Spread out", why = "Nothing touches: only the Tower's weak global bonus applies. Flexible but weak.", items = {
		k1 = fx("pit.hatters_kettle", 0, 0), k2 = fx("pit.hatters_kettle", 5, 0), k3 = fx("pit.hatters_kettle", 0, 5), k4 = fx("pit.hatters_kettle", 5, 5),
		slab = fx("pit.checkerboard_slab", 2, 2), clock = fx("pit.melting_clock", 2, 2, 1), lamp = fx("pit.mushroom_lamp", 3, 0),
		tower = fx("pit.red_queen_tower", 2, 4),
	} },
	{ name = "B. Clock over a 2x2 of kettles", why = "Vertical stacking: the Clock boosts all four kettles below it; a compact, tall build.", items = {
		k1 = fx("pit.hatters_kettle", 0, 0), k2 = fx("pit.hatters_kettle", 1, 0), k3 = fx("pit.hatters_kettle", 0, 1), k4 = fx("pit.hatters_kettle", 1, 1),
		clock = fx("pit.melting_clock", 0, 0, 1), lamp = fx("pit.mushroom_lamp", 2, 0), tower = fx("pit.red_queen_tower", 4, 0),
		slab = fx("pit.checkerboard_slab", 4, 4),
	} },
	{ name = "C. Lamp in a ring of kettles", why = "Adjacency: one Lamp touches four kettles; flat, keeps upper layers free.", items = {
		k1 = fx("pit.hatters_kettle", 0, 1), k2 = fx("pit.hatters_kettle", 2, 1), k3 = fx("pit.hatters_kettle", 1, 0), k4 = fx("pit.hatters_kettle", 1, 2),
		lamp = fx("pit.mushroom_lamp", 1, 1), slab = fx("pit.checkerboard_slab", 4, 4), clock = fx("pit.melting_clock", 4, 4, 1),
		tower = fx("pit.red_queen_tower", 5, 0),
	} },
}

local function simText(name: string, sim, why: string?): string
	local lines = { name .. string.format("  -  %d cells of volume used", sim.cells) }
	if why then
		table.insert(lines, "  " .. why)
	end
	if not sim.ok then
		table.insert(lines, "  invalid layout: " .. tostring(sim.err))
		return table.concat(lines, "\n")
	end
	local any = false
	for _, stat in PitEffects.sortedKeys(sim.totals) do
		local id = stat:match("^yield%.(.+)$")
		local b = sim.bonus[id] or 0
		any = true
		table.insert(lines, string.format("  %s +%.1f pp: +%.1f per 100 gathers on a base of %.1f (%.2f per cell)",
			PitEffects.statName(stat, R), sim.totals[stat], b, sim.base[id] or 0, if sim.cells > 0 then b / sim.cells else 0))
	end
	if not any then
		table.insert(lines, "  no gathering bonus")
	end
	return table.concat(lines, "\n")
end

function P.compareText(profile): string
	local out = { "Simulated workload: 100 Tea Garden gathers (estimate only; nothing is granted; passive production: none yet)" }
	if profile then
		table.insert(out, simText("Your current Pit", P.simulate(profile.data.instances)))
	end
	for _, f in P.FIXTURES do
		table.insert(out, simText(f.name, P.simulate(f.items), f.why))
	end
	return table.concat(out, "\n")
end

---------------------------------------------------------------- runtime
local Service
local remote
local bays = {} -- { { n, model, origin } }
local bayOf = {} -- [Player] = bay
local qstate = { bays = bays, bayOf = bayOf, waiting = {} }
local fighters = {} -- [userId] = fighter model
local buckets = setmetatable({}, { __mode = "k" })

local function rateOk(player): boolean
	local cfg = Balance.Pit
	local now = os.clock()
	local b = buckets[player] or { tokens = cfg.CommandBurst, t = now }
	b.tokens = math.min(cfg.CommandBurst, b.tokens + (now - b.t) * cfg.CommandPerSecond)
	b.t = now
	buckets[player] = b
	if b.tokens < 1 then
		return false
	end
	b.tokens -= 1
	return true
end

local function rootOf(player: Player): BasePart?
	local m = fighters[player.UserId]
	if not (m and m.Parent) then
		m = nil
		local hub = workspace:FindFirstChild("ModeHub")
		local folder = hub and hub:FindFirstChild("Fighters")
		for _, c in if folder then folder:GetChildren() else {} do
			if c:GetAttribute("OwnerUserId") == player.UserId then
				m = c
				break
			end
		end
		fighters[player.UserId] = m
	end
	local root = m and m:FindFirstChild("Root")
	return if root and root:IsA("BasePart") then root else nil
end

-- Is the player's ball inside their bay (plus a margin), at any height up to the top layer?
function P.inPit(player: Player): boolean
	local bay = bayOf[player]
	local root = rootOf(player)
	if not bay or not root then
		return false
	end
	local cfg = Balance.Pit
	local p = bay.origin:PointToObjectSpace(root.Position)
	local m = cfg.AccessMargin
	return p.X >= -m and p.Z >= -m and p.X <= cfg.Size.x * cfg.CellStuds + m and p.Z <= cfg.Size.z * cfg.CellStuds + m
		and p.Y >= -10 and p.Y <= cfg.Size.layers * cfg.LayerStuds + 30
end

local function render(bay, profile)
	local folder = bay.model:FindFirstChild("Installed")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Installed"
		folder.Parent = bay.model
	end
	folder:ClearAllChildren()
	if not profile or profile.status ~= "active" then
		return
	end
	local cfg = Balance.Pit
	for uid, inst in profile.data.instances do
		if PitGrid.isPit(inst.loc) then
			local def = R.Items:get(inst.def)
			if def and def.footprint then
				local part = Instance.new("Part")
				part.Name = def.name
				part.Anchored = true
				part.Size = PitGrid.worldSize(def, cfg)
				part.CFrame = PitGrid.worldCFrame(bay.origin, def, inst.loc, cfg)
				part.Color = Balance.RarityColors[def.rarity] or Color3.new(1, 1, 1)
				part.Material = if def.storage then Enum.Material.Glass else Enum.Material.SmoothPlastic
				part.TopSurface = Enum.SurfaceType.Smooth
				part.BottomSurface = Enum.SurfaceType.Smooth
				pcall(function()
					part.CollisionGroup = "Arena"
				end)
				part:SetAttribute("Uid", uid)
				part:SetAttribute("ItemId", def.id)
				part:SetAttribute("OwnerUserId", profile.userId or 0)
				local tag = Instance.new("BillboardGui")
				tag.Size = UDim2.fromOffset(160, 22)
				tag.StudsOffsetWorldSpace = Vector3.new(0, part.Size.Y / 2 + 1.2, 0)
				tag.MaxDistance = 70
				tag.AlwaysOnTop = false
				local label = Instance.new("TextLabel")
				label.Size = UDim2.fromScale(1, 1)
				label.BackgroundTransparency = 1
				label.Font = Enum.Font.GothamBold
				label.TextSize = 13
				label.TextColor3 = Color3.new(1, 1, 1)
				label.TextStrokeTransparency = 0.4
				label.Text = def.name
				label.Parent = tag
				tag.Parent = part
				part.Parent = folder
			end
		end
	end
end

local function setBayOwner(bay, player: Player?)
	bay.model:SetAttribute("OwnerUserId", if player then player.UserId else 0)
	local sign = bay.model:FindFirstChild("Sign", true)
	local label = sign and sign:FindFirstChildWhichIsA("TextLabel", true)
	if label then
		label.Text = if player then (player.DisplayName .. "'s Pit") else "Free Pit bay"
	end
end

local function loadBays()
	table.clear(bays)
	local hall = workspace:FindFirstChild("World") and workspace.World:FindFirstChild("PitHall")
	if not hall then
		warn("[Pit] Workspace.World.PitHall not found: no Pit bays")
		return
	end
	for _, m in hall:GetDescendants() do
		local n = m:GetAttribute("PitBay")
		local origin = m:GetAttribute("OriginCFrame")
		if n and typeof(origin) == "CFrame" then
			table.insert(bays, { n = n, model = m, origin = origin })
		end
	end
	table.sort(bays, function(a, b)
		return a.n < b.n
	end)
	for _, bay in bays do
		setBayOwner(bay, nil)
		render(bay, nil)
	end
end

local function refreshWaiting()
	for _, p in qstate.waiting do
		Service.refresh(p)
	end
end

local function assign(player: Player)
	local had = bayOf[player]
	local bay = P.claimBay(qstate, player)
	if bay and bay ~= had then
		setBayOwner(bay, player)
		render(bay, Service.getProfile(player)) -- the profile may already be loaded
	elseif not bay then
		warn("[Pit] all bays busy; " .. player.Name .. " is #" .. tostring(table.find(qstate.waiting, player)) .. " in line")
		Service.refresh(player)
	end
	return bay
end

-- Studio test hook: the Pit is per player, so 5+ players cannot be simulated with one client. This lets the
-- live server pretend the bays are fewer (cap) to exercise the waiting line, then restore them.
function P.debugBayCap(n: number?)
	local hall = workspace:FindFirstChild("World") and workspace.World:FindFirstChild("PitHall")
	if not hall then
		return
	end
	table.clear(bays)
	for _, m in hall:GetDescendants() do
		local num = m:GetAttribute("PitBay")
		local origin = m:GetAttribute("OriginCFrame")
		if num and typeof(origin) == "CFrame" and (not n or num <= n) then
			table.insert(bays, { n = num, model = m, origin = origin })
		end
	end
	table.sort(bays, function(a, b)
		return a.n < b.n
	end)
end

local function ballBlocks(player: Player, def, loc): boolean
	local bay = bayOf[player]
	if not bay or not def then
		return false
	end
	local hub = workspace:FindFirstChild("ModeHub")
	for _, folderName in { "Fighters", "TestActors" } do
		local folder = hub and hub:FindFirstChild(folderName)
		for _, m in if folder then folder:GetChildren() else {} do
			local root = m:FindFirstChild("Root")
			if root and root:IsA("BasePart") then
				local p = bay.origin:PointToObjectSpace(root.Position)
				if PitGrid.ballHitsItem(def, loc, p, root.Size.X * 0.5, Balance.Pit) then
					return true
				end
			end
		end
	end
	return false
end

function P.start(service)
	Service = service
	local folder = Economy:WaitForChild("Remotes")
	remote = folder:FindFirstChild("PitCommand")
	if not remote then
		remote = Instance.new("RemoteFunction")
		remote.Name = "PitCommand"
		remote.Parent = folder
	end
	loadBays()

	local api = {
		profileOf = Service.getProfile,
		transact = Service.transact,
		inPit = P.inPit,
		rateOk = rateOk,
		ballBlocks = ballBlocks,
	}
	remote.OnServerInvoke = function(player, cmd, args)
		local ok, res = pcall(P.handle, api, player, cmd, args)
		if not ok then
			warn("[Pit] command error:", res)
			return { ok = false, err = "serverError" }
		end
		return res
	end

	Players.PlayerAdded:Connect(assign)
	for _, p in Players:GetPlayers() do
		assign(p)
	end
	Players.PlayerRemoving:Connect(function(player)
		fighters[player.UserId] = nil
		local bay, nextPlayer = P.releaseBay(qstate, player)
		if bay then
			setBayOwner(bay, nextPlayer)
			render(bay, nextPlayer and Service.getProfile(nextPlayer))
			if nextPlayer then
				Service.refresh(nextPlayer)
			end
		end
		refreshWaiting()
	end)
	Service.onProfileChanged(function(profile)
		local player = profile.player
		local bay = player and bayOf[player]
		if bay then
			render(bay, profile)
		end
	end)
	Service.addSnapshotField("pit", function(player)
		local profile = Service.getProfile(player)
		local bay = bayOf[player]
		return {
			bay = bay and bay.n,
			rev = profile and profile.data.pit.rev,
			waiting = table.find(qstate.waiting, player), -- position in line when every bay is busy
		}
	end)

	-- developer commands (same authorization and rate limit as the other dev commands)
	DevCommands.register("grantPitKit", function(api2, _player, profile)
		local ids = {}
		for _, def in R.Items:list() do
			if def.kind == "pitItem" and def.footprint then
				table.insert(ids, def.id)
			end
		end
		-- 3 extra kettles so producer/amplifier builds can be tried (Milestone 4)
		for _ = 1, 3 do
			table.insert(ids, "pit.hatters_kettle")
		end
		local ok, res = api2.transact("dev:grantPitKit", function(tx)
			for _, id in ids do
				tx:grant(profile, id, { origin = "dev" })
			end
		end)
		return if ok then { ok = true, granted = res.granted } else { ok = false, err = res }
	end)
	DevCommands.register("pitReset", function(api2, _player, profile)
		-- every installed and stored item goes back to carried; nothing is deleted
		local uids = {}
		for uid, inst in profile.data.instances do
			if inst.loc ~= nil then
				table.insert(uids, uid)
			end
		end
		if #uids == 0 then
			return { ok = true, moved = 0 }
		end
		local ok, res = api2.transact("dev:pitReset", function(tx)
			for _, uid in uids do
				tx:locate(profile, uid, nil)
			end
		end)
		return if ok then { ok = true, moved = #uids } else { ok = false, err = res }
	end)
	DevCommands.register("pitCompare", function(_api2, _player, profile)
		return { ok = true, text = P.compareText(profile) }
	end)
	DevCommands.register("pitInspect", function(_api2, _player, profile)
		return { ok = true, text = P.occupancyText(profile) .. "\n" .. P.layoutText(profile) }
	end)
	print("[Economy] PitReady", #bays .. " bays", Util.count(P.CMDS) .. " commands")
end

return P
