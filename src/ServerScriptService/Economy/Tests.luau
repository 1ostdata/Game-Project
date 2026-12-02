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
local PitGrid = require(Economy.PitGrid)
local PitService = require(Server.PitService)
local PitEffects = require(Economy.PitEffects)
local Commissions = require(Server.Commissions)
local ShopService = require(Server.ShopService)
local Catalogue = require(Economy.Catalogue)
local PitView = require(Economy.PitView)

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
F.Items:register({ id = "pit.cab", name = "Test Cabinet", kind = "pitItem", stackable = false, tradable = true, rarity = "common",
	footprint = { x = 1, z = 1, h = 2 }, storage = { slots = 2 } })
F.Items:register({ id = "pit.slab", name = "Test Slab", kind = "pitItem", stackable = false, tradable = true, rarity = "common",
	footprint = { x = 2, z = 2, h = 1 } })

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
	e.store = function(jobId, registries)
		return ProfileStore.new({ adapter = e.adapter, registries = registries or F, jobId = jobId or "A", clock = e.clock, wait = function() end, config = CFG })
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
	check(Gathering.gateOk(touch, node, obs(Vector3.new(8, 0, 0), Vector3.new(5, 0, 0)), P), "rolling into reach refused")
	check(not Gathering.gateOk(touch, node, obs(Vector3.new(7, 0, 0), Vector3.new(7, 0, 0)), P), "touch out of reach accepted")
	check(Gathering.gateOk(touch, node, obs(Vector3.new(-20, 0, 1), Vector3.new(20, 0, 1)), P), "a fast pass through the spot between frames was missed")
	check(not Gathering.gateOk(speed, node, obs(Vector3.new(10, 0, 0), Vector3.new(3, 0, 0), Vector3.new(40, -30, 0)), P), "slow (vertical speed only counts horizontally) accepted")
	check(Gathering.gateOk(speed, node, obs(Vector3.new(10, 0, 0), Vector3.new(3, 0, 0), Vector3.new(36, 0, 36)), P), "fast enough refused")
	check(Gathering.gateOk(slam, node, obs(Vector3.zero, Vector3.zero, nil, { t = 99.8, pos = Vector3.new(15, 5, 0) }), P), "slam in range refused")
	check(not Gathering.gateOk(slam, node, obs(Vector3.zero, Vector3.zero, nil, { t = 99.8, pos = Vector3.new(19, 0, 0) }), P), "slam too far accepted")
	check(not Gathering.gateOk(slam, node, obs(Vector3.zero, Vector3.zero, nil, { t = 98, pos = Vector3.zero }), P), "an old slam accepted")
	check(not Gathering.gateOk(slam, node, obs(Vector3.zero, Vector3.zero), P), "rolling onto a slam spot without slamming accepted")
end)

