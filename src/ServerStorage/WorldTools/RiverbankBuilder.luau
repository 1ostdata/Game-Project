-- RiverbankBuilder: a storybook riverbank at dusk on the creator's grey floor (Workspace.Part, 187 x 195 studs at
-- x -871..-684, z 388..583, top y 135). Run in Edit mode; rebuilding replaces it:
--   require(game.ServerStorage.WorldTools.RiverbankBuilder).build()
--   require(game.ServerStorage.WorldTools.RiverbankBuilder).view()   -- put the Studio camera on the saved view
--
-- Composed for one camera (B.CAMERA, FOV 50, saved as Workspace.World.Riverbank.RiverbankView). The reference frame is
-- the painted area of the target image (aspect 1.32). Landmarks are placed from their screen positions in that frame:
-- S(sx, sy, v) turns a screen point plus a depth into a world point and G(sx, sy, y) turns a screen point plus a height
-- into a ground point. The shoreline is drawn in screen space (NEAR / FAR below) and converted to terrain, so the
-- composition matches the reference from the saved camera while the whole area stays walkable 3D terrain.
--   sx: 0 = left edge of the frame, 1 = right edge.  sy: 0 = top, 1 = bottom.
--   u = studs from the floor's left edge (x -871), v = studs from the viewer edge (z 583) into the scene.
local B = {}

local ORIGIN = Vector3.new(-871, 0, 583)
local W, D = 187, 195
local EXT = 48 -- terrain also covers this far beyond the floor's sides (no baseplate visible from the view)
local BASE = 132
local WATER = 139.2

B.FOV = 50
B.ASPECT = 1.32 -- painted area of the reference image
local EYE = Vector3.new(ORIGIN.X + 93.5, 148, ORIGIN.Z - 6)
local CAM = CFrame.new(EYE) * CFrame.Angles(math.rad(-2.8), 0, 0)
B.CAMERA = CAM
local TAN_V = math.tan(math.rad(B.FOV / 2))
local TAN_H = TAN_V * B.ASPECT

local rng = Random.new(1865)

local function at(u: number, y: number, v: number): Vector3
	return Vector3.new(ORIGIN.X + u, y, ORIGIN.Z - v)
end
local function uvOf(p: Vector3): (number, number)
	return p.X - ORIGIN.X, ORIGIN.Z - p.Z
end

---------------------------------------------------------------- camera maths
local function ray(sx: number, sy: number): Vector3
	return CAM:VectorToWorldSpace(Vector3.new((sx * 2 - 1) * TAN_H, (1 - sy * 2) * TAN_V, -1))
end
-- screen point at depth v (world z plane) -> world point
local function S(sx: number, sy: number, v: number): Vector3
	local d = ray(sx, sy)
	local t = ((ORIGIN.Z - v) - EYE.Z) / d.Z
	return EYE + d * t
end
-- screen point on the horizontal plane at height y -> world point
local function G(sx: number, sy: number, y: number): Vector3
	local d = ray(sx, sy)
	local t = (y - EYE.Y) / d.Y
	return EYE + d * t
end
-- world point -> screen point in the reference frame (nil if behind the camera)
function B.project(p: Vector3): (number?, number?)
	local r = CAM:PointToObjectSpace(p)
	if r.Z > -0.05 then
		return nil, nil
	end
	return (r.X / (-r.Z * TAN_H) + 1) / 2, (1 - r.Y / (-r.Z * TAN_V)) / 2
end
-- a width given as a fraction of the frame, at depth v, in studs
local function widthAt(frac: number, v: number): number
	return frac * 2 * TAN_H * (v - (ORIGIN.Z - EYE.Z))
end

