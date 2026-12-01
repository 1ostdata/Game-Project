-- Economy developer panel (Milestone 1). Shown only in Studio playtests and to admins; the server re-checks
-- every request. Toggle with ] or the ECON button. While open it frees the mouse.
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Economy = ReplicatedStorage:WaitForChild("Economy")
local R = require(Economy:WaitForChild("Registries"))
local Balance = require(Economy:WaitForChild("Balance"))
local State = require(script.Parent:WaitForChild("EconomyState"))

local player = Players.LocalPlayer
local FONT = Enum.Font.Gotham
local BOLD = Enum.Font.GothamBold
local INK = Color3.fromRGB(236, 230, 250)
local DIM = Color3.fromRGB(160, 152, 182)

local function make(class: string, props, parent: Instance?)
	local o = Instance.new(class)
	for k, v in props do
		o[k] = v
	end
	o.Parent = parent
	return o
end

local function corner(parent, r)
	make("UICorner", { CornerRadius = UDim.new(0, r or 6) }, parent)
end

local gui = make("ScreenGui", { Name = "EconomyDevPanel", ResetOnSpawn = false, DisplayOrder = 50, Enabled = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling }, player:WaitForChild("PlayerGui"))

local toggle = make("TextButton", {
	Name = "Toggle", Size = UDim2.fromOffset(84, 26), Position = UDim2.new(1, -94, 0, 8), AutoButtonColor = true,
	BackgroundColor3 = Color3.fromRGB(46, 38, 70), TextColor3 = INK, Font = BOLD, TextSize = 13, Text = "ECON  ]",
}, gui)
corner(toggle)

local panel = make("Frame", {
	Name = "Panel", Size = UDim2.fromOffset(450, 654), Position = UDim2.new(1, -460, 0, 42), Visible = false,
	BackgroundColor3 = Color3.fromRGB(24, 21, 34), BackgroundTransparency = 0.04,
}, gui)
corner(panel, 10)
make("UIPadding", { PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12), PaddingTop = UDim.new(0, 10), PaddingBottom = UDim.new(0, 10) }, panel)
make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8) }, panel)
-- a visible Modal button frees a locked mouse while the panel is open
make("TextButton", { Name = "MouseFree", Modal = true, BackgroundTransparency = 1, Text = "", Size = UDim2.fromOffset(0, 0), LayoutOrder = 0 }, panel)

local title = make("TextLabel", {
	Size = UDim2.new(1, 0, 0, 20), BackgroundTransparency = 1, Font = BOLD, TextSize = 16, TextColor3 = INK,
	TextXAlignment = Enum.TextXAlignment.Left, Text = "Economy dev panel", LayoutOrder = 1,
}, panel)
local summary = make("TextLabel", {
	Size = UDim2.new(1, 0, 0, 64), BackgroundTransparency = 1, Font = FONT, TextSize = 13, TextColor3 = DIM,
	TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true, Text = "Waiting for profile...", LayoutOrder = 2,
}, panel)

local buttons = make("Frame", { Size = UDim2.new(1, 0, 0, 215), BackgroundTransparency = 1, LayoutOrder = 3 }, panel)
make("UIGridLayout", { CellSize = UDim2.new(0.5, -4, 0, 30), CellPadding = UDim2.fromOffset(8, 7), SortOrder = Enum.SortOrder.LayoutOrder }, buttons)

