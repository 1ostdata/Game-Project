-- Commissions: short guided tasks from guide characters (Milestone 5). Server-authoritative.
-- Definitions live in ReplicatedStorage.Economy.Defs.Commissions (see the comment there).
-- * State is derived from data.progress: flags["<commission>.started"], claims["<commission>.<step>"] and
--   counters["<commission>.<step>"]. The current step is the first one not yet claimed.
-- * Gathering adds counter operations to its own reward transaction (gatherOps), so progress and the reward it
--   counts are recorded together.
-- * When the current step is complete, advance() claims it and pays its rewards in one transaction. The claim is
--   refused if it already exists, so a step can never pay twice (retries, rejoins, duplicate checks).
-- * Nothing here places items or solves anything for the player.
-- * Guidance preferences (hidden / skipped) are flags set through the Guide remote. Skipping hides the tracker;
--   progress still counts and rewards are still paid.
local Players = game:GetService("Players")
local Economy = game:GetService("ReplicatedStorage"):WaitForChild("Economy")
local R = require(Economy.Registries)

local C = {}

---------------------------------------------------------------- pure state (covered by Tests)
function C.key(def, step): string
	return def.id .. "." .. step.id
end

-- effectsFn: function() -> PitEffects result; only called for effectLink steps.
function C.progressOf(data, def, step, effectsFn): (number, number)
	local v = step.verify
	if v.kind == "gathered" then
		return math.min(data.progress.counters[C.key(def, step)] or 0, v.count), v.count
	elseif v.kind == "installed" then
		local n = 0
		for _, inst in data.instances do
			if inst.def == v.item and type(inst.loc) == "table" and inst.loc.kind == "pit" then
				n += 1
			end
		end
		return math.min(n, v.count), v.count
	elseif v.kind == "effectLink" then
		local res = effectsFn and effectsFn()
		for _, hit in if res then res.breakdown else {} do
			if hit.stage ~= "produce" and hit.active and hit.source ~= hit.target then
				local s, t = data.instances[hit.source], data.instances[hit.target]
				if s and t and s.def == v.source and t.def == v.target then
					return 1, 1
				end
			end
		end
		return 0, 1
	end
	return 0, 1
end