---------------------------------------------------------------- shoreline in screen space
local function pw(points, x: number): number
	if x <= points[1][1] then
		return points[1][2]
	end
	for i = 2, #points do
		local a, b = points[i - 1], points[i]
		if x <= b[1] then
			return a[2] + (b[2] - a[2]) * (x - a[1]) / (b[1] - a[1])
		end
	end
	return points[#points][2]
end
-- far waterline (sy) along the frame, and the near shore: land is below NEAR, water between FAR and NEAR
local FAR = { { -1, 0.535 }, { 0.55, 0.535 }, { 0.62, 0.552 }, { 2, 0.552 } }
local NEAR = {
	{ -1, 0.5 }, { 0.13, 0.5 }, -- left: the bank under the dark trees reaches back to the bridge
	{ 0.155, 0.745 }, { 0.32, 0.663 }, -- the grassy wedge's straight edge
	{ 0.37, 0.835 }, { 0.62, 0.845 }, -- water fills the lower middle
	{ 0.80, 0.80 }, { 0.92, 0.72 }, { 0.965, 0.6 }, { 2, 0.6 }, -- boat bank, rocks, narrow planted edge on the right
}
local function farLine(sx: number): number
	return pw(FAR, sx) + 0.004 * math.sin(sx * 23)
end
local function nearLine(sx: number): number
	return pw(NEAR, sx)
end

-- the back channel under the bridge (world rectangle, computed from the bridge's screen position)
local BRIDGE = (function()
	local base = G(0.22, 0.535, WATER)
	local _, vb = uvOf(base)
	local l = uvOf(S(0.165, 0.5, vb))
	local r = uvOf(S(0.275, 0.5, vb))
	return { v = vb, chU0 = l, chU1 = r }
end)()

local function classify(u: number, v: number): string
	if u > BRIDGE.chU0 and u < BRIDGE.chU1 and v > BRIDGE.v - 8 and v < BRIDGE.v + 46 then
		return "water"
	end
	local sx, sy = B.project(at(u, WATER, v))
	if not sx then
		return "near"
	end
	if sy > nearLine(sx) then
		return "near"
	end
	if sy > farLine(sx) then
		return "water"
	end
	return "far"
end
B.classify = classify

-- The near bank in front of the camera is built from parts traced along the exact shoreline (terrain's 4-stud cells
-- look like stair steps this close). Under it the terrain is shallow water, so the parts' edge is the shore.
local SLAB_SX0, SLAB_TOP = 0.135, 140.1 -- from the left shore under the bridge round to the right edge
local SLAB_LEFT, SLAB_LEFT_SY = -0.2, 0.575 -- the bank also covers the left wedge, over land terrain, out to here
local function underSlab(u: number, v: number): boolean
	local sx, sy = B.project(at(u, WATER, v))
	return sx ~= nil and sx >= SLAB_SX0 and sy > 0.55 and classify(u, v) == "near"
end
-- the left wedge of the bank, where the parts lie over land terrain (kept below them)
local function underLeftWedge(u: number, v: number): boolean
	local sx, sy = B.project(at(u, SLAB_TOP, v))
	return sx ~= nil and sx >= SLAB_LEFT - 0.05 and sx < SLAB_SX0 + 0.02 and sy > SLAB_LEFT_SY + 0.005
end
local function terrainKind(u: number, v: number): string
	if underSlab(u, v) then
		return "water"
	end
	return classify(u, v)
end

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
local function shade(c: Color3, k: number): Color3
	return Color3.new(math.clamp(c.R * k, 0, 1), math.clamp(c.G * k, 0, 1), math.clamp(c.B * k, 0, 1))
end
local function jitter(c: Color3, amount: number): Color3
	return shade(c, 1 + (rng:NextNumber() - 0.5) * amount)
end
local FOLIAGE = { CanCollide = false, CanTouch = false, Material = Enum.Material.Grass }
local SOFT = { CanCollide = false, CanQuery = false, CanTouch = false }

-- the real terrain surface (after the terrain is built)
local function surfaceY(u: number, v: number, onWater: boolean?): number
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { workspace.Terrain }
	params.IgnoreWater = not onWater
	local hit = workspace:Raycast(at(u, 220, v), Vector3.new(0, -120, 0), params)
	return if hit then hit.Position.Y else 140
end

---------------------------------------------------------------- palette (light and depth)
local C = {
	nearGrass = Color3.fromRGB(30, 64, 38), -- dark foreground
	farGrass = Color3.fromRGB(150, 182, 66), -- sunlit far bank
	shadeGround = Color3.fromRGB(32, 60, 38), -- under the willow and dark trees
	mud = Color3.fromRGB(58, 54, 42),
	water = Color3.fromRGB(64, 98, 78),
	stone = Color3.fromRGB(198, 176, 140),
	stoneDark = Color3.fromRGB(150, 128, 100),
	tower = Color3.fromRGB(196, 182, 150),
	roof = Color3.fromRGB(184, 74, 52),
	houseWall = Color3.fromRGB(150, 96, 74),
	sunlitShrub = Color3.fromRGB(176, 196, 72),
	shrubShade = Color3.fromRGB(104, 146, 58),
	midTree = Color3.fromRGB(92, 146, 70),
	darkTree = Color3.fromRGB(42, 82, 56),
	veryDark = Color3.fromRGB(26, 52, 38),
	willowLight = Color3.fromRGB(156, 190, 74),
	willowMid = Color3.fromRGB(102, 150, 62),
	willowDeep = Color3.fromRGB(46, 86, 46),
	boat = Color3.fromRGB(168, 74, 54),
	boatInside = Color3.fromRGB(196, 96, 66),
	rock = Color3.fromRGB(160, 158, 172),
}

---------------------------------------------------------------- terrain
local function buildTerrain()
	local T = workspace.Terrain
	-- map-wide terrain settings; this scene is the only terrain in the place (checked when it was built)
	T.Decoration = false
	T.WaterColor = C.water
	T.WaterReflectance = 0.45
	T.WaterTransparency = 0.3
	T.WaterWaveSize = 0.03
	T.WaterWaveSpeed = 2
	T:SetMaterialColor(Enum.Material.LeafyGrass, shade(C.nearGrass, 0.85)) -- terrain renders lighter than parts
	T:SetMaterialColor(Enum.Material.Grass, C.farGrass)
	T:SetMaterialColor(Enum.Material.Ground, C.shadeGround)
	T:SetMaterialColor(Enum.Material.Mud, C.mud)
	T:FillBlock(CFrame.new(at(W / 2, 150, D / 2)), Vector3.new(W + 2 * EXT + 8, 44, D + 24), Enum.Material.Air)
	-- classify every 4-stud column first, so shores can be smoothed against their neighbours
	local cols, keys = {}, {}
	for u = -EXT + 2, W + EXT, 4 do
		for v = -6, D + 1, 4 do
			local k = u .. "," .. v
			cols[k] = terrainKind(u, v)
			table.insert(keys, { u = u, v = v, k = k })
		end
	end
	local willowAt = at(130, 0, 102)
	local n = 0
	for _, c in keys do
		local u, v, kind = c.u, c.v, cols[c.k]
		local p = at(u, 0, v)
		if kind == "water" then
			local shallow = false
			for _, d in { { 4, 0 }, { -4, 0 }, { 0, 4 }, { 0, -4 } } do
				if cols[(u + d[1]) .. "," .. (v + d[2])] ~= "water" then
					shallow = true
				end
			end
			-- the bed stays below the 136-140 voxel layer so that layer is pure water (one material per voxel)
			local bed = if shallow then 135.6 else 134.4
			T:FillBlock(CFrame.new(p.X, (BASE + bed) / 2, p.Z), Vector3.new(4, bed - BASE, 4), Enum.Material.Mud)
			T:FillBlock(CFrame.new(p.X, (bed + WATER) / 2, p.Z), Vector3.new(4, WATER - bed, 4), Enum.Material.Water)
		else
			local shore = false
			for _, d in { { 4, 0 }, { -4, 0 }, { 0, 4 }, { 0, -4 } } do
				if cols[(u + d[1]) .. "," .. (v + d[2])] == "water" then
					shore = true
				end
			end
			local top, mat
			if kind == "near" then
				top = 139.8 + 0.2 * math.sin(u / 7) * math.cos(v / 9)
				if underLeftWedge(u, v) then
					top = 136.6 -- smoothed terrain rises above its fill height; keep it well under the bank parts
				end
				mat = Enum.Material.LeafyGrass
			else
				top = 140.5 + math.clamp((v - 112) * 0.045, 0, 3) + 0.3 * math.sin(u / 11)
				mat = Enum.Material.Grass
				local flat = Vector3.new(p.X - willowAt.X, 0, p.Z - willowAt.Z).Magnitude
				if flat < 18 then
					mat = Enum.Material.Ground -- deep shade under the willow
				end
			end
			if shore then
				top = math.min(top, 139.9)
			end
			T:FillBlock(CFrame.new(p.X, (BASE + top) / 2, p.Z), Vector3.new(4, top - BASE, 4), mat)
		end
		n += 1
		if n % 400 == 0 then
			task.wait()
		end
	end
end

---------------------------------------------------------------- calm painted water (sheen and ripples)
local function buildWaterSheen(folder)
	local wy = surfaceY(93.5, 70, true)
	-- turned so the gui's vertical axis runs along the depth (top of the gui = far side of the pond)
	local sheet = part(folder, {
		Name = "WaterSheen", Size = Vector3.new(110, 0.05, W + 40), CFrame = CFrame.new(at(W / 2, wy + 0.08, 80)) * CFrame.Angles(0, math.rad(-90), 0),
		Transparency = 1, CastShadow = false, CanCollide = false, CanQuery = false, CanTouch = false,
	})
	local sg = Instance.new("SurfaceGui")
	sg.Face = Enum.NormalId.Top
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 3
	sg.LightInfluence = 0.3
	local base = Instance.new("Frame")
	base.Size = UDim2.fromScale(1, 1)
	base.BorderSizePixel = 0
	base.BackgroundColor3 = Color3.new(1, 1, 1)
	local grad = Instance.new("UIGradient")
	grad.Rotation = 90 -- along v: top of the gui is the far side of the pond
	grad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(176, 192, 96)), -- reflection of the sunlit bank
		ColorSequenceKeypoint.new(0.18, Color3.fromRGB(150, 168, 92)),
		ColorSequenceKeypoint.new(0.42, Color3.fromRGB(178, 150, 206)), -- reflected lavender sky
		ColorSequenceKeypoint.new(0.75, Color3.fromRGB(96, 112, 108)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(38, 72, 54)), -- deep green near the foreground
	})
	grad.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(0.45, 0.25), NumberSequenceKeypoint.new(1, 0.15),
	})
	grad.Parent = base
	base.Parent = sg
	-- deep green reflection of the willow on the right
	local shadeF = Instance.new("Frame")
	shadeF.BorderSizePixel = 0
	shadeF.BackgroundColor3 = C.willowDeep
	shadeF.Size = UDim2.fromScale(0.42, 0.75)
	shadeF.Position = UDim2.fromScale(0.58, 0)
	local sgrad = Instance.new("UIGradient")
	sgrad.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.35, 0.45), NumberSequenceKeypoint.new(1, 0.35) })
	sgrad.Parent = shadeF
	shadeF.Parent = base
	-- subtle horizontal ripples
	for i = 1, 110 do
		local r = Instance.new("Frame")
		r.BorderSizePixel = 0
		r.BackgroundColor3 = if rng:NextNumber() < 0.6 then Color3.fromRGB(226, 232, 214) else Color3.fromRGB(196, 176, 222)
		r.BackgroundTransparency = 0.55 + rng:NextNumber() * 0.25
		local y = rng:NextNumber() ^ 1.4 -- more ripples toward the far side
		r.Size = UDim2.new(0.02 + rng:NextNumber() * 0.07, 0, 0, 1)
		r.Position = UDim2.fromScale(rng:NextNumber() * 0.95, y)
		r.Parent = base
	end
	sg.Parent = sheet
