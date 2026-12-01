-- Migrations: the profile schema and how old saves are upgraded.
-- CURRENT is the version this server writes. steps[v] upgrades a profile from version v to v + 1
-- (version 0 means "no data yet"). A profile with a version newer than CURRENT is never loaded, so an older
-- server can never overwrite data it does not understand.
-- To change the schema: bump CURRENT, add steps[CURRENT - 1], update template(), and add a test.
local Util = require(game:GetService("ReplicatedStorage"):WaitForChild("Economy"):WaitForChild("Util"))

local M = {}
M.CURRENT = 3

function M.template()
	return {
		schemaVersion = M.CURRENT,
		createdAt = 0,
		currencies = {}, -- [currencyId] = whole number
		stacks = {}, -- [itemId] = whole number (stackable items only)
		-- [uid] = { def = itemId, mods = { { id = modifierId, value = n } }, createdAt = t, origin = string,
		--           loc = nil (carried) | { kind = "pit", x, z, y, rot } | { kind = "stored", ["in"] = uid } }
		instances = {},
		quarantine = {}, -- [uid] = { item = <instance record>, reason = string, t = time }; kept, never deleted
		ledger = {}, -- most recent transactions, oldest first
		counters = { tx = 0 },
		-- The Pit (v2). rev counts layout changes (stale build requests are refused). scope leaves room for a
		-- future shared co-op Pit (D-016) without per-player plots.
		pit = { rev = 0, scope = "profile" },
		-- Player progress (v3, Milestone 5), written only by Transactions claim/counter/flag operations:
		-- claims[key] = time a once-only reward was claimed; counters[key] = whole number; flags[key] = small value
		progress = { claims = {}, counters = {}, flags = {} },
	}
end

M.steps = {
	-- 0 -> 1: first economy save. There was no economy data before version 1.
	[0] = function(_old)
		local d = M.template()
		d.createdAt = os.time()
		return d
	end,
	-- 1 -> 2: The Pit (Milestone 3). Every existing item stays carried (no loc); currencies are untouched.
	[1] = function(d)
		if type(d.pit) ~= "table" then
			d.pit = { rev = 0, scope = "profile" }
		end
		return d
	end,
	-- 2 -> 3: player progress (Milestone 5). Starts empty: no progress is inferred from existing items.
	[2] = function(d)
		if type(d.progress) ~= "table" then
			d.progress = { claims = {}, counters = {}, flags = {} }
		end
		return d
	end,
}

-- Fill fields a profile is missing (top level and one level down) without overwriting anything it has.
function M.reconcile(data, template)
	for k, v in template do
		if data[k] == nil then
			data[k] = Util.deepCopy(v)
		elseif type(v) == "table" and type(data[k]) == "table" then
			for k2, v2 in v do
				if data[k][k2] == nil then
					data[k][k2] = Util.deepCopy(v2)
				end
			end
		end
	end
	return data
end

-- Upgrade `data` to `current`. Returns true, data or false, errorCode. Never touches the stored copy.
function M.run(data, steps, current, template)
	steps = steps or M.steps
	current = current or M.CURRENT
	template = template or M.template()
	if type(data) ~= "table" then
		data = nil
	end
	local v = if data then (data.schemaVersion or 0) else 0
	if type(v) ~= "number" or v % 1 ~= 0 or v < 0 then
		return false, "badVersion"
	end
	if v > current then
		return false, "futureVersion"
	end
	while v < current do
		local step = steps[v]
		if not step then
			return false, "missingMigration:" .. v
		end
		local ok, res = pcall(step, data)
		if not ok or type(res) ~= "table" then
			return false, "migrationFailed:" .. v .. ":" .. tostring(res)
		end
		data = res
		v += 1
		data.schemaVersion = v
	end
	return true, M.reconcile(data, template)
end

return M
