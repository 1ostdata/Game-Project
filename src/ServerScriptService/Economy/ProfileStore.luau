-- ProfileStore: session-locked player profiles on top of a store adapter.
-- Only one server holds a profile at a time. Loading takes the lock (or a lock that has gone stale), every
-- save refreshes it and first checks it is still ours, and releasing clears it. If another server has taken
-- the lock, this server marks the profile "lost" and stops writing, so two servers can never both spend the
-- same items.
--
-- Profile status: "active" (transactions allowed) -> "releasing" -> "released", or "lost".
-- The store also keeps uidOwner, an index of every item ID owned by a profile loaded on this server, used to
-- catch the same item appearing in two profiles.
local HttpService = game:GetService("HttpService")
local Util = require(game:GetService("ReplicatedStorage"):WaitForChild("Economy"):WaitForChild("Util"))
local PitGrid = require(game:GetService("ReplicatedStorage"):WaitForChild("Economy"):WaitForChild("PitGrid"))
local Migrations = require(script.Parent.Migrations)

local Store = {}
Store.__index = Store

-- opts:
--   adapter      StoreAdapters adapter
--   registries   economy registries (Items is used to check loaded instances)
--   config       { LoadAttempts, LoadRetryDelay, LockStaleSeconds }
--   jobId?       identifies this server in locks (tests pass fake ids for "other servers")
--   clock?       seconds; defaults to os.time
--   wait?        yield function; defaults to task.wait
--   migrations?  { steps, current, template = function }
--   onLost?      called with a profile when another server took its lock
--   onChanged?   called with a profile after a transaction or wipe changed it
--   log?         log(eventName, data)
function Store.new(opts)
	local self = setmetatable({}, Store)
	self.adapter = opts.adapter
	self.R = opts.registries
	self.cfg = opts.config
	self.jobId = opts.jobId or (if game.JobId ~= "" then game.JobId else "studio-" .. HttpService:GenerateGUID(false))
	self.clock = opts.clock or os.time
	self.wait = opts.wait or task.wait
	self.mig = opts.migrations or { steps = Migrations.steps, current = Migrations.CURRENT, template = Migrations.template }
	self.onLost = opts.onLost
	self.onChanged = opts.onChanged
	self.log = opts.log or function() end
	self.pitConfig = opts.pitConfig -- nil = Balance.Pit
	self.loaded = {} -- [key] = profile
	self.loading = {} -- [key] = true while a load is in flight
	self.uidOwner = {} -- [uid] = profile
	return self
end

-- Move anything unusable out of the live inventory into quarantine (kept for support, never deleted):
-- unknown item definitions, stackable items stored as instances, and item IDs another loaded profile owns.
local function scan(self, profile)
	local d = profile.data
	local moved = 0
	for uid, inst in d.instances do
		local def = type(inst) == "table" and self.R.Items:get(inst.def)
		local reason
		if not def then
			reason = "unknownDef"
		elseif def.stackable then
			reason = "notUnique"
		elseif self.uidOwner[uid] and self.uidOwner[uid] ~= profile then
			reason = "duplicateUid"
		end
		if reason then
			d.instances[uid] = nil
			local qKey = uid
			local n = 1
			while d.quarantine[qKey] do
				n += 1
				qKey = uid .. "#" .. n
			end
			d.quarantine[qKey] = { item = inst, reason = reason, t = self.clock() }
			moved += 1
			self.log("ItemQuarantined", { key = profile.key, uid = uid, reason = reason })
		else
			self.uidOwner[uid] = profile
		end
	end
	-- Pit layout: anything that no longer fits the rules goes back to carried (never deleted)
	for _, uid in PitGrid.repair(d.instances, self.R, self.pitConfig) do
		self.log("PitItemReturned", { key = profile.key, uid = uid })
		moved += 1
	end
	return moved
end