end

---------------------------------------------------------------- near bank: smooth parts along the exact shoreline
-- a flat triangle a, b, c (same height) made of two wedges, `thick` studs thick, top face at the triangle's height
local function triangle(parent, a: Vector3, b: Vector3, c: Vector3, thick: number, color: Color3, props)
	local ab, ac, bc = b - a, c - a, c - b
	local abd, acd, bcd = ab:Dot(ab), ac:Dot(ac), bc:Dot(bc)
	if abd > acd and abd > bcd then
		c, a = a, c
	elseif acd > bcd and acd > abd then
		a, b = b, a
	end
	ab, ac, bc = b - a, c - a, c - b
	local right = ac:Cross(ab)
	if right.Magnitude < 1e-6 then
		return
	end
	right = right.Unit -- (never flipped: the wedge pair is symmetric in thickness, flipping would mirror it)
	local up = bc:Cross(right).Unit
	local back = bc.Unit
	local height = math.abs(ab:Dot(up))
	local drop = Vector3.new(0, -thick / 2, 0)
	for _, w in {
		{ (a + b) / 2, right, up, back, math.abs(ab:Dot(back)) },
		{ (a + c) / 2, -right, up, -back, math.abs(ac:Dot(back)) },
	} do
		if height > 0.01 and w[5] > 0.01 then
			local p = wedge(parent, CFrame.fromMatrix(w[1] + drop, w[2], w[3], w[4]), Vector3.new(thick, height, w[5]), color, props)
			p.CastShadow = false
		end
	end
end

