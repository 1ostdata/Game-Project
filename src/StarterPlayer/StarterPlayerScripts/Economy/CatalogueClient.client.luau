-- CatalogueClient: the Curiosity Catalogue (Milestone 5, slice 2). Press K or the CATALOGUE button to open/close.
-- Presentation only: entries come from Economy.Catalogue (registries + this player's own snapshot). Viewing the
-- catalogue never grants items or changes progress, and it only ever shows this player's own data.
--   list    search box and filters (category, rarity, availability, owned); hinted entries show "???"
--   detail  definition, effects, modifiers (inactive ones say so), where to get it, what you own
--   compare tick two of your copies of an item to see their modifiers and current effect side by side
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Economy = ReplicatedStorage:WaitForChild("Economy")
local R = require(Economy:WaitForChild("Registries"))
local Balance = require(Economy:WaitForChild("Balance"))
local PitEffects = require(Economy:WaitForChild("PitEffects"))
local Cat = require(Economy:WaitForChild("Catalogue"))
local State = require(script.Parent:WaitForChild("EconomyState"))
local player = Players.LocalPlayer
local Controller = require(player:WaitForChild("PlayerScripts"):WaitForChild("ModeHub"):WaitForChild("Controller"))

local INK = Color3.fromRGB(46, 30, 60)
local PAPER = Color3.fromRGB(250, 243, 226)
local PAPER2 = Color3.fromRGB(240, 230, 208)
local DIM = Color3.fromRGB(120, 104, 120)
local ACCENT = Color3.fromRGB(150, 70, 110)
local GOOD = Color3.fromRGB(40, 130, 70)
local RARITY_COLOR = {
	common = Color3.fromRGB(110, 110, 110), uncommon = Color3.fromRGB(40, 130, 70),
	rare = Color3.fromRGB(50, 90, 190), epic = Color3.fromRGB(130, 60, 170), legendary = Color3.fromRGB(200, 130, 20),
}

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
	local b = make("TextButton", {
		BackgroundColor3 = PAPER2, TextColor3 = INK, Font = Enum.Font.GothamBold, TextSize = 13, Text = label, AutoButtonColor = true,
	}, parent)
	corner(b, 6)
	make("UIStroke", { Color = Color3.fromRGB(190, 170, 150), Thickness = 1 }, b)
	for k, v in props do
		b[k] = v
	end
	return b
end

---------------------------------------------------------------- frame
local gui = make("ScreenGui", { Name = "Catalogue", ResetOnSpawn = false, DisplayOrder = 48, ZIndexBehavior = Enum.ZIndexBehavior.Sibling }, player:WaitForChild("PlayerGui"))
local toggle = make("TextButton", {
	Name = "Toggle", Size = UDim2.fromOffset(110, 26), Position = UDim2.new(1, -212, 0, 8), AutoButtonColor = true,
	BackgroundColor3 = Color3.fromRGB(70, 44, 80), TextColor3 = Color3.fromRGB(250, 236, 210), Font = Enum.Font.GothamBold,
	TextSize = 13, Text = "CATALOGUE  K",
}, gui)
corner(toggle)

local panel = make("Frame", {
	Name = "Panel", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(820, 540),
	BackgroundColor3 = PAPER, Visible = false,
}, gui)
corner(panel, 12)
make("UIStroke", { Color = Color3.fromRGB(150, 110, 90), Thickness = 2 }, panel)
make("TextButton", { Name = "MouseFree", Modal = true, BackgroundTransparency = 1, Text = "", Size = UDim2.fromOffset(0, 0) }, panel)
text(panel, { Name = "Title", Position = UDim2.fromOffset(18, 12), Size = UDim2.new(1, -120, 0, 26), AutomaticSize = Enum.AutomaticSize.None,
	Font = Enum.Font.Fantasy, TextSize = 26, Text = "The Curiosity Catalogue" })
local closeBtn = button(panel, "Close  K", { Position = UDim2.new(1, -96, 0, 12), Size = UDim2.fromOffset(80, 26) })
local subtitle = text(panel, { Position = UDim2.fromOffset(18, 40), Size = UDim2.new(1, -36, 0, 16), TextSize = 12, TextColor3 = DIM,
	Text = "What you have found, what you own, and where things come from. Not every secret is written here." })

-- left column: search, filters, list
local left = make("Frame", { Position = UDim2.fromOffset(16, 64), Size = UDim2.new(0, 300, 1, -80), BackgroundTransparency = 1 }, panel)
local search = make("TextBox", {
	Size = UDim2.new(1, 0, 0, 28), BackgroundColor3 = Color3.new(1, 1, 1), TextColor3 = INK, PlaceholderText = "Search...",
	PlaceholderColor3 = DIM, Font = Enum.Font.Gotham, TextSize = 14, Text = "", ClearTextOnFocus = false, TextXAlignment = Enum.TextXAlignment.Left,
}, left)
corner(search)
make("UIPadding", { PaddingLeft = UDim.new(0, 8) }, search)
local filterRow = make("Frame", { Position = UDim2.fromOffset(0, 34), Size = UDim2.new(1, 0, 0, 52), BackgroundTransparency = 1 }, left)
make("UIGridLayout", { CellSize = UDim2.new(0.5, -3, 0, 24), CellPadding = UDim2.fromOffset(6, 4) }, filterRow)
local list = make("ScrollingFrame", {
	Position = UDim2.fromOffset(0, 92), Size = UDim2.new(1, 0, 1, -92), BackgroundColor3 = PAPER2, BorderSizePixel = 0,
	ScrollBarThickness = 6, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, left)
corner(list)
make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 3) }, list)
make("UIPadding", { PaddingTop = UDim.new(0, 4), PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 8) }, list)

