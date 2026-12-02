-- EconomyService: connects the profile store to real players.
-- Loads a profile when a player joins, autosaves, releases it when they leave or the server shuts down,
-- sends the owner a read-only snapshot after every change, and answers the developer command remote.
--
-- Other server systems use:
--   Service.getProfile(player)            -> profile or nil (nil until loaded)
--   Service.transact(reason, build)       -> ok, result   (see Transactions)
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Economy = ReplicatedStorage:WaitForChild("Economy")
local R = require(Economy.Registries)
local Util = require(Economy.Util)
local Server = script.Parent
local ServerConfig = require(Server.ServerConfig)
local Adapters = require(Server.StoreAdapters)
local ProfileStore = require(Server.ProfileStore)
local Transactions = require(Server.Transactions)
local DevCommands = require(Server.DevCommands)

local Service = {}
local store
local remotes
local profiles = {} -- [Player] = profile
local syncQueued = {}
local started = false
local snapshotFields = {} -- [name] = function(player) -> value, added by other economy systems
local changeListeners = {} -- function(profile), called after a profile loads or changes

-- Lets another system (e.g. the Pit) react when a loaded profile changes or first loads.
function Service.onProfileChanged(fn)
	table.insert(changeListeners, fn)
end

local function notifyChanged(profile)
	for _, fn in changeListeners do
		task.spawn(fn, profile)
	end
end

-- Lets another system (e.g. Gathering) add a read-only field to the owner's snapshot.
function Service.addSnapshotField(name: string, fn)
	snapshotFields[name] = fn
end

local KICK = {
	locked = "Your save is still open on another server. Please rejoin in a moment.",
	futureVersion = "This server runs an older version of the game. Please rejoin to reach a newer server.",
	lost = "Your save was opened on another server, so this session was closed to protect your items.",
}

local function log(name: string, data)
	print("[Economy]", name, data and game:GetService("HttpService"):JSONEncode(data) or "")
end

local function ensureRemotes()
	local folder = Economy:FindFirstChild("Remotes")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Remotes"
		folder.Parent = Economy
	end
	local sync = folder:FindFirstChild("Sync")
	if not sync then
		sync = Instance.new("RemoteEvent")
		sync.Name = "Sync"
		sync.Parent = folder
	end
	local dev = folder:FindFirstChild("Dev")
	if not dev then
		dev = Instance.new("RemoteFunction")
		dev.Name = "Dev"
		dev.Parent = folder
	end
	return { Sync = sync, Dev = dev }
end

