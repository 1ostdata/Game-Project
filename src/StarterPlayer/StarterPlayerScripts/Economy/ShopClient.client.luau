-- ShopClient: the shop panel (Milestone 5, slice 2). GuideClient opens it when you press F near a shopkeeper.
-- Presentation only: every offer shows exactly what you would receive (item and modifiers) and the price before you
-- confirm; the server (ShopService) checks everything again and does the purchase as one transaction.
local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Economy = ReplicatedStorage:WaitForChild("Economy")
local R = require(Economy:WaitForChild("Registries"))
local Cat = require(Economy:WaitForChild("Catalogue"))
local State = require(script.Parent:WaitForChild("EconomyState"))
local remote = Economy:WaitForChild("Remotes"):WaitForChild("Shop")
local player = Players.LocalPlayer
local Controller = require(player:WaitForChild("PlayerScripts"):WaitForChild("ModeHub"):WaitForChild("Controller"))

local INK = Color3.fromRGB(46, 30, 60)
local PAPER = Color3.fromRGB(252, 244, 228)
local PAPER2 = Color3.fromRGB(242, 230, 210)
local DIM = Color3.fromRGB(120, 104, 120)
local BAD = Color3.fromRGB(190, 50, 60)
local GOOD = Color3.fromRGB(40, 130, 70)

local function make(class: string, props, parent: Instance?)
	local o = Instance.new(class)
	for k, v in props do
		o[k] = v
	end
	o.Parent = parent
	return o
end
local function corner(p, r)
	make("UICorner", { CornerRadius = UDim.new(0, r or 6) }, p)
end
local function text(parent, props)
	local t = make("TextLabel", {
		BackgroundTransparency = 1, Font = Enum.Font.Gotham, TextSize = 14, TextColor3 = INK, TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
		Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
	}, parent)
	for k, v in props do
		t[k] = v
	end
	return t
end
local function button(parent, label, props)
	local b = make("TextButton", { BackgroundColor3 = Color3.fromRGB(150, 70, 110), TextColor3 = PAPER, Font = Enum.Font.GothamBold,
		TextSize = 13, Text = label, AutoButtonColor = true }, parent)
	corner(b, 6)
	for k, v in props do
		b[k] = v
	end
	return b
end

local gui = make("ScreenGui", { Name = "Shop", ResetOnSpawn = false, DisplayOrder = 47, ZIndexBehavior = Enum.ZIndexBehavior.Sibling }, player:WaitForChild("PlayerGui"))
local panel = make("Frame", { Name = "Panel", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(560, 470), BackgroundColor3 = PAPER, Visible = false }, gui)
corner(panel, 12)
make("UIStroke", { Color = Color3.fromRGB(190, 90, 110), Thickness = 2 }, panel)
make("TextButton", { Name = "MouseFree", Modal = true, BackgroundTransparency = 1, Text = "", Size = UDim2.fromOffset(0, 0) }, panel)
local title = text(panel, { Position = UDim2.fromOffset(16, 12), Size = UDim2.new(1, -120, 0, 26), AutomaticSize = Enum.AutomaticSize.None,
	Font = Enum.Font.Fantasy, TextSize = 24 })
local wallet = text(panel, { Position = UDim2.fromOffset(16, 42), Size = UDim2.new(1, -32, 0, 16), TextSize = 13, TextColor3 = DIM })
local leave = button(panel, "Leave  (F)", { Position = UDim2.new(1, -104, 0, 12), Size = UDim2.fromOffset(88, 26), BackgroundColor3 = Color3.fromRGB(110, 96, 110) })
local rows = make("ScrollingFrame", { Position = UDim2.fromOffset(12, 66), Size = UDim2.new(1, -24, 1, -116), BackgroundTransparency = 1,
	BorderSizePixel = 0, ScrollBarThickness = 6, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y }, panel)
make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6) }, rows)
local status = text(panel, { Position = UDim2.new(0, 16, 1, -44), Size = UDim2.new(1, -32, 0, 34), AutomaticSize = Enum.AutomaticSize.None, TextSize = 14 })

local openShop = nil -- shop definition while open
local confirming = nil -- offer id awaiting confirmation
local busy = false
local lastResult = nil

local function have(id: string): number
	local s = State.snapshot
	if not s then
		return 0
	end
	return (s.currencies and s.currencies[id]) or (s.stacks and s.stacks[id]) or 0
end

local function affordable(price): boolean
	for id, n in price do
		if have(id) < n then
			return false
		end
	end
	return true
end

local function modsText(def, mods): string
	if #mods == 0 then
		return "no modifiers"
	end
	return table.concat(Cat.instanceModLines(R, def, mods), ", ")
end

local ERR = {
	notEnough = "You don't have enough for that yet.",
	tooFar = "You're too far from the cart.",
	priceChanged = "The price changed. Check it and try again.",
	inventoryFull = "You can't carry any more unique items.",
	rateLimited = "One moment...",
	unknownOffer = "That isn't sold here.",
	unknownShop = "This shop is closed.",
	noProfile = "Your save is still loading.",
}

local render
local function buy(offer)
	if busy then
		return
	end
	busy = true
	status.TextColor3 = DIM
	status.Text = "Buying..."
	local req = { shop = openShop.id, offer = offer.id, price = offer.price, requestId = HttpService:GenerateGUID(false) }
	task.spawn(function()
		local ok, res = pcall(remote.InvokeServer, remote, req)
		busy = false
		confirming = nil
		lastResult = if ok then res else { ok = false, err = "serverError" }
		local def = R.Items:get(offer.item)
		if ok and type(res) == "table" and res.ok then
			status.TextColor3 = GOOD
			status.Text = string.format("Bought: %s (%s). It's in your carried items: place it with B in your Pit bay.", def.name, modsText(def, res.mods or {}))
		else
			status.TextColor3 = BAD
			status.Text = (ERR[type(res) == "table" and res.err or ""] or "That didn't work.") .. " Nothing was taken."
		end
		render()
	end)
