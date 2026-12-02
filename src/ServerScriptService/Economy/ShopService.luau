-- ShopService: guide shops (Milestone 5, slice 2). Server-authoritative fixed-offer purchases.
-- Shops are data (ReplicatedStorage.Economy.Defs.Shops). The client sends { shop, offer, price, requestId } through the
-- Shop RemoteFunction; the server trusts none of it beyond identifying what the player wants:
--   * the shop and offer must exist, and the offer must belong to that shop
--   * the player's ball (server-side position) must be within the keeper's talk radius (+ a small margin)
--   * the price the player was shown must equal the current price, or nothing happens ("priceChanged")
--   * the payment and the item are one transaction (Transactions): enough of every currency/resource, item capacity,
--     ledger lines, a distinct origin ("shop:<shop>:<offer>") and counters shop.<shop>.<offer> / spent.<id>;
--     purchases never touch gathering counters, so buying never counts as gathering
--   * the item is granted with the offer's fixed modifier list (no paid random roll)
--   * a requestId already answered returns the same answer again (retries never buy twice); requests are rate-limited
local Players = game:GetService("Players")
local Economy = game:GetService("ReplicatedStorage"):WaitForChild("Economy")
local R = require(Economy.Registries)
local Util = require(Economy.Util)

local S = {}
S.RANGE_MARGIN = 6 -- studs beyond the keeper's talk radius (network lag)
S.CACHE_SIZE = 20 -- answered requestIds remembered per player
S.MIN_INTERVAL = 0.4 -- seconds between purchase requests

---------------------------------------------------------------- pure parts (covered by Tests)
function S.findOffer(registries, shopId, offerId)
	local shop = type(shopId) == "string" and registries.Shops:get(shopId)
	if not shop then
		return nil, nil, "unknownShop"
	end
	for _, o in shop.offers do
		if o.id == offerId then
			return shop, o
		end
	end
	return shop, nil, "unknownOffer"
end

local function samePrice(shown, current): boolean
	if type(shown) ~= "table" then
		return false
	end
	for k, v in current do
		if shown[k] ~= v then
			return false
		end
	end
	for k in shown do
		if current[k] == nil then
			return false
		end
	end
	return true
end

local function errCode(reason: string): string
	if string.find(reason, "not enough", 1, true) then
		return "notEnough"
	elseif string.find(reason, "unique item limit", 1, true) then
		return "inventoryFull"
	end
	return "failed"
end

-- api = {
--   registries, transact(reason, build), profileOf(player), ballPos(player) -> Vector3?, keeperPos(npcId) -> Vector3?,
--   rateOk(player) -> boolean, cache(player) -> { order = {}, byId = {} }
-- }
function S.handle(api, player, req)
	local reg = api.registries or R
	if type(req) ~= "table" or type(req.requestId) ~= "string" or #req.requestId == 0 or #req.requestId > 64 then
		return { ok = false, err = "badRequest" }
	end
	local cache = api.cache(player)
	local prior = cache.byId[req.requestId]
	if prior then
		return prior -- the same request again (retry): same answer, nothing bought twice
	end
	local function answer(res)
		cache.byId[req.requestId] = res
		table.insert(cache.order, req.requestId)
		while #cache.order > S.CACHE_SIZE do
			cache.byId[table.remove(cache.order, 1)] = nil
		end
		return res
	end
	if not api.rateOk(player) then
		return { ok = false, err = "rateLimited" } -- not cached: the player may simply try again
	end
	local profile = api.profileOf(player)
	if not profile then
		return { ok = false, err = "noProfile" }
	end
	local shop, offer, why = S.findOffer(reg, req.shop, req.offer)
	if not offer then
		return answer({ ok = false, err = why })
	end
	local keeper = reg.Npcs:get(shop.keeper)
	local at, ball = api.keeperPos(shop.keeper), api.ballPos(player)
	if not (keeper and at and ball) or (ball - at).Magnitude > keeper.talkRadius + S.RANGE_MARGIN then
		return answer({ ok = false, err = "tooFar" })
	end
	if not samePrice(req.price, offer.price) then
		return answer({ ok = false, err = "priceChanged", price = Util.deepCopy(offer.price) })
	end
	local okTx, res = api.transact("shop:" .. shop.id .. ":" .. offer.id, function(tx)
		for id, n in offer.price do
			if reg.Currencies:get(id) then
				tx:currency(profile, id, -n)
			else
				tx:stack(profile, id, -n)
			end
			tx:counter(profile, "spent." .. id, n)
		end
		tx:grant(profile, offer.item, { mods = Util.deepCopy(offer.mods), origin = "shop:" .. shop.id .. ":" .. offer.id })
		tx:counter(profile, "shop." .. shop.id .. "." .. offer.id, 1)
	end)
	if not okTx then
		return answer({ ok = false, err = errCode(tostring(res)), detail = tostring(res) })
	end
	return answer({ ok = true, uid = res.granted[1], item = offer.item, mods = Util.deepCopy(offer.mods), txId = res.txId })
end

---------------------------------------------------------------- runtime
local Service, remote
local caches, lastReq = {}, {}
local keeperParts = {}

local function keeperPos(npcId: string): Vector3?
	local p = keeperParts[npcId]
	if p and p.Parent then
		return p.Position
	end
	local world = workspace:FindFirstChild("World")
	for _, d in if world then world:GetDescendants() else {} do
		if d:IsA("BasePart") and d:GetAttribute("NpcId") == npcId then
			keeperParts[npcId] = d
			return d.Position
		end
	end
	return nil
end

local function ballPos(player: Player): Vector3?
	local hub = workspace:FindFirstChild("ModeHub")
	local folder = hub and hub:FindFirstChild("Fighters")
	for _, m in if folder then folder:GetChildren() else {} do
		if m:GetAttribute("OwnerUserId") == player.UserId then
			local root = m:FindFirstChild("Root")
			return root and root:IsA("BasePart") and root.Position or nil
		end
	end
	return nil
end

function S.start(service)
	Service = service
	local folder = Economy:WaitForChild("Remotes")
	remote = folder:FindFirstChild("Shop")
	if not remote then
		remote = Instance.new("RemoteFunction")
		remote.Name = "Shop"
		remote.Parent = folder
	end
	local api = {
		registries = R,
		transact = Service.transact,
		profileOf = Service.getProfile,
		ballPos = ballPos,
		keeperPos = keeperPos,
		rateOk = function(player)
			local now = os.clock()
			if lastReq[player] and now - lastReq[player] < S.MIN_INTERVAL then
				return false
			end
			lastReq[player] = now
			return true
		end,
		cache = function(player)
			caches[player] = caches[player] or { order = {}, byId = {} }
			return caches[player]
		end,
	}
	remote.OnServerInvoke = function(player, req)
		local ok, res = pcall(S.handle, api, player, req)
		if not ok then
			warn("[Shop] error:", res)
			return { ok = false, err = "serverError" }
		end
		return res
	end
	Players.PlayerRemoving:Connect(function(player)
		caches[player] = nil
		lastReq[player] = nil
	end)
	print("[Economy] ShopReady", #R.Shops:list() .. " shops")
end

return S
