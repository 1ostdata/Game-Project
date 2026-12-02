-- RiverbankBuilder: a storybook riverbank at dusk, built on the creator's grey floor (Workspace.Part, 187 x 195 studs
-- at x -871..-684, z 388..583, top y 135). Run in Edit mode; rebuilding replaces it:
--   require(game.ServerStorage.WorldTools.RiverbankBuilder).build()
-- The viewer stands at the north edge looking south (toward the creator's wall, used as the backdrop):
--   u = studs from the left edge (x -871, left to right), v = studs from the viewer edge (z 583, into the scene).
-- Composition: grassy foreground bank with wildflowers and rocks, a winding river with swans and a rowboat, a stone
-- arch bridge over a back channel, a church tower with a tall spire behind red-roofed houses, a weeping willow on the
-- right, dark tree masses framing both sides, and a lilac dusk sky panel. Terrain does the ground and water; parts do
-- everything else. Decorative only: no scripts, no gameplay attributes.
local B = {}

local ORIGIN = Vector3.new(-871, 0, 583) -- (u, v) = (0, 0)
local W, D = 187, 195 -- area size along u and v
local BASE = 132 -- terrain bottom (just below the floor part's top at 135)
local WATER_TOP = 139.2

local function at(u: number, y: number, v: number): Vector3
	return Vector3.new(ORIGIN.X + u, y, ORIGIN.Z - v)
end

local rng = Random.new(1865) -- fixed seed: every rebuild looks the same

---------------------------------------------------------------- shape of the land
-- river centre line and half-width along u
local function riverCenter(u: number): number
	return 74 + 0.1 * (u - 90) + 7 * math.sin(u / 28)
end
local function riverHalf(u: number): number
	return 27 + 5 * math.sin(u / 37 + 1)
end
-- back channel under the bridge, running away from the viewer on the left
local CHANNEL_U, CHANNEL_HALF, CHANNEL_END = 40, 9, 160

local function isWater(u: number, v: number): boolean
	if u < 14 then
		return false
	end
	if math.abs(v - riverCenter(u)) < riverHalf(u) then
		return true
	end
	if math.abs(u - CHANNEL_U) < CHANNEL_HALF and v > riverCenter(u) and v < CHANNEL_END then
		return true
	end
	return false
end

-- grass height: the near bank rises a little toward the viewer, the far bank toward the town
local function groundTop(u: number, v: number): number
	local c = riverCenter(u)
	local h
	if v < c then
		h = 140.5 + math.clamp((c - riverHalf(u) - v) * 0.02, 0, 1.2)
	else
		h = 140.5 + math.clamp((v - c - riverHalf(u)) * 0.03, 0, 3.5)
	end
	return h + 0.6 * math.sin(u / 9) * math.cos(v / 11)
end
B.groundTop = groundTop

---------------------------------------------------------------- part helpers
local function part(parent, props)
	local p = Instance.new("Part")
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Material = Enum.Material.SmoothPlastic
	for k, v in props do
		p[k] = v
	end
	p.Parent = parent
	return p
end
-- a sphere, or an ellipsoid when size is a non-uniform Vector3 (Ball parts are always round, so ellipsoids use a
-- block with a sphere mesh)
local function ball(parent, pos: Vector3, size, color: Color3, props)
	local s = if typeof(size) == "Vector3" then size else Vector3.one * size
	local p
	if s.X == s.Y and s.Y == s.Z then
		p = part(parent, { Shape = Enum.PartType.Ball, Size = s, Position = pos, Color = color })
	else
		p = part(parent, { Size = s, Position = pos, Color = color })
		local mesh = Instance.new("SpecialMesh")
		mesh.MeshType = Enum.MeshType.Sphere
		mesh.Parent = p
	end
	for k, v in props or {} do
		p[k] = v
	end
	return p
end
local function block(parent, cf: CFrame, size: Vector3, color: Color3, props)
	local p = part(parent, { Size = size, CFrame = cf, Color = color })
	for k, v in props or {} do
		p[k] = v
	end
	return p
end
local function wedge(parent, cf: CFrame, size: Vector3, color: Color3, props)
	local p = Instance.new("WedgePart")
	p.Anchored = true
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props or {} do
		p[k] = v
	end
	p.Parent = parent
	return p
end
local function vcyl(parent, base: Vector3, height: number, d: number, color: Color3, props)
	local p = part(parent, {
		Shape = Enum.PartType.Cylinder, Size = Vector3.new(height, d, d), Color = color,
		CFrame = CFrame.new(base + Vector3.new(0, height / 2, 0)) * CFrame.Angles(0, 0, math.rad(90)),
	})
	for k, v in props or {} do
		p[k] = v
	end
	return p
end
-- the real terrain surface at (u, v): props sit on what was actually built (terrain smooths the column heights)
local function surfaceY(u: number, v: number, onWater: boolean?): number
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { workspace.Terrain }
	params.IgnoreWater = not onWater
	local p = at(u, 200, v)
	local hit = workspace:Raycast(p, Vector3.new(0, -100, 0), params)
	return if hit then hit.Position.Y else groundTop(u, v)
end

local function shade(c: Color3, k: number): Color3
	return Color3.new(math.clamp(c.R * k, 0, 1), math.clamp(c.G * k, 0, 1), math.clamp(c.B * k, 0, 1))
end
local function jitter(c: Color3, amount: number): Color3
	return shade(c, 1 + (rng:NextNumber() - 0.5) * amount)
end

---------------------------------------------------------------- terrain
local function buildTerrain()
	local T = workspace.Terrain
	-- short painted-looking grass: 3D grass blades would hide the river and flowers. This is a map-wide terrain
	-- setting; this scene is the only terrain in the place (checked when it was built).
	T.Decoration = false
	-- painted palette: green, reflective water and a warm grass green (also map-wide, same reason as above)
	T.WaterColor = Color3.fromRGB(78, 112, 84)
	T.WaterReflectance = 0.7
	T.WaterTransparency = 0.35
	T.WaterWaveSize = 0.05
	T.WaterWaveSpeed = 4
	T:SetMaterialColor(Enum.Material.Grass, Color3.fromRGB(92, 146, 62))
	T:SetMaterialColor(Enum.Material.Mud, Color3.fromRGB(78, 70, 52))
	-- clear the area first
	T:FillBlock(CFrame.new(at(W / 2, 150, D / 2)), Vector3.new(W + 8, 40, D + 8), Enum.Material.Air)
	local n = 0
	for u = 2, W + 1, 4 do
		for v = 2, D + 1, 4 do
			local p = at(u, 0, v)
			if isWater(u, v) then
				T:FillBlock(CFrame.new(p.X, (BASE + 136) / 2, p.Z), Vector3.new(4, 136 - BASE, 4), Enum.Material.Mud)
				T:FillBlock(CFrame.new(p.X, (136 + WATER_TOP) / 2, p.Z), Vector3.new(4, WATER_TOP - 136, 4), Enum.Material.Water)
			else
				local top = groundTop(u, v)
				T:FillBlock(CFrame.new(p.X, (BASE + top) / 2, p.Z), Vector3.new(4, top - BASE, 4), Enum.Material.Grass)
			end
			n += 1
			if n % 300 == 0 then
				task.wait()
			end
		end
	end
	-- soft mud lip along the river edges
	for u = 2, W - 2, 4 do
		for _, side in { -1, 1 } do
			local v = riverCenter(u) + side * (riverHalf(u) + 1)
			if u > 14 and v > 2 and v < D - 2 and not isWater(u, v) then
				local p = at(u, 0, v)
				T:FillBlock(CFrame.new(p.X, 138.5, p.Z), Vector3.new(4, 2, 3), Enum.Material.Mud)
			end
		end
	end
	-- terrain material colours are a map-wide setting, so they are left at their defaults here
end

---------------------------------------------------------------- the stone arch bridge (over the back channel)
local STONE = Color3.fromRGB(196, 172, 140)
local function buildBridge(folder)
	local m = Instance.new("Model")
	m.Name = "ArchBridge"
	local cu, cv = CHANNEL_U, 128
	local radius, ring = 11, 2.4
	local springY = 137.5
	local deckY = springY + radius + ring + 1.2
	local depth = 9
	local mat = { Material = Enum.Material.Cobblestone }
	-- piers / abutments
	for _, side in { -1, 1 } do
		local pu = cu + side * (radius + ring + 6)
		block(m, CFrame.new(at(pu, (springY - 4 + deckY) / 2, cv)), Vector3.new(12, deckY - springY + 4, depth), STONE, mat)
	end
	-- arch ring
	local segs = 18
	for i = 0, segs - 1 do
		local a0, a1 = math.pi * i / segs, math.pi * (i + 1) / segs
		local am = (a0 + a1) / 2
		local r = radius + ring / 2
		local pos = at(cu + math.cos(am) * r, springY + math.sin(am) * r, cv)
		local len = 2 * r * math.sin((a1 - a0) / 2) + 0.15
		block(m, CFrame.new(pos) * CFrame.Angles(0, 0, am + math.pi / 2), Vector3.new(len, ring, depth),
			jitter(shade(STONE, 0.92), 0.08), mat)
	end
	-- spandrel walls between the ring and the deck
	for du = -(radius + ring), radius + ring, 1 do
		local inside = math.abs(du) <= radius + ring
		local archTop = if inside then springY + math.sqrt(math.max((radius + ring) ^ 2 - du * du, 0)) else springY
		local h = deckY - archTop
		if h > 0.2 then
			block(m, CFrame.new(at(cu + du, archTop + h / 2, cv)), Vector3.new(1.02, h, depth), STONE, mat)
		end
	end
	-- deck, parapets and a hint of a path leading off on both banks
	local span = 2 * (radius + ring + 12)
	block(m, CFrame.new(at(cu, deckY + 0.5, cv)), Vector3.new(span, 1, depth + 0.6), shade(STONE, 1.03), mat)
	for _, s in { -1, 1 } do
		block(m, CFrame.new(at(cu, deckY + 2, cv + s * (depth / 2))), Vector3.new(span, 2.6, 1), shade(STONE, 0.95), mat)
	end
	m.Parent = folder
end

---------------------------------------------------------------- houses, tower and spire
local function house(m, u: number, v: number, w: number, d: number, h: number, wall: Color3, roof: Color3)
	local g = groundTop(u, v)
	block(m, CFrame.new(at(u, g + h / 2, v)), Vector3.new(w, h, d), wall, { Material = Enum.Material.Brick })
	-- gable roof: two wedges meeting at the ridge (ridge along u)
	local rh = d * 0.55
	local cf = CFrame.new(at(u, g + h + rh / 2, v))
	wedge(m, cf * CFrame.new(0, 0, d / 4) * CFrame.Angles(0, math.pi, 0), Vector3.new(w + 1, rh, d / 2 + 0.6), roof, { Material = Enum.Material.Slate })
	wedge(m, cf * CFrame.new(0, 0, -d / 4), Vector3.new(w + 1, rh, d / 2 + 0.6), roof, { Material = Enum.Material.Slate })
	if rng:NextNumber() < 0.7 then
		block(m, CFrame.new(at(u + w * 0.3, g + h + rh * 0.9, v)), Vector3.new(1.4, 3, 1.4), shade(wall, 0.8))
	end
end

local function spireTiers(m, top: Vector3, baseWidth: number, height: number, color: Color3, tiers: number)
	for i = 0, tiers - 1 do
		local f0 = i / tiers
		local w = baseWidth * (1 - f0) + 0.25
		local h = height / tiers
		block(m, CFrame.new(top + Vector3.new(0, i * h + h / 2, 0)) * CFrame.Angles(0, math.rad(45), 0),
			Vector3.new(w, h + 0.05, w), jitter(color, 0.05), { Material = Enum.Material.Slate })
	end
end

local function buildTown(folder)
	local m = Instance.new("Model")
	m.Name = "Town"
	local wallC = Color3.fromRGB(150, 92, 72)
	local roofC = Color3.fromRGB(176, 72, 52)
	local spots = {
		{ 52, 168, 16, 10, 9 }, { 68, 174, 14, 10, 11 }, { 104, 170, 12, 9, 8 }, { 118, 176, 16, 10, 10 },
		{ 60, 186, 18, 9, 12 }, { 96, 186, 14, 9, 13 }, { 128, 186, 12, 9, 9 }, { 78, 188, 12, 8, 14 },
	}
	for _, s in spots do
		house(m, s[1], s[2], s[3], s[4], s[5], jitter(wallC, 0.15), jitter(roofC, 0.12))
	end
	-- the church tower
	local tu, tv = 88, 172
	local g = groundTop(tu, tv)
	local towerC = Color3.fromRGB(190, 176, 148)
	local tw, th = 12, 46
	block(m, CFrame.new(at(tu, g + th / 2, tv)), Vector3.new(tw, th, tw), towerC, { Material = Enum.Material.Limestone })
	-- buttress lines and belfry openings on the face toward the viewer
	for _, du in { -tw / 2, tw / 2 } do
		block(m, CFrame.new(at(tu + du, g + th / 2, tv - tw / 2)), Vector3.new(1.4, th, 1.4), shade(towerC, 0.9), { Material = Enum.Material.Limestone })
	end
	for i, dy in { th - 9, th - 16 } do
		for _, du in { -2.4, 2.4 } do
			block(m, CFrame.new(at(tu + du, g + dy, tv - tw / 2 - 0.05)), Vector3.new(1.6, if i == 1 then 5 else 3.5, 0.3), Color3.fromRGB(70, 60, 64))
		end
	end
	-- clock face
	local clock = part(m, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.4, 5.6, 5.6), Color = Color3.fromRGB(232, 226, 206),
		CFrame = CFrame.new(at(tu, g + th - 24, tv - tw / 2 - 0.15)) * CFrame.Angles(0, math.rad(90), 0) })
	clock.Name = "ClockFace"
	block(m, CFrame.new(at(tu, g + th - 23.2, tv - tw / 2 - 0.4)), Vector3.new(0.3, 1.8, 0.15), Color3.fromRGB(50, 40, 40))
	block(m, CFrame.new(at(tu + 0.7, g + th - 24, tv - tw / 2 - 0.4)), Vector3.new(1.5, 0.3, 0.15), Color3.fromRGB(50, 40, 40))
	-- parapet, corner pinnacles and the tall spire
	block(m, CFrame.new(at(tu, g + th + 1, tv)), Vector3.new(tw + 1.2, 2, tw + 1.2), shade(towerC, 0.95), { Material = Enum.Material.Limestone })
	for _, du in { -tw / 2, tw / 2 } do
		for _, dv in { -tw / 2, tw / 2 } do
			spireTiers(m, at(tu + du, g + th + 2, tv + dv), 2.2, 9, shade(towerC, 0.92), 6)
		end
	end
	spireTiers(m, at(tu, g + th + 2, tv), 8.5, 42, Color3.fromRGB(176, 162, 138), 16)
	-- a smaller spire further back on the left
	spireTiers(m, at(66, groundTop(66, 180) + 14, 180), 3, 16, Color3.fromRGB(150, 110, 96), 8)
	block(m, CFrame.new(at(66, groundTop(66, 180) + 7, 180)), Vector3.new(4, 14, 4), Color3.fromRGB(150, 98, 82), { Material = Enum.Material.Brick })
	m.Parent = folder