local function buildNearBank(folder)
	local m = Instance.new("Model")
	m.Name = "NearBank"
	local pts = {}
	local sx = SLAB_SX0
	while sx <= 1.16 do
		table.insert(pts, G(sx, nearLine(sx), SLAB_TOP))
		sx += if sx < 0.16 then 0.0025 else 0.0125 -- the left shore turns sharply, so sample it finely
	end
	-- the left grassy wedge: carry the bank out to the left edge of the view too
	table.insert(pts, 1, G(SLAB_LEFT, SLAB_LEFT_SY, SLAB_TOP))
	local eye = Vector3.new(EYE.X, SLAB_TOP, EYE.Z)
	local first, last = pts[1], pts[#pts]
	local backL = Vector3.new(first.X, SLAB_TOP, ORIGIN.Z + 12)
	local backR = Vector3.new(last.X, SLAB_TOP, ORIGIN.Z + 12)
	-- smooth, so the fan's differently rotated pieces don't show as stripes of texture; a warm dark green,
	-- because the lavender ambient light turns a cool green teal
	local props = { Material = Enum.Material.SmoothPlastic }
	local bankColour = Color3.fromRGB(50, 64, 22)
	-- fan from the camera's ground point: every shoreline point lies on its own line of sight, so the fan is exact
	for i = 1, #pts - 1 do
		triangle(m, eye, pts[i], pts[i + 1], 1.4, bankColour, props)
	end
	triangle(m, eye, last, backR, 1.4, bankColour, props)
	triangle(m, eye, backR, backL, 1.4, bankColour, props)
	triangle(m, eye, backL, first, 1.4, bankColour, props)
	-- a dark lip along the water's edge, like the painted bank edge (not along the added left edge, which meets land)
	for i = 2, #pts - 1 do
		local a, b = pts[i], pts[i + 1]
		local d = b - a
		local mid = (a + b) / 2 + Vector3.new(0, -0.55, 0)
		block(m, CFrame.lookAt(mid, mid + d) * CFrame.Angles(0, math.rad(90), 0), Vector3.new(d.Magnitude + 0.15, 1.2, 0.6),
			Color3.fromRGB(24, 38, 26), { CastShadow = false })
	end
	-- invisible underwater ramps along the shore, so a ball in the pond can roll back up onto the bank at any speed
	local ramps = Instance.new("Folder")
	ramps.Name = "ShoreRamps"
	local tilt, wid, thick = math.rad(25), 8, 0.4
	for i = 2, #pts - 1 do
		local a, b = pts[i], pts[i + 1]
		local seg = Vector3.new(b.X - a.X, 0, b.Z - a.Z)
		if seg.Magnitude > 0.05 then
			local dir = seg.Unit
			local mid = (a + b) / 2
			local out = Vector3.new(-dir.Z, 0, dir.X)
			if out:Dot(mid - eye) < 0 then
				out = -out
			end
			local slope = out * math.cos(tilt) - Vector3.yAxis * math.sin(tilt)
			local normal = dir:Cross(slope)
			if normal.Y < 0 then
				normal = -normal
			end
			local edge = Vector3.new(mid.X, SLAB_TOP - 0.1, mid.Z)
			part(ramps, { Name = "Ramp", Size = Vector3.new(seg.Magnitude + 0.4, thick, wid),
				CFrame = CFrame.fromMatrix(edge + slope * (wid / 2) - normal * (thick / 2), dir, normal),
				Transparency = 1, CastShadow = false })
		end
	end
	-- and along the far shore (terrain): the top edge is buried a few studs inside the land, never across open water
	local fpts = {}
	for fsx = -0.3, 1.3, 0.02 do
		table.insert(fpts, G(fsx, farLine(fsx), WATER))
	end
	for i = 1, #fpts - 1 do
		local a, b = fpts[i], fpts[i + 1]
		local seg = Vector3.new(b.X - a.X, 0, b.Z - a.Z)
		local mid = (a + b) / 2
		local dir = seg.Unit
		local inWater = Vector3.new(-dir.Z, 0, dir.X)
		if inWater:Dot(eye - mid) < 0 then
			inWater = -inWater
		end
		local edge = Vector3.new(mid.X, 140.0, mid.Z) - inWater * 3
		local eu, ev = uvOf(edge)
		if classify(eu, ev) == "far" then
			local fwid = 12
			local slope = inWater * math.cos(tilt) - Vector3.yAxis * math.sin(tilt)
			local normal = dir:Cross(slope)
			if normal.Y < 0 then
				normal = -normal
			end
			part(ramps, { Name = "FarRamp", Size = Vector3.new(seg.Magnitude + 0.4, thick, fwid),
				CFrame = CFrame.fromMatrix(edge + slope * (fwid / 2) - normal * (thick / 2), dir, normal),
				Transparency = 1, CastShadow = false })
		end
	end
	ramps.Parent = m
	m.Parent = folder
end

-- height of the walkable ground at (u, v): the near-bank parts or the terrain
local function groundAt(u: number, v: number): number
	if underSlab(u, v) then
		return SLAB_TOP
	end
	if underLeftWedge(u, v) and classify(u, v) == "near" then
		return math.max(SLAB_TOP, surfaceY(u, v)) -- the left wedge of the bank lies over land terrain
	end
	return surfaceY(u, v)
end

---------------------------------------------------------------- the stone bridge (broad arch, gently rising deck)
local function buildBridge(folder)
	local m = Instance.new("Model")
	m.Name = "ArchBridge"
	local vb = BRIDGE.v
	local cx = S(0.22, 0.5, vb).X
	local rh = (S(0.28, 0.5, vb).X - S(0.16, 0.5, vb).X) / 2
	local springY = WATER - 0.8
	local rv = S(0.22, 0.455, vb).Y - springY
	local deckC = S(0.22, 0.428, vb).Y
	local deckE = S(0.135, 0.447, vb).Y
	local half = (S(0.325, 0.5, vb).X - S(0.135, 0.5, vb).X) / 2
	local depth = 8
	local zc = ORIGIN.Z - vb
	local function deckY(dx: number): number
		return deckE + (deckC - deckE) * (1 - (dx / half) ^ 2)
	end
	local mat = { Material = Enum.Material.Cobblestone }
	-- body: thin columns from the arch (or the bank) up to the deck curve
	local step = 0.7
	local dx = -half
	while dx < half do
		local mid = dx + step / 2
		local bottom = if math.abs(mid) < rh then springY + rv * math.sqrt(1 - (mid / rh) ^ 2) else 136
		local top = deckY(mid)
		if top - bottom > 0.1 then
			block(m, CFrame.new(cx + mid, (bottom + top) / 2, zc), Vector3.new(step + 0.04, top - bottom, depth), jitter(C.stone, 0.06), mat)
		end
		dx += step
	end
	-- voussoir ring on both faces, darker, to draw the arch
	local segs = 22
	for i = 0, segs - 1 do
		local a0, a1 = math.pi * i / segs, math.pi * (i + 1) / segs
		local p0 = Vector3.new(cx + math.cos(a0) * (rh + 0.6), springY + math.sin(a0) * (rv + 0.6), 0)
		local p1 = Vector3.new(cx + math.cos(a1) * (rh + 0.6), springY + math.sin(a1) * (rv + 0.6), 0)
		local mid = (p0 + p1) / 2
		local len = (p1 - p0).Magnitude + 0.1
		local ang = math.atan2(p1.Y - p0.Y, p1.X - p0.X)
		for _, s in { -1, 1 } do
			block(m, CFrame.new(mid.X, mid.Y, zc + s * (depth / 2 + 0.1)) * CFrame.Angles(0, 0, ang), Vector3.new(len, 1.3, 0.4),
				jitter(C.stoneDark, 0.1), mat)
		end
	end
	-- arch soffit (underside) so daylight is framed by stone
	for i = 0, segs - 1 do
		local a0, a1 = math.pi * i / segs, math.pi * (i + 1) / segs
		local p0 = Vector3.new(cx + math.cos(a0) * rh, springY + math.sin(a0) * rv, 0)
		local p1 = Vector3.new(cx + math.cos(a1) * rh, springY + math.sin(a1) * rv, 0)
		local mid = (p0 + p1) / 2
		local ang = math.atan2(p1.Y - p0.Y, p1.X - p0.X)
		block(m, CFrame.new(mid.X, mid.Y, zc) * CFrame.Angles(0, 0, ang), Vector3.new((p1 - p0).Magnitude + 0.1, 0.4, depth),
			shade(C.stone, 0.75), mat)
	end
	-- deck path and parapets following the gentle rise
	local seg = 1.4
	dx = -half
	while dx < half - 0.01 do
		local x0, x1 = dx, math.min(dx + seg, half)
		local y0, y1 = deckY(x0), deckY(x1)
		local mid = Vector3.new(cx + (x0 + x1) / 2, (y0 + y1) / 2, zc)
		local ang = math.atan2(y1 - y0, x1 - x0)
		local len = math.sqrt((x1 - x0) ^ 2 + (y1 - y0) ^ 2) + 0.05
		block(m, CFrame.new(mid + Vector3.new(0, 0.3, 0)) * CFrame.Angles(0, 0, ang), Vector3.new(len, 0.6, depth), shade(C.stone, 1.04), mat)
		for _, s in { -1, 1 } do
			block(m, CFrame.new(mid + Vector3.new(0, 1.4, s * (depth / 2 - 0.4))) * CFrame.Angles(0, 0, ang), Vector3.new(len, 1.6, 0.8),
				jitter(shade(C.stone, 0.96), 0.05), mat)
		end
		dx += seg
	end
	-- approach ramp from the left bank (the right end meets the shrubs, as in the painting)
	for _, s in { -1 } do
		local endX = cx + s * half
		local rise = deckE - 140
		local len = rise * 1.8
		wedge(m, CFrame.new(endX + s * len / 2, 140 + rise / 2, zc) * CFrame.Angles(0, if s > 0 then math.rad(-90) else math.rad(90), 0),
			Vector3.new(depth, rise, len), shade(C.stone, 0.95), mat)
	end
	m.Parent = folder
	return { cx = cx, half = half, deckE = deckE, crownY = springY + rv, zFront = zc + depth / 2 }
end

---------------------------------------------------------------- tower, spire and rooftops
local function spireTiers(m, base: Vector3, width: number, height: number, color: Color3, tiers: number)
	for i = 0, tiers - 1 do
		local w = width * (1 - i / tiers) + 0.2
		local h = height / tiers
		block(m, CFrame.new(base + Vector3.new(0, i * h + h / 2, 0)) * CFrame.Angles(0, math.rad(45), 0), Vector3.new(w, h + 0.05, w),
			jitter(color, 0.04), { Material = Enum.Material.Slate })
	end
end

local function buildTown(folder)
	local m = Instance.new("Model")
	m.Name = "Town"
	local vt = 178
	local tip = S(0.38, 0.06, vt)
	local bodyTop = S(0.38, 0.205, vt).Y
	local ut = uvOf(tip)
	local g = 143.2
	local tw = widthAt(0.064, vt)
	local mat = { Material = Enum.Material.Limestone }
	block(m, CFrame.new(at(ut, (g + bodyTop) / 2, vt)), Vector3.new(tw, bodyTop - g, tw), C.tower, mat)
	-- corner buttresses, belfry slot and clock on the face toward the viewer
	for _, du in { -tw / 2, tw / 2 } do
		block(m, CFrame.new(at(ut + du, (g + bodyTop) / 2, vt - tw / 2)), Vector3.new(1.3, bodyTop - g, 1.3), shade(C.tower, 0.9), mat)
	end
	local clockY = S(0.38, 0.255, vt).Y
	part(m, { Name = "ClockFace", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.4, tw * 0.42, tw * 0.42), Color = Color3.fromRGB(236, 230, 210),
		CFrame = CFrame.new(at(ut, clockY, vt - tw / 2 - 0.2)) * CFrame.Angles(0, math.rad(90), 0) })
	block(m, CFrame.new(at(ut, clockY + tw * 0.08, vt - tw / 2 - 0.45)), Vector3.new(0.3, tw * 0.17, 0.15), Color3.fromRGB(60, 46, 40))
	block(m, CFrame.new(at(ut + tw * 0.06, clockY, vt - tw / 2 - 0.45)), Vector3.new(tw * 0.13, 0.3, 0.15), Color3.fromRGB(60, 46, 40))
	for _, du in { -tw * 0.18, tw * 0.18 } do
		block(m, CFrame.new(at(ut + du, bodyTop - (bodyTop - g) * 0.17, vt - tw / 2 - 0.05)), Vector3.new(tw * 0.1, (bodyTop - g) * 0.12, 0.3),
			Color3.fromRGB(86, 74, 70))
	end
	-- parapet, four pinnacles, spire
	block(m, CFrame.new(at(ut, bodyTop + 0.6, vt)), Vector3.new(tw + 1, 1.2, tw + 1), shade(C.tower, 0.95), mat)
	for _, du in { -tw / 2, tw / 2 } do
		for _, dv in { -tw / 2, tw / 2 } do
			spireTiers(m, at(ut + du, bodyTop + 1.2, vt + dv), tw * 0.12, (tip.Y - bodyTop) * 0.42, shade(C.tower, 0.92), 6)
		end
	end
	spireTiers(m, at(ut, bodyTop + 1.2, vt), tw * 0.5, tip.Y - bodyTop - 1.2, Color3.fromRGB(184, 168, 140), 24) -- slender
	-- red rooftops, mostly left of the tower; ridge heights placed from the reference frame
	local houses = {
		{ 0.20, 0.352, 168, 0.075 }, { 0.255, 0.338, 176, 0.07 }, { 0.30, 0.355, 164, 0.05 },
		{ 0.345, 0.340, 184, 0.05 }, { 0.455, 0.333, 182, 0.05 }, { 0.15, 0.362, 182, 0.06 },
	}
	for _, h in houses do
		local ridge = S(h[1], h[2], h[3])
		local u = uvOf(ridge)
		local w = widthAt(h[4], h[3])
		local d = 9
		local roofH = d * 0.55
		local bodyH = ridge.Y - g - roofH
		local wall = jitter(C.houseWall, 0.15)
		block(m, CFrame.new(at(u, g + bodyH / 2, h[3])), Vector3.new(w, bodyH, d), wall, { Material = Enum.Material.Brick })
		local cf = CFrame.new(at(u, g + bodyH + roofH / 2, h[3]))
		local roof = jitter(C.roof, 0.12)
		wedge(m, cf * CFrame.new(0, 0, d / 4) * CFrame.Angles(0, math.pi, 0), Vector3.new(w + 0.8, roofH, d / 2 + 0.5), roof, { Material = Enum.Material.Slate })
		wedge(m, cf * CFrame.new(0, 0, -d / 4), Vector3.new(w + 0.8, roofH, d / 2 + 0.5), roof, { Material = Enum.Material.Slate })
		block(m, CFrame.new(at(u + w * 0.3, ridge.Y + 0.6, h[3])), Vector3.new(1.2, 2.6, 1.2), shade(wall, 0.8))
	end
	-- small dark spire behind the roofs
	local st = S(0.31, 0.30, 186)
	local su = uvOf(st)
	block(m, CFrame.new(at(su, (g + st.Y - 9) / 2, 186)), Vector3.new(3, st.Y - 9 - g, 3), Color3.fromRGB(140, 92, 76), { Material = Enum.Material.Brick })
	spireTiers(m, at(su, st.Y - 9, 186), 2.6, 9, Color3.fromRGB(120, 84, 74), 7)
	m.Parent = folder