-- right column: detail
local detail = make("ScrollingFrame", {
	Position = UDim2.fromOffset(332, 64), Size = UDim2.new(1, -348, 1, -80), BackgroundTransparency = 1, BorderSizePixel = 0,
	ScrollBarThickness = 6, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, panel)
make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6) }, detail)
make("UIPadding", { PaddingRight = UDim.new(0, 10) }, detail)

---------------------------------------------------------------- state
local filters = { text = "", category = nil, rarity = nil, availability = nil, owned = nil }
local selectedId = nil
local compare = {} -- uids ticked for comparison (max 2)
local FILTERS = {
	{ key = "category", label = "Category", values = (function()
		local t = {}
		for _, tag in Balance.Effects.Tags do
			table.insert(t, tag)
		end
		return t
	end)() },
	{ key = "rarity", label = "Rarity", values = (function()
		local t = {}
		for _, r in Balance.Rarities do
			table.insert(t, r)
		end
		return t
	end)() },
	{ key = "availability", label = "Availability", values = { "available", "rare", "none" } },
	{ key = "owned", label = "Owned", values = { true, false } },
}
local filterButtons = {}

local function entries()
	return Cat.entries(R, State.snapshot)
end

local function locText(loc): string
	if not loc then
		return "carried"
	elseif loc.kind == "pit" then
		return string.format("installed at %d,%d layer %d", loc.x, loc.z, loc.y)
	end
	return "stored in a container"
end

local function evaluation()
	local inst = {}
	for _, i in (State.snapshot and State.snapshot.instances) or {} do
		inst[i.uid] = { def = i.def, loc = i.loc, mods = i.mods }
	end
	return PitEffects.evaluate(inst, R)
end

-- what one instance currently does: production (own and final) or amplifier strength
local function instanceEffect(ev, uid): string
	local it = ev.items[uid]
	if not it then
		return "not installed: no effect right now"
	end
	local parts = {}
	for _, p in it.produces do
		table.insert(parts, string.format("produces %.1f pp (own %.1f before boosts)", p.final, p.own))
	end
	for _, a in it.outgoing do
		table.insert(parts, string.format("boosts %s +%.1f%% (%d target%s%s)", a.target, a.percent, a.hits, if a.hits == 1 then "" else "s",
			if a.active then "" else ", inactive"))
	end
	if #parts == 0 then
		return "installed: no effect of its own"
	end
	return table.concat(parts, "; ")
