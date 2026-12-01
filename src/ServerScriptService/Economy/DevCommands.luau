-- DevCommands: developer-only economy commands behind the Economy.Remotes.Dev RemoteFunction.
-- Allowed in Studio playtests and for ServerConfig.AdminUserIds on live servers. Every argument is
-- type-checked, requests are rate-limited, and every change goes through a transaction (wipe excepted).
--
-- Commands (args table):
--   snapshot                       -> { snapshot }
--   grantCurrency { id, n }        n may be negative (removal); |n| <= 1e9
--   grantStack    { id, n }
--   grantRandomStack               a random stackable item, 1-10
--   grantItem     { id }           modifiers are always rolled on the server
--   grantRandomItem
--   removeItem    { uid }
--   wipe                           reset the caller's profile to a fresh template
--   save                           save the caller's profile now
--   runTests                       run the automated economy tests -> { report }
--   resetGatherTimers              (registered by Gathering) make every gathering spot ready again
local RunService = game:GetService("RunService")
local Economy = game:GetService("ReplicatedStorage"):WaitForChild("Economy")
local R = require(Economy.Registries)
local Util = require(Economy.Util)
local ServerConfig = require(script.Parent.ServerConfig)

local D = {}
local AMOUNT_LIMIT = 1e9
local buckets = setmetatable({}, { __mode = "k" })
local extra = {} -- [cmd] = function(api, player, profile, args) -> result

-- Other economy systems add their own developer commands here (same authorization and rate limit).
function D.register(cmd: string, fn)
	extra[cmd] = fn
end

-- ctx (tests only): { isStudio = boolean, skipRate = boolean }
function D.authorized(player, ctx): boolean
	local isStudio = if ctx and ctx.isStudio ~= nil then ctx.isStudio else RunService:IsStudio()
	if isStudio then
		return true
	end
	local userId = if typeof(player) == "Instance" or type(player) == "table" then player.UserId else nil
	return type(userId) == "number" and table.find(ServerConfig.AdminUserIds, userId) ~= nil
end

local function rateOk(player): boolean
	local now = os.clock()
	local b = buckets[player] or { tokens = 10, t = now }
	b.tokens = math.min(10, b.tokens + (now - b.t) * 5)
	b.t = now
	buckets[player] = b
	if b.tokens < 1 then
		return false
	end
	b.tokens -= 1
	return true
end

local function txResult(ok, res)
	if not ok then
		return { ok = false, err = res }
	end
	return { ok = true, txId = res.txId, granted = res.granted }
end

local function pickRandom(registries, rng: Random, filter)
	local list = {}
	for _, def in registries.Items:list() do
		if filter(def) then
			table.insert(list, def)
		end
	end
	return if #list > 0 then list[rng:NextInteger(1, #list)] else nil
end

-- api: { store, profileOf(player), snapshot(profile, player), transact(reason, build), registries?, rng? }
function D.handle(api, player, cmd, args, ctx)
	if not D.authorized(player, ctx) then
		return { ok = false, err = "notAuthorized" }
	end
	if not (ctx and ctx.skipRate) and not rateOk(player) then
		return { ok = false, err = "rateLimited" }
	end
	if type(cmd) ~= "string" then
		return { ok = false, err = "badCommand" }
	end
	if type(args) ~= "table" then
		args = {}
	end
	if cmd == "runTests" then
		local report = require(script.Parent.Tests).run()
		return { ok = report.failed == 0, report = report }
	end
	local profile = api.profileOf(player)
	if not profile then
		return { ok = false, err = "noProfile" }
	end
	local registries = api.registries or R
	local rng = api.rng or Random.new()
	local reason = "dev:" .. cmd

	if cmd == "snapshot" then
		return { ok = true, snapshot = api.snapshot(profile, player) }
	elseif cmd == "grantCurrency" or cmd == "grantStack" then
		local id, n = args.id, args.n
		if type(id) ~= "string" or not Util.isWhole(n, AMOUNT_LIMIT) or n == 0 then
			return { ok = false, err = "badArgs" }
		end
		return txResult(api.transact(reason, function(tx)
			if cmd == "grantCurrency" then
				tx:currency(profile, id, n)
			else
				tx:stack(profile, id, n)
			end
		end))
	elseif cmd == "grantRandomStack" then
		local def = pickRandom(registries, rng, function(d)
			return d.stackable
		end)
		if not def then
			return { ok = false, err = "no stackable items defined" }
		end
		return txResult(api.transact(reason, function(tx)
			tx:stack(profile, def.id, rng:NextInteger(1, 10))
		end))
	elseif cmd == "grantItem" or cmd == "grantRandomItem" then
		local id = args.id
		if cmd == "grantRandomItem" then
			local def = pickRandom(registries, rng, function(d)
				return not d.stackable
			end)
			id = def and def.id
		end
		if type(id) ~= "string" then
			return { ok = false, err = "badArgs" }
		end
		return txResult(api.transact(reason, function(tx)
			tx:grant(profile, id, { origin = "dev" })
		end))
	elseif cmd == "removeItem" then
		if type(args.uid) ~= "string" then
			return { ok = false, err = "badArgs" }
		end
		return txResult(api.transact(reason, function(tx)
			tx:remove(profile, args.uid)
		end))
	elseif cmd == "wipe" then
		return { ok = api.store:wipe(profile, reason) }
	elseif cmd == "save" then
		local ok, err = api.store:save(profile)
		return { ok = ok, err = err }
	elseif extra[cmd] then
		return extra[cmd](api, player, profile, args)
	end
	return { ok = false, err = "unknownCommand" }
end

return D
