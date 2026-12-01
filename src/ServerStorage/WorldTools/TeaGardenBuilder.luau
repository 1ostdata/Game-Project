-- TeaGardenBuilder: builds the placeholder "Tea Garden" region (Milestone 2) and the bridge out of the Sandbox.
-- Greybox geometry only; final art replaces it later (D-022). Run in Studio, Edit mode, from the command bar:
--   require(game.ServerStorage.WorldTools.TeaGardenBuilder).build()
-- Rebuilding replaces Workspace.World.TeaGarden entirely. Existing Sandbox parts are never modified; the bridge
-- is new parts that ramp over the Sandbox rim.
--
-- Heights are chosen from the movement limits (studs; 3.57 studs = 1 m), so each tier needs its intended move:
--   jump apex ~3.7, wall bounce ~15.9, bounce away from a wall ~26.1, ball radius ~3.9, Fireball 53.5 studs/s,
--   Slam needs 12.5 studs of clearance.
--   Tier 0 tokens sit on the floor. Tier 1 saucers float so only a hop reaches them. Tier 2 ledges (9) are above
--   any hop. Tier 3 towers (21) are above a wall bounce. Tier 4 islands (45) are above every bounce: grapple only.
local PhysicsService = game:GetService("PhysicsService")

local B = {}
B.FLOOR = 100

local function registered(name: string): boolean
	local ok, yes = pcall(function()
		return PhysicsService:IsCollisionGroupRegistered(name)
	end)
	return ok and yes
end

local C = {
	lawn = Color3.fromRGB(176, 214, 160),
	path = Color3.fromRGB(236, 226, 205),
	bridge = Color3.fromRGB(214, 196, 232),
	rail = Color3.fromRGB(120, 96, 150),
	wall = Color3.fromRGB(150, 120, 170),
	ledge = Color3.fromRGB(242, 190, 200),
	tower = Color3.fromRGB(150, 180, 235),
	island = Color3.fromRGB(250, 226, 150),
	bar = Color3.fromRGB(218, 133, 65),
	teacupA = Color3.fromRGB(250, 205, 215),
	teacupB = Color3.fromRGB(190, 220, 250),
	stem = Color3.fromRGB(245, 240, 225),
	cap = Color3.fromRGB(215, 70, 70),
	mound = Color3.fromRGB(140, 104, 72),
	flag = Color3.fromRGB(220, 60, 60),
	glass = Color3.fromRGB(150, 230, 255),
}
local TIER_COLOR = {
	[0] = Color3.fromRGB(255, 250, 240),
	[1] = Color3.fromRGB(130, 230, 140),
	[2] = Color3.fromRGB(110, 170, 255),
	[3] = Color3.fromRGB(200, 130, 255),
	[4] = Color3.fromRGB(255, 200, 70),
}

local geoGroup = nil
local fxGroup = nil

local function block(parent, name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?, shape: Enum.PartType?)
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	if shape then
		p.Shape = shape
	end
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	if geoGroup then
		p.CollisionGroup = geoGroup
	end
	p.Parent = parent
	return p
end

-- A slab whose top surface runs from `from` to `to` (both on the top face, centre line).
local function ramp(parent, name: string, from: Vector3, to: Vector3, width: number, thickness: number, color: Color3)
	local len = (to - from).Magnitude
	local cf = CFrame.lookAt((from + to) / 2, to) * CFrame.new(0, -thickness / 2, 0)
	return block(parent, name, Vector3.new(width, thickness, len + 0.5), cf, color)
end

local function cosmetic(p: BasePart)
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	if fxGroup then
		p.CollisionGroup = fxGroup
	end
end

-- A gathering spot: a model with NodeType / NodeId attributes, never collidable or queryable.
local function node(parent, id: string, nodeType: string, pos: Vector3, tier: number, gate: string)
	local m = Instance.new("Model")
	m.Name = "Node_" .. id
	m:SetAttribute("NodeType", nodeType)
	m:SetAttribute("NodeId", id)
	local core
	if gate == "speed" then
		core = block(m, "Core", Vector3.one * 6, CFrame.new(pos), C.glass, Enum.Material.Glass, Enum.PartType.Ball)
		core.Transparency = 0.35
		local inner = block(m, "Spark", Vector3.one * 2, CFrame.new(pos), TIER_COLOR[tier], Enum.Material.Neon, Enum.PartType.Ball)
		cosmetic(inner)
	elseif gate == "slam" then
		core = block(m, "Core", Vector3.one * 8, CFrame.new(pos.X, B.FLOOR, pos.Z), C.mound, Enum.Material.Ground, Enum.PartType.Ball)
		local pole = block(m, "Pole", Vector3.new(0.4, 6, 0.4), CFrame.new(pos.X, B.FLOOR + 6, pos.Z), C.stem)
		local flag = block(m, "Flag", Vector3.new(2.4, 1.4, 0.2), CFrame.new(pos.X + 1.4, B.FLOOR + 8.2, pos.Z), C.flag)
		cosmetic(pole)
		cosmetic(flag)
	else
		local d = if tier == 1 then 3 else 4.5
		core = block(m, "Core", Vector3.new(0.8, d, d), CFrame.new(pos), TIER_COLOR[tier], Enum.Material.Neon, Enum.PartType.Cylinder)
	end
	cosmetic(core)
	m.PrimaryPart = core
	m.ModelStreamingMode = Enum.ModelStreamingMode.Atomic -- the model and its parts reach clients together
	m.Parent = parent
	return m