end

render = function()
	for _, c in rows:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	if not openShop then
		return
	end
	title.Text = openShop.name
	wallet.Text = string.format("You have %d Marks and %d Teacup Shards. Everything here is exactly as shown: no random rolls.",
		have("cur.marks"), have("res.teacup_shard"))
	for i, o in openShop.offers do
		local def = R.Items:get(o.item)
		local can = affordable(o.price)
		local row = make("Frame", { LayoutOrder = i, Size = UDim2.new(1, -8, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = PAPER2 }, rows)
		corner(row, 8)
		-- the text column has its own list layout, so the buttons on the right keep their positions
		local col = make("Frame", { Position = UDim2.fromOffset(10, 8), Size = UDim2.new(1, -130, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1 }, row)
		make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2) }, col)
		make("UIPadding", { PaddingBottom = UDim.new(0, 8) }, col)
		text(col, { LayoutOrder = 1, Font = Enum.Font.GothamBold, TextSize = 15, Text = def.name })
		text(col, { LayoutOrder = 2, TextSize = 13, Text = o.why })
		text(col, { LayoutOrder = 3, TextSize = 12, TextColor3 = DIM, Text = string.format("You receive: 1 %s, %s, %dx%d cells.", def.name, modsText(def, o.mods), def.footprint.x, def.footprint.z) })
		text(col, { LayoutOrder = 4, TextSize = 13, Font = Enum.Font.GothamBold, TextColor3 = if can then INK else BAD,
			Text = "Price: " .. Cat.priceText(R, o.price) .. (if can then "" else "  (not enough yet)") })
		local isConfirm = confirming == o.id
		local b = button(row, if isConfirm then "Confirm" else "Buy", {
			Position = UDim2.new(1, -110, 0, 10), Size = UDim2.fromOffset(100, 28),
			BackgroundColor3 = if not can then Color3.fromRGB(170, 160, 170) elseif isConfirm then GOOD else Color3.fromRGB(150, 70, 110),
			AutoButtonColor = can,
		})
		b.MouseButton1Click:Connect(function()
			if not can or busy then
				return
			end
			if confirming == o.id then
				buy(o)
			else
				confirming = o.id
				status.TextColor3 = INK
				status.Text = string.format("Pay %s for 1 %s (%s)? Press Confirm.", Cat.priceText(R, o.price), def.name, modsText(def, o.mods))
				render()
			end
		end)
		if isConfirm then
			local cancel = button(row, "Cancel", { Position = UDim2.new(1, -110, 0, 42), Size = UDim2.fromOffset(100, 24), BackgroundColor3 = Color3.fromRGB(110, 96, 110) })
			cancel.MouseButton1Click:Connect(function()
				confirming = nil
				status.Text = ""
				render()
			end)
		end
	end
end

local keeperPart = nil
local function close()
	openShop, confirming, keeperPart = nil, nil, nil
	panel.Visible = false
end

local function open(shopId: string, part: BasePart?)
	local shop = R.Shops:get(shopId)
	if not shop then
		return
	end
	openShop, confirming, keeperPart = shop, nil, part
	status.Text = ""
	panel.Visible = true
	render()
end

leave.MouseButton1Click:Connect(close)
State.Changed:Connect(function()
	if openShop then
		render()
	end
end)
-- walking away closes the shop
RunService.Heartbeat:Connect(function()
	if not openShop then
		return
	end
	local root = Controller.state.root
	local keeper = R.Npcs:get(openShop.keeper)
	if not root or not root.Parent or not keeperPart or not keeperPart.Parent
		or (root.Position - keeperPart.Position).Magnitude > keeper.talkRadius + 3 then
		close()
	end
end)

-- GuideClient fires this when F is pressed near a shopkeeper
local openEvent = Instance.new("BindableEvent")
openEvent.Name = "Open"
openEvent.Event:Connect(function(shopId, part)
	if openShop then
		close()
	else
		open(shopId, part)
	end
end)
openEvent.Parent = script
local isOpen = Instance.new("BindableFunction")
isOpen.Name = "IsOpen"
isOpen.OnInvoke = function()
	return openShop ~= nil
end
isOpen.Parent = script

-- test hook (Studio playtests only)
if RunService:IsStudio() then
	local hook = Instance.new("BindableFunction")
	hook.Name = "ShopClientTest"
	hook.OnInvoke = function(cmd, a)
		if cmd == "state" then
			local lines = {}
			for _, c in rows:GetDescendants() do
				if c:IsA("TextLabel") or c:IsA("TextButton") then
					table.insert(lines, c.Text)
				end
			end
			return { open = openShop ~= nil, status = status.Text, wallet = wallet.Text, lines = lines, last = lastResult }
		elseif cmd == "press" then -- press Buy (and again to Confirm) on an offer, exactly like the button
			for _, o in (openShop and openShop.offers) or {} do
				if o.id == a then
					if not affordable(o.price) then
						return "notAffordable"
					end
					if confirming == o.id then
						buy(o)
						return "buying"
					end
					confirming = o.id
					local def = R.Items:get(o.item)
					status.TextColor3 = INK
					status.Text = string.format("Pay %s for 1 %s (%s)? Press Confirm.", Cat.priceText(R, o.price), def.name, modsText(def, o.mods))
					render()
					return "confirming"
				end
			end
			return "noOffer"
		end
		return nil
	end
	hook.Parent = script
end
