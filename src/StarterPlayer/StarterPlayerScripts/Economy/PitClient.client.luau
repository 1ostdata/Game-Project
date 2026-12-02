-- PitClient: The Pit build mode (Milestone 3). Presentation and input only; every change is a request that the
-- server validates (PitService), and the preview uses the same rules (PitGrid).
-- Roll into your Pit bay in the Pit Hall and press B. In build mode:
--   WASD pan, mouse wheel zoom, click a carried item then click the grid to place, R rotate, Q/E layer down/up
--   (layers above the current one fade), click an installed item to inspect it, M move it, X remove it to your
--   inventory, Store/Retrieve on containers, right-click or Backspace to cancel, B to leave. (Esc is not used:
--   Roblox opens its own menu on Esc.)
-- While building, the ball's input is paused with the controller's existing input-lock flag (the same flag the
-- camera rig already honours with a free mouse); the camera is drawn after the game camera (Camera+2). Both are
-- restored on exit. No ModeHub script is modified.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Economy = ReplicatedStorage:WaitForChild("Economy")
local R = require(Economy:WaitForChild("Registries"))
local Balance = require(Economy:WaitForChild("Balance"))
local PitGrid = require(Economy:WaitForChild("PitGrid"))
local PitEffects = require(Economy:WaitForChild("PitEffects"))
local PitView = require(Economy:WaitForChild("PitView")) -- list filter, selection, influence links (Milestone 5 slice 2)
local State = require(script.Parent:WaitForChild("EconomyState"))
local remote = Economy:WaitForChild("Remotes"):WaitForChild("PitCommand")
local player = Players.LocalPlayer
local Controller = require(player:WaitForChild("PlayerScripts"):WaitForChild("ModeHub"):WaitForChild("Controller"))

local cfg = Balance.Pit
local INK = Color3.fromRGB(240, 234, 252)
local DIM = Color3.fromRGB(170, 162, 190)
local OK_COLOR = Color3.fromRGB(110, 230, 140)
local BAD_COLOR = Color3.fromRGB(255, 110, 110)

local build = nil -- the active build session, or nil
local knownRev = nil -- newest layout revision we know (a command reply can beat the snapshot)

---------------------------------------------------------------- data helpers
local function snapshot()
	return State.snapshot
end

local function currentRev(): number?
	local s = snapshot()
	local r = s and s.pit and s.pit.rev
	if knownRev and (not r or knownRev > r) then
		return knownRev
	end
	return r
end

-- { [uid] = { def = itemId, loc = ..., mods = ... } } from the latest snapshot
local function instances()
	local out = {}
	local s = snapshot()
	for _, i in if s then s.instances else {} do
		out[i.uid] = { def = i.def, loc = i.loc, mods = i.mods }
	end
	return out
end

local function myBay()
	local s = snapshot()
	local n = s and s.pit and s.pit.bay
	local hall = n and workspace:FindFirstChild("World") and workspace.World:FindFirstChild("PitHall")
	if not hall then
		return nil
	end
	for _, m in hall:GetDescendants() do
		if m:GetAttribute("PitBay") == n then
			return { n = n, model = m, origin = m:GetAttribute("OriginCFrame") }
		end
	end
	return nil
end

local function inBay(bay): boolean
	local root = Controller.state.root
	if not bay or not root or not root.Parent or typeof(bay.origin) ~= "CFrame" then
		return false
	end
	local p = bay.origin:PointToObjectSpace(root.Position)
	local m = cfg.AccessMargin - 1 -- a little stricter than the server, so a request is never refused for it
	return p.X >= -m and p.Z >= -m and p.X <= cfg.Size.x * cfg.CellStuds + m and p.Z <= cfg.Size.z * cfg.CellStuds + m
		and p.Y >= -9 and p.Y <= cfg.Size.layers * cfg.LayerStuds + 29
end

local function modText(mods): string
	local parts = {}
	for _, m in mods or {} do
		local def = R.Modifiers:get(m.id)
		if def then
			table.insert(parts, def.name .. (if def.unit == "percent" then string.format(" +%g%%", m.value) else string.format(" +%g", m.value)))
		end
	end
	return if #parts > 0 then table.concat(parts, ", ") else "no modifiers"
end

---------------------------------------------------------------- UI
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

local gui = make("ScreenGui", { Name = "PitBuild", ResetOnSpawn = false, DisplayOrder = 45, ZIndexBehavior = Enum.ZIndexBehavior.Sibling }, player:WaitForChild("PlayerGui"))
local hint = make("TextLabel", {
	AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 70), Size = UDim2.fromOffset(330, 32), Visible = false,
	BackgroundColor3 = Color3.fromRGB(40, 32, 62), BackgroundTransparency = 0.1, TextColor3 = INK, Font = Enum.Font.GothamBold, TextSize = 15,
	Text = "Your Pit  -  press B to build",
}, gui)
corner(hint, 8)

local topBar = make("TextLabel", {
	AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 12), Size = UDim2.fromOffset(720, 30), Visible = false,
	BackgroundColor3 = Color3.fromRGB(28, 24, 42), BackgroundTransparency = 0.05, TextColor3 = INK, Font = Enum.Font.GothamBold, TextSize = 14, Text = "",
}, gui)
corner(topBar, 8)
local status = make("TextLabel", {
	AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -150), Size = UDim2.fromOffset(640, 28), Visible = false,
	BackgroundColor3 = Color3.fromRGB(28, 24, 42), BackgroundTransparency = 0.1, TextColor3 = INK, Font = Enum.Font.Gotham, TextSize = 14, Text = "",
	TextWrapped = true, AutomaticSize = Enum.AutomaticSize.Y, -- previews can list gained / lost links
}, gui)
corner(status, 8)
make("UIPadding", { PaddingTop = UDim.new(0, 5), PaddingBottom = UDim.new(0, 5), PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }, status)