end

---------------------------------------------------------------- trees, willow and bushes
local function clusterTree(m, u: number, v: number, trunkH: number, crown: number, color: Color3, lumps: number)
	local g = groundTop(u, v)
	vcyl(m, at(u, g, v), trunkH + crown * 0.3, math.max(1.2, crown * 0.14), Color3.fromRGB(78, 58, 44))
	local cy = g + trunkH + crown * 0.5
	for i = 1, lumps do
		local a = rng:NextNumber() * math.pi * 2
		local r = rng:NextNumber() * crown * 0.45
		local s = crown * (0.55 + rng:NextNumber() * 0.45)
		ball(m, at(u + math.cos(a) * r, cy + (rng:NextNumber() - 0.3) * crown * 0.5, v + math.sin(a) * r),
			s, jitter(color, 0.25), { Material = Enum.Material.Grass, CastShadow = true })
	end
end

local function willow(m, u: number, v: number)
	local g = groundTop(u, v)
	local trunkC = Color3.fromRGB(86, 70, 52)
	vcyl(m, at(u, g, v), 22, 3, trunkC)
	for _, a in { 0.5, 2.3, 4.2 } do -- main limbs
		block(m, CFrame.new(at(u + math.cos(a) * 3, g + 22, v + math.sin(a) * 3)) * CFrame.Angles(math.cos(a) * 0.6, 0, math.sin(a) * 0.6),
			Vector3.new(1.4, 9, 1.4), trunkC)
	end
	local light, mid = Color3.fromRGB(150, 180, 74), Color3.fromRGB(104, 150, 64)
	-- dome
	for i = 1, 14 do
		local a = rng:NextNumber() * math.pi * 2
		local r = rng:NextNumber() * 9
		ball(m, at(u + math.cos(a) * r, g + 27 + rng:NextNumber() * 6, v + math.sin(a) * r), 12 + rng:NextNumber() * 6,
			jitter(if i % 2 == 0 then light else mid, 0.15), { Material = Enum.Material.Grass })
	end
	-- hanging curtains: flat leaf panels round the crown, facing outward, in two overlapping rings, so the willow
	-- reads as a draped mass of foliage rather than separate sticks
	local strands = Instance.new("Folder")
	strands.Name = "Strands"
	for ring = 1, 2 do
		local count = if ring == 1 then 34 else 44
		local radius = if ring == 1 then 11 else 15
		for i = 1, count do
			local a = (i / count) * math.pi * 2 + rng:NextNumber() * 0.12
			local len = (if ring == 1 then 20 else 16) + rng:NextNumber() * 8
			local topY = g + 30 - ring * 2 + rng:NextNumber() * 4
			local top = at(u + math.cos(a) * radius, topY, v + math.sin(a) * radius)
			-- face outward (panel normal along the radius), lean out a little at the bottom
			local cf = CFrame.lookAt(top, top + Vector3.new(math.cos(a), 0, -math.sin(a)))
				* CFrame.Angles(math.rad(-6 - rng:NextNumber() * 6), 0, 0) * CFrame.new(0, -len / 2, 0)
			block(strands, cf, Vector3.new(3.2 + rng:NextNumber() * 1.6, len, 0.3),
				jitter(if (i + ring) % 3 == 0 then light else mid, 0.25),
				{ CanCollide = false, CanQuery = false, CanTouch = false, Material = Enum.Material.Grass })
		end
	end
	for i = 1, 60 do -- a few fine trailing strands in front of the curtains
		local a = rng:NextNumber() * math.pi * 2
		local r = 13 + rng:NextNumber() * 5
		local topY = g + 24 + rng:NextNumber() * 9
		local len = 10 + rng:NextNumber() * 16
		local outward = 0.06 + rng:NextNumber() * 0.08
		local top = at(u + math.cos(a) * r, topY, v + math.sin(a) * r)
		local cf = CFrame.new(top) * CFrame.Angles(math.sin(a) * outward, 0, -math.cos(a) * outward) * CFrame.new(0, -len / 2, 0)
		block(strands, cf, Vector3.new(0.3, len, 0.2), jitter(if i % 3 == 0 then light else mid, 0.3),
			{ CanCollide = false, CanQuery = false, CanTouch = false, Material = Enum.Material.Grass })
	end
	strands.Parent = m
