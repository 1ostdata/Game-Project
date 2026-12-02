-- Transactions: the only way economy state changes.
-- A transaction collects operations, checks every one of them against the current state, then applies them
-- all without yielding, so it either fully happens or changes nothing. Each applied transaction adds a
-- ledger entry to every profile it touched.
--
--   local ok, result = Transactions.run(store, "questReward", function(tx)
--       tx:currency(profile, "cur.marks", 100)
--       tx:stack(profile, "res.teacup_shard", -3)
--       local uid = tx:grant(profile, "pit.melting_clock", { origin = "quest" })
--   end)
--   -- ok == false: result is the reason, nothing changed
--   -- ok == true:  result = { txId = string, granted = { uid, ... } }
--
-- The build function must not yield. Profiles must be active profiles loaded in the same store.
-- Known limit: a move between two profiles is atomic in memory, but the two profiles are saved separately.
-- Trading (a later milestone) adds escrow and recovery for that case.
local HttpService = game:GetService("HttpService")
local Economy = game:GetService("ReplicatedStorage"):WaitForChild("Economy")
local Util = require(Economy.Util)
local Balance = require(Economy.Balance)
local Uid = require(script.Parent.Uid)
local ModRoll = require(script.Parent.ModRoll)
local PitGrid = require(Economy.PitGrid)

local T = {}
T.rng = Random.new()

local Tx = {}
Tx.__index = Tx

function Tx:currency(profile, id, delta)
	table.insert(self.ops, { op = "currency", p = profile, id = id, n = delta })
end

function Tx:stack(profile, id, delta)
	table.insert(self.ops, { op = "stack", p = profile, id = id, n = delta })
end

-- opts: { mods = list (checked; rolled when omitted), origin = string (defaults to the reason) }
-- Returns the new item's ID (it only exists if the transaction succeeds).
function Tx:grant(profile, id, opts)
	opts = opts or {}
	local uid = Uid.new()
	table.insert(self.ops, { op = "grant", p = profile, id = id, uid = uid, mods = Util.deepCopy(opts.mods), origin = opts.origin })
	return uid
end

function Tx:remove(profile, uid)
	table.insert(self.ops, { op = "remove", p = profile, uid = uid })
end

function Tx:move(from, to, uid)
	table.insert(self.ops, { op = "move", from = from, to = to, uid = uid })
end

-- Change where an owned unique item is: nil = carried, or a PitGrid location (installed / stored).
-- The profile's whole resulting Pit layout must validate, or the transaction is refused.
function Tx:locate(profile, uid, loc)
	table.insert(self.ops, { op = "locate", p = profile, uid = uid, loc = Util.deepCopy(loc) })
end

-- Player progress (Milestone 5), kept in data.progress:
-- claim: marks a once-only reward as claimed. Refused if the key is already claimed, so a reward granted in the
--        same transaction can never be paid twice (retries, rejoins, duplicate requests).
function Tx:claim(profile, key)
	table.insert(self.ops, { op = "claim", p = profile, key = key })
end

-- counter: adds a positive whole number to a progress counter.
function Tx:counter(profile, key, delta)
	table.insert(self.ops, { op = "counter", p = profile, key = key, n = delta })
end

-- flag: sets a small value (true/false, a finite number or a string of up to 64 characters), or nil to clear it.
function Tx:flag(profile, key, value)
	table.insert(self.ops, { op = "flag", p = profile, key = key, v = value })
end

local function progressKey(k): boolean
	return type(k) == "string" and #k >= 1 and #k <= 64 and k:match("^[%w_%.%-]+$") ~= nil
end