local HELP_TEXT = table.concat({
	"BUILD MODE CONTROLS",
	"",
	"Pick a carried item: click it in the list, or Up/Down then Enter",
	"Place: click a cell   -   R rotate   -   Q / E layer down / up",
	"Select: click an installed item   -   M move   -   X remove to inventory",
	"Cancel: right-click or Backspace   -   WASD pan   -   mouse wheel zoom",
	"P effects summary   -   H this help   -   B leave build mode",
	"List: type to search, T or the tabs switch Carried / Installed / Stored",
	"V influence lines: gold = what it boosts, blue = what boosts it, red = inactive",
	"",
	"Under the preview: the exact cells the item fills. On the layer below:",
	"support squares (green = supported, red = missing).",
}, "\n")
local help = make("TextLabel", {
	AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.45), Size = UDim2.fromOffset(560, 290), Visible = false,
	BackgroundColor3 = Color3.fromRGB(24, 21, 34), BackgroundTransparency = 0.04, TextColor3 = INK, Font = Enum.Font.Gotham, TextSize = 15,
	TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true, Text = HELP_TEXT, ZIndex = 6,
}, gui)
corner(help, 10)
make("UIPadding", { PaddingLeft = UDim.new(0, 16), PaddingTop = UDim.new(0, 14), PaddingRight = UDim.new(0, 16) }, help)
local tip = make("TextLabel", {
	Size = UDim2.fromOffset(320, 0), AutomaticSize = Enum.AutomaticSize.Y, Visible = false, BackgroundColor3 = Color3.fromRGB(20, 17, 30),
	BackgroundTransparency = 0.05, TextColor3 = INK, Font = Enum.Font.Gotham, TextSize = 13, TextWrapped = true,
	TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = "", ZIndex = 5,
}, gui)
corner(tip, 6)
make("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingTop = UDim.new(0, 6), PaddingRight = UDim.new(0, 8), PaddingBottom = UDim.new(0, 6) }, tip)

local function panel(name: string, pos: UDim2, size: UDim2, title: string)
	local f = make("Frame", { Name = name, Position = pos, Size = size, Visible = false, BackgroundColor3 = Color3.fromRGB(24, 21, 34), BackgroundTransparency = 0.05 }, gui)
	corner(f, 10)
	make("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10), PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8) }, f)
	make("TextLabel", { Size = UDim2.new(1, 0, 0, 20), BackgroundTransparency = 1, Font = Enum.Font.GothamBold, TextSize = 15, TextColor3 = INK, TextXAlignment = Enum.TextXAlignment.Left, Text = title }, f)
	local list = make("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 26), Size = UDim2.new(1, 0, 1, -26), BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 5,
		AutomaticCanvasSize = Enum.AutomaticSize.Y, CanvasSize = UDim2.new(),
	}, f)
	make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4) }, list)
	return f, list
end
-- below the ModeHub telemetry box (top-left, ~310 px tall)
local invPanel, invList = panel("Inventory", UDim2.fromOffset(12, 325), UDim2.fromOffset(260, 290), "Carried Pit items")
local inspPanel, inspList = panel("Inspector", UDim2.fromOffset(12, 625), UDim2.fromOffset(260, 280), "Inspector")
local sumPanel, sumList = panel("Summary", UDim2.new(1, -302, 0, 325), UDim2.fromOffset(290, 400), "Pit effects  (P)")

-- list header (Milestone 5 slice 2): search box and Carried / Installed / Stored tabs above the item list
invPanel:FindFirstChildWhichIsA("TextLabel").Text = "Pit items"
invList.Position = UDim2.fromOffset(0, 84)
invList.Size = UDim2.new(1, 0, 1, -84)
local invSearch = make("TextBox", {
	Name = "Search", Position = UDim2.fromOffset(0, 24), Size = UDim2.new(1, 0, 0, 24), BackgroundColor3 = Color3.fromRGB(44, 38, 62),
	TextColor3 = INK, PlaceholderText = "Search items or modifiers...", PlaceholderColor3 = DIM, Font = Enum.Font.Gotham, TextSize = 13,
	Text = "", ClearTextOnFocus = false, TextXAlignment = Enum.TextXAlignment.Left,
}, invPanel)
corner(invSearch, 5)
make("UIPadding", { PaddingLeft = UDim.new(0, 6) }, invSearch)
local TAB_LABEL = { carried = "Carried", installed = "Installed", stored = "Stored" }
local tabButtons = {}
for i, t in PitView.TABS do
	local tb = make("TextButton", {
		Name = "Tab_" .. t, Position = UDim2.new((i - 1) / 3, 1, 0, 52), Size = UDim2.new(1 / 3, -2, 0, 26),
		BackgroundColor3 = Color3.fromRGB(52, 44, 76), TextColor3 = INK, Font = Enum.Font.GothamBold, TextSize = 12, Text = TAB_LABEL[t],
	}, invPanel)
	corner(tb, 5)
	tabButtons[t] = tb
end

local function clear(list)
	for _, c in list:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
end