end

local function buildTrees(folder)
	local m = Instance.new("Model")
	m.Name = "Trees"
	local dark = Color3.fromRGB(38, 66, 46)
	local deep = Color3.fromRGB(46, 84, 52)
	local yellowGreen = Color3.fromRGB(150, 182, 66)
	local midGreen = Color3.fromRGB(86, 140, 70)
	-- left frame: a big dark mass from the foreground back to the bridge
	for _, t in { { 6, 40, 4, 26 }, { 10, 66, 6, 30 }, { 4, 92, 8, 28 }, { 14, 112, 10, 22 }, { 2, 18, 2, 20 } } do
		clusterTree(m, t[1], t[2], t[3], t[4], dark, 9)
	end
	-- right frame: tall dark trees behind the willow
	for _, t in { { 178, 150, 10, 34 }, { 168, 172, 12, 32 }, { 184, 110, 8, 28 }, { 150, 184, 14, 28 }, { 182, 74, 6, 26 }, { 178, 44, 4, 22 } } do
		clusterTree(m, t[1], t[2], t[3], t[4], deep, 9)
	end
	-- the bright bushes behind the bridge, between the town and the river
	for i = 1, 12 do
		local u = 58 + i * 6 + rng:NextNumber() * 4
		local v = 124 + rng:NextNumber() * 14
		local g = groundTop(u, v)
		ball(m, at(u, g + 3 + rng:NextNumber() * 3, v), 9 + rng:NextNumber() * 7, jitter(yellowGreen, 0.2), { Material = Enum.Material.Grass })
	end
	for _, t in { { 112, 144, 6, 16 }, { 128, 150, 8, 18 }, { 54, 146, 6, 14 } } do
		clusterTree(m, t[1], t[2], t[3], t[4], midGreen, 6)
	end
	-- back row above the roofs
	for i = 0, 9 do
		clusterTree(m, 30 + i * 15 + rng:NextNumber() * 6, 191, 10, 14 + rng:NextNumber() * 6, jitter(midGreen, 0.2), 4)
	end
	willow(m, 146, 126)
	m.Parent = folder