local output = make("TextLabel", {
	Size = UDim2.new(1, 0, 0, 54), BackgroundColor3 = Color3.fromRGB(16, 14, 24), Font = Enum.Font.Code, TextSize = 12, TextColor3 = INK,
	TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true, Text = "", LayoutOrder = 4,
}, panel)
corner(output, 4)
make("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingTop = UDim.new(0, 4), PaddingRight = UDim.new(0, 6) }, output)

local list = make("ScrollingFrame", {
	Size = UDim2.new(1, 0, 1, -397), BackgroundColor3 = Color3.fromRGB(16, 14, 24), BorderSizePixel = 0, ScrollBarThickness = 6,
	AutomaticCanvasSize = Enum.AutomaticSize.Y, CanvasSize = UDim2.new(), LayoutOrder = 5,
}, panel)
corner(list, 4)
make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2) }, list)
make("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 10), PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4) }, list)

---------------------------------------------------------------- helpers
local function say(text: string, bad: boolean?)
	output.Text = text
	output.TextColor3 = if bad then Color3.fromRGB(255, 140, 140) else INK
end

local function itemName(id: string): string
	local def = R.Items:get(id)
	return if def then def.name else id .. " (unknown)"
end

local function modText(mods): string
	local parts = {}
	for _, m in mods or {} do
		local def = R.Modifiers:get(m.id)
		if def then
			table.insert(parts, def.name .. (if def.unit == "percent" then string.format(" +%g%%", m.value) else string.format(" +%g", m.value)))
		else
			table.insert(parts, tostring(m.id))
		end
	end
	return if #parts > 0 then table.concat(parts, "  ·  ") else "no modifiers"
end

local function firstCurrency()
	return R.Currencies:list()[1]
end

local busy = false
local function run(cmd: string, args, describe: string)
	if busy then
		return
	end
	busy = true
	say(describe .. "...")
	local ok, res = pcall(State.dev, cmd, args)
	busy = false
	if not ok then
		say(describe .. ": request failed (" .. tostring(res) .. ")", true)
		return
	end
	if cmd == "runTests" and res.report then
		local rep = res.report
		local lines = { string.format("Tests: %d passed, %d failed (%d ms)", rep.passed, rep.failed, rep.ms) }
		for _, r in rep.results do
			if not r.ok then
				table.insert(lines, "FAIL " .. r.name .. ": " .. tostring(r.err))
			end
		end
		say(table.concat(lines, "\n"), rep.failed > 0)
		print("[Economy tests]\n" .. table.concat(lines, "\n"))
		return
	end
	if res.ok and res.text then
		say(res.text)
		print("[Economy] " .. describe .. "\n" .. res.text)
	elseif res.ok then
		say(describe .. ": done" .. (if res.txId then " (tx " .. res.txId:sub(1, 8) .. ")" else ""))
	else
		say(describe .. ": refused - " .. tostring(res.err), true)
	end
end

local wipeArmedUntil = 0
local ACTIONS = {
	{ label = function() local c = firstCurrency(); return "+100 " .. (c and c.name or "?") end,
		go = function() local c = firstCurrency(); run("grantCurrency", { id = c and c.id, n = 100 }, "Grant 100") end },
	{ label = function() local c = firstCurrency(); return "-250 " .. (c and c.name or "?") end,
		go = function() local c = firstCurrency(); run("grantCurrency", { id = c and c.id, n = -250 }, "Take 250") end },
	{ label = function() return "+ random resources" end, go = function() run("grantRandomStack", {}, "Grant resources") end },
	{ label = function() return "+ random Pit item" end, go = function() run("grantRandomItem", {}, "Grant Pit item") end },
	{ label = function() return "Save now" end, go = function() run("save", {}, "Save") end },
	{ label = function() return "Run tests" end, go = function() run("runTests", {}, "Running tests") end },
	{ label = function() return "Reset spot timers" end, go = function() run("resetGatherTimers", {}, "Reset gathering timers") end },
	{ label = function() return "Grant Pit kit" end, go = function() run("grantPitKit", {}, "Grant one of every Pit item") end },
	{ label = function() return "Reset my Pit" end, go = function() run("pitReset", {}, "Return every Pit item to the inventory") end },
	{ label = function() return "Inspect Pit" end, go = function() run("pitInspect", {}, "Inspect Pit") end },
	{ label = function() return "Compare Pit layouts" end, go = function() run("pitCompare", {}, "Compare Pit layouts") end },
	{ label = function() return "Wipe my profile" end, go = function()
		if os.clock() < wipeArmedUntil then
			wipeArmedUntil = 0
			run("wipe", {}, "Wipe")
		else
			wipeArmedUntil = os.clock() + 3
			say("Click Wipe again within 3 seconds to reset this profile.", true)
		end
	end },
}
for i, a in ACTIONS do
	local b = make("TextButton", {
		LayoutOrder = i, BackgroundColor3 = Color3.fromRGB(58, 48, 88), TextColor3 = INK, Font = FONT, TextSize = 13, Text = a.label(),
	}, buttons)
	corner(b, 5)
	b.Activated:Connect(a.go)
	a.button = b
end

---------------------------------------------------------------- render
local function row(order: number, text: string, color: Color3?, height: number?)
	return make("TextLabel", {
		LayoutOrder = order, Size = UDim2.new(1, 0, 0, height or 18), BackgroundTransparency = 1, Font = FONT, TextSize = 13,
		TextColor3 = color or INK, TextXAlignment = Enum.TextXAlignment.Left, TextWrapped = true, Text = text,
	}, list)
end

local function render(snap)
	if not snap then
		return
	end
	gui.Enabled = snap.authorized == true
	for _, a in ACTIONS do
		a.button.Text = a.label()
	end
	local cur = {}
	for _, c in R.Currencies:list() do
		table.insert(cur, string.format("%s %d", c.name, snap.currencies[c.id] or 0))
	end
	local nInst = #snap.instances
	summary.Text = string.format(
		"%s\n%d unique items  ·  %d quarantined  ·  %d transactions  ·  schema v%s\nstore: %s%s",
		table.concat(cur, "   "), nInst, snap.quarantined or 0, snap.txCount or 0, tostring(snap.schemaVersion),
		snap.storeKind == "memory" and "in-memory (lost when the playtest ends)" or "DataStore",
		if snap.unsaved then "  ·  unsaved changes" else "  ·  saved"
	)
	local g = snap.gathering
	if g then
		summary.Text ..= string.format("\ngathering this session: %d spots taken (%d in world)  ·  %.1f %s/min  ·  %.1f resources/min  ·  %d items  ·  +%d from Pit",
			g.gathers, g.spots, g.currencyPerMin, (firstCurrency() and firstCurrency().name or "currency"), g.resourcesPerMin, g.items, g.pitBonus or 0)
	end
	for _, c in list:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	local order = 0
	local function nextOrder()
		order += 1
		return order
	end
	row(nextOrder(), "RESOURCES", DIM)
	local anyStack = false
	for _, def in R.Items:list() do
		local n = snap.stacks[def.id]
		if n then
			anyStack = true
			row(nextOrder(), string.format("%s  x%d", def.name, n), Balance.RarityColors[def.rarity])
		end
	end
	if not anyStack then
		row(nextOrder(), "none", DIM)
	end
	row(nextOrder(), "UNIQUE ITEMS", DIM)
	if nInst == 0 then
		row(nextOrder(), "none", DIM)
	end
	for _, inst in snap.instances do
		local def = R.Items:get(inst.def)
		local holder = make("Frame", { LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 36), BackgroundTransparency = 1 }, list)
		make("TextLabel", {
			Size = UDim2.new(1, -30, 0, 18), BackgroundTransparency = 1, Font = BOLD, TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = def and Balance.RarityColors[def.rarity] or INK,
			Text = itemName(inst.def) .. (if def and def.footprint then string.format("  [%dx%dx%d]", def.footprint.x, def.footprint.z, def.footprint.h) else "") .. (if def and not def.tradable then "  bound" else ""),
		}, holder)
		make("TextLabel", {
			Position = UDim2.fromOffset(0, 17), Size = UDim2.new(1, -30, 0, 16), BackgroundTransparency = 1, Font = FONT, TextSize = 12,
			TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = DIM, Text = modText(inst.mods) .. "   id " .. inst.uid:sub(1, 8),
		}, holder)
		local del = make("TextButton", {
			Position = UDim2.new(1, -24, 0, 6), Size = UDim2.fromOffset(24, 24), BackgroundColor3 = Color3.fromRGB(90, 40, 52),
			TextColor3 = INK, Font = BOLD, TextSize = 13, Text = "X",
		}, holder)
		corner(del, 4)
		del.Activated:Connect(function()
			run("removeItem", { uid = inst.uid }, "Remove " .. itemName(inst.def))
		end)
	end
	row(nextOrder(), "RECENT TRANSACTIONS", DIM)
	for i = #snap.ledger, 1, -1 do
		local e = snap.ledger[i]
		row(nextOrder(), e.reason .. ":  " .. table.concat(e.ops, ",  "), DIM, 30)
	end
end

---------------------------------------------------------------- open / close
local function setOpen(open: boolean)
	panel.Visible = open
end

toggle.Activated:Connect(function()
	setOpen(not panel.Visible)
end)

UserInputService.InputBegan:Connect(function(input, processed)
	if processed or not gui.Enabled then
		return
	end
	if input.KeyCode == Enum.KeyCode.RightBracket then
		setOpen(not panel.Visible)
	end
end)

State.Changed:Connect(render)
render(State.snapshot)
