-- PitHallBuilder: builds the placeholder Pit Hall (Milestone 3) west of the Sandbox, with a bridge over the
-- Sandbox rim (mirror of the Tea Garden bridge) and 4 Pit bays. Greybox only. Run in Studio, Edit mode:
--   require(game.ServerStorage.WorldTools.PitHallBuilder).build()
-- Rebuilding replaces Workspace.World.PitHall entirely. Existing Sandbox parts are never modified.
-- Each bay is a Model with attributes PitBay (number) and OriginCFrame (the floor corner of cell 0,0); bay size
-- follows Balance.Pit.Size. PitService assigns one bay per player in the server and renders their Pit into it.
local PhysicsService = game:GetService("PhysicsService")
local Balance = require(game:GetService("ReplicatedStorage"):WaitForChild("Economy"):WaitForChild("Balance"))

local B = {}
B.FLOOR = 100

local C = {
	floor = Color3.fromRGB(205, 196, 228),
	bridge = Color3.fromRGB(214, 196, 232),
	rail = Color3.fromRGB(120, 96, 150),
	wall = Color3.fromRGB(150, 120, 170),
	tileA = Color3.fromRGB(245, 240, 230),
	tileB = Color3.fromRGB(60, 52, 72),
	frame = Color3.fromRGB(232, 170, 190),
	post = Color3.fromRGB(218, 133, 65),
}

local geoGroup

local function registered(name: string): boolean
	local ok, yes = pcall(function()
		return PhysicsService:IsCollisionGroupRegistered(name)
	end)
	return ok and yes
end

local function block(parent, name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?)
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	if geoGroup then
		p.CollisionGroup = geoGroup
	end
	p.Parent = parent
	return p
end

local function ramp(parent, name: string, from: Vector3, to: Vector3, width: number, thickness: number, color: Color3)
	local len = (to - from).Magnitude
	local cf = CFrame.lookAt((from + to) / 2, to) * CFrame.new(0, -thickness / 2, 0)
	return block(parent, name, Vector3.new(width, thickness, len + 0.5), cf, color)
end

local function label(parent: BasePart, text: string, offsetY: number)
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(220, 34)
	gui.StudsOffsetWorldSpace = Vector3.new(0, offsetY, 0)
	gui.MaxDistance = 160
	local t = Instance.new("TextLabel")
	t.Size = UDim2.fromScale(1, 1)
	t.BackgroundTransparency = 1
	t.Font = Enum.Font.GothamBold
	t.TextScaled = true
	t.TextColor3 = Color3.new(1, 1, 1)
	t.TextStrokeTransparency = 0.3
	t.Text = text
	t.Parent = gui
	gui.Parent = parent
end

-- facing: +1 if the bay's open side faces +z (toward the aisle), -1 if it faces -z
local function bay(parent, n: number, center: Vector3, facing: number, cfg)
	local sx, sz = cfg.Size.x * cfg.CellStuds, cfg.Size.z * cfg.CellStuds
	local F = B.FLOOR
	local tileTop = F + 0.2
	local corner = Vector3.new(center.X - sx / 2, tileTop, center.Z - sz / 2)
	local m = Instance.new("Model")
	m.Name = "Bay_" .. n
	m:SetAttribute("PitBay", n)
	m:SetAttribute("OriginCFrame", CFrame.new(corner))
	local tiles = Instance.new("Folder")
	tiles.Name = "Tiles"
	tiles.Parent = m
	for x = 0, cfg.Size.x - 1 do
		for z = 0, cfg.Size.z - 1 do
			local c = cfg.CellStuds
			block(tiles, "Tile", Vector3.new(c, 0.2, c), CFrame.new(corner.X + (x + 0.5) * c, F + 0.1, corner.Z + (z + 0.5) * c),
				if (x + z) % 2 == 0 then C.tileA else C.tileB)
		end
	end
	-- low frame on three sides; the side toward the aisle stays open
	local h = 1.5
	block(m, "FrameBack", Vector3.new(sx + 2, h, 1), CFrame.new(center.X, F + h / 2, center.Z - facing * (sz / 2 + 0.5)), C.frame)
	block(m, "FrameW", Vector3.new(1, h, sz), CFrame.new(center.X - sx / 2 - 0.5, F + h / 2, center.Z), C.frame)
	block(m, "FrameE", Vector3.new(1, h, sz), CFrame.new(center.X + sx / 2 + 0.5, F + h / 2, center.Z), C.frame)
	local sign = block(m, "Sign", Vector3.new(1, 10, 1), CFrame.new(center.X - sx / 2 - 2, F + 5, center.Z + facing * (sz / 2 + 2)), C.post, Enum.Material.Metal)
	label(sign, "Free Pit bay", 7)
	local installed = Instance.new("Folder")
	installed.Name = "Installed"
	installed.Parent = m
	m.Parent = parent
	return m