end

---------------------------------------------------------------- water life, boat, rocks, reeds, flowers
local function swan(m, u: number, v: number, facing: number)
	local white = Color3.fromRGB(246, 246, 250)
	local base = CFrame.new(at(u, surfaceY(u, v, true) + 0.5, v)) * CFrame.Angles(0, facing, 0)
	local body = ball(m, Vector3.zero, Vector3.new(3.4, 1.6, 2), white)
	body.CFrame = base
	ball(m, Vector3.zero, Vector3.new(1.6, 1.2, 1.6), white).CFrame = base * CFrame.new(-1.4, 0.4, 0) -- tail
	local neck = { { 1.3, 0.9 }, { 1.6, 1.8 }, { 1.6, 2.7 }, { 1.4, 3.4 } }
	for _, n in neck do
		ball(m, Vector3.zero, 0.7, white).CFrame = base * CFrame.new(n[1], n[2], 0)
	end
	ball(m, Vector3.zero, 0.9, white).CFrame = base * CFrame.new(1.7, 3.6, 0)
	block(m, base * CFrame.new(2.35, 3.5, 0), Vector3.new(0.8, 0.3, 0.3), Color3.fromRGB(240, 140, 40))
end

local function rowboat(m, u: number, v: number, yaw: number)
	local wood = Color3.fromRGB(150, 72, 52)
	local inner = Color3.fromRGB(122, 56, 42)
	local base = CFrame.new(at(u, surfaceY(u, v, true) + 0.15, v)) * CFrame.Angles(0, yaw, 0)
	local mat = { Material = Enum.Material.WoodPlanks }
	block(m, base, Vector3.new(15, 0.5, 4.6), inner, mat)
	for _, s in { -1, 1 } do
		block(m, base * CFrame.new(0, 1, s * 2.4) * CFrame.Angles(s * 0.25, 0, 0), Vector3.new(15, 2.2, 0.4), wood, mat)
	end
	block(m, base * CFrame.new(-7.6, 1, 0), Vector3.new(0.4, 2.2, 5.2), wood, mat) -- square stern
	wedge(m, base * CFrame.new(9, 0.9, 0) * CFrame.Angles(0, math.rad(-90), 0), Vector3.new(5.2, 2.4, 3.4), wood, mat) -- bow
	for _, x in { -4, 0.5, 4.5 } do
		block(m, base * CFrame.new(x, 1.1, 0), Vector3.new(1.4, 0.3, 4.6), wood, mat) -- seats
	end