local function textRow(list, order: number, text: string, color: Color3?)
	return make("TextLabel", {
		LayoutOrder = order, Size = UDim2.new(1, -6, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
		Font = Enum.Font.Gotham, TextSize = 13, TextColor3 = color or INK, TextXAlignment = Enum.TextXAlignment.Left, TextWrapped = true, Text = text,
	}, list)
end

local function button(list, order: number, text: string, onClick, color: Color3?)
	local b = make("TextButton", {
		LayoutOrder = order, Size = UDim2.new(1, -6, 0, 28), BackgroundColor3 = color or Color3.fromRGB(62, 50, 94), TextColor3 = INK,
		Font = Enum.Font.Gotham, TextSize = 13, Text = text, TextWrapped = true,
	}, list)
	corner(b, 5)
	b.Activated:Connect(onClick)
	return b
end

local function say(text: string, bad: boolean?)
	status.Text = text
	status.TextColor3 = if bad then BAD_COLOR else INK
end

local function pointerOverUi(pos: Vector2): boolean
	for _, o in player.PlayerGui:GetGuiObjectsAtPosition(pos.X, pos.Y) do
		if o.Visible and (o:IsDescendantOf(gui) or o:FindFirstAncestor("EconomyDevPanel")) and o.BackgroundTransparency < 1 then
			return true
		end
	end
	return false
end

---------------------------------------------------------------- server requests
local function request(cmd: string, args, describe: string): boolean
	args.rev = currentRev()
	local ok, res = pcall(function()
		return remote:InvokeServer(cmd, args)
	end)
	if not ok then
		say(describe .. " failed: " .. tostring(res), true)
		return false
	end
	if res.rev then
		knownRev = res.rev
	end
	if res.ok then
		say(describe .. " - done")
		return true
	end
	local why = tostring(res.err)
	if why == "stale" then
		why = "your Pit changed meanwhile; try again"
	elseif why == "notInYourPit" then
		why = "you need to be inside your Pit bay"
	elseif why == "rateLimited" then
		why = "too many requests; slow down a moment"
	elseif why == "containerNotEmpty" then
		why = "empty the container first (stored items are never deleted)"
	elseif why == "ballInTheWay" then
		why = "a ball is in the way; move it clear of those cells"
	end
	if res.err == "stale" then
		why ..= " (refreshed to revision " .. tostring(res.rev) .. ")"
	end
	say(describe .. " refused: " .. why, true)
	return false
end

---------------------------------------------------------------- effects (same deterministic evaluator as the server)
local evalSnap, evalResult = nil, nil
local function currentEffects()
	local s = snapshot()
	if evalSnap ~= s or not evalResult then
		evalSnap = s
		evalResult = PitEffects.evaluate(instances(), R, cfg)
	end
	return evalResult
end

local function itemName(uid: string): string
	local i = instances()[uid]
	local d = i and R.Items:get(i.def)
	return if d then d.name else "?"
end

local function effectLines(uid: string, ev): { string }
	local e = ev.items[uid]
	local lines = {}
	if not e then
		return { "No effects while not installed" }
	end
	for _, p in e.produces do
		table.insert(lines, string.format("Produces %s +%.1f pp  (own %.1f, local %+.0f%%, global %+.0f%%)",
			PitEffects.statName(p.stat, R), p.final, p.own, p.localApplied, p.globalApplied))
	end
	for _, a in e.outgoing do
		table.insert(lines, string.format("Boosts %s%s +%.0f%%: %d target%s%s", a.target, if a.tags then " " .. table.concat(a.tags, "/") else "",
			a.percent, a.hits, if a.hits == 1 then "" else "s", if a.active then "" else "  [inactive: " .. tostring(a.condition) .. "]"))
	end
	for _, h in e.incoming do
		table.insert(lines, string.format("Boosted by %s (%s %+.0f%%%s)", itemName(h.source), h.stage, h.magnitude, if h.active then "" else ", inactive"))
	end
	for _, n in e.notes do
		table.insert(lines, n)
	end
	if #lines == 0 then
		table.insert(lines, "No effects")
	end
	return lines
end

-- Influence links of one item as text (from the authoritative breakdown, PitView.links).
local function linkText(h, dir: string): string
	local other = if dir == "out" then h.target else h.source
	return string.format("%s %s %+.1f%% (%s%s)", if dir == "out" then "\u{2192}" else "\u{2190}", itemName(other), h.magnitude, h.stage,
		if h.active then "" else ", inactive")
end

local function influenceLines(uid: string, ev): { string }
	local l = PitView.links(ev, uid)
	local lines = {}
	for _, h in l.outgoing do
		table.insert(lines, "Boosts " .. linkText(h, "out"))
	end
	for _, h in l.incoming do
		table.insert(lines, "Boosted by " .. linkText(h, "in"))
	end
	for _, a in l.idle do
		table.insert(lines, string.format("Reaches nothing yet (%s +%.0f%%)%s", a.target, a.percent, if a.active then "" else ": " .. tostring(a.condition)))
	end
	return lines
end

local function deltaText(before, after): string
	local d = PitEffects.diff(before, after)
	local parts = {}
	for _, stat in PitEffects.sortedKeys(d) do
		table.insert(parts, string.format("%s %+.1f pp", PitEffects.statName(stat, R), d[stat]))
	end
	return if #parts > 0 then table.concat(parts, ", ") else "no change in effects"
end

---------------------------------------------------------------- 3D helpers (client-only parts)
local function ghostPart()
	return make("Part", {
		Name = "PitGhost", Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false,
		Material = Enum.Material.Neon, Transparency = 0.55, Size = Vector3.one,
	}, workspace.CurrentCamera)
end

local function drawGrid(b)
	if b.grid then
		b.grid:Destroy()
	end
	local f = Instance.new("Folder")
	f.Name = "PitGrid"
	local c, sx, sz = cfg.CellStuds, cfg.Size.x, cfg.Size.z
	local y = b.layer * cfg.LayerStuds + 0.06
	local function line(size: Vector3, offset: Vector3)
		make("Part", {
			Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false, Material = Enum.Material.Neon,
			Color = Color3.fromRGB(255, 220, 120), Transparency = 0.25, Size = size, CFrame = b.origin * CFrame.new(offset),
		}, f)
	end
	for i = 0, sx do
		line(Vector3.new(0.15, 0.08, sz * c), Vector3.new(i * c, y, sz * c / 2))
	end
	for j = 0, sz do
		line(Vector3.new(sx * c, 0.08, 0.15), Vector3.new(sx * c / 2, y, j * c))
	end
	f.Parent = workspace.CurrentCamera
	b.grid = f
end

-- Influence lines (Milestone 5 slice 2): gold = this item boosts that one, blue = that one boosts this item,
-- red = inactive; faint squares = the cells its local effects reach. Drawn from PitView.links (the authoritative
-- breakdown) for the selected item, or for the item being placed/moved at the previewed spot.
local OUT_COLOR = Color3.fromRGB(255, 200, 90)
local IN_COLOR = Color3.fromRGB(110, 200, 255)
local OFF_COLOR = Color3.fromRGB(255, 90, 90)
local function drawLinks(b, uid: string?, inst, ev)
	if b.links then
		b.links:ClearAllChildren()
	end
	if not uid or b.showLinks == false or not ev or not ev.ok then
		return
	end
	-- line ends sit just above each item's top, so the lines read clearly from the build camera
	local function center(u)
		local i = inst[u]
		local def = i and R.Items:get(i.def)
		if not def or not PitGrid.isPit(i.loc) then
			return nil
		end
		local top = PitGrid.worldSize(def, cfg).Y / 2 + 1.5
		return PitGrid.worldCFrame(b.origin, def, i.loc, cfg).Position + Vector3.new(0, top, 0), i.loc.y > b.layer
	end
	local function line(a: Vector3, z: Vector3, color: Color3, faint: boolean)
		local d = (z - a).Magnitude
		if d < 0.1 then
			return
		end
		make("Part", {
			Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false, Material = Enum.Material.Neon,
			Color = color, Transparency = if faint then 0.7 else 0.15, Size = Vector3.new(0.45, 0.45, d),
			CFrame = CFrame.lookAt((a + z) / 2, z),
		}, b.links)
		make("Part", { -- arrowhead near the receiving end
			Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false, Material = Enum.Material.Neon,
			Shape = Enum.PartType.Ball, Color = color, Transparency = if faint then 0.7 else 0.1, Size = Vector3.one * 1.3,
			Position = z + (a - z).Unit * 1.6,
		}, b.links)
	end
	local l = PitView.links(ev, uid)
	for _, h in l.outgoing do
		local a, upA = center(h.source)
		local z, upZ = center(h.target)
		if a and z then
			line(a, z, if h.active then OUT_COLOR else OFF_COLOR, upA or upZ or not h.active)
		end
	end
	for _, h in l.incoming do
		local a, upA = center(h.source)
		local z, upZ = center(h.target)
		if a and z then
			line(a, z, if h.active then IN_COLOR else OFF_COLOR, upA or upZ or not h.active)
		end
	end
	-- regions the item's local effects cover
	local i = inst[uid]
	local def = i and R.Items:get(i.def)
	if def and PitGrid.isPit(i.loc) then
		for _, e in def.effects or {} do
			if e.kind == "amplify" then
				for _, c in PitView.regionCells(def, i.loc, e, cfg) or {} do
					make("Part", {
						Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false, Material = Enum.Material.Neon,
						Color = OUT_COLOR, Transparency = if c.y > b.layer then 0.9 else 0.72,
						Size = Vector3.new(cfg.CellStuds - 2, 0.1, cfg.CellStuds - 2),
						CFrame = b.origin * CFrame.new((c.x + 0.5) * cfg.CellStuds, c.y * cfg.LayerStuds + 0.2, (c.z + 0.5) * cfg.CellStuds),
					}, b.links)
				end
			end
		end
	end
end

local function installedParts(b)
	local folder = b.model:FindFirstChild("Installed")
	return if folder then folder:GetChildren() else {}
end

---------------------------------------------------------------- panels
local refreshPanels

local function startPlacing(uid: string, mode: string, rot: number?, layer: number?)
	build.mode = mode
	build.uid = uid
	build.rot = rot or 0
	if layer and layer ~= build.layer then
		build.layer = layer
		drawGrid(build)
	end
	local inst = instances()[uid]
	local def = inst and R.Items:get(inst.def)
	say((if mode == "move" then "Moving " else "Placing ") .. (def and def.name or "item") .. "  -  click a cell, R rotate, Q/E layer, right-click or Backspace to cancel")
end

local function cancelPlacing()
	build.mode = "idle"
	build.uid = nil
	build.ghost.Transparency = 1
end

-- What a list row does, by tab: carried = place it (or store it while choosing what to store), installed = select
-- it, stored = take it back out to carried.
local function activateRow(c)
	local b = build
	if not b then
		return
	end
	b.listUid = c.uid
	local tab = b.tab or "carried"
	if tab == "carried" then
		if b.mode == "storePick" and b.selected then
			request("store", { uid = c.uid, container = b.selected }, "Store " .. c.def.name)
			b.mode = "idle"
		else
			startPlacing(c.uid, "place", b.rot, nil)
		end
	elseif tab == "installed" then
		cancelPlacing()
		b.selected = c.uid
		refreshPanels()
	else
		request("retrieve", { uid = c.uid }, "Retrieve " .. c.def.name)
	end
end

local EMPTY_TEXT = {
	carried = "Nothing carried. Pit items come from the Dormouse's commission, the March Hare's Tea Cart and the Tea Garden's harder spots.",
	installed = "Nothing installed yet. Pick a carried item and click a cell.",
	stored = "Nothing stored. Install a Looking-Glass Cabinet, select it and use \"Store a carried item here\".",
}

refreshPanels = function()
	if not build then
		return
	end
	local inst = instances()
	clear(invList)
	local order = 0
	local tab = build.tab or "carried"
	for t, tb in tabButtons do
		tb.Text = string.format("%s %d", TAB_LABEL[t], #PitView.listItems(inst, R, t, nil))
		tb.BackgroundColor3 = if t == tab then Color3.fromRGB(110, 88, 160) else Color3.fromRGB(52, 44, 76)
	end
	local rows = PitView.listItems(inst, R, tab, invSearch.Text)
	if #rows == 0 then
		textRow(invList, 1, if invSearch.Text ~= "" then "No items match \"" .. invSearch.Text .. "\"." else EMPTY_TEXT[tab], DIM)
	end
	build.carried = rows -- the rows Up/Down/Enter act on
	build.listIndex = PitView.keepSelection(rows, build.listUid, build.listIndex)
	build.listUid = rows[build.listIndex] and rows[build.listIndex].uid
	for k, c in rows do
		order += 1
		local f = c.def.footprint
		local highlighted = k == build.listIndex
		local where = if tab == "installed" then string.format("  cell %d,%d L%d", c.loc.x, c.loc.z, c.loc.y)
			elseif tab == "stored" then "  in " .. itemName(c.loc["in"]) else ""
		button(invList, order, string.format("%s%s  %dx%dx%d%s\n%s  #%s", if highlighted then "> " else "", c.def.name, f.x, f.z, f.h, where,
			PitView.variantLabel(R, c.mods), string.sub(c.uid, -4)), function()
			build.listIndex = k
			activateRow(c)
		end, if highlighted then Color3.fromRGB(96, 78, 140) elseif c.uid == build.selected then Color3.fromRGB(84, 70, 60) else nil).Size = UDim2.new(1, -6, 0, 34)
	end

	-- effects summary by stat
	clear(sumList)
	local ev = currentEffects()
	local sOrder = 0
	local function sRow(text, color)
		sOrder += 1
		textRow(sumList, sOrder, text, color)
	end
	if not ev.ok then
		sRow("Layout invalid: " .. tostring(ev.err), BAD_COLOR)
	else
		local ownByStat = {}
		for _, it in ev.items do
			for _, p in it.produces do
				ownByStat[p.stat] = (ownByStat[p.stat] or 0) + p.own
			end
		end
		local stats = PitEffects.sortedKeys(ev.totals)
		if #stats == 0 then
			sRow("No producers installed. A Hatter's Kettle adds Teacup Shard yield (the Dormouse's commission gives one).", DIM)
		end
		for _, stat in stats do
			sRow(string.format("%s: +%.1f pp  (base %.1f%s)", PitEffects.statName(stat, R), ev.totals[stat], ownByStat[stat] or 0,
				if ev.uncapped[stat] > ev.totals[stat] then ", capped" else ""), OK_COLOR)
		end
		local inactive = {}
		for _, uid in PitEffects.sortedKeys(ev.items) do
			for _, a in ev.items[uid].outgoing do
				if not a.active then
					table.insert(inactive, itemName(uid) .. ": " .. tostring(a.condition))
				elseif a.hits == 0 then
					table.insert(inactive, itemName(uid) .. ": no eligible target (" .. a.target .. ")")
				end
			end
		end
		if #inactive > 0 then
			sRow("Not contributing:", DIM)
			for _, t in inactive do
				sRow("  " .. t, DIM)
			end
		end
		sRow("Applies to Tea Garden rewards of the same kind, as extra quantity.", DIM)
	end

	clear(inspList)
	local sel = build.selected and inst[build.selected]
	if not sel or not PitGrid.isPit(sel.loc) then
		build.selected = nil
		textRow(inspList, 1, "Click an installed item to inspect it.", DIM)
		return
	end
	local def = R.Items:get(sel.def)
	local fx, fz, h = PitGrid.footprint(def, sel.loc.rot)
	textRow(inspList, 1, def.name, Balance.RarityColors[def.rarity])
	textRow(inspList, 2, string.format("Footprint %dx%d, %d layer%s tall (rotated %d deg)\nCell %d,%d  -  layer %d\nModifiers: %s\nID %s\n\n%s",
		fx, fz, h, if h == 1 then "" else "s", sel.loc.rot * 90, sel.loc.x, sel.loc.z, sel.loc.y, modText(sel.mods), build.selected,
		table.concat(effectLines(build.selected, ev), "\n")), DIM)
	button(inspList, 3, "Move  (M)", function()
		startPlacing(build.selected, "move", sel.loc.rot, sel.loc.y)
	end)
	button(inspList, 4, "Remove to inventory  (X)", function()
		request("unplace", { uid = build.selected }, "Remove " .. def.name)
	end, Color3.fromRGB(110, 50, 64))
	local infl = influenceLines(build.selected, ev)
	if #infl > 0 then
		textRow(inspList, 5, "Influence  (V " .. (if build.showLinks == false then "shows" else "hides") .. " the lines)\n" .. table.concat(infl, "\n"), INK)
	end
	if def.storage then
		local stored = {}
		for uid, i in inst do
			if PitGrid.isStored(i.loc) and i.loc["in"] == build.selected then
				table.insert(stored, { uid = uid, def = R.Items:get(i.def) })
			end
		end
		textRow(inspList, 5, string.format("Storage: %d / %d", #stored, def.storage.slots), INK)
		button(inspList, 6, "Store a carried item here", function()
			build.mode = "storePick"
			say("Click a carried item to store it in the " .. def.name)
		end)
		for k, s in stored do
			button(inspList, 6 + k, "Retrieve " .. (s.def and s.def.name or "item"), function()
				request("retrieve", { uid = s.uid }, "Retrieve")
			end)
		end
	end
end

for t, tb in tabButtons do
	tb.Activated:Connect(function()
		if build then
			build.tab = t
			build.listUid, build.listIndex = nil, 1
			refreshPanels()
		end
	end)
end
invSearch:GetPropertyChangedSignal("Text"):Connect(function()
	if build then
		refreshPanels()
	end
end)

---------------------------------------------------------------- enter / exit
local function exitBuild()
	local b = build
	if not b then
		return
	end
	build = nil
	RunService:UnbindFromRenderStep("PitBuildCamera")
	Controller.state.testLock = b.prevLock
	Controller.mouseFree = b.prevFree
	if b.ghost then
		b.ghost:Destroy()
	end
	if b.grid then
		b.grid:Destroy()
	end
	for _, p in installedParts(b) do
		if p:IsA("BasePart") then
			p.LocalTransparencyModifier = 0
		end
	end
	if b.markers then
		b.markers:Destroy()
	end
	if b.links then
		b.links:Destroy()
	end
	if invSearch:IsFocused() then
		invSearch:ReleaseFocus()
	end
	for _, o in { topBar, status, invPanel, inspPanel, sumPanel, help, tip } do
		o.Visible = false
	end
end

local function updateCamera(dt: number)
	local b = build
	if not b then
		return
	end
	local pan = Vector3.zero
	if not UserInputService:GetFocusedTextBox() then
		if UserInputService:IsKeyDown(Enum.KeyCode.W) then pan += Vector3.new(0, 0, -1) end
		if UserInputService:IsKeyDown(Enum.KeyCode.S) then pan += Vector3.new(0, 0, 1) end
		if UserInputService:IsKeyDown(Enum.KeyCode.A) then pan += Vector3.new(-1, 0, 0) end
		if UserInputService:IsKeyDown(Enum.KeyCode.D) then pan += Vector3.new(1, 0, 0) end
	end
	local half = Vector3.new(cfg.Size.x * cfg.CellStuds / 2, 0, cfg.Size.z * cfg.CellStuds / 2)
	b.pan = (b.pan + pan * dt * 45):Max(-half - Vector3.one * 10):Min(half + Vector3.one * 10)
	b.pan = Vector3.new(b.pan.X, 0, b.pan.Z)
	local center = (b.origin * CFrame.new(half + Vector3.new(0, b.layer * cfg.LayerStuds, 0))).Position + b.pan
	local cam = workspace.CurrentCamera
	cam.CameraType = Enum.CameraType.Scriptable
	cam.CFrame = CFrame.lookAt(center + Vector3.new(0, b.zoom, b.zoom * 0.38), center)
end

local function enterBuild()
	if build then
		return
	end
	local bay = myBay()
	if not bay or not inBay(bay) then
		return
	end
	build = {
		n = bay.n, model = bay.model, origin = bay.origin, layer = 0, rot = 0, mode = "idle", uid = nil, selected = nil,
		pan = Vector3.zero, zoom = 78, prevLock = Controller.state.testLock, prevFree = Controller.mouseFree,
	}
	Controller.state.testLock = true -- pause the ball's input (existing controller flag; restored on exit)
	build.ghost = ghostPart()
	build.ghost.Transparency = 1
	drawGrid(build)
	RunService:BindToRenderStep("PitBuildCamera", Enum.RenderPriority.Camera.Value + 2, updateCamera)
	for _, o in { topBar, status, invPanel, inspPanel, sumPanel } do
		o.Visible = true
	end
	build.markers = Instance.new("Folder")
	build.markers.Name = "PitMarkers"
	build.markers.Parent = workspace.CurrentCamera
	build.links = Instance.new("Folder")
	build.links.Name = "PitLinks"
	build.links.Parent = workspace.CurrentCamera
	build.showLinks = true
	build.tab = "carried"
	hint.Visible = false
	say("Pick a carried item to place, or click an installed item to inspect it.  H = help")
	refreshPanels()
end

---------------------------------------------------------------- per-frame: preview, layer view, hint
local function hoverCell(b)
	local cam = workspace.CurrentCamera
	local m = UserInputService:GetMouseLocation()
	local ray = cam:ViewportPointToRay(m.X, m.Y)
	local planeY = (b.origin * CFrame.new(0, b.layer * cfg.LayerStuds, 0)).Position.Y
	if math.abs(ray.Direction.Y) < 1e-4 then
		return nil
	end
	local t = (planeY - ray.Origin.Y) / ray.Direction.Y
	if t < 0 then
		return nil
	end
	return PitGrid.cellAt(b.origin, ray.Origin + ray.Direction * t, cfg)
end

-- the location the current preview would place at, with its validity
local function previewLoc(b)
	local inst = instances()
	local i = b.uid and inst[b.uid]
	local def = i and R.Items:get(i.def)
	if not def then
		return nil
	end
	local cx, cz = hoverCell(b)
	if not cx then
		return nil
	end
	local fx, fz = PitGrid.footprint(def, b.rot)
	local loc = { kind = "pit", x = cx - math.floor((fx - 1) / 2), z = cz - math.floor((fz - 1) / 2), y = b.layer, rot = b.rot }
	inst[b.uid] = { def = i.def, loc = loc, mods = i.mods }
	local ok, err = PitGrid.validate(inst, R, cfg)
	return loc, def, ok, err, inst
end

-- flat squares: the cells the item would fill, and its support cells on the layer below
local function setMarkers(b, list)
	local kids = b.markers:GetChildren()
	for k, m in list do
		local p = kids[k] or make("Part", {
			Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false,
			Material = Enum.Material.Neon, Transparency = 0.35,
		}, b.markers)
		p.Size = Vector3.new(cfg.CellStuds - 1.2, 0.12, cfg.CellStuds - 1.2)
		p.CFrame = b.origin * CFrame.new((m.x + 0.5) * cfg.CellStuds, m.y * cfg.LayerStuds + 0.14, (m.z + 0.5) * cfg.CellStuds)
		p.Color = m.color
	end
	for k = #list + 1, #kids do
		kids[k]:Destroy()
	end
end

local function markersFor(b, loc, def, ok)
	local list = {}
	local fx, fz = PitGrid.footprint(def, loc.rot)
	-- what is installed without the item being placed / moved
	local others = instances()
	if others[b.uid] then
		others[b.uid] = { def = others[b.uid].def, loc = nil }
	end
	local _, _, idx = PitGrid.validate(others, R, cfg)
	for dx = 0, fx - 1 do
		for dz = 0, fz - 1 do
			table.insert(list, { x = loc.x + dx, y = loc.y, z = loc.z + dz, color = if ok then OK_COLOR else BAD_COLOR })
			if loc.y > 0 then
				local supported = idx and idx.cells[PitGrid.key(loc.x + dx, loc.y - 1, loc.z + dz)] ~= nil
				table.insert(list, { x = loc.x + dx, y = loc.y - 1, z = loc.z + dz, color = if supported then Color3.fromRGB(120, 200, 255) else BAD_COLOR })
			end
		end
	end
	return list
end

RunService.RenderStepped:Connect(function()
	local b = build
	if not b then
		local bay = myBay()
		local s = snapshot()
		local root = Controller.state.root
		if not bay and s and s.pit and s.pit.waiting and root and root.Parent and root.Position.X < -250 then
			hint.Text = string.format("All Pit bays are busy  -  you are #%d in line", s.pit.waiting)
			hint.Visible = true
		else
			hint.Text = "Your Pit  -  press B to build"
			hint.Visible = bay ~= nil and inBay(bay)
		end
		return
	end
	if not inBay({ origin = b.origin }) then
		exitBuild() -- left the bay, died, respawned or lost the ball: always restore camera and input
		return
	end
	local tool = if b.mode == "place" then "Place " .. itemName(b.uid) elseif b.mode == "move" then "Move " .. itemName(b.uid)
		elseif b.mode == "storePick" then "Store into " .. itemName(b.selected) else "Select"
	topBar.Text = string.format("BUILD  -  Tool: %s  -  layer %d/%d  -  rotation %d deg  -  H help, P effects, B exit",
		tool, b.layer, cfg.Size.layers - 1, b.rot * 90)
	-- layer inspection: installed items above the current layer fade
	local inst = instances()
	for _, p in installedParts(b) do
		if p:IsA("BasePart") then
			local i = inst[p:GetAttribute("Uid")]
			local above = i and PitGrid.isPit(i.loc) and i.loc.y > b.layer
			local selected = p:GetAttribute("Uid") == b.selected
			p.LocalTransparencyModifier = if above then 0.85 elseif (b.mode == "move" and p:GetAttribute("Uid") == b.uid) then 0.7 else 0
			if selected and not p:FindFirstChild("PitSelect") then
				make("SelectionBox", { Name = "PitSelect", Adornee = p, LineThickness = 0.12, Color3 = Color3.fromRGB(255, 220, 120) }, p)
			elseif not selected and p:FindFirstChild("PitSelect") then
				p.PitSelect:Destroy()
			end
		end
	end
	tip.Visible = false
	if b.mode == "place" or b.mode == "move" then
		local loc, def, ok, err, previewInst = previewLoc(b)
		if loc then
			b.ghost.Size = PitGrid.worldSize(def, cfg)
			b.ghost.CFrame = PitGrid.worldCFrame(b.origin, def, loc, cfg)
			b.ghost.Color = if ok then OK_COLOR else BAD_COLOR
			b.ghost.Transparency = 0.55
			local key = string.format("%s|%d,%d,%d,%d|%s", b.uid, loc.x, loc.y, loc.z, loc.rot, tostring(snapshot()))
			if key ~= b.previewKey then
				b.previewKey = key
				setMarkers(b, markersFor(b, loc, def, ok))
				-- predicted change in effects and links, computed on a copy (nothing is changed or minted)
				if ok then
					local after = PitEffects.evaluate(previewInst, R, cfg)
					local gained, lost = PitView.linkDiff(currentEffects(), after, b.uid)
					local parts = {}
					for _, h in gained do
						table.insert(parts, "+ " .. itemName(h.source) .. " \u{2192} " .. itemName(h.target))
					end
					for _, h in lost do
						table.insert(parts, "- " .. itemName(h.source) .. " \u{2192} " .. itemName(h.target))
					end
					say("Preview: " .. deltaText(currentEffects(), after) .. (if #parts > 0 then "\nLinks: " .. table.concat(parts, ",  ") else "")
						.. "   (click to confirm)")
					drawLinks(b, b.uid, previewInst, after)
				else
					say("Can't place here: " .. tostring(err), true)
					drawLinks(b, nil)
				end
			end
		else
			b.ghost.Transparency = 1
			setMarkers(b, {})
			b.previewKey = nil
			drawLinks(b, nil)
		end
		b.linkKey = nil
	else
		b.ghost.Transparency = 1
		if b.previewKey then
			setMarkers(b, {})
			b.previewKey = nil
		end
		-- influence lines for the selected item (redrawn only when something relevant changes)
		local lk = string.format("%s|%d|%s|%s", tostring(b.selected), b.layer, tostring(b.showLinks), tostring(snapshot()))
		if lk ~= b.linkKey then
			b.linkKey = lk
			drawLinks(b, b.selected, inst, currentEffects())
		end
		-- hover tooltip: readable at build-camera distance (world labels are not)
		local m = UserInputService:GetMouseLocation()
		local inset = game:GetService("GuiService"):GetGuiInset()
		local guiPos = Vector2.new(m.X, m.Y - inset.Y)
		if not pointerOverUi(guiPos) then
			local ray = workspace.CurrentCamera:ViewportPointToRay(m.X, m.Y)
			local params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Include
			params.FilterDescendantsInstances = { b.model:FindFirstChild("Installed") or b.model }
			local hit = workspace:Raycast(ray.Origin, ray.Direction * 500, params)
			local uid = hit and hit.Instance:GetAttribute("Uid")
			local i = uid and inst[uid]
			local def = i and R.Items:get(i.def)
			if def and PitGrid.isPit(i.loc) and i.loc.y <= b.layer then
				local fx, fz, h = PitGrid.footprint(def, i.loc.rot)
				local stored = 0
				for _, o in inst do
					if PitGrid.isStored(o.loc) and o.loc["in"] == uid then
						stored += 1
					end
				end
				tip.Text = string.format("%s  (%s)\n%s\n%dx%dx%d at cell %d,%d layer %d, %d deg%s\n%s", def.name, def.rarity, modText(i.mods),
					fx, fz, h, i.loc.x, i.loc.z, i.loc.y, i.loc.rot * 90,
					if def.storage then string.format("\nStorage %d / %d", stored, def.storage.slots) else "",
					table.concat(effectLines(uid, currentEffects()), "\n"))
				tip.Position = UDim2.fromOffset(guiPos.X + 18, guiPos.Y + 18)
				tip.Visible = true
			end
		end
	end
end)

---------------------------------------------------------------- input
local function click(pos: Vector2)
	local b = build
	if not b or pointerOverUi(pos) then
		return
	end
	if b.mode == "place" or b.mode == "move" then
		local loc, def, ok, err = previewLoc(b)
		if not loc then
			return
		end
		if not ok then
			say("Can't place here: " .. tostring(err), true)
			return
		end
		local uid, mode = b.uid, b.mode
		if request(mode, { uid = uid, x = loc.x, y = loc.y, z = loc.z, rot = loc.rot }, (if mode == "move" then "Move " else "Place ") .. def.name) then
			cancelPlacing()
			b.selected = uid
		end
		return
	end
	-- select the installed item under the pointer
	local cam = workspace.CurrentCamera
	local ray = cam:ViewportPointToRay(pos.X, pos.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { b.model:FindFirstChild("Installed") or b.model }
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 500, params)
	local uid = hit and hit.Instance:GetAttribute("Uid")
	if uid then
		local i = instances()[uid]
		if i and PitGrid.isPit(i.loc) and i.loc.y > b.layer then
			return -- faded items above the current layer can't be picked
		end
		b.selected = uid
		b.mode = "idle"
	else
		b.selected = nil
	end
	refreshPanels()
end

UserInputService.InputBegan:Connect(function(input, processed)
	if UserInputService:GetFocusedTextBox() then
		return
	end
	local key = input.KeyCode
	if key == Enum.KeyCode.B then
		if build then
			exitBuild()
		else
			enterBuild()
		end
		return
	end
	local b = build
	if not b then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		click(Vector2.new(input.Position.X, input.Position.Y))
	elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
		if b.mode ~= "idle" then
			cancelPlacing()
			say("Cancelled.")
		end
	elseif key == Enum.KeyCode.Backspace then
		if b.mode ~= "idle" then
			cancelPlacing()
			say("Cancelled.")
		end
	elseif key == Enum.KeyCode.H then
		help.Visible = not help.Visible
	elseif key == Enum.KeyCode.P then
		sumPanel.Visible = not sumPanel.Visible
	elseif key == Enum.KeyCode.Up or key == Enum.KeyCode.Down then
		-- keyboard selection in the item list (fallback for the scrolling list)
		local n = if b.carried then #b.carried else 0
		if n > 0 then
			b.listIndex = ((b.listIndex or 1) - 1 + (if key == Enum.KeyCode.Down then 1 else -1)) % n + 1
			b.listUid = b.carried[b.listIndex].uid
			refreshPanels()
		end
	elseif key == Enum.KeyCode.Return or key == Enum.KeyCode.KeypadEnter then
		local c = b.carried and b.carried[b.listIndex or 1]
		if c then
			activateRow(c)
		end
	elseif key == Enum.KeyCode.T then
		local at = table.find(PitView.TABS, b.tab or "carried") or 1
		b.tab = PitView.TABS[at % #PitView.TABS + 1]
		b.listUid, b.listIndex = nil, 1
		refreshPanels()
	elseif key == Enum.KeyCode.V then
		b.showLinks = not b.showLinks
		say(if b.showLinks then "Influence lines on." else "Influence lines off (V to show).")
		refreshPanels()
	elseif key == Enum.KeyCode.R then
		b.rot = (b.rot + 1) % 4
	elseif key == Enum.KeyCode.Q or key == Enum.KeyCode.E then
		b.layer = math.clamp(b.layer + (if key == Enum.KeyCode.E then 1 else -1), 0, cfg.Size.layers - 1)
		drawGrid(b)
	elseif key == Enum.KeyCode.M and b.selected then
		local i = instances()[b.selected]
		if i and PitGrid.isPit(i.loc) then
			startPlacing(b.selected, "move", i.loc.rot, i.loc.y)
		end
	elseif key == Enum.KeyCode.X and b.selected then
		local i = instances()[b.selected]
		local def = i and R.Items:get(i.def)
		request("unplace", { uid = b.selected }, "Remove " .. (def and def.name or "item"))
	end
end)

UserInputService.InputChanged:Connect(function(input)
	if build and input.UserInputType == Enum.UserInputType.MouseWheel and not pointerOverUi(UserInputService:GetMouseLocation()) then
		build.zoom = math.clamp(build.zoom - input.Position.Z * 6, 30, 140)
	end
end)

State.Changed:Connect(function(snap)
	if snap and snap.pit and knownRev and snap.pit.rev and snap.pit.rev >= knownRev then
		knownRev = nil -- the snapshot has caught up
	end
	refreshPanels()
end)

-- test hook (Studio playtests only): lets automated checks drive build mode without a mouse
if RunService:IsStudio() then
	local hook = Instance.new("BindableFunction")
	hook.Name = "PitClientTest"
	hook.OnInvoke = function(cmd, a)
		if cmd == "enter" then
			enterBuild()
			return build ~= nil
		elseif cmd == "exit" then
			exitBuild()
			return build == nil
		elseif cmd == "state" then
			return build and { layer = build.layer, rot = build.rot, mode = build.mode, selected = build.selected, status = status.Text } or { active = false }
		elseif cmd == "request" then
			return request(a.cmd, a.args, "test " .. a.cmd), status.Text
		elseif cmd == "tab" then
			build.tab = a
			build.listUid, build.listIndex = nil, 1
			refreshPanels()
			return true
		elseif cmd == "search" then
			invSearch.Text = a or ""
			return true
		elseif cmd == "rows" then
			local out = {}
			for k, r in build.carried or {} do
				table.insert(out, (if k == build.listIndex then "> " else "") .. r.def.name .. " #" .. string.sub(r.uid, -4))
			end
			return { rows = out, listUid = build.listUid, tab = build.tab }
		elseif cmd == "key" then -- simulate a list key: "Up", "Down", "Return", "T", "V"
			local kc = Enum.KeyCode[a]
			if kc == Enum.KeyCode.Up or kc == Enum.KeyCode.Down then
				local n = #(build.carried or {})
				if n > 0 then
					build.listIndex = ((build.listIndex or 1) - 1 + (if kc == Enum.KeyCode.Down then 1 else -1)) % n + 1
					build.listUid = build.carried[build.listIndex].uid
					refreshPanels()
				end
			elseif kc == Enum.KeyCode.Return then
				local c = build.carried and build.carried[build.listIndex or 1]
				if c then
					activateRow(c)
				end
			elseif kc == Enum.KeyCode.V then
				build.showLinks = not build.showLinks
				refreshPanels()
			end
			return true
		elseif cmd == "select" then
			build.selected = a
			build.mode = "idle"
			refreshPanels()
			return true
		elseif cmd == "links" then
			task.wait(0.1) -- let the next frame draw
			return { text = if build.selected then influenceLines(build.selected, currentEffects()) else {}, parts = #build.links:GetChildren(), status = status.Text }
		elseif cmd == "previewAt" then -- start moving/placing a.uid and report the preview for cell a.x,a.z (no request sent)
			local inst = instances()
			local i = inst[a.uid]
			if not i then
				return nil
			end
			local loc = { kind = "pit", x = a.x, z = a.z, y = a.y or 0, rot = a.rot or 0 }
			inst[a.uid] = { def = i.def, loc = loc, mods = i.mods }
			local ok, err = PitGrid.validate(inst, R, cfg)
			if not ok then
				return { ok = false, err = err }
			end
			local after = PitEffects.evaluate(inst, R, cfg)
			local gained, lost = PitView.linkDiff(currentEffects(), after, a.uid)
			local g, l = {}, {}
			for _, h in gained do
				table.insert(g, itemName(h.source) .. ">" .. itemName(h.target))
			end
			for _, h in lost do
				table.insert(l, itemName(h.source) .. ">" .. itemName(h.target))
			end
			return { ok = true, delta = deltaText(currentEffects(), after), gained = g, lost = l }
		elseif cmd == "validate" then
			local inst = instances()
			inst[a.uid] = { def = inst[a.uid].def, loc = a.loc }
			return PitGrid.validate(inst, R, cfg)
		end
		return nil
	end
	hook.Parent = script
end