end

---------------------------------------------------------------- rendering
local function clear(frame)
	for _, c in frame:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
end

local function section(order, title)
	text(detail, { LayoutOrder = order, Font = Enum.Font.GothamBold, TextSize = 13, TextColor3 = ACCENT, Text = string.upper(title) })
end

local renderDetail

local function renderList()
	clear(list)
	local all = entries()
	local shown = Cat.filter(all, filters)
	if #shown == 0 then
		text(list, { LayoutOrder = 1, TextColor3 = DIM, Text = "Nothing matches these filters. Try clearing the search or a filter." })
	end
	for i, e in shown do
		local hinted = e.visibility == "hinted"
		local b = make("TextButton", {
			LayoutOrder = i, Size = UDim2.new(1, 0, 0, 38), BackgroundColor3 = if e.id == selectedId then Color3.fromRGB(255, 226, 200) else PAPER,
			Text = "", AutoButtonColor = true,
		}, list)
		corner(b, 5)
		text(b, { Position = UDim2.fromOffset(8, 3), Size = UDim2.new(1, -60, 0, 18), AutomaticSize = Enum.AutomaticSize.None,
			Font = Enum.Font.GothamBold, Text = Cat.displayName(e), TextColor3 = if hinted then DIM else INK })
		local sub = string.upper(e.def.rarity) .. "  \u{00B7}  " .. (if hinted then "undiscovered" else Cat.AVAILABILITY_TEXT[e.availability])
		text(b, { Position = UDim2.fromOffset(8, 20), Size = UDim2.new(1, -60, 0, 14), AutomaticSize = Enum.AutomaticSize.None, TextSize = 11,
			TextColor3 = RARITY_COLOR[e.def.rarity] or DIM, Text = sub })
		if e.owned.total > 0 then
			text(b, { Position = UDim2.new(1, -56, 0, 10), Size = UDim2.fromOffset(50, 18), AutomaticSize = Enum.AutomaticSize.None,
				TextXAlignment = Enum.TextXAlignment.Right, Font = Enum.Font.GothamBold, TextColor3 = GOOD, Text = "x" .. e.owned.total })
		end
		b.MouseButton1Click:Connect(function()
			selectedId = e.id
			compare = {}
			renderList()
			renderDetail()
		end)
	end
	for _, fb in filterButtons do
		local v = filters[fb.key]
		fb.button.Text = fb.label .. ": " .. (if v == nil then "any" elseif v == true then "yes" elseif v == false then "no" else tostring(v))
	end
end