test("a ball resting in a spot does not collect it again (D-037)", function()
	local P = { SlamRadius = 14, FireballSpeedThreshold = 50 }
	local node = Vector3.new(0, 0, 0)
	local touch = { gate = "touch", radius = 2 }
	local speed = { gate = "speed", radius = 2, minSpeedParam = "FireballSpeedThreshold" }
	local function obs(prev, pos, vel)
		return { prev = prev, pos = pos, vel = vel or Vector3.zero, ballRadius = 4, now = 100 }
	end
	local ok, why = Gathering.gateOk(touch, node, obs(Vector3.new(5, 0, 0), Vector3.new(5, 0, 0)), P)
	check(not ok and why == "alreadyInside", "standing still inside a spot collected it")
	check(not Gathering.gateOk(touch, node, obs(Vector3.new(3, 0, 0), Vector3.new(-3, 0, 0)), P), "moving within the spot collected it")
	check(not Gathering.gateOk(speed, node, obs(Vector3.new(1, 0, 0), Vector3.new(3, 0, 0), Vector3.new(60, 0, 0)), P), "a fast ball already inside collected a speed spot")
	check(Gathering.gateOk(touch, node, obs(Vector3.new(6.5, 0, 0), Vector3.new(5.5, 0, 0)), P), "re-entering after leaving was refused")
	-- an idle ball over many respawns: one collection when it arrives, none while it rests
	local st = { ready = {}, recent = {} }
	local collected = 0
	local prev = Vector3.new(30, 0, 0)
	for frame = 1, 600 do
		local pos = if frame < 5 then Vector3.new(30 - frame * 7, 0, 0) else Vector3.new(2, 0, 0)
		local now = frame * 0.5
		if now >= (st.ready.n or -math.huge) and Gathering.gateOk(touch, node, obs(prev, pos), P) and Gathering.canCollect(st, "n", now, 100) then
			collected += 1
			st.ready.n = now + 45
		end
		prev = pos
	end
	eq(collected, 1, "an idle ball kept collecting across respawns")
	-- teleporting onto a spot gives nothing (the sweep starts at the new position, which is inside)
	local start = Gathering.sweepStart(Vector3.new(200, 0, 0), 10, Vector3.new(1, 0, 0), 10 + 1 / 60, 150)
	check(not Gathering.gateOk(touch, node, obs(start, Vector3.new(1, 0, 0)), P), "a teleport onto a spot collected it")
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

---------------------------------------------------------------- The Pit (Milestone 3)
local pitCounter = 0
local function pitEnv()
	pitCounter += 1
	local e = env()
	local s = e.store()
	local p = assert(s:load("kPit" .. pitCounter))
	local ok, res = tx(s, function(t)
		t:grant(p, "pit.test")
		t:grant(p, "pit.slab")
		t:grant(p, "pit.cab")
		t:grant(p, "pit.bound")
		t:grant(p, "pit.test")
	end)
	assert(ok, res)
	local g = res.granted
	return s, p, { test = g[1], slab = g[2], cab = g[3], bound = g[4], test2 = g[5] }, e
end
local function at(x, z, y, rot)
	return { kind = "pit", x = x, z = z, y = y or 0, rot = rot or 0 }
end
local function locate(s, p, uid, loc)
	return tx(s, function(t)
		t:locate(p, uid, loc)
	end)
end

test("profile schema v1 migrates to v2 keeping items and currency", function()
	local e = env()
	local uid = Uid.new()
	e.adapter.data.kMig = { data = { schemaVersion = 1, createdAt = 5, currencies = { ["cur.test"] = 42 }, stacks = { ["res.test"] = 3 },
		instances = { [uid] = { def = "pit.test", mods = { { id = "mod.a", value = 7 } }, createdAt = 1, origin = "old" } },
		quarantine = {}, ledger = {}, counters = { tx = 9 } } }
	local p = assert(e.store():load("kMig"))
	eq(p.data.schemaVersion, Migrations.CURRENT, "schema version") -- migrated through every later step too
	eq(p.data.currencies["cur.test"], 42, "currency")
	eq(p.data.stacks["res.test"], 3, "stack")
	eq(p.data.counters.tx, 9, "transaction counter")
	local inst = p.data.instances[uid]
	check(inst and inst.loc == nil and inst.mods[1].value == 7 and inst.origin == "old", "item changed by the migration")
	check(type(p.data.pit) == "table" and p.data.pit.rev == 0, "pit data not added")
end)

test("footprints rotate and occupy the right cells", function()
	local def = F.Items:get("pit.test") -- 2 x 1 x 1
	local a, b, c = PitGrid.footprint(def, 0)
	check(a == 2 and b == 1 and c == 1, "rotation 0")
	a, b, c = PitGrid.footprint(def, 1)
	check(a == 1 and b == 2 and c == 1, "rotation 1 should swap x and z")
	eq(#PitGrid.cells(F.Items:get("pit.cab"), at(0, 0)), 2, "a 1x1x2 item should fill 2 cells")
	eq(#PitGrid.cells(F.Items:get("pit.slab"), at(3, 3, 0, 3)), 4, "a 2x2 slab should fill 4 cells")
end)

test("placement checks bounds, overlap and rotation", function()
	local s, p, u = pitEnv()
	check(locate(s, p, u.test, at(0, 0)), "a valid placement was refused")
	local before = Util.deepCopy(p.data)
	check(not locate(s, p, u.test2, at(1, 0)), "an overlapping placement was accepted")
	check(not locate(s, p, u.test2, at(5, 3, 0, 0)), "a placement sticking out of the Pit was accepted")
	check(not locate(s, p, u.test2, at(0, 3, 0, 4)), "rotation 4 was accepted")
	check(not locate(s, p, u.test2, at(0, 3, -1, 0)), "a negative layer was accepted")
	check(not locate(s, p, u.test2, at(0.5, 3, 0, 0)), "a fractional cell was accepted")
	check(not locate(s, p, u.test2, at(0, 3, 4, 0)), "a layer above the top was accepted")
	eq(p.data, before, "refused placements changed the profile")
	check(locate(s, p, u.test2, at(5, 3, 0, 1)), "a rotated placement that fits was refused")
	check(locate(s, p, u.bound, at(3, 0)), "an untradable item could not be installed in its owner's Pit")
	eq(p.data.pit.rev, before.pit.rev + 2, "layout revision did not count the two changes")
end)

test("vertical stacking follows the support rule", function()
	local s, p, u = pitEnv()
	check(locate(s, p, u.slab, at(0, 0, 0)), "slab")
	check(locate(s, p, u.test, at(0, 0, 1)), "an item fully on the slab was refused")
	check(not locate(s, p, u.test2, at(1, 1, 1)), "a half-supported item was accepted under the full rule")
	check(not locate(s, p, u.test2, at(4, 4, 1)), "a floating item was accepted")
	local before = Util.deepCopy(p.data)
	check(not locate(s, p, u.slab, nil), "removing a slab that holds an item up was accepted")
	check(not locate(s, p, u.slab, at(3, 3, 0)), "moving a slab out from under an item was accepted")
	eq(p.data, before, "refused changes altered the layout")
	-- the rule is configurable
	local view = Util.deepCopy(p.data.instances)
	view[u.test2].loc = at(1, 1, 1)
	local function cfg(rule)
		return { Size = { x = 6, z = 6, layers = 4 }, Support = rule, CellStuds = 8, LayerStuds = 6 }
	end
	check(not PitGrid.validate(view, F, cfg("full")), "full")
	check(PitGrid.validate(view, F, cfg("any")), "'any' should accept partial support")
	view[u.test2].loc = at(4, 4, 2)
	check(not PitGrid.validate(view, F, cfg("any")), "'any' should refuse floating")
	check(PitGrid.validate(view, F, cfg("none")), "'none' should accept floating")
end)

test("UID and modifiers survive place, rotate, move and remove", function()
	local s, p, u = pitEnv()
	local mods = Util.deepCopy(p.data.instances[u.test].mods)
	local count = Util.count(p.data.instances)
	check(locate(s, p, u.test, at(0, 0)), "place")
	check(locate(s, p, u.test, at(2, 2, 0, 1)), "move and rotate")
	check(locate(s, p, u.test, nil), "remove to inventory")
	local inst = p.data.instances[u.test]
	check(inst ~= nil and inst.loc == nil, "the item is not back in the inventory")
	eq(inst.mods, mods, "modifiers changed")
	eq(Util.count(p.data.instances), count, "item count changed")
	check(s.uidOwner[u.test] == p, "ownership index changed")
end)

test("installed items cannot be traded or deleted until carried", function()
	local s, p, u = pitEnv()
	local q = assert(s:load("kPitOther" .. pitCounter))
	check(locate(s, p, u.test, at(0, 0)), "place")
	check(not tx(s, function(t) t:remove(p, u.test) end), "an installed item was deleted")
	check(not tx(s, function(t) t:move(p, q, u.test) end), "an installed item was traded")
	check(not tx(s, function(t) t:locate(p, u.test, nil); t:locate(p, u.test, at(1, 1)) end), "one item was located twice in one transaction")
	check(not tx(s, function(t) t:locate(q, u.test, at(0, 0)) end), "another profile installed an item it does not own")
	check(locate(s, p, u.test, nil), "remove to inventory")
	check(tx(s, function(t) t:move(p, q, u.test) end), "a carried item could not be traded")
end)

test("storage containers hold items without ever deleting them", function()
	local s, p, u = pitEnv()
	local function store(uid, cont)
		return locate(s, p, uid, { kind = "stored", ["in"] = cont })
	end
	check(not store(u.test2, u.cab), "stored into a container that is not installed")
	check(not store(u.test2, u.slab), "stored into an item that is not a container")
	check(locate(s, p, u.cab, at(5, 5)), "place cabinet")
	check(store(u.test2, u.cab) and store(u.bound, u.cab), "storing two items was refused")
	check(not store(u.test, u.cab), "a full container accepted a third item")
	check(not locate(s, p, u.cab, nil), "a non-empty container was taken out of the Pit")
	check(locate(s, p, u.cab, at(0, 5)), "moving a container within the Pit was refused")
	check(p.data.instances[u.test2].loc["in"] == u.cab, "contents did not stay with the container")
	check(locate(s, p, u.test2, nil), "retrieve")
	check(not tx(s, function(t) t:remove(p, u.bound) end), "a stored item was deleted")
	eq(Util.count(p.data.instances), 5, "items went missing")
end)

test("a Pit layout survives save and reload exactly", function()
	local s, p, u, e = pitEnv()
	check(locate(s, p, u.slab, at(0, 0)), "slab")
	check(locate(s, p, u.test, at(0, 0, 1, 1)), "on slab")
	check(locate(s, p, u.cab, at(4, 4)), "cabinet")
	check(locate(s, p, u.bound, { kind = "stored", ["in"] = u.cab }), "stored")
	local before = Util.deepCopy(p.data)
	check(s:release(p), "release")
	local q = assert(e.store("B"):load(p.key))
	eq(q.data, before, "the reloaded layout differs")
end)

test("invalid saved layouts are repaired to carried, never deleted", function()
	local e = env()
	local a, b, c, d = Uid.new(), Uid.new(), Uid.new(), Uid.new()
	e.adapter.data.kRep = { data = { schemaVersion = 2, pit = { rev = 3, scope = "profile" }, instances = {
		[a] = { def = "pit.slab", mods = {}, createdAt = 1, loc = at(0, 0) },
		[b] = { def = "pit.slab", mods = {}, createdAt = 1, loc = at(1, 1) }, -- overlaps a
		[c] = { def = "pit.bound", mods = {}, createdAt = 1, loc = { kind = "stored", ["in"] = "no-such-container" } },
		[d] = { def = "pit.bound", mods = {}, createdAt = 1, loc = { kind = "pit", x = "zero" } },
	} } }
	local p = assert(e.store():load("kRep"))
	eq(Util.count(p.data.instances), 4, "items were deleted during repair")
	local placed = (if PitGrid.isPit(p.data.instances[a].loc) then 1 else 0) + (if PitGrid.isPit(p.data.instances[b].loc) then 1 else 0)
	eq(placed, 1, "exactly one of the overlapping slabs should stay installed")
	check(p.data.instances[c].loc == nil and p.data.instances[d].loc == nil, "orphaned or malformed items were not returned to carried")
	check(PitGrid.validate(p.data.instances, F), "the repaired layout is still invalid")
end)

test("Pit commands reject stale, malformed, unauthorized and duplicate requests", function()
	local s, p, u = pitEnv()
	local me, other = { UserId = 1 }, { UserId = 2 }
	local inPit, rate = true, true
	local api = {
		profileOf = function(pl)
			return if pl == me then p else nil
		end,
		transact = function(reason, build)
			return Transactions.run(s, reason, build)
		end,
		inPit = function()
			return inPit
		end,
		rateOk = function()
			return rate
		end,
	}
	local function call(cmd, args, who)
		return PitService.handle(api, who or me, cmd, args)
	end
	local rev = p.data.pit.rev
	local good = { uid = u.test, rev = rev, x = 0, y = 0, z = 0, rot = 0 }
	local before = Util.deepCopy(p.data)
	local cases = {
		{ "explode", good, "badCommand" },
		{ "place", nil, "badArgs" },
		{ "place", good, "noProfile", other },
		{ "place", { uid = u.test, rev = rev - 1, x = 0, y = 0, z = 0, rot = 0 }, "stale" },
		{ "place", { uid = 5, rev = rev, x = 0, y = 0, z = 0, rot = 0 }, "badArgs" },
		{ "place", { uid = "not-mine", rev = rev, x = 0, y = 0, z = 0, rot = 0 }, "notOwned" },
		{ "place", { uid = u.test, rev = rev, x = 0, y = 0, z = 0, rot = 7 }, "badArgs" },
		{ "place", { uid = u.test, rev = rev, x = "a", y = 0, z = 0, rot = 0 }, "badArgs" },
		{ "move", good, "notInstalled" },
		{ "unplace", good, "notInstalled" },
		{ "retrieve", good, "notStored" },
		{ "store", { uid = u.test, rev = rev, container = 9 }, "badArgs" },
	}
	for i, c in cases do
		local r = call(c[1], c[2], c[4])
		check(r.ok == false and r.err == c[3], "case " .. i .. ": expected " .. c[3] .. ", got " .. tostring(r.err))
	end
	inPit = false
	eq(call("place", good).err, "notInYourPit", "outside the bay")
	inPit, rate = true, false
	eq(call("place", good).err, "rateLimited", "rate limit")
	rate = true
	eq(p.data, before, "refused requests changed the profile")
	local r = call("place", good)
	check(r.ok and r.rev == rev + 1, "a valid request failed: " .. tostring(r.err))
	local again = call("place", { uid = u.test, rev = r.rev, x = 3, y = 0, z = 3, rot = 0 })
	eq(again.err, "notCarried", "a duplicate install of the same item")
	local overlap = call("place", { uid = u.test2, rev = r.rev, x = 1, y = 0, z = 0, rot = 0 })
	check(overlap.ok == false and p.data.instances[u.test2].loc == nil, "an overlapping request was applied")
	local c1 = call("place", { uid = u.cab, rev = p.data.pit.rev, x = 5, y = 0, z = 5, rot = 0 })
	local c2 = call("store", { uid = u.bound, rev = p.data.pit.rev, container = u.cab })
	check(c1.ok and c2.ok, "placing a cabinet and storing an item failed")
	eq(call("unplace", { uid = u.cab, rev = p.data.pit.rev }).err, "containerNotEmpty", "removing a non-empty container")
end)

test("spatial context lists neighbours, above and below", function()
	local s, p, u = pitEnv()
	check(locate(s, p, u.slab, at(0, 0, 0)), "slab")
	check(locate(s, p, u.test, at(0, 0, 1)), "on top")
	check(locate(s, p, u.test2, at(2, 0, 0)), "beside")
	local ctx = PitGrid.spatialContext(p.data.instances, F)
	check(ctx[u.slab].neighbors[u.test2] and ctx[u.test2].neighbors[u.slab], "side neighbours")
	check(ctx[u.slab].above[u.test] and ctx[u.test].below[u.slab], "vertical neighbours")
	check(not ctx[u.test].neighbors[u.test2], "items on different layers are not side neighbours")
end)

---------------------------------------------------------------- Pit effects (Milestone 4)
local FE = { Currencies = Registry.new("Currency"), Items = Registry.new("Item"), Modifiers = Registry.new("Modifier") }
FE.Currencies:register({ id = "cur.test", name = "Test Coin" })
FE.Modifiers:register({ id = "mod.swift", name = "Swift", stat = "productionSpeed", unit = "percent", min = 5, max = 15, step = 1, weight = 1, appliesTo = { "pitItem" } })
FE.Modifiers:register({ id = "mod.bountiful", name = "Bountiful", stat = "outputBonus", unit = "flat", min = 1, max = 3, step = 1, weight = 1, appliesTo = { "pitItem" } })
FE.Modifiers:register({ id = "mod.curious", name = "Curious", stat = "discoveryChance", unit = "percent", min = 2, max = 6, step = 1, weight = 1, appliesTo = { "pitItem" } })
FE.Items:register({ id = "res.test", name = "Test Resource", kind = "resource", stackable = true, tradable = true, rarity = "common" })
local function pitDef(id, x, z, h, tags, effects, extra)
	local d = { id = id, name = id, kind = "pitItem", stackable = false, tradable = true, rarity = "common", footprint = { x = x, z = z, h = h },
		tags = tags, effects = effects, modifierSlots = { min = 0, max = 3 }, modifierPool = { "mod.swift", "mod.bountiful", "mod.curious" } }
	for k, v in extra or {} do
		d[k] = v
	end
	FE.Items:register(d)
end
pitDef("e.prod", 1, 1, 1, { "agricultural" }, { { kind = "produce", stat = "yield.res.test", base = 10 } })
pitDef("e.prod2", 2, 1, 1, { "industrial" }, { { kind = "produce", stat = "yield.res.test", base = 5 } })
pitDef("e.below", 2, 2, 1, { "industrial" }, { { kind = "amplify", target = "below", percent = 40 } })
pitDef("e.adj", 1, 1, 2, { "agricultural" }, { { kind = "amplify", target = "adjacent", tags = { "agricultural" }, percent = 20 } })
pitDef("e.glob", 1, 1, 1, { "commercial" }, { { kind = "amplify", target = "global", percent = 10 } })
pitDef("e.rad", 1, 1, 1, { "commercial" }, { { kind = "amplify", target = "radius", radius = 2, percent = 30 } })
pitDef("e.cond", 1, 1, 1, { "industrial" }, { { kind = "produce", stat = "yield.cur.test", base = 8 },
	{ kind = "amplify", target = "self", percent = 50, condition = { minNeighbors = 2, tags = { "industrial" } } } })
pitDef("e.cab", 1, 1, 2, { "storage" }, nil, { storage = { slots = 2 } })

local OPEN = { Size = { x = 6, z = 6, layers = 4 }, Support = "none", CellStuds = 8, LayerStuds = 6 } -- geometry without support rules
local CAPS = { LocalCap = 100, GlobalCap = 25, StatCap = 150 }
local function I(def, x, z, y, rot, mods)
	return { def = def, loc = { kind = "pit", x = x, z = z, y = y or 0, rot = rot or 0 }, mods = mods or {} }
end
local function ev(map)
	return PitEffects.evaluate(map, FE, OPEN, CAPS)
end
local function near(a, b, msg)
	if type(a) ~= "number" or math.abs(a - b) > 1e-6 then
		error((msg or "value") .. ": got " .. tostring(a) .. ", expected " .. tostring(b), 2)
	end
end

test("effect definitions are validated semantically", function()
	local function item(effects)
		return { id = "pit.v", name = "V", kind = "pitItem", effects = effects }
	end
	check(Validate.effects(item({ { kind = "produce", stat = "yield.res.test", base = 10 } }), FE), "a valid producer was refused")
	local bad = {
		{ { kind = "explode" } },
		{ { kind = "produce", stat = "yield.e.prod", base = 10 } },
		{ { kind = "produce", stat = "res.test", base = 10 } },
		{ { kind = "produce", stat = "yield.res.test", base = 0 / 0 } },
		{ { kind = "produce", stat = "yield.res.test", base = 0 } },
		{ { kind = "amplify", target = "global", percent = math.huge } },
		{ { kind = "amplify", target = "sideways", percent = 10 } },
		{ { kind = "amplify", target = "radius", percent = 10 } },
		{ { kind = "amplify", target = "radius", radius = 99, percent = 10 } },
		{ { kind = "amplify", target = "adjacent", percent = 10, tags = { "wizardry" } } },
		{ { kind = "amplify", target = "self", percent = 10, condition = { minNeighbors = 0 } } },
	}
	for i, effects in bad do
		check(not Validate.effects(item(effects), FE), "broken effect " .. i .. " was accepted")
	end
	for _, d in RealR.Items:list() do
		local ok, err = Validate.effects(d, RealR)
		check(ok, err)
	end
end)

test("effect evaluation is deterministic regardless of order", function()
	local entries = {
		{ "u3", I("e.prod", 0, 0) }, { "u1", I("e.adj", 1, 0) }, { "u9", I("e.glob", 5, 5) },
		{ "u2", I("e.prod2", 2, 2) }, { "u5", I("e.below", 2, 2, 1) }, { "u4", I("e.cond", 4, 0) },
	}
	local a, b = {}, {}
	for _, e in entries do
		a[e[1]] = Util.deepCopy(e[2])
	end
	for i = #entries, 1, -1 do
		b[entries[i][1]] = Util.deepCopy(entries[i][2])
	end
	local ra, rb = ev(a), ev(b)
	check(ra.ok, ra.err)
	eq(ra.totals, rb.totals, "totals depend on order")
	eq(#ra.breakdown, #rb.breakdown, "breakdown length")
	for i = 1, #ra.breakdown do
		eq(ra.breakdown[i].reason, rb.breakdown[i].reason, "breakdown order depends on insertion order")
	end
end)

test("a multi-cell neighbour counts once", function()
	local r = ev({ p = I("e.prod2", 0, 0), amp = I("e.below", 0, 0, 1) }) -- the 2x1 producer sits under two cells of the 2x2 Clock
	near(r.totals["yield.res.test"], 5 * 1.4, "amplified once")
	eq(r.items.amp.outgoing[1].hits, 1, "the amplifier should hit the producer once")
end)

test("rotation and layers decide which items are affected", function()
	near(ev({ p = I("e.prod2", 2, 2, 0, 0), amp = I("e.below", 3, 1, 1) }).totals["yield.res.test"], 7, "rotation 0: under the amplifier")
	near(ev({ p = I("e.prod2", 2, 2, 0, 1), amp = I("e.below", 3, 1, 1) }).totals["yield.res.test"], 5, "rotation 1: no longer under it")
	near(ev({ p = I("e.prod2", 2, 2, 0, 0), amp = I("e.below", 3, 1, 2) }).totals["yield.res.test"], 5, "two layers up is not directly above")
end)

test("tag and radius filters", function()
	local r = ev({ a = I("e.prod", 0, 0), lamp = I("e.adj", 1, 0), b = I("e.prod2", 2, 0) })
	near(r.totals["yield.res.test"], 12 + 5, "the lamp should boost only the agricultural neighbour")
	local r2 = ev({ amp = I("e.rad", 0, 0), near2 = I("e.prod", 2, 0), far3 = I("e.prod", 3, 0), up = I("e.prod", 1, 1, 2) })
	near(r2.totals["yield.res.test"], 13 + 10 + 13, "radius 2 (Chebyshev, layers included) should reach distance 2 only")
end)

test("amplifiers never amplify amplifiers, and caps apply", function()
	local r = ev({
		p = I("e.prod", 2, 2), l1 = I("e.adj", 1, 2), l2 = I("e.adj", 3, 2), l3 = I("e.adj", 2, 1), l4 = I("e.adj", 2, 3),
		rad = I("e.rad", 4, 4), g1 = I("e.glob", 0, 0), g2 = I("e.glob", 5, 0), g3 = I("e.glob", 0, 5),
	})
	local p = r.items.p.produces[1]
	near(p.localPct, 110, "local sum before the cap")
	near(p.localApplied, 100, "local cap")
	near(p.globalApplied, 25, "global cap")
	near(r.totals["yield.res.test"], 10 * 2 * 1.25, "final")
	for _, uid in { "l1", "l2", "l3", "l4", "rad", "g1", "g2", "g3" } do
		eq(#r.items[uid].incoming, 0, uid .. " was amplified")
	end
	local many = {}
	for x = 0, 5 do
		for z = 0, 2 do
			many["p" .. x .. z] = I("e.prod", x, z)
		end
	end
	local rm = ev(many) -- 18 producers x 10 pp = 180
	near(rm.uncapped["yield.res.test"], 180, "uncapped")
	near(rm.totals["yield.res.test"], 150, "per-stat cap")
end)

test("stored and carried items emit no effects", function()
	local base = ev({ p = I("e.prod", 0, 0), g = I("e.glob", 3, 3) }).totals
	local r = ev({
		p = I("e.prod", 0, 0), g = I("e.glob", 3, 3), cab = I("e.cab", 5, 5),
		storedG = { def = "e.glob", loc = { kind = "stored", ["in"] = "cab" }, mods = {} },
		carriedG = { def = "e.glob", loc = nil, mods = {} },
		carriedP = { def = "e.prod", loc = nil, mods = {} },
	})
	eq(r.totals, base, "stored or carried items changed the effects")
end)

test("conditional effects need enough matching neighbours", function()
	near(ev({ c = I("e.cond", 0, 0), n1 = I("e.prod2", 1, 0) }).totals["yield.cur.test"], 8, "one industrial neighbour: inactive")
	local r = ev({ c = I("e.cond", 0, 0), n1 = I("e.prod2", 1, 0), n2 = I("e.prod2", 0, 1) })
	near(r.totals["yield.cur.test"], 12, "two industrial neighbours: active")
	check(r.items.c.outgoing[1].active, "condition should report active")
end)

test("modifiers: Swift scales, Bountiful adds, Curious is inactive", function()
	local r = ev({ p = I("e.prod", 0, 0, 0, 0, { { id = "mod.swift", value = 10 }, { id = "mod.bountiful", value = 2 }, { id = "mod.curious", value = 4 } }) })
	near(r.totals["yield.res.test"], (10 + 2) * 1.1, "own output")
	check(#r.items.p.notes == 1 and r.items.p.notes[1]:find("Curious") ~= nil, "Curious should be reported as inactive")
	local r2 = ev({ amp = I("e.below", 0, 0, 0, 0, { { id = "mod.bountiful", value = 3 } }) })
	check(#r2.items.amp.notes == 1 and r2.items.amp.notes[1]:find("Bountiful") ~= nil, "Bountiful on an amplifier should be reported as inactive")
end)

test("preview evaluation never mutates the layout", function()
	local map = { p = I("e.prod", 0, 0), lamp = I("e.adj", 3, 3) }
	local before = Util.deepCopy(map)
	local current = ev(map)
	local preview = Util.deepCopy(map)
	preview.lamp.loc = { kind = "pit", x = 1, z = 0, y = 0, rot = 0 }
	local after = ev(preview)
	eq(map, before, "evaluation or preview changed the real layout")
	near(PitEffects.diff(current, after)["yield.res.test"], 2, "preview delta")
	eq(ev(map).totals, current.totals, "re-evaluating gave a different answer")
end)

test("Pit effects recompute only when the layout revision changes", function()
	local s = env().store("A", RealR)
	local p = assert(s:load("kEff"))
	local _, res = tx(s, function(t)
		t:grant(p, "pit.hatters_kettle")
	end)
	local first = PitService.effectsFor(p)
	check(PitService.effectsFor(p) == first, "recomputed without a layout change")
	check(tx(s, function(t)
		t:locate(p, res.granted[1], { kind = "pit", x = 0, z = 0, y = 0, rot = 0 })
	end), "place")
	local second = PitService.effectsFor(p)
	check(second ~= first, "not recomputed after the layout changed")
	check((second.totals["yield.res.teacup_shard"] or 0) > 0, "an installed Hatter's Kettle should produce Teacup Shard yield")
end)

test("two profiles never share effects", function()
	local s = env().store("A", RealR)
	local a = assert(s:load("kShareA"))
	local b = assert(s:load("kShareB"))
	local _, res = tx(s, function(t)
		t:grant(a, "pit.hatters_kettle")
	end)
	check(tx(s, function(t)
		t:locate(a, res.granted[1], { kind = "pit", x = 0, z = 0, y = 0, rot = 0 })
	end), "place")
	check((PitService.effectsFor(a).totals["yield.res.teacup_shard"] or 0) > 0, "owner gets the effect")
	check(next(PitService.effectsFor(b).totals) == nil, "another profile received effects it does not own")
end)

test("gathering bonus rounds by carrying fractions", function()
	local carry = {}
	local totals = { ["yield.res.test"] = 50 }
	local granted = 0
	for _ = 1, 3 do
		local b = PitEffects.gatherBonus({ currencies = {}, stacks = { ["res.test"] = 1 }, items = {} }, totals, carry)
		granted += b.stacks["res.test"] or 0
	end
	eq(granted, 1, "3 rewards of 1 at +50% should grant exactly 1 bonus")
	near(carry["res.test"], 0.5, "carried fraction")
	local b = PitEffects.gatherBonus({ currencies = { ["cur.test"] = 4 }, stacks = {}, items = {} }, { ["yield.cur.test"] = 25 }, {})
	eq(b.currencies["cur.test"], 1, "4 at +25% = 1")
	local rewards = { currencies = {}, stacks = { ["res.test"] = 3 }, items = {} }
	local copy = Util.deepCopy(rewards)
	local none = PitEffects.gatherBonus(rewards, {}, {})
	check(next(none.stacks) == nil and next(none.currencies) == nil, "no Pit effects should mean no bonus")
	eq(rewards, copy, "the base rewards were changed")
end)

test("a failed reward transaction grants neither base nor bonus", function()
	local s = env().store()
	local p = assert(s:load("kRewardFail"))
	local before = Util.deepCopy(p.data)
	local rewards = { currencies = { ["cur.test"] = 4 }, stacks = { ["res.test"] = 2 }, items = { "pit.not_real" } }
	local bonus = PitEffects.gatherBonus(rewards, { ["yield.res.test"] = 100, ["yield.cur.test"] = 100 }, {})
	check(not Transactions.run(s, "gather:test", function(t)
		Loot.apply(t, p, rewards, "gather:test")
		Loot.apply(t, p, bonus, "gather:test:pit")
	end), "a reward with an unknown item was granted")
	eq(p.data, before, "a failed reward changed the profile")
end)

test("a ball in the way blocks placement", function()
	local def = F.Items:get("pit.slab") -- 2x2x1 = 16 x 16 x 6 studs from the cell corner
	local loc = { kind = "pit", x = 0, z = 0, y = 0, rot = 0 }
	check(PitGrid.ballHitsItem(def, loc, Vector3.new(8, 3, 8), 3.9, OPEN), "a ball inside the cells")
	check(PitGrid.ballHitsItem(def, loc, Vector3.new(19, 3, 8), 3.9, OPEN), "a ball overlapping the edge")
	check(not PitGrid.ballHitsItem(def, loc, Vector3.new(21, 3, 8), 3.9, OPEN), "a ball clear of the edge")
	local s, p, u = pitEnv()
	local api = {
		profileOf = function() return p end,
		transact = function(reason, build) return Transactions.run(s, reason, build) end,
		inPit = function() return true end,
		rateOk = function() return true end,
		ballBlocks = function() return true end,
	}
	local r = PitService.handle(api, {}, "place", { uid = u.test, rev = p.data.pit.rev, x = 0, y = 0, z = 0, rot = 0 })
	eq(r.err, "ballInTheWay", "placement over a ball")
	check(p.data.instances[u.test].loc == nil, "the refused placement changed the item")
end)

test("the bay waiting line hands a freed bay to the next player", function()
	local state = { bays = { "bay1", "bay2" }, bayOf = {}, waiting = {} }
	local p1, p2, p3, p4 = {}, {}, {}, {}
	eq(PitService.claimBay(state, p1), "bay1", "first player")
	eq(PitService.claimBay(state, p2), "bay2", "second player")
	eq(PitService.claimBay(state, p3), nil, "third player has no bay")
	eq(PitService.claimBay(state, p4), nil, "fourth player has no bay")
	check(state.waiting[1] == p3 and state.waiting[2] == p4, "waiting order")
	local bay, nextPlayer = PitService.releaseBay(state, p1)
	check(bay == "bay1" and nextPlayer == p3 and state.bayOf[p3] == "bay1", "the freed bay should go to the first in line")
	check(#state.waiting == 1 and state.waiting[1] == p4, "the line should move up")
	local b2, n2 = PitService.releaseBay(state, p4) -- leaving the line frees no bay
	check(b2 == nil and n2 == nil and #state.waiting == 0, "leaving the line")
end)

test("fixture builds give different, valid outcomes", function()
	local results = {}
	for _, f in PitService.FIXTURES do
		local sim = PitService.simulate(f.items)
		check(sim.ok, f.name .. ": " .. tostring(sim.err))
		table.insert(results, sim.totals["yield.res.teacup_shard"] or 0)
	end
	check(results[2] > results[1] and results[3] > results[1], "stacking and adjacency should beat spreading out")
	check(results[2] ~= results[3], "the fixtures should differ")
end)

---------------------------------------------------------------- First player experience (Milestone 5)
local SHARD, KETTLE, LAMP = "res.teacup_shard", "pit.hatters_kettle", "pit.mushroom_lamp"
local STARTER = RealR.Commissions:get("com.starter")

local function realEnv(key)
	local e = env()
	local s = e.store("A", RealR)
	local p = assert(s:load(key))
	local api = {
		transact = function(reason, build)
			return Transactions.run(s, reason, build)
		end,
		effects = function()
			return PitService.effectsFor(p)
		end,
	}
	api.advance = function()
		return Commissions.advance(api.transact, p, api.effects, RealR)
	end
	-- one gathering reward as Gathering records it: base and Pit bonus quantities in one transaction
	api.gather = function(base, bonus)
		local rewards = { currencies = {}, stacks = { [SHARD] = base }, items = {} }
		local extra = { currencies = {}, stacks = if bonus and bonus > 0 then { [SHARD] = bonus } else {}, items = {} }
		local ok, err = Transactions.run(s, "gather:test", function(t)
			Loot.apply(t, p, rewards, "gather:test")
			Loot.apply(t, p, extra, "gather:test:pit")
			Commissions.gatherOps(t, p, rewards, extra, RealR)
		end)
		assert(ok, err)
	end
	api.place = function(uid, x, z)
		local ok, err = Transactions.run(s, "test:place", function(t)
			t:locate(p, uid, { kind = "pit", x = x, z = z, y = 0, rot = 0 })
		end)
		assert(ok, err)
	end
	api.state = function()
		return Commissions.state(p.data, STARTER, api.effects)
	end
	api.owned = function(defId)
		local list = {}
		for uid, inst in p.data.instances do
			if inst.def == defId then
				table.insert(list, uid)
			end
		end
		table.sort(list)
		return list
	end
	return s, p, api, e
end

test("commission and guide definitions validate; broken ones are rejected", function()
	check(STARTER ~= nil, "the starter commission is missing")
	for _, d in RealR.Commissions:list() do
		local ok, err = Validate.commission(d, RealR)
		check(ok, err)
	end
	for _, d in RealR.Npcs:list() do
		local ok, err = Validate.npc(d)
		check(ok, err)
	end
	local function broken(mut)
		local d = Util.deepCopy(STARTER)
		mut(d)
		return not Validate.commission(d, RealR)
	end
	check(broken(function(d) d.steps[1].verify.kind = "teleport" end), "unknown verify kind accepted")
	check(broken(function(d) d.steps[1].verify.source = "shop" end), "unknown source accepted")
	check(broken(function(d) d.steps[1].verify.count = 0 end), "zero count accepted")
	check(broken(function(d) d.steps[2].id = d.steps[1].id end), "repeated step id accepted")
	check(broken(function(d) d.steps[1].rewards = { items = { SHARD } } end), "stackable item accepted as a unique reward")
	check(broken(function(d) d.steps[4].rewards = { currencies = { ["cur.nope"] = 5 } } end), "unknown currency accepted")
	check(broken(function(d) d.giver = "npc.nobody" end), "unknown giver accepted")
	check(not Validate.npc({ id = "npc.x", name = "X", talkRadius = 0 }), "bad talk radius accepted")
end)

test("profile schema v2 migrates to v3 with empty progress (nothing inferred)", function()
	local e = env()
	local uid = Uid.new()
	e.adapter.data.kMig3 = { data = { schemaVersion = 2, createdAt = 5, currencies = { ["cur.test"] = 4 }, stacks = {},
		instances = { [uid] = { def = "pit.test", mods = {}, createdAt = 1, origin = "old", loc = { kind = "pit", x = 0, z = 0, y = 0, rot = 0 } } },
		quarantine = {}, ledger = {}, counters = { tx = 3 }, pit = { rev = 7, scope = "profile" } } }
	local p = assert(e.store():load("kMig3"))
	eq(p.data.schemaVersion, 3, "schema version")
	check(type(p.data.progress) == "table", "progress missing")
	check(next(p.data.progress.claims) == nil and next(p.data.progress.counters) == nil and next(p.data.progress.flags) == nil,
		"the migration invented progress")
	eq(p.data.pit.rev, 7, "Pit revision changed")
	check(p.data.instances[uid].loc ~= nil, "installed item moved by the migration")
	eq(p.data.currencies["cur.test"], 4, "currency changed")
end)

test("progress operations: claims are once-only; counters, keys and flags are validated", function()
	local s = env().store()
	local p = assert(s:load("kProg"))
	check(tx(s, function(t) t:claim(p, "c.a") end), "first claim refused")
	local before = Util.deepCopy(p.data)
	check(not tx(s, function(t) t:claim(p, "c.a") end), "a second claim of the same key was accepted")
	check(not tx(s, function(t) t:claim(p, "c.b"); t:claim(p, "c.b") end), "a double claim in one transaction was accepted")
	check(not tx(s, function(t) t:currency(p, "cur.test", 5); t:claim(p, "c.a") end), "a reward paired with a used claim was paid")
	check(not tx(s, function(t) t:counter(p, "c.n", 0) end), "zero counter step accepted")
	check(not tx(s, function(t) t:counter(p, "c.n", -2) end), "negative counter step accepted")
	check(not tx(s, function(t) t:counter(p, "c.n", 1.5) end), "fractional counter step accepted")
	check(not tx(s, function(t) t:flag(p, "bad key!", true) end), "bad key accepted")
	check(not tx(s, function(t) t:flag(p, string.rep("k", 65), true) end), "long key accepted")
	check(not tx(s, function(t) t:flag(p, "c.f", {}) end), "table flag value accepted")
	check(not tx(s, function(t) t:flag(p, "c.f", 0 / 0) end), "NaN flag value accepted")
	eq(p.data, before, "a refused progress transaction changed the profile")
	check(tx(s, function(t) t:counter(p, "c.n", 2); t:counter(p, "c.n", 3); t:flag(p, "c.f", "x") end), "valid ops refused")
	eq(p.data.progress.counters["c.n"], 5, "counter total")
	eq(p.data.progress.flags["c.f"], "x", "flag value")
end)

test("the starter loop completes without dev grants and pays each step exactly once", function()
	local _, p, api = realEnv("kStarter")
	api.advance()
	local st = api.state()
	check(st.started and st.index == 1, "the commission should start automatically at step 1")
	eq(#api.owned(KETTLE), 0, "a Kettle before any gathering")
	-- step 1: only the player's own gathering counts
	api.gather(3, 2)
	eq(api.state().have, 3, "the Pit bonus was counted as the player's own gathering")
	api.gather(4)
	api.advance()
	eq(#api.owned(KETTLE), 0, "the Kettle was paid before 8 shards")
	api.gather(2)
	local done = api.advance()
	eq(#done, 1, "step 1 should complete once")
	eq(#api.owned(KETTLE), 1, "the starter Kettle")
	eq(p.data.instances[api.owned(KETTLE)[1]].origin, "commission:com.starter", "reward origin")
	eq(#api.advance(), 0, "a second check paid again")
	-- step 2: install it
	eq(api.state().index, 2, "step 2")
	api.place(api.owned(KETTLE)[1], 0, 0)
	eq(#api.advance(), 1, "installing should complete step 2")
	-- step 3: only Pit bonus counts
	api.gather(5, 0)
	eq(api.state().have, 0, "own gathering was counted as Pit bonus")
	api.advance()
	eq(#api.owned(LAMP), 0, "the Lamp was paid without a Pit bonus")
	api.gather(2, 1)
	eq(#api.advance(), 1, "a Pit bonus should complete step 3")
	eq(#api.owned(LAMP), 1, "the Lamp")
	eq(#api.owned(KETTLE), 2, "the second Kettle")
	-- step 4: the Lamp has to boost a Kettle; nothing is placed for the player
	local lamp = api.owned(LAMP)[1]
	check(p.data.instances[lamp].loc == nil, "the reward Lamp was placed automatically")
	api.place(lamp, 4, 4)
	eq(#api.advance(), 0, "a distant Lamp completed step 4")
	eq(api.state().have, 0, "a distant Lamp counted as boosting")
	api.place(lamp, 1, 0)
	eq(#api.advance(), 1, "a Lamp next to the Kettle should complete step 4")
	eq(p.data.currencies["cur.marks"], 20, "final reward")
	check(api.state().done, "the commission should be done")
	local txBefore = p.data.counters.tx
	api.gather(3, 1)
	eq(#api.advance(), 0, "a finished commission paid again")
	eq(#api.owned(KETTLE), 2, "extra Kettles after completion")
	eq(p.data.counters.tx, txBefore + 1, "only the gather transaction should run after completion")
end)

test("an already-installed Kettle completes the install step at once", function()
	local _, p, api = realEnv("kFast")
	api.advance()
	local ok = api.transact("dev:test", function(t)
		t:grant(p, KETTLE, { origin = "dev" })
	end)
	check(ok, "grant")
	api.place(api.owned(KETTLE)[1], 2, 2)
	api.gather(8)
	local done = api.advance()
	eq(#done, 2, "steps 1 and 2 should complete together")
	eq(#api.owned(KETTLE), 2, "the starter Kettle is still granted once")
	eq(api.state().index, 3, "now on step 3")
end)

test("a failed reward is retried later and still pays once", function()
	local _, p, api = realEnv("kRetry")
	api.advance()
	api.gather(8)
	local failing = function(reason, build)
		if reason:find("^commission:com%.starter%.") then
			return false, "simulated failure"
		end
		return api.transact(reason, build)
	end
	local res = Commissions.advance(failing, p, api.effects, RealR)
	check(#res == 1 and res[1].failed, "the failure should be reported")
	eq(#api.owned(KETTLE), 0, "a failed reward granted an item")
	check(p.data.progress.claims["com.starter.gather"] == nil, "a failed reward was marked claimed")
	eq(#api.advance(), 1, "the retry should pay")
	eq(#api.advance(), 0, "a second retry paid again")
	eq(#api.owned(KETTLE), 1, "exactly one Kettle")
	-- a hand-built duplicate claim is refused outright
	check(not api.transact("commission:com.starter.gather", function(t)
		t:claim(p, "com.starter.gather")
		t:grant(p, KETTLE, { origin = "commission:com.starter" })
	end), "a duplicate claim transaction was accepted")
	eq(#api.owned(KETTLE), 1, "the duplicate claim granted an item")
end)

test("commission progress survives leaving and rejoining", function()
	local s, p, api, e = realEnv("kRejoin")
	api.advance()
	api.gather(8)
	api.advance()
	api.gather(1) -- step 2 does not count gathering
	check(s:release(p), "release failed")
	local s2 = e.store("B", RealR)
	local q = assert(s2:load("kRejoin"))
	local st = Commissions.state(q.data, STARTER, function()
		return PitService.effectsFor(q)
	end)
	eq(st.index, 2, "the step was lost on rejoin")
	local res = Commissions.advance(function(reason, build)
		return Transactions.run(s2, reason, build)
	end, q, function()
		return PitService.effectsFor(q)
	end, RealR)
	eq(#res, 0, "rejoining paid a reward again")
	local kettles = 0
	for _, inst in q.data.instances do
		if inst.def == KETTLE then
			kettles += 1
		end
	end
	eq(kettles, 1, "Kettles after rejoin")
end)

test("guide requests are validated; skipping keeps progress and rewards", function()
	local _, p, api = realEnv("kGuide")
	api.advance()
	eq(Commissions.handleGuide(api.transact, nil, "hide").err, "noProfile", "missing profile")
	eq(Commissions.handleGuide(api.transact, p, "grantKettle").err, "badRequest", "unknown action")
	eq(Commissions.handleGuide(api.transact, p, { "skip" }).err, "badRequest", "garbage payload")
	check(Commissions.handleGuide(api.transact, p, "skip").ok, "skip")
	local v = Commissions.view(p, api.effects, RealR)
	check(v.skipped and v.hidden, "skip should hide the guidance")
	api.gather(8)
	eq(#api.advance(), 1, "skipped guidance blocked a reward")
	check(Commissions.handleGuide(api.transact, p, "resume").ok, "resume")
	v = Commissions.view(p, api.effects, RealR)
	check(not v.skipped and not v.hidden, "resume should show the guidance")
	eq(v.commissions[1].index, 2, "progress lost by skipping")
end)

---------------------------------------------------------------- Catalogue, shop and Pit readability (Milestone 5, slice 2)
local CART = RealR.Shops:get("shop.tea_cart")
local KEEPER_AT = Vector3.new(0, 0, 0)

-- a ShopService api around a real-registry test store; the ball is next to the keeper unless moved
local function shopApi(s, p)
	local api = { registries = RealR, near = true, fail = nil, caches = {} }
	api.transact = function(reason, build)
		if api.fail then
			return false, api.fail
		end
		return Transactions.run(s, reason, build)
	end
	api.profileOf = function()
		return p
	end
	api.ballPos = function()
		return if api.near then KEEPER_AT + Vector3.new(5, 0, 0) else KEEPER_AT + Vector3.new(200, 0, 0)
	end
	api.keeperPos = function(npcId)
		return if npcId == "npc.march_hare" then KEEPER_AT else nil
	end
	api.rateOk = function()
		return true
	end
	api.cache = function(player)
		api.caches[player] = api.caches[player] or { order = {}, byId = {} }
		return api.caches[player]
	end
	return api
end

local function offer(id)
	for _, o in CART.offers do
		if o.id == id then
			return o
		end
	end
end

local function fund(s, p, marks, shards)
	assert(Transactions.run(s, "test:fund", function(t)
		if marks > 0 then
			t:currency(p, "cur.marks", marks)
		end
		if shards > 0 then
			t:stack(p, "res.teacup_shard", shards)
		end
	end))
end

local function snapOf(p)
	local list = {}
	for uid, i in p.data.instances do
		table.insert(list, { uid = uid, def = i.def, mods = i.mods, loc = i.loc })
	end
	local disc = {}
	for k, v in p.data.progress.flags do
		if string.sub(k, 1, 5) == "disc." then
			disc[string.sub(k, 6)] = v
		end
	end
	return { instances = list, discovered = disc }
end

test("shop and catalogue definitions validate; broken offers are rejected", function()
	check(CART ~= nil, "the Tea Cart is missing")
	local ok, err = Validate.shop(CART, RealR)
	check(ok, err)
	local function broken(mut)
		local d = Util.deepCopy(CART)
		mut(d)
		return not Validate.shop(d, RealR)
	end
	check(broken(function(d) d.offers[1].item = "pit.teacup_press" end), "a dev-only item was accepted for sale")
	check(broken(function(d) d.offers[1].item = SHARD end), "a stackable item was accepted as an offer")
	check(broken(function(d) d.offers[1].mods = { { id = "mod.swift", value = 10 } } end), "a modifier outside the item's pool was accepted")
	check(broken(function(d) d.offers[2].mods = { { id = "mod.swift", value = 99 } } end), "an out-of-range modifier was accepted")
	check(broken(function(d) d.offers[1].price = { ["cur.nope"] = 5 } end), "an unknown currency was accepted")
	check(broken(function(d) d.offers[1].price = { ["cur.marks"] = -5 } end), "a negative price was accepted")
	check(broken(function(d) d.offers[1].price = {} end), "a free offer was accepted")
	check(broken(function(d) d.offers[2].id = d.offers[1].id end), "a repeated offer id was accepted")
	check(broken(function(d) d.keeper = "npc.dormouse" end), "a keeper without this shop was accepted")
	check(not Validate.item({ id = "pit.x", name = "X", kind = "pitItem", stackable = false, tradable = true, rarity = "common",
		footprint = { x = 1, z = 1, h = 1 }, devOnly = "yes" }, RealR.Modifiers), "a non-boolean devOnly was accepted")
end)

test("catalogue availability is derived from the real sources", function()
	local function entry(id)
		for _, e in Catalogue.entries(RealR, { instances = {}, discovered = {} }) do
			if e.id == id then
				return e
			end
		end
	end
	local kettle = entry(KETTLE)
	eq(kettle.availability, "available", "Kettle availability")
	local kinds = {}
	for _, s in kettle.sources do
		kinds[s.kind] = (kinds[s.kind] or 0) + 1
	end
	eq(kinds.commission, 1, "Kettle commission source")
	eq(kinds.shop, 1, "Kettle shop source")
	eq(kinds.loot, 2, "Kettle loot sources (Tower Clock and Buried Burrow)")
	eq(entry(LAMP).availability, "available", "Lamp")
	eq(entry("pit.melting_clock").availability, "rare", "Clock is a rare drop only")
	eq(entry("pit.red_queen_tower").availability, "rare", "Tower is a rare drop only")
	eq(entry("pit.checkerboard_slab").availability, "available", "Slab (shop)")
	eq(entry("pit.looking_glass_cabinet").availability, "available", "Cabinet (shop)")
	for _, id in { "pit.founders_lantern", "pit.tick_tock_gearworks", "pit.teacup_press" } do
		eq(entry(id).availability, "prototype", id)
	end
	for _, s in entry("pit.melting_clock").sources do
		check(not string.find(s.text, "%%"), "exact odds were shown: " .. s.text)
	end
end)

test("the catalogue separates definitions, discovery, ownership and visibility", function()
	local function get(snap, id)
		for _, e in Catalogue.entries(RealR, snap) do
			if e.id == id then
				return e
			end
		end
	end
	local empty = { instances = {}, discovered = {} }
	local clock = get(empty, "pit.melting_clock")
	eq(clock.visibility, "hinted", "an undiscovered drop-only item should be hinted")
	eq(Catalogue.displayName(clock), "???", "a hinted entry revealed its name")
	eq(#Catalogue.filter(Catalogue.entries(RealR, empty), { text = "melting" }), 0, "searching found a hinted entry by its hidden name")
	eq(get(empty, "pit.teacup_press").visibility, "hidden", "a dev-only item should be hidden")
	check(not table.find(Catalogue.filter(Catalogue.entries(RealR, empty), {}), get(empty, "pit.teacup_press")), "a hidden entry was listed")
	eq(get(empty, KETTLE).visibility, "full", "a commission/shop item should be fully visible")
	-- owned before the catalogue existed: shown in full, labelled, not counted as discovered
	local owned = { instances = { { uid = "u1", def = "pit.melting_clock", mods = {}, loc = nil } }, discovered = {} }
	local c2 = get(owned, "pit.melting_clock")
	check(c2.visibility == "full" and c2.ownedBeforeCatalogue and not c2.discovered and c2.owned.total == 1, "owned-before-catalogue state")
	-- discovered but not owned any more
	local c3 = get({ instances = {}, discovered = { ["pit.melting_clock"] = 5 } }, "pit.melting_clock")
	check(c3.visibility == "full" and c3.discovered and c3.owned.total == 0, "discovered-not-owned state")
	local counts = Catalogue.ownedCounts({ instances = {
		{ uid = "a", def = KETTLE, loc = nil }, { uid = "b", def = KETTLE, loc = { kind = "pit", x = 0, z = 0, y = 0, rot = 0 } },
		{ uid = "c", def = KETTLE, loc = { kind = "stored", ["in"] = "x" } } } }, KETTLE)
	check(counts.carried == 1 and counts.installed == 1 and counts.stored == 1 and counts.total == 3, "owned counts by location")
	local lines = table.concat(Catalogue.modifierLines(RealR, RealR.Items:get(LAMP)), "\n")
	check(string.find(lines, "inactive", 1, true) ~= nil, "Curious on the Lamp should be described as inactive")
end)

test("the first acquisition records a discovery in the same transaction; nothing is inferred", function()
	local s, p, api = realEnv("kDisc")
	check(next(p.data.progress.flags) == nil, "a fresh profile should have no flags")
	check(api.transact("test:grant", function(t) t:grant(p, KETTLE, { origin = "dev" }) end), "grant")
	local first = p.data.progress.flags["disc." .. KETTLE]
	check(type(first) == "number", "the discovery was not recorded")
	check(api.transact("test:grant", function(t) t:grant(p, KETTLE, { origin = "dev" }) end), "second grant")
	eq(p.data.progress.flags["disc." .. KETTLE], first, "a second copy changed the discovery time")
	local before = Util.deepCopy(p.data)
	check(not api.transact("test:grant", function(t)
		t:grant(p, LAMP, { origin = "dev" })
		t:currency(p, "cur.marks", -999)
	end), "an unaffordable transaction succeeded")
	eq(p.data, before, "a failed transaction recorded a discovery")
	local e = env()
	e.adapter.data.kDiscOld = { data = { schemaVersion = 2, createdAt = 1, currencies = {}, stacks = {},
		instances = { [Uid.new()] = { def = "pit.test", mods = {}, createdAt = 1, origin = "old" } },
		quarantine = {}, ledger = {}, counters = { tx = 0 }, pit = { rev = 0, scope = "profile" } } }
	local old = assert(e.store():load("kDiscOld"))
	check(old.data.progress.flags["disc.pit.test"] == nil, "a discovery was inferred from an old inventory")
end)

test("shop requests are validated and nothing is taken when refused", function()
	local s, p, _ = realEnv("kShopBad")
	local api = shopApi(s, p)
	local plr = {}
	local lamp = offer("lamp")
	local function req(over)
		local r = { shop = "shop.tea_cart", offer = "lamp", price = Util.deepCopy(lamp.price), requestId = Uid.new() }
		for k, v in over or {} do
			r[k] = v
		end
		return ShopService.handle(api, plr, r)
	end
	local before = Util.deepCopy(p.data)
	eq(ShopService.handle(api, plr, "lamp please").err, "badRequest", "garbage request")
	eq(ShopService.handle(api, plr, { shop = "shop.tea_cart", offer = "lamp" }).err, "badRequest", "missing requestId")
	eq(req({ shop = "shop.black_market" }).err, "unknownShop", "unknown shop")
	eq(req({ offer = "red_queen_tower" }).err, "unknownOffer", "an offer the shop does not sell")
	eq(req().err, "notEnough", "buying with no money")
	eq(p.data, before, "a refused purchase changed the profile")
	fund(s, p, 100, 100)
	local funded = Util.deepCopy(p.data)
	api.near = false
	eq(req().err, "tooFar", "buying from across the map")
	api.near = true
	eq(req({ price = { ["cur.marks"] = 1 } }).err, "priceChanged", "a stale/forged price")
	eq(req({ price = { ["cur.marks"] = 25, ["res.teacup_shard"] = 10, ["cur.extra"] = 1 } }).err, "priceChanged", "a price with extra entries")
	api.fail = "unique item limit reached"
	eq(req().err, "inventoryFull", "a full inventory")
	api.fail = nil
	eq(p.data, funded, "a refused purchase took something")
end)

test("a purchase is one transaction: disclosed item, exact price, attributed, never twice", function()
	local s, p, api0 = realEnv("kShopOk")
	api0.advance() -- the starter commission is running (step 1: gather shards yourself)
	local api = shopApi(s, p)
	local plr = {}
	fund(s, p, 60, 25)
	local lamp = offer("lamp")
	local rid = Uid.new()
	local r = ShopService.handle(api, plr, { shop = "shop.tea_cart", offer = "lamp", price = Util.deepCopy(lamp.price), requestId = rid })
	check(r.ok, "purchase failed: " .. tostring(r.err) .. " " .. tostring(r.detail))
	local inst = p.data.instances[r.uid]
	check(inst and inst.def == LAMP, "the wrong item was granted")
	eq(#inst.mods, 0, "a shop Lamp must have exactly the disclosed (no) modifiers")
	eq(inst.origin, "shop:shop.tea_cart:lamp", "purchase origin")
	eq(p.data.currencies["cur.marks"], 35, "Marks after paying 25")
	eq(p.data.stacks[SHARD], 15, "shards after paying 10")
	eq(p.data.progress.counters["shop.shop.tea_cart.lamp"], 1, "purchase counter")
	eq(p.data.progress.counters["spent.cur.marks"], 25, "spent counter")
	check(p.data.progress.counters["com.starter.gather"] == nil, "buying counted as personal gathering")
	eq(api0.state().have, 0, "the commission advanced from a purchase")
	check(type(p.data.progress.flags["disc." .. LAMP]) == "number", "a purchase should record the discovery")
	-- the same request again (a retry) returns the same answer and buys nothing
	local again = ShopService.handle(api, plr, { shop = "shop.tea_cart", offer = "lamp", price = Util.deepCopy(lamp.price), requestId = rid })
	eq(again.uid, r.uid, "a retry returned a different item")
	eq(#api0.owned(LAMP), 1, "a retried request bought twice")
	eq(p.data.currencies["cur.marks"], 35, "a retry charged again")
	-- a new request buys a second one; then the money runs out
	local r2 = ShopService.handle(api, plr, { shop = "shop.tea_cart", offer = "lamp", price = Util.deepCopy(lamp.price), requestId = Uid.new() })
	check(r2.ok and r2.uid ~= r.uid, "a second purchase")
	local r3 = ShopService.handle(api, plr, { shop = "shop.tea_cart", offer = "lamp", price = Util.deepCopy(lamp.price), requestId = Uid.new() })
	eq(r3.err, "notEnough", "a third purchase without enough shards")
	eq(#api0.owned(LAMP), 2, "Lamps owned")
	local ledgerLine = p.data.ledger[#p.data.ledger] -- the second purchase (the refused third wrote nothing)
	check(ledgerLine and string.find(ledgerLine.reason, "^shop:") ~= nil, "the purchase has no ledger entry")
end)

test("purchases and discoveries survive leaving and rejoining", function()
	local s, p, _, e = realEnv("kShopReload")
	local api = shopApi(s, p)
	fund(s, p, 40, 0)
	local cab = offer("cabinet")
	local r = ShopService.handle(api, {}, { shop = "shop.tea_cart", offer = "cabinet", price = Util.deepCopy(cab.price), requestId = Uid.new() })
	check(r.ok, "purchase")
	check(s:release(p), "release")
	local q = assert(e.store("B", RealR):load("kShopReload"))
	local inst = q.data.instances[r.uid]
	check(inst and inst.def == "pit.looking_glass_cabinet" and inst.origin == "shop:shop.tea_cart:cabinet", "the purchase was lost on reload")
	check(type(q.data.progress.flags["disc.pit.looking_glass_cabinet"]) == "number", "the discovery was lost on reload")
	eq(q.data.currencies["cur.marks"] or 0, 0, "money after reload")
	local snap = snapOf(q)
	local entry
	for _, x in Catalogue.entries(RealR, snap) do
		if x.id == "pit.looking_glass_cabinet" then
			entry = x
		end
	end
	check(entry.discovered and not entry.ownedBeforeCatalogue and entry.owned.total == 1, "catalogue state after reload")
end)

test("the build list filters by tab and search and keeps its selection", function()
	local inst = {
		a = { def = KETTLE, loc = nil, mods = { { id = "mod.swift", value = 12 } } },
		b = { def = KETTLE, loc = nil, mods = {} },
		c = { def = LAMP, loc = { kind = "pit", x = 0, z = 0, y = 0, rot = 0 }, mods = {} },
		d = { def = LAMP, loc = { kind = "stored", ["in"] = "z" }, mods = {} },
	}
	eq(#PitView.listItems(inst, RealR, "carried", nil), 2, "carried rows")
	eq(#PitView.listItems(inst, RealR, "installed", nil), 1, "installed rows")
	eq(#PitView.listItems(inst, RealR, "stored", nil), 1, "stored rows")
	local swift = PitView.listItems(inst, RealR, "carried", "swift")
	check(#swift == 1 and swift[1].uid == "a", "search by modifier")
	eq(#PitView.listItems(inst, RealR, "carried", "lamp"), 0, "search by name within the tab")
	local rows = PitView.listItems(inst, RealR, "carried", nil)
	local k = PitView.keepSelection(rows, "b", 1)
	eq(rows[k].uid, "b", "selection should follow the item")
	inst.a = nil -- the row above disappears (placed elsewhere)
	local rows2 = PitView.listItems(inst, RealR, "carried", nil)
	eq(rows2[PitView.keepSelection(rows2, "b", k)].uid, "b", "selection kept after the list changed")
	eq(PitView.keepSelection({}, "gone", 3), 1, "empty list")
	eq(PitView.variantLabel(RealR, {}), "plain", "variant label")
end)

test("influence links and move previews match the authoritative evaluation", function()
	local s, p, api = realEnv("kLinks")
	check(api.transact("test:grant", function(t)
		t:grant(p, KETTLE, { mods = {}, origin = "dev" })
		t:grant(p, KETTLE, { mods = {}, origin = "dev" })
		t:grant(p, LAMP, { mods = {}, origin = "dev" })
	end), "grant")
	local k1, k2 = api.owned(KETTLE)[1], api.owned(KETTLE)[2]
	local lamp = api.owned(LAMP)[1]
	api.place(k1, 0, 0)
	api.place(k2, 2, 0)
	api.place(lamp, 4, 4)
	local before = PitService.effectsFor(p)
	local l0 = PitView.links(before, lamp)
	check(#l0.outgoing == 0 and #l0.idle == 1, "a distant Lamp should reach nothing")
	-- preview moving the Lamp between the Kettles, on a copy
	local copy = {}
	for uid, i in p.data.instances do
		copy[uid] = { def = i.def, loc = i.loc, mods = i.mods }
	end
	copy[lamp] = { def = LAMP, loc = { kind = "pit", x = 1, z = 0, y = 0, rot = 0 }, mods = {} }
	local preview = PitEffects.evaluate(copy, RealR)
	local gained, lost = PitView.linkDiff(before, preview, lamp)
	eq(#gained, 2, "the preview should gain a link to each Kettle")
	eq(#lost, 0, "nothing lost")
	-- do the real move and compare
	api.place(lamp, 1, 0)
	local after = PitService.effectsFor(p)
	local l1 = PitView.links(after, lamp)
	eq(#l1.outgoing, 2, "after the move the Lamp boosts both Kettles")
	eq(after.totals["yield.res.teacup_shard"], preview.totals["yield.res.teacup_shard"], "preview total differs from the real total")
	local inK1 = PitView.links(after, k1).incoming
	check(#inK1 == 1 and inK1[1].source == lamp, "the Kettle's incoming link")
	-- regions use the same adjacency as the evaluator; a stored/carried Lamp emits nothing
	local region = PitView.regionCells(RealR.Items:get(LAMP), { kind = "pit", x = 1, z = 0, y = 0, rot = 0 }, RealR.Items:get(LAMP).effects[1], Balance.Pit)
	local hasK1Cell = false
	for _, c in region do
		if c.x == 0 and c.z == 0 and c.y == 0 then
			hasK1Cell = true
		end
	end
	check(hasK1Cell, "the Lamp's region should include the touching Kettle's cell")
	api.transact("test:unplace", function(t)
		t:locate(p, lamp, nil)
	end)
	eq(#PitView.links(PitService.effectsFor(p), k1).incoming, 0, "a carried Lamp still boosted a Kettle")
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