end

---------------------------------------------------------------- tree masses
-- a mass of overlapping foliage whose silhouette spans sx +/- wFrac/2 and rises to syTop, standing at depth v
local function mass(m, sx: number, syTop: number, v: number, wFrac: number, color: Color3, lumps: number, opts)
	opts = opts or {}
	local center = S(sx, 0.5, v)
	local u = uvOf(center)
	local top = S(sx, syTop, v).Y
	local g = opts.ground or surfaceY(u, v)
	local w = widthAt(wFrac, v)
	local h = top - g
	if opts.trunk ~= false and h > 14 then
		vcyl(m, at(u, g, v), h * 0.5, math.max(1.2, w * 0.07), Color3.fromRGB(64, 50, 40))
	end
	local lowest = g + h * (opts.low or 0.25)
	for i = 1, lumps do
		local cxu = u + (rng:NextNumber() - 0.5) * w * 0.7
		local size = w * (0.35 + rng:NextNumber() * 0.3)
		local cy = lowest + (top - size * 0.45 - lowest) * (0.08 + 0.92 * rng:NextNumber() ^ 0.8)
		if i == 1 then -- one lump always reaches the top of the silhouette
			cxu, cy = u, top - size * 0.45
		end
		local lit = cy > g + h * 0.6 and rng:NextNumber() < 0.6
		local col = jitter(if lit then shade(color, 1.18) else color, 0.18)
		ball(m, at(cxu, cy, v + (rng:NextNumber() - 0.5) * w * 0.4), Vector3.new(size, size * (0.85 + rng:NextNumber() * 0.3), size * 0.85), col, FOLIAGE)
	end
	if opts.trunk == false and h > 10 then -- a skirt of low foliage so the mass meets the ground
		for k = -1, 1 do
			local s = w * 0.45
			ball(m, at(u + k * w * 0.3, g + s * 0.3, v - w * 0.1), Vector3.new(s, s * 0.7, s * 0.8), jitter(shade(color, 0.85), 0.15), FOLIAGE)
		end
	end