end

function B.build()
	geoGroup = if registered("Arena") then "Arena" else nil
	fxGroup = if registered("Cosmetic") then "Cosmetic" else nil
	local F = B.FLOOR
	local world = workspace:FindFirstChild("World")
	if not world then
		world = Instance.new("Folder")
		world.Name = "World"
		world.Parent = workspace
	end
	local old = world:FindFirstChild("TeaGarden")
	if old then
		old:Destroy()
	end
	local root = Instance.new("Folder")
	root.Name = "TeaGarden"
	root:SetAttribute("Region", "tea_garden")
	local function sub(name)
		local f = Instance.new("Folder")
		f.Name = name
		f.Parent = root
		return f
	end
	local bridge, ground, structures, decor, nodes = sub("Bridge"), sub("Ground"), sub("Structures"), sub("Decor"), sub("Nodes")

	---------------------------------------------------------------- bridge over the Sandbox rim (rim top is 110.71)
	local top = F + 12.5
	ramp(bridge, "RampUp", Vector3.new(162, F, 0), Vector3.new(212, top, 0), 16, 1.5, C.bridge)
	block(bridge, "Deck", Vector3.new(11, 1.5, 16), CFrame.new(217, top - 0.75, 0), C.bridge)
	ramp(bridge, "RampDown", Vector3.new(222, top, 0), Vector3.new(272, F, 0), 16, 1.5, C.bridge)
	for _, side in { -1, 1 } do
		local z = side * 8.5
		ramp(bridge, "RailUp", Vector3.new(162, F + 2, z), Vector3.new(212, top + 2, z), 1, 3.5, C.rail)
		block(bridge, "RailDeck", Vector3.new(11, 3.5, 1), CFrame.new(217, top + 0.25, z), C.rail)
		ramp(bridge, "RailDown", Vector3.new(222, top + 2, z), Vector3.new(272, F + 2, z), 1, 3.5, C.rail)
	end

	---------------------------------------------------------------- ground and border
	block(ground, "Lawn", Vector3.new(320, 4, 330), CFrame.new(410, F - 2, 0), C.lawn, Enum.Material.Grass)
	local function wall(name, size, pos)
		block(ground, name, size, CFrame.new(pos), C.wall)
	end
	-- 16 tall: a ball leaving a 9-stud terrace at speed must not clear the border and fall out of the world
	wall("BorderEast", Vector3.new(2, 16, 330), Vector3.new(569, F + 8, 0))
	wall("BorderNorth", Vector3.new(320, 16, 2), Vector3.new(410, F + 8, 164))
	wall("BorderSouth", Vector3.new(320, 16, 2), Vector3.new(410, F + 8, -164))
	wall("BorderWestN", Vector3.new(2, 16, 155), Vector3.new(251, F + 8, 87.5))
	wall("BorderWestS", Vector3.new(2, 16, 155), Vector3.new(251, F + 8, -87.5))

	---------------------------------------------------------------- tier 2 terraces (top 9, 50 deep: a wall bounce carries
	-- the ball ~50 studs forward, so a shallow ledge is overshot) with a tall pillar to bounce off
	for i, x in { 430, 470, 510 } do
		block(structures, "Ledge" .. i, Vector3.new(20, 9, 50), CFrame.new(x, F + 4.5, -135), C.ledge)
		block(structures, "LedgePillar" .. i, Vector3.new(6, 30, 6), CFrame.new(x + 13, F + 15, -135), C.wall)
	end
	---------------------------------------------------------------- tier 3 towers (top 21) facing a bounce wall
	for i, x in { 430, 470, 510 } do
		block(structures, "Tower" .. i, Vector3.new(16, 21, 16), CFrame.new(x, F + 10.5, 112), C.tower)
		block(structures, "TowerWall" .. i, Vector3.new(20, 30, 3), CFrame.new(x, F + 15, 92), C.wall)
	end
	---------------------------------------------------------------- tier 4 islands (top 45) and grapple bars
	-- The grapple is a pendulum: fired from the floor near the bar, the ball swings under the bar and rises
	-- ~55-60 studs past it. Each island sits just beyond the top of that swing (82 studs from its bar, 36 wide),
	-- clear of the swing path: let go near the top and steer down onto it.
	local islands = { Vector3.new(420, 0, -40), Vector3.new(420, 0, 40), Vector3.new(470, 0, 0) }
	for i, c in islands do
		block(structures, "Island" .. i, Vector3.new(36, 4, 36), CFrame.new(c.X, F + 43, c.Z), C.island)
		block(structures, "GrappleBar" .. i, Vector3.new(24, 3, 3), CFrame.new(c.X + 82, F + 65, c.Z), C.bar, Enum.Material.Metal, Enum.PartType.Cylinder)
	end
	---------------------------------------------------------------- speed runway (north) with high grapple posts
	-- A swing from a 65-stud post passes its low point at ~60 studs/s, above the Fireball speed the cocoons need.
	for i, x in { 400, 455 } do
		block(structures, "RunwayPost" .. i, Vector3.new(16, 3, 3), CFrame.new(x, F + 65, 148), C.bar, Enum.Material.Metal, Enum.PartType.Cylinder)
	end
	block(ground, "RunwayStripe", Vector3.new(280, 0.2, 10), CFrame.new(415, F + 0.05, 140), C.path)

	---------------------------------------------------------------- decor (collidable props)
	block(decor, "TeacupA", Vector3.new(8, 24, 24), CFrame.new(290, F + 4, -110) * CFrame.Angles(0, 0, math.pi / 2), C.teacupA, nil, Enum.PartType.Cylinder)
	block(decor, "TeacupB", Vector3.new(8, 24, 24), CFrame.new(290, F + 4, 110) * CFrame.Angles(0, 0, math.pi / 2), C.teacupB, nil, Enum.PartType.Cylinder)
	block(decor, "MushroomStem", Vector3.new(14, 5, 5), CFrame.new(550, F + 7, -135) * CFrame.Angles(0, 0, math.pi / 2), C.stem, nil, Enum.PartType.Cylinder)
	block(decor, "MushroomCap", Vector3.new(3, 18, 18), CFrame.new(550, F + 15.5, -135) * CFrame.Angles(0, 0, math.pi / 2), C.cap, nil, Enum.PartType.Cylinder)

	---------------------------------------------------------------- gathering spots (25)
	local function many(prefix, nodeType, tier, gate, list)
		for i, p in list do
			node(nodes, prefix .. i, nodeType, p, tier, gate)
		end
	end
	local y0 = F + 3
	many("tg.t0.", "node.teacup_token", 0, "touch", {
		Vector3.new(295, y0, -25), Vector3.new(295, y0, 25), Vector3.new(320, y0, -45),
		Vector3.new(320, y0, 45), Vector3.new(345, y0, -15), Vector3.new(345, y0, 15),
	})
	many("tg.t1.", "node.floating_saucer", 1, "touch", {
		Vector3.new(375, F + 12, -45), Vector3.new(375, F + 12, 45), Vector3.new(400, F + 12, -20), Vector3.new(400, F + 12, 20),
	})
	many("tg.t2.", "node.ledge_teapot", 2, "touch", {
		Vector3.new(430, F + 12, -142), Vector3.new(470, F + 12, -142), Vector3.new(510, F + 12, -142),
	})
	many("tg.t3.", "node.tower_clock", 3, "touch", {
		Vector3.new(430, F + 24, 112), Vector3.new(470, F + 24, 112), Vector3.new(510, F + 24, 112),
	})
	local isl = {}
	for _, c in islands do
		table.insert(isl, Vector3.new(c.X, F + 48, c.Z))
	end
	many("tg.t4.", "node.island_crown", 4, "touch", isl)
	many("tg.speed.", "node.glass_cocoon", 4, "speed", {
		Vector3.new(490, F + 4, 140), Vector3.new(520, F + 4, 140), Vector3.new(550, F + 4, 140),
	})
	many("tg.slam.", "node.buried_burrow", 3, "slam", {
		Vector3.new(430, F, -85), Vector3.new(470, F, -85), Vector3.new(510, F, -85),
	})

	root.Parent = world
	local parts, n = 0, 0
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") then
			parts += 1
		elseif d:IsA("Model") and d:GetAttribute("NodeType") then
			n += 1
		end
	end
	return string.format("Tea Garden built: %d parts, %d gathering spots", parts, n)
end

return B