renderDetail = function()
	clear(detail)
	local e
	for _, x in entries() do
		if x.id == selectedId and x.visibility ~= "hidden" then
			e = x
		end
	end
	if not e then
		text(detail, { LayoutOrder = 1, TextColor3 = DIM, TextSize = 15,
			Text = "Pick an entry on the left.\n\nItems you have found are written in full. Some rarer things are only a silhouette until you find one yourself." })
		return
	end
	local def = e.def
	if e.visibility == "hinted" then
		local sil = make("Frame", { LayoutOrder = 1, Size = UDim2.fromOffset(90, 90), BackgroundColor3 = Color3.fromRGB(60, 50, 70) }, detail)
		corner(sil, 45)
		text(sil, { Size = UDim2.fromScale(1, 1), AutomaticSize = Enum.AutomaticSize.None, Text = "?", TextSize = 48, Font = Enum.Font.Fantasy,
			TextColor3 = PAPER, TextXAlignment = Enum.TextXAlignment.Center, TextYAlignment = Enum.TextYAlignment.Center })
		text(detail, { LayoutOrder = 2, Font = Enum.Font.Fantasy, TextSize = 24, Text = "???" })
		text(detail, { LayoutOrder = 3, TextColor3 = RARITY_COLOR[def.rarity] or DIM, Font = Enum.Font.GothamBold, Text = string.upper(def.rarity) .. "  \u{00B7}  undiscovered" })
		text(detail, { LayoutOrder = 4, TextSize = 15, Text = (def.catalogue and def.catalogue.hint) or "You have not found one of these yet." })
		text(detail, { LayoutOrder = 5, TextColor3 = DIM, Text = "Find one yourself to fill in this page." })
		return
	end
	text(detail, { LayoutOrder = 1, Font = Enum.Font.Fantasy, TextSize = 26, Text = def.name })
	local f = def.footprint
	text(detail, { LayoutOrder = 2, Font = Enum.Font.GothamBold, TextColor3 = RARITY_COLOR[def.rarity] or DIM,
		Text = string.format("%s  \u{00B7}  %s  \u{00B7}  %dx%d cells, %d high", string.upper(def.rarity),
			if def.tags and #def.tags > 0 then table.concat(def.tags, ", ") else "no tags", f.x, f.z, f.h) })
	if def.description then
		text(detail, { LayoutOrder = 3, TextSize = 14, TextColor3 = DIM, Text = "\u{201C}" .. def.description .. "\u{201D}" })
	end
	section(10, "What it does")
	for i, line in Cat.effectLines(R, def) do
		text(detail, { LayoutOrder = 10 + i, Text = line })
	end
	section(20, "Modifiers")
	for i, line in Cat.modifierLines(R, def) do
		text(detail, { LayoutOrder = 20 + i, Text = line, TextSize = 13 })
	end
	section(30, "Where to get it")
	text(detail, { LayoutOrder = 31, Font = Enum.Font.GothamBold, Text = Cat.AVAILABILITY_TEXT[e.availability],
		TextColor3 = if e.availability == "available" then GOOD else DIM })
	for i, s in e.sources do
		text(detail, { LayoutOrder = 31 + i, Text = "\u{2022} " .. s.text, TextSize = 13 })
	end
	if def.catalogue and def.catalogue.possibility then
		section(50, "Possibilities")
		text(detail, { LayoutOrder = 51, TextSize = 13, Text = def.catalogue.possibility })
	end
	section(60, "Yours")
	local o = e.owned
	local status = if o.total == 0 then (if e.discovered then "Discovered, none owned right now." else "Not found yet.")
		elseif e.ownedBeforeCatalogue then "Owned now (found before the catalogue existed)."
		else "Discovered."
	text(detail, { LayoutOrder = 61, Text = string.format("%s  You own %d: %d carried, %d installed, %d stored.", status, o.total, o.carried, o.installed, o.stored) })
	if o.total > 0 then
		local ev = evaluation()
		local n = 0
		for _, inst in (State.snapshot and State.snapshot.instances) or {} do
			if inst.def == def.id then
				n += 1
				local row = make("Frame", { LayoutOrder = 70 + n, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = PAPER2 }, detail)
				corner(row, 5)
				make("UIPadding", { PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4), PaddingLeft = UDim.new(0, 30), PaddingRight = UDim.new(0, 6) }, row)
				local ticked = table.find(compare, inst.uid) ~= nil
				local tick = button(row, if ticked then "\u{2713}" else "", { Position = UDim2.fromOffset(-24, 2), Size = UDim2.fromOffset(18, 18) })
				text(row, { TextSize = 12, Text = string.format("%s  \u{00B7}  %s  \u{00B7}  #%s\n%s", table.concat(Cat.instanceModLines(R, def, inst.mods), ", "),
					locText(inst.loc), string.sub(inst.uid, -6), instanceEffect(ev, inst.uid)) })
				tick.MouseButton1Click:Connect(function()
					local at = table.find(compare, inst.uid)
					if at then
						table.remove(compare, at)
					else
						table.insert(compare, inst.uid)
						if #compare > 2 then
							table.remove(compare, 1)
						end
					end
					renderDetail()
				end)
			end
		end
		if n >= 2 then
			text(detail, { LayoutOrder = 69, TextSize = 12, TextColor3 = DIM, Text = "Tick two copies to compare them." })
		end
		if #compare == 2 then
			section(100, "Compare")
			local grid = make("Frame", { LayoutOrder = 101, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1 }, detail)
			make("UIGridLayout", { CellSize = UDim2.new(0.5, -4, 0, 96), CellPadding = UDim2.fromOffset(8, 0) }, grid)
			for _, uid in compare do
				for _, inst in State.snapshot.instances do
					if inst.uid == uid then
						local cell = make("Frame", { BackgroundColor3 = Color3.fromRGB(255, 236, 214) }, grid)
						corner(cell, 6)
						make("UIPadding", { PaddingTop = UDim.new(0, 6), PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }, cell)
						text(cell, { TextSize = 12, Text = string.format("#%s\n%s\n%s\n%s", string.sub(uid, -6),
							table.concat(Cat.instanceModLines(R, def, inst.mods), ", "), locText(inst.loc), instanceEffect(ev, uid)) })
					end
				end
			end
			text(detail, { LayoutOrder = 102, TextSize = 12, TextColor3 = DIM,
				Text = "Effects depend on where each copy sits: the same item can do more or less in another spot." })
		end
	end
end

for _, fdef in FILTERS do
	local b = button(filterRow, fdef.label .. ": any", { TextSize = 12 })
	table.insert(filterButtons, { key = fdef.key, label = fdef.label, button = b })
	b.MouseButton1Click:Connect(function()
		-- cycle: any -> each value -> any
		local cur = filters[fdef.key]
		local idx = 0
		for i, v in fdef.values do
			if v == cur then
				idx = i
			end
		end
		local nextIdx = idx + 1
		filters[fdef.key] = if nextIdx > #fdef.values then nil else fdef.values[nextIdx]
		renderList()
	end)
end

search:GetPropertyChangedSignal("Text"):Connect(function()
	filters.text = search.Text
	renderList()
end)
-- while typing, the ball's input pauses (the controller's existing input-lock flag), then it is restored
local lockedByUs = false
search.Focused:Connect(function()
	if not Controller.state.testLock then
		Controller.state.testLock = true
		lockedByUs = true
	end
end)
search.FocusLost:Connect(function()
	if lockedByUs then
		Controller.state.testLock = false
		lockedByUs = false
	end
end)

local function setOpen(open: boolean)
	panel.Visible = open
	if open then
		renderList()
		renderDetail()
	elseif search:IsFocused() then
		search:ReleaseFocus()
	end
end

toggle.MouseButton1Click:Connect(function()
	setOpen(not panel.Visible)
end)
closeBtn.MouseButton1Click:Connect(function()
	setOpen(false)
end)
UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.KeyCode == Enum.KeyCode.K then
		setOpen(not panel.Visible)
	end
end)
State.Changed:Connect(function()
	if panel.Visible then
		renderList()
		renderDetail()
	end
end)

-- test hook (Studio playtests only): read what the catalogue shows without clicking
if RunService:IsStudio() then
	local hook = Instance.new("BindableFunction")
	hook.Name = "CatalogueClientTest"
	hook.OnInvoke = function(cmd, a)
		if cmd == "open" then
			setOpen(true)
			return true
		elseif cmd == "close" then
			setOpen(false)
			return true
		elseif cmd == "select" then
			selectedId = a
			renderList()
			renderDetail()
			return true
		elseif cmd == "filter" then
			for k, v in a or {} do
				filters[k] = v
			end
			renderList()
			return true
		elseif cmd == "list" then
			local out = {}
			for _, e in Cat.filter(entries(), filters) do
				table.insert(out, Cat.displayName(e) .. "|" .. e.visibility .. "|" .. e.availability .. "|x" .. e.owned.total)
			end
			return out
		elseif cmd == "detail" then
			local lines = {}
			for _, c in detail:GetDescendants() do
				if c:IsA("TextLabel") and c.Text ~= "" then
					table.insert(lines, c.Text)
				end
			end
			return lines
		end
		return nil
	end
	hook.Parent = script
end