end

-- pitCfg: optional Balance.Pit-shaped table (defaults to Balance.Pit)
function B.build(pitCfg)
	local cfg = pitCfg or Balance.Pit
	geoGroup = if registered("Arena") then "Arena" else nil
	local F = B.FLOOR
	local world = workspace:FindFirstChild("World")
	if not world then
		world = Instance.new("Folder")
		world.Name = "World"
		world.Parent = workspace
	end
	local old = world:FindFirstChild("PitHall")
	if old then
		old:Destroy()
	end
	local root = Instance.new("Folder")
	root.Name = "PitHall"
	local function sub(name)
		local f = Instance.new("Folder")
		f.Name = name
		f.Parent = root
		return f
	end
	local bridge, ground, bays = sub("Bridge"), sub("Ground"), sub("Bays")

	-- bridge over the Sandbox's west rim (rim top 110.71), mirror of the Tea Garden bridge
	local top = F + 12.5
	ramp(bridge, "RampUp", Vector3.new(-162, F, 0), Vector3.new(-212, top, 0), 16, 1.5, C.bridge)
	block(bridge, "Deck", Vector3.new(11, 1.5, 16), CFrame.new(-217, top - 0.75, 0), C.bridge)
	ramp(bridge, "RampDown", Vector3.new(-222, top, 0), Vector3.new(-272, F, 0), 16, 1.5, C.bridge)
	for _, side in { -1, 1 } do
		local z = side * 8.5
		ramp(bridge, "RailUp", Vector3.new(-162, F + 2, z), Vector3.new(-212, top + 2, z), 1, 3.5, C.rail)
		block(bridge, "RailDeck", Vector3.new(11, 3.5, 1), CFrame.new(-217, top + 0.25, z), C.rail)
		ramp(bridge, "RailDown", Vector3.new(-222, top + 2, z), Vector3.new(-272, F + 2, z), 1, 3.5, C.rail)
	end

	-- hall floor x -250..-500, z -110..110, walls 16 tall with the bridge gap in the east wall
	block(ground, "Floor", Vector3.new(250, 4, 220), CFrame.new(-375, F - 2, 0), C.floor)
	block(ground, "WallWest", Vector3.new(2, 16, 220), CFrame.new(-499, F + 8, 0), C.wall)
	block(ground, "WallNorth", Vector3.new(250, 16, 2), CFrame.new(-375, F + 8, 109), C.wall)
	block(ground, "WallSouth", Vector3.new(250, 16, 2), CFrame.new(-375, F + 8, -109), C.wall)
	block(ground, "WallEastN", Vector3.new(2, 16, 100), CFrame.new(-251, F + 8, 60), C.wall)
	block(ground, "WallEastS", Vector3.new(2, 16, 100), CFrame.new(-251, F + 8, -60), C.wall)
	local hallSign = block(ground, "HallSign", Vector3.new(1, 14, 1), CFrame.new(-282, F + 7, 14), C.post, Enum.Material.Metal)
	label(hallSign, "THE PIT HALL", 9)

	-- 4 bays either side of a central aisle (z = 0); open sides face the aisle
	local half = cfg.Size.z * cfg.CellStuds / 2
	local zOff = half + 14
	bay(bays, 1, Vector3.new(-340, F, -zOff), 1, cfg)
	bay(bays, 2, Vector3.new(-340, F, zOff), -1, cfg)
	bay(bays, 3, Vector3.new(-430, F, -zOff), 1, cfg)
	bay(bays, 4, Vector3.new(-430, F, zOff), -1, cfg)

	root.Parent = world
	local parts = 0
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") then
			parts += 1
		end
	end
	return string.format("Pit Hall built: %d parts, 4 bays of %dx%d cells", parts, cfg.Size.x, cfg.Size.z)
end

return B