end

local function buildWillow(m)
	local base = G(0.79, 0.552, WATER)
	local uw = uvOf(base)
	local vw = 104
	local top = S(0.79, 0.16, vw).Y
	local w = widthAt(0.36, vw)
	local g = surfaceY(uw, vw)
	local H = top - WATER
	local LEAF = { CanCollide = false, CanQuery = false, CanTouch = false, Material = Enum.Material.Grass }
	vcyl(m, at(uw, g, vw), H * 0.6, 3, Color3.fromRGB(70, 56, 44))
	-- deep shade inside, so gaps between the drapes read dark
	ball(m, at(uw, WATER + H * 0.45, vw + 2), Vector3.new(w * 0.8, H * 0.9, w * 0.62), C.veryDark, LEAF)
	-- one bell-shaped canopy: a rounded crown that flares slightly as the drapes fall to the pond.
	-- t = height on the canopy (0 = water, 1 = crown); radius(t) is the bell's outline.
	local R = w * 0.5
	local function radius(t: number, a: number): number
		local r = if t > 0.55 then math.sqrt(math.max(0, 1 - ((t - 0.55) / 0.45) ^ 2)) else 1 + 0.12 * (0.55 - t) / 0.55
		return R * r * (0.9 + 0.1 * math.sin(a * 3 + 1) + 0.06 * math.sin(a * 7 + t * 5)) -- uneven outline
	end
	local function surface(t: number, a: number, extra: number): (Vector3, Vector3)
		local r = radius(t, a) + extra
		local p = at(uw + math.cos(a) * r, WATER + H * t, vw + math.sin(a) * r * 0.8)
		-- direction down the bell's surface (from the slope of the outline)
		local dr = radius(math.max(0, t - 0.03), a) - radius(t, a)
		local down = (Vector3.new(math.cos(a), 0, -math.sin(a) * 0.8) * dr + Vector3.new(0, -H * 0.03, 0)).Unit
		return p, down
	end
	local function colourAt(t: number, a: number): Color3
		local front = math.sin(a) < 0.3 -- facing the viewer
		local left = math.cos(a) < 0.25 -- sunlit side
		if not front then
			return C.willowDeep
		elseif t > 0.72 and (left or rng:NextNumber() < 0.35) then
			return C.willowLight
		elseif t > 0.45 then
			return if left then C.willowMid else shade(C.willowMid, 0.82)
		elseif t > 0.2 then
			return if rng:NextNumber() < 0.5 then shade(C.willowMid, 0.78) else C.willowDeep
		end
		return shade(C.willowDeep, 0.85)
	end
	-- overlapping soft lobes cover the bell, rows from the crown down
	local lobes = Instance.new("Folder")
	lobes.Name = "Canopy"
	local rows = 12
	for row = 0, rows - 1 do
		local t = 0.98 - row * (0.92 / (rows - 1))
		local r = radius(t, 0)
		local n = math.max(5, math.floor(2 * math.pi * r / 4.5))
		local offset = rng:NextNumber() * math.pi * 2
		for k = 1, n do
			local a = offset + k * (2 * math.pi / n) + (rng:NextNumber() - 0.5) * 0.25
			if math.sin(a) < 0.5 or rng:NextNumber() < 0.45 then -- fewer at the back, which the view never sees
				local p, down = surface(t + (rng:NextNumber() - 0.5) * 0.04, a, 0.5)
				local len = H * (0.16 + rng:NextNumber() * 0.1)
				local out = Vector3.new(math.cos(a), 0, -math.sin(a))
				local right = down:Cross(out).Unit
				local cf = CFrame.fromMatrix(p + down * len * 0.35, right, -down)
				ball(lobes, cf.Position, Vector3.new(4.5 + rng:NextNumber() * 3, len, 2.6), jitter(colourAt(t, a), 0.14), LEAF).CFrame = cf
			end
		end
	end
	lobes.Parent = m
	-- thin trailing strands over the lower canopy that nearly touch the pond
	local curtains = Instance.new("Folder")
	curtains.Name = "Curtains"
	for _ = 1, 150 do
		local a = rng:NextNumber() * math.pi * 2
		if math.sin(a) < 0.45 then
			local t = 0.25 + rng:NextNumber() * 0.4
			local p = surface(t, a, 1.2)
			local bottom = WATER + 0.3 + rng:NextNumber() * 1.6
			local len = p.Y - bottom
			local cf = CFrame.new(p.X, bottom + len / 2, p.Z) * CFrame.Angles((rng:NextNumber() - 0.5) * 0.08, 0, (rng:NextNumber() - 0.5) * 0.08)
			local col = if math.cos(a) < 0.2 and rng:NextNumber() < 0.6 then C.willowLight else C.willowMid
			ball(curtains, cf.Position, Vector3.new(0.9 + rng:NextNumber() * 1.1, len, 0.7), jitter(shade(col, 0.95), 0.18), LEAF).CFrame = cf
		end
	end
	curtains.Parent = m
end

local function buildTrees(folder)
	local m = Instance.new("Model")
	m.Name = "Trees"
	local dense = { trunk = false, low = 0.02 }
	-- left: tall dark mass beside the bridge and down the left bank
	mass(m, 0.03, 0.27, 84, 0.24, C.darkTree, 12, dense)
	mass(m, 0.10, 0.31, 76, 0.12, shade(C.darkTree, 0.9), 7, dense)
	mass(m, -0.02, 0.45, 48, 0.2, C.veryDark, 7, dense)
	mass(m, 0.06, 0.60, 36, 0.10, C.veryDark, 4, dense)
	-- behind the bridge: mid-green trees of different heights
	mass(m, 0.17, 0.335, 150, 0.10, C.midTree, 7, dense)
	mass(m, 0.26, 0.355, 146, 0.08, shade(C.midTree, 1.08), 6, dense)
	mass(m, 0.11, 0.30, 160, 0.08, shade(C.midTree, 0.9), 5, dense)
	-- sunlit shrubs hiding the tower's base
	for _, s in { { 0.33, 0.405, 132, 0.09 }, { 0.40, 0.365, 140, 0.11 }, { 0.47, 0.375, 134, 0.10 }, { 0.535, 0.41, 128, 0.08 },
		{ 0.585, 0.45, 124, 0.06 }, { 0.30, 0.44, 126, 0.06 }, { 0.44, 0.42, 124, 0.09 } } do
		mass(m, s[1], s[2], s[3], s[4], C.sunlitShrub, 5, { trunk = false, low = 0.0 })
		mass(m, s[1] + 0.01, s[2] + 0.05, s[3] - 4, s[4] * 0.8, C.shrubShade, 3, { trunk = false, low = 0.0 })
	end
	-- big dark round tree left of the willow, and very dark tall trees filling the right edge down to the bank
	mass(m, 0.60, 0.19, 126, 0.17, C.darkTree, 12, dense)
	mass(m, 0.93, 0.04, 150, 0.16, C.veryDark, 12, dense)
	mass(m, 1.05, 0.0, 134, 0.18, C.veryDark, 12, dense)
	mass(m, 1.15, 0.08, 118, 0.16, shade(C.darkTree, 0.85), 10, dense)
	mass(m, 0.86, 0.11, 166, 0.10, shade(C.veryDark, 1.15), 7, dense)
	mass(m, 0.99, 0.30, 112, 0.10, C.darkTree, 6, dense)
	mass(m, 0.96, 0.22, 104, 0.12, C.veryDark, 9, dense) -- close the gap right of the willow down to the bank
	mass(m, 1.08, 0.16, 98, 0.14, shade(C.veryDark, 1.1), 9, dense)
	-- narrow planted edge on the right
	mass(m, 0.985, 0.55, 64, 0.06, C.darkTree, 4, { trunk = false, low = 0.0 })
	mass(m, 1.04, 0.52, 56, 0.08, C.veryDark, 4, { trunk = false, low = 0.0 })
	-- background row above the roofs
	for i = 0, 7 do
		mass(m, 0.08 + i * 0.075, 0.30 + rng:NextNumber() * 0.05, 186, 0.07, jitter(C.midTree, 0.2), 3, { trunk = false })
	end
	buildWillow(m)
	m.Parent = folder
