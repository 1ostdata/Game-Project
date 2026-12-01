-- Tests: automated economy tests. Run them from the dev panel ("Run tests") or on the server:
--   print(game:GetService("HttpService"):JSONEncode(require(game.ServerScriptService.Economy.Tests).run()))
-- They use their own in-memory store, fake clock and fixture definitions, so they never touch real player
-- profiles and do not break when the placeholder content changes. (The first test checks the real content.)
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Economy = ReplicatedStorage:WaitForChild("Economy")
local Util = require(Economy.Util)
local Balance = require(Economy.Balance)
local Validate = require(Economy.Validate)
local RealR = require(Economy.Registries)
local Registry = require(ReplicatedStorage:WaitForChild("ModeHub"):WaitForChild("Shared"):WaitForChild("Registry"))
local Server = script.Parent
local Adapters = require(Server.StoreAdapters)
local ProfileStore = require(Server.ProfileStore)
local Migrations = require(Server.Migrations)
local Transactions = require(Server.Transactions)
local ModRoll = require(Server.ModRoll)
local Uid = require(Server.Uid)
local DevCommands = require(Server.DevCommands)
local Loot = require(Server.Loot)
local Gathering = require(Server.Gathering)

local Tests = {}
local cases = {}

local function test(name: string, fn)
	table.insert(cases, { name = name, fn = fn })
end

local function check(cond, msg)
	if not cond then
		error(if type(msg) == "string" then msg else "check failed", 2)
	end
end

local function eq(a, b, msg)
	if not Util.deepEqual(a, b) then
		error((msg or "values differ") .. ": got " .. tostring(a) .. ", expected " .. tostring(b), 2)
	end
end

---------------------------------------------------------------- fixtures
local F = { Currencies = Registry.new("Currency"), Items = Registry.new("Item"), Modifiers = Registry.new("Modifier") }
F.Currencies:register({ id = "cur.test", name = "Test Coin" })
F.Modifiers:register({ id = "mod.a", name = "A", stat = "s", unit = "percent", min = 5, max = 15, step = 1, weight = 3, appliesTo = { "pitItem" } })
F.Modifiers:register({ id = "mod.b", name = "B", stat = "s", unit = "flat", min = 1, max = 3, step = 1, weight = 1, appliesTo = { "pitItem" } })
F.Items:register({ id = "res.test", name = "Test Resource", kind = "resource", stackable = true, tradable = true, rarity = "common" })
F.Items:register({ id = "pit.test", name = "Test Machine", kind = "pitItem", stackable = false, tradable = true, rarity = "rare",
	footprint = { x = 2, z = 1, h = 1 }, modifierSlots = { min = 1, max = 2 }, modifierPool = { "mod.a", "mod.b" } })
F.Items:register({ id = "pit.bound", name = "Bound Machine", kind = "pitItem", stackable = false, tradable = false, rarity = "common",
	footprint = { x = 1, z = 1, h = 1 } })

local CFG = { LoadAttempts = 2, LoadRetryDelay = 0, LockStaleSeconds = 180 }

-- A fresh in-memory "cloud" with a fake clock; env.store(jobId) is one server using it.
local function env()
	local now = 1000
	local e = { adapter = Adapters.memory() }
	e.clock = function()
		return now
	end
	e.advance = function(s)
		now += s
	end
	e.store = function(jobId)
		return ProfileStore.new({ adapter = e.adapter, registries = F, jobId = jobId or "A", clock = e.clock, wait = function() end, config = CFG })
	end
	return e
end

local function tx(store, build, rng)
	return Transactions.run(store, "test", build, rng and { rng = rng })
end