end

local function buildDetails(folder)
	local m = Instance.new("Model")
	m.Name = "Details"
	swan(m, 98, riverCenter(98) + 2, math.rad(-170))
	swan(m, 104, riverCenter(104) + 3, math.rad(-150))
	rowboat(m, 120, riverCenter(120) - riverHalf(120) + 9, math.rad(14))
	-- rocks in the right foreground (inside the painting-view frame)
	local rockC = Color3.fromRGB(150, 150, 162)
	for _, r in { { 128, 14, 12, 5, 9 }, { 138, 22, 10, 4.5, 8 }, { 133, 30, 7, 3.5, 6 }, { 144, 10, 8, 3.5, 7 } } do
		local g = surfaceY(r[1], r[2])
		ball(m, at(r[1], g + r[4] * 0.25, r[2]), Vector3.new(r[3], r[4], r[5]), jitter(rockC, 0.12), { Material = Enum.Material.Rock })
	end
	-- reeds by the boat and along the near bank
	local reeds = Instance.new("Folder")
	reeds.Name = "Reeds"
	for i = 1, 36 do
		local u = 132 + rng:NextNumber() * 34 -- beside the boat, not in front of it
		local v = riverCenter(u) - riverHalf(u) + rng:NextNumber() * 4 - 1
		local h = 3 + rng:NextNumber() * 4
		block(reeds, CFrame.new(at(u, surfaceY(u, v, true) + h / 2 - 0.5, v)) * CFrame.Angles(rng:NextNumber() * 0.3 - 0.15, 0, rng:NextNumber() * 0.3 - 0.15),
			Vector3.new(0.15, h, 0.15), jitter(Color3.fromRGB(56, 96, 48), 0.25), { CanCollide = false, CanQuery = false, CanTouch = false })
	end
	reeds.Parent = m
	-- wildflowers: dense on the near bank, a scattering on the far bank
	local flowers = Instance.new("Folder")
	flowers.Name = "Flowers"
	local petals = { Color3.fromRGB(244, 244, 250), Color3.fromRGB(196, 214, 250), Color3.fromRGB(214, 236, 252), Color3.fromRGB(250, 236, 196) }
	local placed = 0
	while placed < 460 do
		local u = rng:NextNumber() * (W - 6) + 3
		local v = rng:NextNumber() * (D - 6) + 3
		local nearBank = v < riverCenter(u) - riverHalf(u)
		local keep = not isWater(u, v) and (nearBank or rng:NextNumber() < 0.25)
		if keep then
			placed += 1
			local d = 0.8 + rng:NextNumber() * 0.7
			part(flowers, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.15, d, d), Color = petals[rng:NextInteger(1, #petals)],
				CFrame = CFrame.new(at(u, surfaceY(u, v) + 0.1, v)) * CFrame.Angles(0, 0, math.rad(90)),
				CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false })
		end
	end
	flowers.Parent = m
	-- a yellow butterfly resting in the foreground grass
	local bu, bv = 58, 20
	local by = surfaceY(bu, bv) + 0.5
	local yellow = Color3.fromRGB(250, 196, 40)
	for _, s in { -1, 1 } do
		local wing = ball(m, Vector3.zero, Vector3.new(1.8, 0.1, 1.3), yellow, { CanCollide = false })
		wing.CFrame = CFrame.new(at(bu + s * 0.95, by + 0.25, bv)) * CFrame.Angles(0, 0, s * 0.35)
		ball(m, Vector3.zero, 0.35, Color3.fromRGB(150, 40, 30), { CanCollide = false }).CFrame = CFrame.new(at(bu + s * 1.1, by + 0.35, bv))
	end
	block(m, CFrame.new(at(bu, by + 0.1, bv)), Vector3.new(0.25, 0.25, 1.2), Color3.fromRGB(110, 60, 30), { CanCollide = false })
	m.Parent = folder