-- { started, done, index, step, have, need, complete }
function C.state(data, def, effectsFn)
	local prog = data.progress
	if not prog or prog.flags[def.id .. ".started"] ~= true then
		return { started = false, done = false, index = 0 }
	end
	for i, step in def.steps do
		if prog.claims[C.key(def, step)] == nil then
			local have, need = C.progressOf(data, def, step, effectsFn)
			return { started = true, done = false, index = i, step = step, have = have, need = need, complete = have >= need }
		end
	end
	return { started = true, done = true, index = #def.steps + 1 }
end

-- Adds progress counters for one gathering reward to an open transaction. rewards / bonus are Loot results
-- ({ currencies = {}, stacks = {}, items = {} }): rewards = what the player gathered, bonus = what the Pit added.
function C.gatherOps(tx, profile, rewards, bonus, registries)
	for _, def in (registries or R).Commissions:list() do
		local st = C.state(profile.data, def, nil)
		local v = st.step and st.step.verify
		if v and v.kind == "gathered" then
			local src = if v.source == "pit" then bonus else rewards
			local n = (src.stacks[v.item] or 0) + (src.currencies[v.item] or 0)
			if n > 0 then
				tx:counter(profile, C.key(def, st.step), n)
			end
		end
	end
end

-- Starts auto-start commissions and pays every completed step. transact(reason, build) -> ok, res.
-- Returns a list of { commission, step, index, last, granted } or { failed = true, err } entries.
function C.advance(transact, profile, effectsFn, registries)
	local out = {}
	for _, def in (registries or R).Commissions:list() do
		local flags = profile.data.progress.flags
		if def.autoStart and flags[def.id .. ".started"] == nil then
			local ok, err = transact("commission:start", function(tx)
				tx:flag(profile, def.id .. ".started", true)
			end)
			if not ok then
				table.insert(out, { failed = true, commission = def.id, err = err })
				continue
			end
		end
		for _ = 1, #def.steps do
			local st = C.state(profile.data, def, effectsFn)
			if not (st.step and st.complete) then
				break
			end
			local step = st.step
			local rw = step.rewards or {}
			local key = C.key(def, step)
			local ok, res = transact("commission:" .. key, function(tx)
				tx:claim(profile, key)
				for _, itemId in rw.items or {} do
					tx:grant(profile, itemId, { origin = "commission:" .. def.id })
				end
				for cid, n in rw.currencies or {} do
					tx:currency(profile, cid, n)
				end
				for sid, n in rw.stacks or {} do
					tx:stack(profile, sid, n)
				end
			end)
			if not ok then
				table.insert(out, { failed = true, commission = def.id, step = step.id, err = res })
				break
			end
			table.insert(out, { commission = def.id, step = step.id, index = st.index, last = st.index == #def.steps, granted = res.granted })
		end
	end
	return out
end

-- Guide remote requests (pure apart from the transaction). Returns a reply table.
C.GUIDE_FLAGS = {
	hide = { ["guide.hidden"] = true },
	show = { ["guide.hidden"] = false },
	skip = { ["guide.skipped"] = true, ["guide.hidden"] = true },
	resume = { ["guide.skipped"] = false, ["guide.hidden"] = false },
}
function C.handleGuide(transact, profile, action)
	if not profile then
		return { ok = false, err = "noProfile" }
	end
	local set = type(action) == "string" and C.GUIDE_FLAGS[action]
	if not set then
		return { ok = false, err = "badRequest" }
	end
	local ok, err = transact("guide:" .. action, function(tx)
		for k, v in set do
			tx:flag(profile, k, v)
		end
	end)
	return if ok then { ok = true } else { ok = false, err = tostring(err) }
end

-- The snapshot the owner's client uses for the tracker and dialogue.
function C.view(profile, effectsFn, registries)
	local list = {}
	for _, def in (registries or R).Commissions:list() do
		local st = C.state(profile.data, def, effectsFn)
		table.insert(list, { id = def.id, started = st.started, done = st.done, index = st.index, have = st.have, need = st.need })
	end
	local f = profile.data.progress.flags
	return { commissions = list, hidden = f["guide.hidden"] == true, skipped = f["guide.skipped"] == true }
end

---------------------------------------------------------------- runtime
local Service, PitService, remote, event
local pending = {}
local lastGuide = {}

local function run(profile)
	if profile.status ~= "active" then
		return
	end
	local results = C.advance(Service.transact, profile, function()
		return PitService.effectsFor(profile)
	end)
	local player = profile.player
	for _, r in results do
		if r.failed then
			warn("[Commissions] could not complete " .. tostring(r.commission) .. "." .. tostring(r.step) .. ": " .. tostring(r.err))
		end
		if player and player.Parent then
			event:FireClient(player, { kind = if r.failed then "stepFailed" else "stepDone", result = r })
		end
	end
end

-- Deferred so a check never runs inside another transaction's change notification.
local function schedule(profile)
	if pending[profile] then
		return
	end
	pending[profile] = true
	task.defer(function()
		pending[profile] = nil
		run(profile)
	end)
end

function C.start(service, pitService)
	Service, PitService = service, pitService
	local folder = Economy:WaitForChild("Remotes")
	remote = folder:FindFirstChild("Guide")
	if not remote then
		remote = Instance.new("RemoteFunction")
		remote.Name = "Guide"
		remote.Parent = folder
	end
	event = folder:FindFirstChild("GuideEvent")
	if not event then
		event = Instance.new("RemoteEvent")
		event.Name = "GuideEvent"
		event.Parent = folder
	end
	remote.OnServerInvoke = function(player, action)
		local now = os.clock()
		if lastGuide[player] and now - lastGuide[player] < 0.3 then
			return { ok = false, err = "rateLimited" }
		end
		lastGuide[player] = now
		local ok, res = pcall(C.handleGuide, Service.transact, Service.getProfile(player), action)
		if not ok then
			warn("[Commissions] guide error:", res)
			return { ok = false, err = "serverError" }
		end
		return res
	end
	Players.PlayerRemoving:Connect(function(player)
		lastGuide[player] = nil
	end)
	Service.onProfileChanged(schedule)
	for _, player in Players:GetPlayers() do -- profiles that loaded before this system started
		local profile = Service.getProfile(player)
		if profile then
			schedule(profile)
		end
	end
	Service.addSnapshotField("guide", function(player)
		local profile = Service.getProfile(player)
		return profile and C.view(profile, function()
			return PitService.effectsFor(profile)
		end)
	end)
	print("[Economy] CommissionsReady", #R.Commissions:list() .. " commissions")
end

return C