-- Yields. Returns profile, or nil and an error code ("alreadyLoaded", "locked", "futureVersion", ...).
function Store:load(key: string, ownerUserId: number?)
	if self.loaded[key] or self.loading[key] then
		return nil, "alreadyLoaded"
	end
	self.loading[key] = true
	local token = HttpService:GenerateGUID(false)
	local record, lastErr = nil, "locked"
	for attempt = 1, self.cfg.LoadAttempts do
		local outcome
		local ok, res = self.adapter:update(key, function(rec)
			rec = rec or {}
			local now = self.clock()
			local lock = rec.lock
			if lock and lock.jobId ~= self.jobId and now - (lock.t or 0) < self.cfg.LockStaleSeconds then
				outcome = "locked"
				return nil
			end
			outcome = if lock and lock.jobId ~= self.jobId then "stolen" else "taken"
			rec.lock = { jobId = self.jobId, token = token, t = now }
			return rec
		end)
		if ok and outcome ~= "locked" and type(res) == "table" then
			record = res
			if outcome == "stolen" then
				self.log("ProfileLockTakenOver", { key = key })
			end
			break
		end
		lastErr = if ok then "locked" else tostring(res)
		if attempt < self.cfg.LoadAttempts then
			self.wait(self.cfg.LoadRetryDelay)
		end
	end
	if not record then
		self.loading[key] = nil
		return nil, lastErr
	end

	local ok, dataOrErr = Migrations.run(record.data, self.mig.steps, self.mig.current, self.mig.template())
	if not ok then
		-- leave the stored data exactly as it was; only hand the lock back
		self.adapter:update(key, function(rec)
			if rec and rec.lock and rec.lock.token == token then
				rec.lock = nil
				return rec
			end
			return nil
		end)
		self.loading[key] = nil
		self.log("ProfileLoadRefused", { key = key, reason = dataOrErr })
		return nil, dataOrErr
	end

	local profile = {
		key = key,
		userId = ownerUserId,
		data = dataOrErr,
		token = token,
		status = "active",
		rev = 0, -- bumped by every change
		savedRev = -1, -- rev included in the last successful save
		loadedAt = self.clock(),
	}
	scan(self, profile)
	self.loading[key] = nil
	self.loaded[key] = profile
	return profile
end

function Store:_drop(profile, status: string)
	profile.status = status
	for uid in profile.data.instances do
		if self.uidOwner[uid] == profile then
			self.uidOwner[uid] = nil
		end
	end
	if self.loaded[profile.key] == profile then
		self.loaded[profile.key] = nil
	end
end

-- Yields. final = true also clears the lock (used by release).
function Store:save(profile, final: boolean?)
	if profile.status ~= "active" and profile.status ~= "releasing" then
		return false, profile.status
	end
	while profile.saving do
		self.wait(0.05)
	end
	if profile.status ~= "active" and profile.status ~= "releasing" then
		return false, profile.status
	end
	profile.saving = true
	local snapshot = Util.deepCopy(profile.data)
	local rev = profile.rev
	local lost = false
	local ok, err = self.adapter:update(profile.key, function(rec)
		if not rec or not rec.lock or rec.lock.token ~= profile.token then
			lost = true
			return nil
		end
		rec.data = snapshot
		rec.savedAt = self.clock()
		rec.lock = if final then nil else { jobId = self.jobId, token = profile.token, t = self.clock() }
		return rec
	end)
	profile.saving = false
	if lost then
		self:_drop(profile, "lost")
		self.log("ProfileLost", { key = profile.key })
		if self.onLost then
			task.spawn(self.onLost, profile)
		end
		return false, "lost"
	end
	if not ok then
		self.log("ProfileSaveFailed", { key = profile.key, err = err })
		return false, err
	end
	profile.savedRev = rev
	profile.lastSave = self.clock()
	return true
end

-- Yields. Stops transactions immediately, writes a final save and gives the lock back.
function Store:release(profile)
	if profile.status ~= "active" then
		return false, profile.status
	end
	profile.status = "releasing"
	local ok, err = self:save(profile, true)
	if profile.status == "releasing" then
		self:_drop(profile, "released")
	end
	return ok, err
end

-- Developer tool: reset a profile to a fresh template (keeps createdAt and the transaction counter).
function Store:wipe(profile, reason: string?)
	if profile.status ~= "active" then
		return false
	end
	for uid in profile.data.instances do
		if self.uidOwner[uid] == profile then
			self.uidOwner[uid] = nil
		end
	end
	local old = profile.data
	local fresh = self.mig.template()
	fresh.createdAt = old.createdAt
	fresh.counters.tx = (old.counters and old.counters.tx or 0) + 1
	table.insert(fresh.ledger, { id = HttpService:GenerateGUID(false), t = self.clock(), reason = reason or "wipe", ops = { "profile wiped" } })
	profile.data = fresh
	profile.rev += 1
	if self.onChanged then
		self.onChanged(profile)
	end
	return true
end

return Store