local function flagValue(v): boolean
	local t = type(v)
	return v == nil or t == "boolean" or (t == "number" and v == v and math.abs(v) < math.huge) or (t == "string" and #v <= 64)
end

local function validate(store, tx)
	local R = store.R
	if #tx.ops == 0 then
		return false, "empty transaction"
	end
	if #tx.ops > Balance.MaxOpsPerTransaction then
		return false, "too many operations"
	end
	local function live(p): boolean
		return type(p) == "table" and p.status == "active" and store.loaded[p.key] == p
	end
	local deltas = { currency = {}, stack = {} } -- [op][profile][id] = net change
	local touchedUid = {}
	local instDelta = {} -- [profile] = net change in unique item count
	local locates = {} -- [profile] = { [uid] = loc or false }
	local claimed = {} -- [profile] = { [key] = true } claimed earlier in this transaction
	local counted = {} -- [profile] = { [key] = net change }
	for i, o in tx.ops do
		local where = "op " .. i .. " (" .. tostring(o.op) .. "): "
		if o.op == "currency" or o.op == "stack" then
			if not live(o.p) then
				return false, where .. "profile is not active"
			end
			if not Util.isWhole(o.n) or o.n == 0 then
				return false, where .. "amount must be a non-zero whole number"
			end
			if o.op == "currency" then
				if type(o.id) ~= "string" or not R.Currencies:get(o.id) then
					return false, where .. "unknown currency " .. tostring(o.id)
				end
			else
				local def = type(o.id) == "string" and R.Items:get(o.id)
				if not def then
					return false, where .. "unknown item " .. tostring(o.id)
				end
				if not def.stackable then
					return false, where .. o.id .. " is not stackable"
				end
			end
			local byProfile = deltas[o.op]
			byProfile[o.p] = byProfile[o.p] or {}
			byProfile[o.p][o.id] = (byProfile[o.p][o.id] or 0) + o.n
		elseif o.op == "grant" then
			if not live(o.p) then
				return false, where .. "profile is not active"
			end
			local def = type(o.id) == "string" and R.Items:get(o.id)
			if not def then
				return false, where .. "unknown item " .. tostring(o.id)
			end
			if def.stackable then
				return false, where .. o.id .. " is stackable; use stack()"
			end
			if o.mods ~= nil then
				local okMods, err = ModRoll.validate(def, o.mods, R)
				if not okMods then
					return false, where .. err
				end
			else
				o.mods = ModRoll.roll(def, R, tx.rng)
			end
			if o.origin ~= nil and (type(o.origin) ~= "string" or #o.origin > 64) then
				return false, where .. "bad origin"
			end
			if touchedUid[o.uid] or store.uidOwner[o.uid] then
				return false, where .. "item ID collision"
			end
			touchedUid[o.uid] = true
			instDelta[o.p] = (instDelta[o.p] or 0) + 1
		elseif o.op == "remove" or o.op == "move" then
			local from = if o.op == "remove" then o.p else o.from
			if not live(from) then
				return false, where .. "profile is not active"
			end
			if type(o.uid) ~= "string" then
				return false, where .. "bad item ID"
			end
			if touchedUid[o.uid] then
				return false, where .. "the same item is used twice in one transaction"
			end
			local rec = from.data.instances[o.uid]
			if not rec or store.uidOwner[o.uid] ~= from then
				return false, where .. "item is not owned by that profile"
			end
			if rec.loc ~= nil then
				return false, where .. "item is installed or stored in the Pit; take it out first"
			end
			if o.op == "move" then
				if not live(o.to) then
					return false, where .. "receiving profile is not active"
				end
				if o.to == from then
					return false, where .. "cannot move an item to the profile that has it"
				end
				local def = R.Items:get(rec.def)
				if not def or not def.tradable then
					return false, where .. "item is not tradable"
				end
				instDelta[o.to] = (instDelta[o.to] or 0) + 1
			end
			touchedUid[o.uid] = true
			instDelta[from] = (instDelta[from] or 0) - 1
		elseif o.op == "locate" then
			if not live(o.p) then
				return false, where .. "profile is not active"
			end
			if type(o.uid) ~= "string" then
				return false, where .. "bad item ID"
			end
			if touchedUid[o.uid] then
				return false, where .. "the same item is used twice in one transaction"
			end
			if not o.p.data.instances[o.uid] or store.uidOwner[o.uid] ~= o.p then
				return false, where .. "item is not owned by that profile"
			end
			if not PitGrid.validLoc(o.loc) then
				return false, where .. "bad location"
			end
			touchedUid[o.uid] = true
			locates[o.p] = locates[o.p] or {}
			locates[o.p][o.uid] = if o.loc == nil then false else o.loc
		elseif o.op == "claim" or o.op == "counter" or o.op == "flag" then
			if not live(o.p) then
				return false, where .. "profile is not active"
			end
			if not progressKey(o.key) then
				return false, where .. "bad progress key"
			end
			local prog = o.p.data.progress
			if type(prog) ~= "table" then
				return false, where .. "profile has no progress data"
			end
			if o.op == "claim" then
				claimed[o.p] = claimed[o.p] or {}
				if prog.claims[o.key] ~= nil or claimed[o.p][o.key] then
					return false, where .. "already claimed: " .. o.key
				end
				claimed[o.p][o.key] = true
			elseif o.op == "counter" then
				if not Util.isWhole(o.n) or o.n <= 0 then
					return false, where .. "a counter step must be a positive whole number"
				end
				counted[o.p] = counted[o.p] or {}
				counted[o.p][o.key] = (counted[o.p][o.key] or 0) + o.n
				if (prog.counters[o.key] or 0) + counted[o.p][o.key] > Balance.MaxCurrency then
					return false, where .. "counter would exceed the cap"
				end
			elseif not flagValue(o.v) then
				return false, where .. "bad flag value"
			end
		else
			return false, where .. "unknown operation"
		end
	end
	-- the Pit layout each profile would have afterwards must be valid as a whole
	for p, changes in locates do
		local view = {}
		for uid, inst in p.data.instances do
			view[uid] = inst
		end
		for uid, loc in changes do
			view[uid] = { def = p.data.instances[uid].def, loc = if loc == false then nil else loc }
		end
		local ok, err = PitGrid.validate(view, R, store.pitConfig)
		if not ok then
			return false, err
		end
	end
	for p, ids in deltas.currency do
		for id, d in ids do
			local after = (p.data.currencies[id] or 0) + d
			if after < 0 then
				return false, "not enough " .. id
			end
			if after > Balance.MaxCurrency then
				return false, id .. " would exceed the cap"
			end
		end
	end
	for p, ids in deltas.stack do
		for id, d in ids do
			local after = (p.data.stacks[id] or 0) + d
			if after < 0 then
				return false, "not enough " .. id
			end
			if after > Balance.MaxStack then
				return false, id .. " would exceed the cap"
			end
		end
	end
	for p, d in instDelta do
		if d > 0 and Util.count(p.data.instances) + d > Balance.MaxInstances then
			return false, "unique item limit reached"
		end
	end
	return true
end

local function apply(store, tx, reason: string)
	local txId = HttpService:GenerateGUID(false)
	local now = store.clock()
	local lines, granted = {}, {}
	local pitTouched = {}
	local function note(p, line)
		lines[p] = lines[p] or {}
		table.insert(lines[p], line)
	end
	local function addCount(map, id, n)
		local v = (map[id] or 0) + n
		map[id] = if v == 0 then nil else v
	end
	-- Curiosity Catalogue discovery (Milestone 5 slice 2): the first time a profile receives an item, whatever the
	-- source, it is recorded in the same transaction. Never inferred for items owned before this existed.
	local function discover(p, itemId)
		local prog = p.data.progress
		local key = "disc." .. itemId
		if type(prog) == "table" and prog.flags[key] == nil and #key <= 64 then
			prog.flags[key] = now
			note(p, "discovered " .. itemId)
		end
	end
	for _, o in tx.ops do
		if o.op == "currency" then
			addCount(o.p.data.currencies, o.id, o.n)
			note(o.p, string.format("%s %+d", o.id, o.n))
		elseif o.op == "stack" then
			addCount(o.p.data.stacks, o.id, o.n)
			note(o.p, string.format("%s %+d", o.id, o.n))
		elseif o.op == "grant" then
			o.p.data.instances[o.uid] = { def = o.id, mods = o.mods, createdAt = now, origin = o.origin or reason }
			store.uidOwner[o.uid] = o.p
			table.insert(granted, o.uid)
			note(o.p, "+" .. o.id .. " " .. o.uid)
			discover(o.p, o.id)
		elseif o.op == "remove" then
			local rec = o.p.data.instances[o.uid]
			o.p.data.instances[o.uid] = nil
			store.uidOwner[o.uid] = nil
			note(o.p, "-" .. rec.def .. " " .. o.uid)
		elseif o.op == "move" then
			local rec = o.from.data.instances[o.uid]
			o.from.data.instances[o.uid] = nil
			o.to.data.instances[o.uid] = rec
			store.uidOwner[o.uid] = o.to
			note(o.from, "out " .. rec.def .. " " .. o.uid .. " to " .. o.to.key)
			note(o.to, "in " .. rec.def .. " " .. o.uid .. " from " .. o.from.key)
			discover(o.to, rec.def)
		elseif o.op == "locate" then
			local rec = o.p.data.instances[o.uid]
			rec.loc = o.loc
			pitTouched[o.p] = true
			note(o.p, "loc " .. rec.def .. " " .. o.uid .. " -> " .. PitGrid.describe(o.loc))
		elseif o.op == "claim" then
			o.p.data.progress.claims[o.key] = now
			note(o.p, "claim " .. o.key)
		elseif o.op == "counter" then
			local c = o.p.data.progress.counters
			c[o.key] = (c[o.key] or 0) + o.n
			note(o.p, string.format("count %s %+d", o.key, o.n))
		elseif o.op == "flag" then
			o.p.data.progress.flags[o.key] = o.v
			note(o.p, "flag " .. o.key .. " = " .. tostring(o.v))
		end
	end
	for p in pitTouched do
		p.data.pit = p.data.pit or { rev = 0, scope = "profile" }
		p.data.pit.rev += 1
	end
	for p, plines in lines do
		local d = p.data
		d.counters.tx += 1
		table.insert(d.ledger, { id = txId, t = now, reason = reason, ops = plines })
		while #d.ledger > Balance.LedgerKeep do
			table.remove(d.ledger, 1)
		end
		p.rev += 1
		if store.onChanged then
			store.onChanged(p)
		end
	end
	return { txId = txId, granted = granted }
end

-- opts: { rng = Random } (tests pass a seeded generator)
function T.run(store, reason: string, build: (any) -> (), opts)
	if type(reason) ~= "string" or reason == "" or #reason > 64 then
		return false, "bad reason"
	end
	local tx = setmetatable({ ops = {}, rng = (opts and opts.rng) or T.rng }, Tx)
	local okBuild, buildErr = pcall(build, tx)
	if not okBuild then
		return false, "build failed: " .. tostring(buildErr)
	end
	local ok, err = validate(store, tx)
	if not ok then
		return false, err
	end
	return true, apply(store, tx, reason)
end

return T