function Service.snapshot(profile, player)
	local d = profile.data
	local list = {}
	for uid, inst in d.instances do
		table.insert(list, { uid = uid, def = inst.def, mods = inst.mods, createdAt = inst.createdAt, loc = inst.loc })
	end
	table.sort(list, function(a, b)
		if a.createdAt ~= b.createdAt then
			return a.createdAt > b.createdAt
		end
		return a.uid < b.uid
	end)
	local ledger = {}
	for i = math.max(1, #d.ledger - 7), #d.ledger do
		table.insert(ledger, d.ledger[i])
	end
	-- Curiosity Catalogue (Milestone 5 slice 2): which items this profile has discovered (first acquisition time)
	local discovered = {}
	for k, v in if type(d.progress) == "table" then d.progress.flags else {} do
		if type(k) == "string" and string.sub(k, 1, 5) == "disc." then
			discovered[string.sub(k, 6)] = v
		end
	end
	local snap = {
		schemaVersion = d.schemaVersion,
		discovered = discovered,
		storeKind = store.adapter.kind,
		authorized = player ~= nil and DevCommands.authorized(player),
		currencies = d.currencies,
		stacks = d.stacks,
		instances = list,
		quarantined = Util.count(d.quarantine),
		ledger = ledger,
		txCount = d.counters.tx,
		unsaved = profile.rev ~= profile.savedRev,
	}
	if player then
		for name, fn in snapshotFields do
			local ok, v = pcall(fn, player)
			if ok then
				snap[name] = v
			end
		end
	end
	return snap
end

local function flushSync(profile)
	syncQueued[profile] = nil
	local player = profile.player
	if player and player.Parent and profile.status == "active" then
		remotes.Sync:FireClient(player, Service.snapshot(profile, player))
	end
end

local function queueSync(profile)
	if syncQueued[profile] then
		return
	end
	syncQueued[profile] = true
	task.delay(ServerConfig.SyncMinInterval, flushSync, profile)
end

-- Push a fresh snapshot to the player soon (e.g. their Pit bay or place in line changed).
function Service.refresh(player: Player)
	local p = profiles[player]
	if p then
		queueSync(p)
	end
end

function Service.getProfile(player: Player)
	local p = profiles[player]
	return if p and p.status == "active" then p else nil
end

function Service.transact(reason: string, build)
	return Transactions.run(store, reason, build)
end

local function onPlayerAdded(player: Player)
	local key = ServerConfig.KeyPrefix .. player.UserId
	local profile, err = store:load(key, player.UserId)
	if not profile then
		warn(("[Economy] could not load the profile of %s: %s"):format(player.Name, tostring(err)))
		if player.Parent then
			player:Kick(KICK[err] or "Your save could not be loaded. Please rejoin.")
		end
		return
	end
	if not player.Parent then
		store:release(profile) -- left while loading
		return
	end
	profile.player = player
	profiles[player] = profile
	log("ProfileLoaded", { player = player.Name, store = store.adapter.kind, items = Util.count(profile.data.instances), quarantined = Util.count(profile.data.quarantine) })
	flushSync(profile)
	notifyChanged(profile)
end

local function onPlayerRemoving(player: Player)
	local profile = profiles[player]
	profiles[player] = nil
	if profile then
		local ok, err = store:release(profile)
		if not ok then
			warn(("[Economy] final save failed for %s: %s"):format(player.Name, tostring(err)))
		end
	end
end

local function chooseAdapter()
	if RunService:IsStudio() then
		if ServerConfig.StudioStore == "memory" or not Adapters.dataStoresReachable() then
			warn("[Economy] Studio: using the in-memory profile store. Saves last until this playtest ends. "
				.. "Turn on Game Settings > Security > Enable Studio Access to API Services to test real saving.")
			return Adapters.memory()
		end
	end
	return Adapters.datastore(ServerConfig.DataStoreName, ServerConfig.SaveRetries)
end

function Service.start()
	if started then
		return
	end
	started = true
	remotes = ensureRemotes()
	store = ProfileStore.new({
		adapter = chooseAdapter(),
		registries = R,
		config = ServerConfig,
		log = log,
		onChanged = function(profile)
			queueSync(profile)
			notifyChanged(profile)
		end,
		onLost = function(profile)
			local player = profile.player
			if player then
				profiles[player] = nil
				if player.Parent then
					player:Kick(KICK.lost)
				end
			end
		end,
	})
	Service.store = store

	local api = {
		store = store,
		profileOf = Service.getProfile,
		snapshot = Service.snapshot,
		transact = Service.transact,
	}
	remotes.Dev.OnServerInvoke = function(player, cmd, args)
		local ok, res = pcall(DevCommands.handle, api, player, cmd, args)
		if not ok then
			warn("[Economy] dev command error:", res)
			return { ok = false, err = "serverError" }
		end
		local profile = Service.getProfile(player)
		if profile then
			queueSync(profile) -- refresh the panel (save state, etc.)
		end
		return res
	end

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end

	-- autosave: refreshes every lock and writes changes; spread across the interval
	task.spawn(function()
		while true do
			task.wait(ServerConfig.AutosaveSeconds)
			local list = {}
			for _, profile in store.loaded do
				table.insert(list, profile)
			end
			for _, profile in list do
				if profile.status == "active" then
					task.spawn(function()
						store:save(profile)
						queueSync(profile)
					end)
				end
				task.wait(math.min(1, ServerConfig.AutosaveSeconds / math.max(#list, 1) / 2))
			end
		end
	end)

	game:BindToClose(function()
		local pending = 0
		for player, profile in profiles do
			profiles[player] = nil
			pending += 1
			task.spawn(function()
				store:release(profile)
				pending -= 1
			end)
		end
		local t0 = os.clock()
		while pending > 0 and os.clock() - t0 < 25 do
			task.wait()
		end
	end)
	log("ServiceReady", { store = store.adapter.kind, currencies = #R.Currencies:list(), items = #R.Items:list(), modifiers = #R.Modifiers:list() })
end

return Service
