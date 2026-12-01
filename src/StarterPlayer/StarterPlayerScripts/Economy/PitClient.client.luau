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
}, gui)
corner(status, 8)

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
	end
	say(describe .. " refused: " .. why, true)
	return false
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

refreshPanels = function()
	if not build then
		return
	end
	local inst = instances()
	clear(invList)
	local order = 0
	local carried = {}
	for uid, i in inst do
		local def = R.Items:get(i.def)
		if i.loc == nil and def and def.kind == "pitItem" and def.footprint then
			table.insert(carried, { uid = uid, def = def, mods = i.mods })
		end
	end
	table.sort(carried, function(a, b)
		if a.def.order ~= b.def.order then
			return (a.def.order or 0) < (b.def.order or 0)
		end
		return a.uid < b.uid
	end)
	if #carried == 0 then
		textRow(invList, 1, "Nothing carried. Gather in the Tea Garden, or use Grant Pit kit in the dev panel.", DIM)
	end
	for _, c in carried do
		order += 1
		local f = c.def.footprint
		button(invList, order, string.format("%s  %dx%dx%d\n%s", c.def.name, f.x, f.z, f.h, modText(c.mods)), function()
			if build.mode == "storePick" and build.selected then
				request("store", { uid = c.uid, container = build.selected }, "Store " .. c.def.name)
				build.mode = "idle"
			else
				startPlacing(c.uid, "place", 0, nil)
			end
		end)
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
	textRow(inspList, 2, string.format("Footprint %dx%d, %d layer%s tall (rotated %d deg)\nCell %d,%d  -  layer %d\nModifiers: %s\nID %s",
		fx, fz, h, if h == 1 then "" else "s", sel.loc.rot * 90, sel.loc.x, sel.loc.z, sel.loc.y, modText(sel.mods), build.selected), DIM)
	button(inspList, 3, "Move  (M)", function()
		startPlacing(build.selected, "move", sel.loc.rot, sel.loc.y)
	end)
	button(inspList, 4, "Remove to inventory  (X)", function()
		request("unplace", { uid = build.selected }, "Remove " .. def.name)
	end, Color3.fromRGB(110, 50, 64))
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
	for _, o in { topBar, status, invPanel, inspPanel } do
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
	for _, o in { topBar, status, invPanel, inspPanel } do
		o.Visible = true
	end
	hint.Visible = false
	say("Pick a carried item to place, or click an installed item to inspect it.")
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
	inst[b.uid] = { def = i.def, loc = loc }
	local ok, err = PitGrid.validate(inst, R, cfg)
	return loc, def, ok, err
end

RunService.RenderStepped:Connect(function()
	local b = build
	if not b then
		local bay = myBay()
		hint.Visible = bay ~= nil and inBay(bay)
		return
	end
	if not inBay({ origin = b.origin }) then
		exitBuild()
		return
	end
	topBar.Text = string.format("BUILD MODE  -  layer %d/%d  -  rotation %d deg  -  WASD pan, wheel zoom, Q/E layer, R rotate, B exit",
		b.layer, cfg.Size.layers - 1, b.rot * 90)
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
	if b.mode == "place" or b.mode == "move" then
		local loc, def, ok = previewLoc(b)
		if loc then
			b.ghost.Size = PitGrid.worldSize(def, cfg)
			b.ghost.CFrame = PitGrid.worldCFrame(b.origin, def, loc, cfg)
			b.ghost.Color = if ok then OK_COLOR else BAD_COLOR
			b.ghost.Transparency = 0.55
		else
			b.ghost.Transparency = 1
		end
	else
		b.ghost.Transparency = 1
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
		elseif cmd == "validate" then
			local inst = instances()
			inst[a.uid] = { def = inst[a.uid].def, loc = a.loc }
			return PitGrid.validate(inst, R, cfg)
		end
		return nil
	end
	hook.Parent = script
end