end

---------------------------------------------------------------- swans, boat, rocks, reeds, flowers, butterfly
local function swan(m, p: Vector3, facing: number, scale: number)
	local white = Color3.fromRGB(246, 246, 250)
	local base = CFrame.new(p) * CFrame.Angles(0, facing, 0)
	local function b(off: Vector3, size: Vector3)
		ball(m, Vector3.zero, size * scale, white, SOFT).CFrame = base * CFrame.new(off * scale)
	end
	b(Vector3.zero, Vector3.new(3.2, 1.5, 1.9))
	b(Vector3.new(-1.3, 0.4, 0), Vector3.new(1.5, 1.1, 1.5))
	for _, n in { { 1.2, 0.9 }, { 1.5, 1.8 }, { 1.5, 2.6 }, { 1.3, 3.3 } } do
		b(Vector3.new(n[1], n[2], 0), Vector3.one * 0.65)
	end
	b(Vector3.new(1.6, 3.5, 0), Vector3.one * 0.85)
	block(m, base * CFrame.new(Vector3.new(2.2, 3.4, 0) * scale), Vector3.new(0.7, 0.28, 0.28) * scale, Color3.fromRGB(240, 140, 40), SOFT)
end

local function rowboat(m, bow: Vector3, stern: Vector3)
	local axis = Vector3.new(bow.X - stern.X, 0, bow.Z - stern.Z)
	local len = axis.Magnitude
	local mid = (bow + stern) / 2
	local base = CFrame.lookAt(mid, mid + axis) * CFrame.Angles(0, math.rad(90), 0) -- local +X points to the bow
	local w = len * 0.3
	local mat = { Material = Enum.Material.WoodPlanks, CanCollide = false }
	block(m, base * CFrame.new(0, 0.15, 0), Vector3.new(len * 0.9, 0.4, w * 0.8), C.boatInside, mat)
	for _, s in { -1, 1 } do
		block(m, base * CFrame.new(0, 0.9, s * w / 2) * CFrame.Angles(s * 0.3, 0, 0), Vector3.new(len * 0.9, 1.6, 0.3), C.boat, mat)
	end
	block(m, base * CFrame.new(-len * 0.45, 0.9, 0), Vector3.new(0.3, 1.6, w), C.boat, mat) -- square stern
	for _, s in { -1, 1 } do -- pointed bow: two angled planks meeting at the tip
		local tipX = len * 0.5
		local fromX = len * 0.45
		local p0 = Vector3.new(fromX, 0.9, s * w / 2)
		local p1 = Vector3.new(tipX + len * 0.06, 0.9, 0)
		local d = p1 - p0
		block(m, base * CFrame.new((p0 + p1) / 2) * CFrame.Angles(0, -math.atan2(d.Z, d.X), 0), Vector3.new(d.Magnitude + 0.2, 1.6, 0.3), C.boat, mat)
	end
	for _, x in { -0.25, 0.1, 0.32 } do
		block(m, base * CFrame.new(len * x, 1.1, 0), Vector3.new(len * 0.07, 0.25, w * 0.95), shade(C.boat, 1.1), mat)
	end
end

local function buildDetails(folder)
	local m = Instance.new("Model")
	m.Name = "Details"
	local wy = surfaceY(93.5, 70, true)
	swan(m, G(0.553, 0.586, wy + 0.4), math.rad(170), 0.85)
	swan(m, G(0.585, 0.589, wy + 0.4), math.rad(160), 0.85)
	rowboat(m, G(0.615, 0.705, wy + 0.1), G(0.885, 0.775, wy + 0.1))
	-- rocks in the lower right
	for _, r in { { 0.88, 0.86, 0.12 }, { 0.98, 0.93, 0.16 }, { 0.80, 0.94, 0.08 }, { 1.0, 0.83, 0.08 } } do
		local gp = G(r[1], r[2], 140.3)
		local u, v = uvOf(gp)
		local w = widthAt(r[3], v) * 0.85
		local y = groundAt(u, v)
		ball(m, at(u, y + w * 0.1, v), Vector3.new(w, w * 0.4, w * 0.7), jitter(shade(C.rock, 0.92), 0.1), { Material = Enum.Material.Slate })
	end
	-- reeds by the boat and along the right bank
	local reeds = Instance.new("Folder")
	reeds.Name = "Reeds"
	for i = 1, 48 do -- left of the bow and right of the stern, never across the boat
		local sx = if i % 2 == 0 then 0.50 + rng:NextNumber() * 0.08 else 0.90 + rng:NextNumber() * 0.08
		local sy = 0.70 + rng:NextNumber() * 0.10
		local gp = G(sx, sy, wy)
		local u, v = uvOf(gp)
		local h = 2.5 + rng:NextNumber() * 3.5
		block(reeds, CFrame.new(at(u, wy + h / 2 - 0.4, v)) * CFrame.Angles((rng:NextNumber() - 0.5) * 0.3, 0, (rng:NextNumber() - 0.5) * 0.3),
			Vector3.new(0.14, h, 0.14), jitter(Color3.fromRGB(44, 84, 44), 0.25), SOFT)
	end
	reeds.Parent = m
	-- wildflowers: thick on the near banks, a few on the far bank
	local flowers = Instance.new("Folder")
	flowers.Name = "Flowers"
	local petals = { Color3.fromRGB(236, 238, 246), Color3.fromRGB(236, 238, 246), Color3.fromRGB(190, 204, 240),
		Color3.fromRGB(226, 184, 214), Color3.fromRGB(240, 216, 120), Color3.fromRGB(200, 180, 232) }
	-- flower size grows with distance from the eye so every dab reads about the same small size in the view
	local function dab(u: number, v: number, base: number): number
		local dist = (at(u, SLAB_TOP, v) - EYE).Magnitude
		return math.clamp(dist * base * (0.7 + rng:NextNumber() * 0.6), 0.12, 0.7)
	end
	local placed, tries = 0, 0
	while placed < 300 and tries < 6000 do
		tries += 1
		local u = rng:NextNumber() * (W + 30) - 15
		local v = rng:NextNumber() * (D - 4) + 2
		local kind = classify(u, v)
		local keep = (kind == "near" and rng:NextNumber() < 0.9) or (kind == "far" and rng:NextNumber() < 0.08)
		if keep then
			placed += 1
			local d = dab(u, v, 0.011)
			part(flowers, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.12, d, d), Color = petals[rng:NextInteger(1, #petals)],
				CFrame = CFrame.new(at(u, groundAt(u, v) + 0.08, v)) * CFrame.Angles(0, 0, math.rad(90)),
				CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false })
		end
	end
	-- and a dense scatter on the banks inside the painting's frame, like the painted wildflowers
	for _ = 1, 170 do
		local sx = rng:NextNumber() * 1.1 - 0.05
		local sy = nearLine(sx) + 0.01 + rng:NextNumber() ^ 1.5 * (0.93 - nearLine(sx)) -- denser near the water, sparse at the bottom
		local gp = G(sx, sy, SLAB_TOP)
		local u, v = uvOf(gp)
		local d = dab(u, v, 0.011)
		part(flowers, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.1, d, d), Color = petals[rng:NextInteger(1, #petals)],
			CFrame = CFrame.new(at(u, groundAt(u, v) + 0.06, v)) * CFrame.Angles(0, 0, math.rad(90)),
			CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false })
	end
	flowers.Parent = m
	-- the yellow butterfly on the left bank
	local bp = G(0.23, 0.78, 140.4)
	local bu, bv = uvOf(bp)
	local by = groundAt(bu, bv) + 0.3
	local yellow = Color3.fromRGB(250, 196, 40)
	for _, s in { -1, 1 } do
		local wing = ball(m, Vector3.zero, Vector3.new(1.7, 0.08, 1.2), yellow, SOFT)
		wing.CFrame = CFrame.new(at(bu + s * 0.9, by + 0.2, bv)) * CFrame.Angles(0, 0, s * 0.3)
		ball(m, Vector3.zero, 0.3, Color3.fromRGB(150, 40, 30), SOFT).CFrame = CFrame.new(at(bu + s * 1.05, by + 0.32, bv))
	end
	block(m, CFrame.new(at(bu, by + 0.1, bv)), Vector3.new(1.1, 0.22, 0.22), Color3.fromRGB(110, 60, 30), SOFT)
	m.Parent = folder