end

---------------------------------------------------------------- dusk sky panel (in front of the creator's wall)
local function buildSky(folder)
	local panel = part(folder, {
		Name = "DuskSky", Size = Vector3.new(420, 230, 0.4), CFrame = CFrame.new(at(W / 2, 135 + 115, D - 2)),
		Color = Color3.fromRGB(176, 150, 214), CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false,
	})
	local sg = Instance.new("SurfaceGui")
	sg.Face = Enum.NormalId.Back -- faces the viewer (+Z)
	sg.LightInfluence = 0
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 8
	local sky = Instance.new("Frame")
	sky.Size = UDim2.fromScale(1, 1)
	sky.BorderSizePixel = 0
	sky.BackgroundColor3 = Color3.new(1, 1, 1)
	local grad = Instance.new("UIGradient")
	grad.Rotation = 90
	grad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(150, 124, 210)),
		ColorSequenceKeypoint.new(0.55, Color3.fromRGB(186, 148, 222)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(222, 176, 220)),
	})
	grad.Parent = sky
	sky.Parent = sg
	-- long soft cloud streaks
	for i = 1, 9 do
		local c = Instance.new("Frame")
		c.BorderSizePixel = 0
		c.BackgroundColor3 = Color3.fromRGB(226, 196, 236)
		c.BackgroundTransparency = 0.45 + rng:NextNumber() * 0.25
		c.Size = UDim2.fromScale(0.2 + rng:NextNumber() * 0.3, 0.025 + rng:NextNumber() * 0.02)
		c.Position = UDim2.fromScale(rng:NextNumber() * 0.8, 0.05 + rng:NextNumber() * 0.45)
		local cr = Instance.new("UICorner")
		cr.CornerRadius = UDim.new(1, 0)
		cr.Parent = c
		c.Parent = sky
	end
	sg.Parent = panel
end

---------------------------------------------------------------- entry point
function B.build()
	-- the creator's floor and wall were unanchored; anchor them so the scene stays put when the game runs
	for _, c in workspace:GetChildren() do
		if c:IsA("BasePart") and c.Name == "Part" and c.Position.X < -680 and c.Position.X > -880 then
			c.Anchored = true
		end
	end
	local world = workspace:FindFirstChild("World") or workspace
	local old = world:FindFirstChild("Riverbank")
	if old then
		old:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "Riverbank"
	buildTerrain()
	task.wait()
	buildSky(folder)
	buildBridge(folder)
	task.wait()
	buildTown(folder)
	task.wait()
	buildTrees(folder)
	task.wait()
	buildDetails(folder)
	folder.Parent = world
	return folder
end

-- camera position and target that frame the scene like the painting (used for screenshots)
B.VIEW = { eye = at(W / 2, 168, -18), target = at(W / 2 - 4, 146, 120) }

return B