---------------------------------------------------------------- definitions
test("shipped definitions load and pass validation", function()
	check(#RealR.Items:list() > 0 and #RealR.Currencies:list() > 0, "no shipped definitions")
	for _, d in RealR.Modifiers:list() do
		check(Validate.modifier(d))
	end
	for _, d in RealR.Items:list() do
		local ok, err = Validate.item(d, RealR.Modifiers)
		check(ok, err)
	end
end)

test("the validator rejects broken definitions", function()
	local base = { id = "pit.x", name = "X", kind = "pitItem", stackable = false, tradable = true, rarity = "common",
		footprint = { x = 1, z = 1, h = 1 }, modifierSlots = { min = 0, max = 1 }, modifierPool = { "mod.a" } }
	local function variant(patch)
		local d = Util.deepCopy(base)
		for k, v in patch do
			d[k] = v
		end
		return d
	end
	check(Validate.item(base, F.Modifiers), "the valid base definition was rejected")
	local bad = {
		variant({ id = "nodot" }),
		variant({ stackable = true }),
		variant({ footprint = { x = 0, z = 1, h = 1 } }),
		variant({ footprint = { x = 1.5, z = 1, h = 1 } }),
		variant({ modifierPool = { "mod.missing" } }),
		variant({ modifierSlots = { min = 0, max = 3 } }),
		variant({ modifierSlots = { min = 2, max = 1 } }),
		variant({ rarity = "mythic" }),
		variant({ kind = "spaceship" }),
		variant({ tradable = "yes" }),
	}
	for i, d in bad do
		check(not Validate.item(d, F.Modifiers), "broken definition " .. i .. " was accepted")
	end
	check(not Validate.modifier({ id = "mod.z", name = "Z", min = 1, max = 4, step = 2, weight = 1, appliesTo = { "pitItem" } }),
		"a modifier whose range is not a multiple of its step was accepted")
end)

---------------------------------------------------------------- IDs
test("10,000 new item IDs are unique and well formed", function()
	local seen = {}
	for _ = 1, 10000 do
		local u = Uid.new()
		check(Uid.valid(u), "malformed ID " .. tostring(u))
		check(not seen[u], "duplicate ID " .. u)
		seen[u] = true
	end
end)

---------------------------------------------------------------- schema
test("a new profile starts from the template at the current version", function()
	local s = env().store()
	local p = assert(s:load("k1"))
	eq(p.data.schemaVersion, Migrations.CURRENT, "version")
	check(next(p.data.instances) == nil and next(p.data.currencies) == nil and next(p.data.stacks) == nil, "new profile is not empty")
	check(p.data.createdAt > 0, "createdAt not set")
end)

test("migrations run in order and fill missing fields without overwriting", function()
	local steps = {
		[0] = function()
			return { a = 1 }
		end,
		[1] = function(d)
			d.b = d.a + 1
			return d
		end,
		[2] = function(d)
			d.c = d.b * 10
			return d
		end,
	}
	local ok, d = Migrations.run(nil, steps, 3, { a = 99, x = { y = 1 } })
	check(ok, d)
	eq(d.c, 20, "chain result")
	eq(d.schemaVersion, 3, "version")
	eq(d.a, 1, "an existing value was overwritten")
	eq(d.x and d.x.y, 1, "a missing field was not filled")
	local ok2, d2 = Migrations.run({ schemaVersion = 1, a = 5 }, steps, 3, {})
	check(ok2, d2)
	eq(d2.c, 60, "upgrade from the middle of the chain")
end)

test("a missing migration step fails instead of guessing", function()
	local ok, err = Migrations.run({ schemaVersion = 1 }, { [0] = function()
		return {}
	end }, 3, {})
	check(not ok and tostring(err):find("missingMigration") ~= nil, "expected missingMigration, got " .. tostring(err))
end)

test("a profile from a newer version is refused and left untouched", function()
	local e = env()
	local future = { data = { schemaVersion = 99, currencies = { ["cur.test"] = 7 } } }
	e.adapter.data.k2 = Util.deepCopy(future)
	local p, err = e.store():load("k2")
	check(p == nil and err == "futureVersion", "expected futureVersion, got " .. tostring(err))
	local _, rec = e.adapter:get("k2")
	eq(rec.data, future.data, "stored data changed")
	check(rec.lock == nil, "the lock was not given back")
end)

---------------------------------------------------------------- persistence and locking
test("save and reload returns identical data", function()
	local e = env()
	local a = e.store("A")
	local p = assert(a:load("k3"))
	local ok, res = tx(a, function(t)
		t:currency(p, "cur.test", 250)
		t:stack(p, "res.test", 12)
		t:grant(p, "pit.test")
		t:grant(p, "pit.bound")
	end)
	check(ok, res)
	local before = Util.deepCopy(p.data)
	check(a:release(p), "release failed")
	local q = assert(e.store("B"):load("k3"))
	eq(q.data, before, "reloaded data differs")
end)

test("a second server cannot load a profile that is in use", function()
	local e = env()
	local a, b = e.store("A"), e.store("B")
	local p = assert(a:load("k4"))
	local q, err = b:load("k4")
	check(q == nil and err == "locked", "the second server loaded a locked profile (" .. tostring(err) .. ")")
	check(a:release(p), "release failed")
	check(b:load("k4") ~= nil, "could not load after release")
end)

test("a stale lock is taken over and the old server stops writing", function()
	local e = env()
	local a, b = e.store("A"), e.store("B")
	local p = assert(a:load("k5"))
	check(tx(a, function(t)
		t:currency(p, "cur.test", 10)
	end))
	check(a:save(p), "save failed")
	e.advance(181)
	local q = assert(b:load("k5"))
	eq(q.data.currencies["cur.test"], 10, "the new server sees the saved balance")
	local ok, err = a:save(p)
	check(not ok and err == "lost", "the old server kept writing (" .. tostring(err) .. ")")
	eq(p.status, "lost", "status")
	check(not tx(a, function(t)
		t:currency(p, "cur.test", 5)
	end), "a transaction was accepted on a lost profile")
	local _, rec = e.adapter:get("k5")
	eq(rec.lock.jobId, "B", "lock owner")
end)

test("a failed save keeps the session and succeeds on retry", function()
	local e = env()
	local s = e.store()
	local p = assert(s:load("kC"))
	check(tx(s, function(t)
		t:currency(p, "cur.test", 3)
	end))
	e.adapter.failNext = 1
	check(not s:save(p), "the simulated failure did not fail")
	eq(p.status, "active", "a failed save ended the session")
	check(s:save(p), "retry failed")
	local _, rec = e.adapter:get("kC")
	eq(rec.data.currencies["cur.test"], 3, "saved balance")
end)

test("released profiles refuse transactions", function()
	local s = env().store()
	local p = assert(s:load("kB"))
	check(s:release(p), "release failed")
	check(not tx(s, function(t)
		t:currency(p, "cur.test", 1)
	end), "transaction accepted on a released profile")
end)

---------------------------------------------------------------- transactions
test("a failed transaction changes nothing", function()
	local s = env().store()
	local p = assert(s:load("k6"))
	check(tx(s, function(t)
		t:currency(p, "cur.test", 50)
	end))
	local before, rev = Util.deepCopy(p.data), p.rev
	check(not tx(s, function(t)
		t:currency(p, "cur.test", 100)
		t:grant(p, "pit.test")
		t:stack(p, "res.test", -5)
	end), "an overdraft was accepted")
	eq(p.data, before, "state changed")
	eq(p.rev, rev, "revision changed")
	check(not tx(s, function(t)
		t:currency(p, "cur.test", 1)
		error("boom")
	end), "a build that errored was accepted")
	eq(p.data, before, "state changed after a build error")
end)

test("invalid amounts, IDs and profiles are rejected", function()
	local s = env().store()
	local p = assert(s:load("k7"))
	check(tx(s, function(t)
		t:currency(p, "cur.test", 10)
	end))
	local impostor = { key = "k7", status = "active", data = p.data, rev = 0 }
	local badCases = {
		function(t) t:currency(p, "cur.test", 0 / 0) end,
		function(t) t:currency(p, "cur.test", math.huge) end,
		function(t) t:currency(p, "cur.test", 1.5) end,
		function(t) t:currency(p, "cur.test", 0) end,
		function(t) t:currency(p, "cur.test", "5") end,
		function(t) t:currency(p, "cur.test", -11) end,
		function(t) t:currency(p, "cur.nope", 1) end,
		function(t) t:currency(p, "cur.test", 1e13) end,
		function(t) t:stack(p, "pit.test", 1) end,
		function(t) t:grant(p, "res.test") end,
		function(t) t:grant(p, "pit.test", { mods = { { id = "mod.a", value = 99 } } }) end,
		function(t) t:grant(p, "pit.test", { mods = { { id = "mod.a", value = 5 }, { id = "mod.a", value = 6 } } }) end,
		function(t) t:grant(p, "pit.test", { mods = {} }) end,
		function(t) t:remove(p, "not-a-real-id") end,
		function(t) t:currency(impostor, "cur.test", 1) end,
		function(t) t:currency(nil, "cur.test", 1) end,
		function(_t) end,
	}
	for i, build in badCases do
		check(not tx(s, build), "bad case " .. i .. " was accepted")
	end
	eq(p.data.currencies["cur.test"], 10, "balance changed")
end)

test("granted items roll valid modifiers and are logged", function()
	local s = env().store()
	local p = assert(s:load("k8"))
	local rng = Random.new(42)
	local counts = {}
	for _ = 1, 200 do
		local ok, res = tx(s, function(t)
			t:grant(p, "pit.test")
		end, rng)
		check(ok, res)
		local uid = res.granted[1]
		local inst = p.data.instances[uid]
		check(inst and inst.def == "pit.test", "instance missing")
		check(ModRoll.validate(F.Items:get("pit.test"), inst.mods, F), "rolled modifiers are invalid")
		counts[#inst.mods] = (counts[#inst.mods] or 0) + 1
		check(s.uidOwner[uid] == p, "ownership index not updated")
	end
	check((counts[1] or 0) > 0 and (counts[2] or 0) > 0, "the number of modifiers never varied")
	check(#p.data.ledger == Balance.LedgerKeep, "ledger not trimmed to LedgerKeep")
	eq(p.data.counters.tx, 200, "transaction counter")
end)

test("moving an item transfers ownership exactly once", function()
	local s = env().store()
	local a = assert(s:load("k9a"))
	local b = assert(s:load("k9b"))
	local _, res = tx(s, function(t)
		t:grant(a, "pit.test")
		t:grant(a, "pit.bound")
	end)
	local uid, bound = res.granted[1], res.granted[2]
	check(tx(s, function(t)
		t:move(a, b, uid)
	end), "move failed")
	check(a.data.instances[uid] == nil and b.data.instances[uid] ~= nil and s.uidOwner[uid] == b, "ownership did not move")
	check(not tx(s, function(t)
		t:move(a, b, uid)
	end), "moved an item the sender no longer owns")
	check(not tx(s, function(t)
		t:move(b, a, uid)
		t:move(b, a, uid)
	end), "the same item moved twice in one transaction")
	check(not tx(s, function(t)
		t:move(a, b, bound)
	end), "an untradable item moved")
	check(b.data.instances[uid] ~= nil and a.data.instances[bound] ~= nil, "failed moves changed state")
end)

test("duplicate and unknown items found on load are quarantined, not deleted", function()
	local e = env()
	local s = e.store()
	local a = assert(s:load("kAa"))
	local _, res = tx(s, function(t)
		t:grant(a, "pit.test")
	end)
	local uid = res.granted[1]
	local ghost = Uid.new()
	e.adapter.data.kAb = { data = { schemaVersion = Migrations.CURRENT, instances = {
		[uid] = Util.deepCopy(a.data.instances[uid]),
		[ghost] = { def = "pit.removed_from_game", mods = {}, createdAt = 1 },
	} } }
	local b = assert(s:load("kAb"))
	check(b.data.instances[uid] == nil and b.data.quarantine[uid] ~= nil and b.data.quarantine[uid].reason == "duplicateUid", "duplicate not quarantined")
	check(b.data.quarantine[ghost] ~= nil and b.data.quarantine[ghost].reason == "unknownDef", "unknown item not quarantined")
	check(s.uidOwner[uid] == a and a.data.instances[uid] ~= nil, "the original owner lost the item")
end)

---------------------------------------------------------------- client requests
test("dev commands reject unauthorized and malformed requests", function()
	local s = env().store()
	local p = assert(s:load("kD"))
	local fake = { UserId = -12345 }
	local api = {
		store = s,
		profileOf = function(pl)
			return if pl == fake then p else nil
		end,
		snapshot = function()
			return {}
		end,
		transact = function(reason, build)
			return Transactions.run(s, reason, build)
		end,
		registries = F,
	}
	local live = { isStudio = false, skipRate = true }
	local studio = { isStudio = true, skipRate = true }
	eq(DevCommands.handle(api, fake, "grantCurrency", { id = "cur.test", n = 5 }, live).err, "notAuthorized", "live server, not an admin")
	local bad = {
		{ nil, {} },
		{ 42, {} },
		{ "noSuchCommand", {} },
		{ "grantCurrency", { id = 7, n = 5 } },
		{ "grantCurrency", { id = "cur.test", n = "5" } },
		{ "grantCurrency", { id = "cur.test", n = 1e20 } },
		{ "grantCurrency", { id = "cur.test", n = 0 / 0 } },
		{ "grantCurrency", { id = "cur.test", n = 2.5 } },
		{ "grantCurrency", { id = "cur.nope", n = 5 } },
		{ "grantCurrency", { id = "cur.test", n = -5 } },
		{ "removeItem", { uid = {} } },
		{ "removeItem", { uid = "someone-elses-item" } },
		{ "grantItem", { id = "res.test" } },
		{ "grantItem", { id = { "pit.test" } } },
	}
	for i, c in bad do
		local r = DevCommands.handle(api, fake, c[1], c[2], studio)
		check(type(r) == "table" and r.ok == false, "malformed request " .. i .. " was accepted")
	end
	eq(p.data.currencies["cur.test"], nil, "rejected requests changed the balance")
	local r = DevCommands.handle(api, fake, "grantCurrency", { id = "cur.test", n = 5 }, studio)
	check(r.ok, "a valid request was refused: " .. tostring(r.err))
	eq(p.data.currencies["cur.test"], 5, "the valid request was not applied")
	check(DevCommands.handle(api, { UserId = 1 }, "grantCurrency", { id = "cur.test", n = 5 }, studio).ok == false,
		"a request from a player without a loaded profile was accepted")
end)

---------------------------------------------------------------- loot and gathering (Milestone 2)
local LOOT_FIXTURE = { id = "loot.test", pools = {
	{ rolls = 1, entries = {
		{ weight = 50, currency = "cur.test", min = 2, max = 4 },
		{ weight = 30, stack = "res.test", min = 1, max = 1 },
		{ weight = 20, item = "pit.test" },
	} },
	{ rolls = 2, entries = { { weight = 1, nothing = true } } },
} }

test("shipped loot tables and spot types validate", function()
	check(#RealR.LootTables:list() > 0 and #RealR.NodeTypes:list() > 0, "no shipped loot tables or spot types")
	for _, d in RealR.LootTables:list() do
		local ok, err = Validate.lootTable(d, RealR)
		check(ok, err)
	end
	for _, d in RealR.NodeTypes:list() do
		local ok, err = Validate.nodeType(d, RealR)
		check(ok, err)
	end
end)

test("the loot validator rejects broken tables", function()
	check(Validate.lootTable(LOOT_FIXTURE, F), "the valid fixture was rejected")
	local function entry(e)
		return { id = "loot.bad", pools = { { rolls = 1, entries = { e } } } }
	end
	local bad = {
		{ id = "loot.bad", pools = {} },
		{ id = "loot.bad", pools = { { rolls = 0, entries = { { weight = 1, nothing = true } } } } },
		entry({ weight = 0, nothing = true }),
		entry({ weight = 1 }),
		entry({ weight = 1, currency = "cur.test", stack = "res.test", min = 1, max = 1 }),
		entry({ weight = 1, currency = "cur.nope", min = 1, max = 1 }),
		entry({ weight = 1, currency = "cur.test", min = 3, max = 2 }),
		entry({ weight = 1, stack = "pit.test", min = 1, max = 1 }),
		entry({ weight = 1, item = "res.test" }),
		entry({ weight = 0 / 0, nothing = true }),
	}
	for i, d in bad do
		check(not Validate.lootTable(d, F), "broken loot table " .. i .. " was accepted")
	end
	check(not Validate.nodeType({ id = "node.x", name = "X", tier = 0, gate = "touch", radius = 2, respawn = 4000, loot = "loot.test" },
		{ LootTables = { get = function() return LOOT_FIXTURE end } }), "a 4000 s respawn was accepted")
end)

test("loot weights hold within 3 percent over 10,000 rolls", function()
	local rng = Random.new(7)
	local entries = LOOT_FIXTURE.pools[1].entries
	local counts = {}
	for _ = 1, 10000 do
		local e = Loot.pick(entries, rng)
		counts[e] = (counts[e] or 0) + 1
	end
	for _, e in entries do
		local share = (counts[e] or 0) / 10000
		check(math.abs(share - e.weight / 100) <= 0.03, string.format("weight %d came out at %.1f%%", e.weight, share * 100))
	end
	local r = Loot.roll(LOOT_FIXTURE, Random.new(3))
	check(not Loot.isEmpty(r), "a roll of the first pool gave nothing")
end)

test("loot rewards are granted all-or-nothing", function()
	local s = env().store()
	local p = assert(s:load("kL"))
	local rewards = { currencies = { ["cur.test"] = 4 }, stacks = { ["res.test"] = 2 }, items = { "pit.test" } }
	local ok, res = Transactions.run(s, "gather:test", function(tx)
		Loot.apply(tx, p, rewards, "gather:test")
	end)
	check(ok, res)
	eq(p.data.currencies["cur.test"], 4, "currency")
	eq(p.data.stacks["res.test"], 2, "stack")
	check(#res.granted == 1 and p.data.instances[res.granted[1]].origin == "gather:test", "item or origin")
	local before = Util.deepCopy(p.data)
	check(not Transactions.run(s, "gather:test", function(tx)
		Loot.apply(tx, p, { currencies = { ["cur.test"] = 5 }, stacks = {}, items = { "pit.not_real" } }, "gather:test")
	end), "a reward with an unknown item was granted")
	eq(p.data, before, "a failed reward changed the profile")
end)

test("gathering gates: touch, swept touch, speed and slam", function()
	local P = { SlamRadius = 14, FireballSpeedThreshold = 50 }
	local node = Vector3.new(0, 0, 0)
	local touch = { gate = "touch", radius = 2 }
	local speed = { gate = "speed", radius = 2, minSpeedParam = "FireballSpeedThreshold" }
	local slam = { gate = "slam", radius = 3 }
	local function obs(prev, pos, vel, land)
		return { prev = prev, pos = pos, vel = vel or Vector3.zero, ballRadius = 4, now = 100, slamLand = land }
	end
	check(Gathering.gateOk(touch, node, obs(Vector3.new(5, 0, 0), Vector3.new(5, 0, 0)), P), "touch within reach refused")
	check(not Gathering.gateOk(touch, node, obs(Vector3.new(7, 0, 0), Vector3.new(7, 0, 0)), P), "touch out of reach accepted")
	check(Gathering.gateOk(touch, node, obs(Vector3.new(-20, 0, 1), Vector3.new(20, 0, 1)), P), "a fast pass through the spot between frames was missed")
	check(not Gathering.gateOk(speed, node, obs(Vector3.new(3, 0, 0), Vector3.new(3, 0, 0), Vector3.new(40, -30, 0)), P), "slow (vertical speed only counts horizontally) accepted")
	check(Gathering.gateOk(speed, node, obs(Vector3.new(3, 0, 0), Vector3.new(3, 0, 0), Vector3.new(36, 0, 36)), P), "fast enough refused")
	check(Gathering.gateOk(slam, node, obs(Vector3.zero, Vector3.zero, nil, { t = 99.8, pos = Vector3.new(15, 5, 0) }), P), "slam in range refused")
	check(not Gathering.gateOk(slam, node, obs(Vector3.zero, Vector3.zero, nil, { t = 99.8, pos = Vector3.new(19, 0, 0) }), P), "slam too far accepted")
	check(not Gathering.gateOk(slam, node, obs(Vector3.zero, Vector3.zero, nil, { t = 98, pos = Vector3.zero }), P), "an old slam accepted")
	check(not Gathering.gateOk(slam, node, obs(Vector3.zero, Vector3.zero), P), "rolling onto a slam spot without slamming accepted")
end)

test("teleports get no swept pickup credit", function()
	local a, b = Vector3.new(0, 0, 0), Vector3.new(4, 0, 0)
	eq(Gathering.sweepStart(a, 10, b, 10 + 1 / 60, 150), a, "a normal 4-stud frame lost its sweep")
	eq(Gathering.sweepStart(a, 10, Vector3.new(59, 0, 0), 10 + 1 / 60, 150), Vector3.new(59, 0, 0), "a 59-stud jump in one frame was swept")
	eq(Gathering.sweepStart(a, 10, Vector3.new(30, 0, 0), 10.25, 150), a, "30 studs over 0.25 s (120 studs/s) lost its sweep")
	eq(Gathering.sweepStart(nil, nil, b, 10, 150), b, "the first observation was swept from nowhere")
end)

test("spot timers and the per-minute cap", function()
	local st = { ready = { a = 50 }, recent = {} }
	check(not Gathering.canCollect(st, "a", 40, 3), "collected before the timer ended")
	check(Gathering.canCollect(st, "a", 50, 3), "refused once the timer ended")
	st.recent = { 10, 20, 30 }
	local ok, why = Gathering.canCollect(st, "b", 40, 3)
	check(not ok and why == "cap", "the per-minute cap did not apply")
	check(Gathering.canCollect(st, "b", 71, 3), "the cap did not expire after 60 s")
	eq(#st.recent, 2, "old entries were not pruned")
end)

---------------------------------------------------------------- runner
function Tests.run()
	local out = { passed = 0, failed = 0, results = {} }
	local t0 = os.clock()
	for _, c in cases do
		local ok, err = pcall(c.fn)
		table.insert(out.results, { name = c.name, ok = ok, err = if ok then nil else tostring(err) })
		if ok then
			out.passed += 1
		else
			out.failed += 1
		end
	end
	out.ms = math.round((os.clock() - t0) * 1000)
	return out
end

function Tests.count(): number
	return #cases
end

return Tests