end

---------------------------------------------------------------- lavender sky (fills the background from the view)
local function buildSky(folder)
	local panel = part(folder, {
		Name = "DuskSky", Size = Vector3.new(560, 280, 0.4), CFrame = CFrame.new(at(W / 2, 270, D - 3.5)), -- just in front of the creator's wall
		Color = Color3.fromRGB(186, 154, 220), CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false,
	})
	local sg = Instance.new("SurfaceGui")
	sg.Face = Enum.NormalId.Back -- faces the viewer (+Z)
	sg.LightInfluence = 0
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 1.5 -- keep the canvas small enough to always render
	local sky = Instance.new("Frame")
	sky.Size = UDim2.fromScale(1, 1)
	sky.BorderSizePixel = 0
	sky.BackgroundColor3 = Color3.new(1, 1, 1)
	local grad = Instance.new("UIGradient")
	grad.Rotation = 90
	grad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(146, 118, 206)),
		ColorSequenceKeypoint.new(0.5, Color3.fromRGB(178, 142, 220)),
		ColorSequenceKeypoint.new(0.8, Color3.fromRGB(206, 166, 224)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(222, 186, 226)),
	})
	grad.Parent = sky
	sky.Parent = sg
	for _ = 1, 12 do -- soft cloud streaks
		local c = Instance.new("Frame")
		c.BorderSizePixel = 0
		c.BackgroundColor3 = Color3.fromRGB(222, 196, 236)
		c.BackgroundTransparency = 0.5 + rng:NextNumber() * 0.3
		c.Size = UDim2.fromScale(0.15 + rng:NextNumber() * 0.3, 0.012 + rng:NextNumber() * 0.015)
		c.Position = UDim2.fromScale(rng:NextNumber() * 0.85, 0.25 + rng:NextNumber() * 0.4)
		local cr = Instance.new("UICorner")
		cr.CornerRadius = UDim.new(1, 0)
		cr.Parent = c
		c.Parent = sky
	end
	sg.Parent = panel
end

---------------------------------------------------------------- saved view
local function saveView(folder)
	local cam = Instance.new("Camera")
	cam.Name = "RiverbankView"
	cam.CFrame = CAM
	cam.FieldOfView = B.FOV
	cam:SetAttribute("ReferenceAspect", B.ASPECT)
	cam:SetAttribute("HowTo", "require(game.ServerStorage.WorldTools.RiverbankBuilder).view() puts the Studio camera here")
	cam.Parent = folder
end

function B.view()
	local cam = workspace.CurrentCamera
	cam.CameraType = Enum.CameraType.Fixed
	cam.FieldOfView = B.FOV
	cam.CFrame = CAM
	return CAM
end

---------------------------------------------------------------- entry point
function B.build()
	for _, c in workspace:GetChildren() do -- the creator's floor and wall were unanchored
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
	buildNearBank(folder)
	buildSky(folder)
	buildWaterSheen(folder)
	B.bridgeInfo = buildBridge(folder)
	task.wait()
	buildTown(folder)
	task.wait()
	buildTrees(folder)
	task.wait()
	buildDetails(folder)
	saveView(folder)
	folder.Parent = world
	return folder
end

-- landmark check: where the built landmarks land in the reference frame from the saved camera
function B.landmarks(folder)
	local out = {}
	local function report(name, p)
		local sx, sy = B.project(p)
		table.insert(out, string.format("%s sx=%.3f sy=%.3f", name, sx or -1, sy or -1))
	end
	local town = folder:FindFirstChild("Town")
	local tipY, tip = -math.huge, nil
	for _, p in town:GetDescendants() do
		if p:IsA("BasePart") and p.Position.Y + p.Size.Y / 2 > tipY then
			tipY, tip = p.Position.Y + p.Size.Y / 2, p
		end
	end
	report("spire tip", Vector3.new(tip.Position.X, tipY, tip.Position.Z))
	local bi = B.bridgeInfo
	report("bridge arch crown", Vector3.new(bi.cx, bi.crownY, bi.zFront))
	-- far waterline measured on the built terrain: walk away from the camera down the frame's centre line
	local inWater = false
	for v = 15, 190, 1 do
		local p = S(0.5, 0.5, v)
		local u = uvOf(p)
		local land = surfaceY(u, v) > WATER + 0.25
		if not land then
			inWater = true
		elseif inWater then
			report("far waterline (centre)", at(u, WATER, v))
			break
		end
	end
	return out
end

return B
