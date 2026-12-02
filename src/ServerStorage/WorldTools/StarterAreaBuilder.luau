-- StarterAreaBuilder (Milestone 5): placeholder guidance for new players, built into Workspace.World.StarterArea.
-- Run once in Edit mode (rebuilding replaces the folder):
--   require(game.ServerStorage.WorldTools.StarterAreaBuilder).build()
-- Pass a cfg table to override positions (handy when the module is cached in Edit mode).
-- Everything here is decoration in the World folder: no ModeHub part or script is touched. The guide, signs, arches
-- and the mystery ring do not collide, so they never change movement or gathering routes. The beacon's base is solid
-- like the other Pit Hall walls. Placeholder art in a storybook style; final art is for the art team.
local B = {}

B.DEFAULTS = {
	spawn = Vector3.new(0, 100, -42.84), -- Sandbox recovery spawn (where new balls appear)
	dormouse = Vector3.new(9, 100, -31), -- ~15 studs from the spawn: inside the Dormouse's talk radius (18)
	signpost = Vector3.new(-12, 100, -30),
	teaArchX = 186, -- inner end of the Tea Garden bridge
	pitArchX = -186, -- inner end of the Pit Hall bridge
	archHalfWidth = 18,
	beacon = Vector3.new(-478, 100, 0), -- inside the Pit Hall, west of the bays
	beaconHeight = 92,
	ring = Vector3.new(300, 100, -72), -- Tea Garden lawn, off the main path
	ringRadius = 7,
	cart = Vector3.new(-42, 100, 30), -- the March Hare's Tea Cart, beside the route between the bridges (slice 2)
}

local INK = Color3.fromRGB(46, 30, 60)
local CREAM = Color3.fromRGB(250, 240, 214)
local PLUM = Color3.fromRGB(122, 74, 156)
local GOLD = Color3.fromRGB(240, 196, 92)

local function part(parent, props)
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Material = Enum.Material.SmoothPlastic
	for k, v in props do
		p[k] = v
	end
	p.Parent = parent
	return p
end

local function ball(parent, name, pos, d, color, props)
	local p = part(parent, { Name = name, Shape = Enum.PartType.Ball, Size = Vector3.new(d, d, d), Position = pos, Color = color })
	for k, v in props or {} do
		p[k] = v
	end
	return p
end

-- vertical cylinder (Roblox cylinders run along X, so rotate onto Y)
local function cyl(parent, name, base, height, d, color, props)
	local p = part(parent, {
		Name = name, Shape = Enum.PartType.Cylinder, Size = Vector3.new(height, d, d),
		CFrame = CFrame.new(base + Vector3.new(0, height / 2, 0)) * CFrame.Angles(0, 0, math.rad(90)), Color = color,
	})
	for k, v in props or {} do
		p[k] = v
	end
	return p
end

local function billboard(adornee, text, offsetY, maxDist, size, color)
	local bb = Instance.new("BillboardGui")
	bb.Size = size or UDim2.fromOffset(260, 40)
	bb.StudsOffset = Vector3.new(0, offsetY, 0)
	bb.MaxDistance = maxDist
	bb.LightInfluence = 0
	bb.AlwaysOnTop = false
	local t = Instance.new("TextLabel")
	t.Size = UDim2.fromScale(1, 1)
	t.BackgroundTransparency = 1
	t.Font = Enum.Font.GothamBold
	t.TextScaled = true
	t.TextColor3 = color or CREAM
	t.TextStrokeTransparency = 0.3
	t.Text = text
	t.Parent = bb
	bb.Parent = adornee
	return bb
end

-- Writes text on the given face; "east"/"west" arrows are drawn on the side the viewer of that face sees them.
local function faceText(p, face: Enum.NormalId, text: string, color: Color3?)
	local sg = Instance.new("SurfaceGui")
	sg.Face = face
	sg.LightInfluence = 0
	sg.PixelsPerStud = 40
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	local t = Instance.new("TextLabel")
	t.Size = UDim2.fromScale(1, 1)
	t.BackgroundTransparency = 1
	t.Font = Enum.Font.Fantasy
	t.TextScaled = true
	t.TextColor3 = color or INK
	t.Text = text
	t.Parent = sg
	sg.Parent = p
end

-- For a board facing +Z/-Z: which way is world east (+X) for someone reading that face?
local function eastIsRight(p, face): boolean
	local n = p.CFrame:VectorToWorldSpace(Vector3.FromNormalId(face))
	local look = -n
	local right = look:Cross(Vector3.yAxis)
	return right.X > 0
end

local function arrowBoard(parent, name, cf, size, label, pointsEast, color)
	local b = part(parent, { Name = name, Size = size, CFrame = cf, Color = color })
	for _, face in { Enum.NormalId.Front, Enum.NormalId.Back } do
		local right = eastIsRight(b, face) == pointsEast
		faceText(b, face, if right then label .. "  \u{2192}" else "\u{2190}  " .. label)
	end
	return b
end

local function buildDormouse(folder, cfg)
	local m = Instance.new("Model")
	m.Name = "Dormouse"
	local at = cfg.dormouse
	-- a giant teacup to nap in
	cyl(m, "Cup", at, 3.2, 9, CREAM)
	cyl(m, "CupRim", at + Vector3.new(0, 3.2, 0), 0.5, 9.6, GOLD)
	cyl(m, "Saucer", at, 0.5, 13, CREAM)
	local handle = part(m, { Name = "Handle", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.6, 3, 3), Color = CREAM,
		CFrame = CFrame.new(at + Vector3.new(5, 1.8, 0)) * CFrame.Angles(0, math.rad(90), 0) })
	handle.Transparency = 0
	local fur = Color3.fromRGB(196, 150, 104)
	local body = ball(m, "Body", at + Vector3.new(0, 4.6, 0), 5.2, fur)
	body:SetAttribute("NpcId", "npc.dormouse") -- GuideClient finds the guide by this attribute
	local head = ball(m, "Head", at + Vector3.new(0, 8, -0.6), 3.8, fur)
	ball(m, "EarL", at + Vector3.new(-1.5, 9.8, -0.4), 1.6, Color3.fromRGB(236, 170, 176))
	ball(m, "EarR", at + Vector3.new(1.5, 9.8, -0.4), 1.6, Color3.fromRGB(236, 170, 176))
	ball(m, "Nose", at + Vector3.new(0, 7.6, -2.5), 0.6, Color3.fromRGB(90, 52, 60))
	-- sleepy eyes: thin dark lids
	part(m, { Name = "LidL", Size = Vector3.new(0.7, 0.12, 0.2), Position = at + Vector3.new(-0.7, 8.3, -2.35), Color = INK })
	part(m, { Name = "LidR", Size = Vector3.new(0.7, 0.12, 0.2), Position = at + Vector3.new(0.7, 8.3, -2.35), Color = INK })
	-- nightcap
	cyl(m, "Cap", at + Vector3.new(0, 9.4, -0.4), 1.2, 3.4, PLUM)
	ball(m, "CapTip", at + Vector3.new(0.9, 11.2, 0.4), 1, CREAM)
	part(m, { Name = "CapCone", Size = Vector3.new(1.6, 1.8, 1.6), CFrame = CFrame.new(at + Vector3.new(0.4, 10.6, 0)) * CFrame.Angles(0, 0, math.rad(-25)), Color = PLUM })
	-- tail curled over the rim
	part(m, { Name = "Tail", Shape = Enum.PartType.Cylinder, Size = Vector3.new(5, 0.9, 0.9), Color = fur,
		CFrame = CFrame.new(at + Vector3.new(-3.6, 4, 1.4)) * CFrame.Angles(0, math.rad(30), math.rad(-35)) })
	billboard(body, "The Dormouse", 8.5, 90, UDim2.fromOffset(220, 34), GOLD)
	billboard(body, "z z z", 10.8, 45, UDim2.fromOffset(90, 26), CREAM)
	m.Parent = folder
end

local function buildSignpost(folder, cfg)
	local m = Instance.new("Model")
	m.Name = "Signpost"
	local at = cfg.signpost
	local wood = Color3.fromRGB(150, 98, 60)
	cyl(m, "Post", at, 18, 1.2, wood)
	ball(m, "Finial", at + Vector3.new(0, 18.4, 0), 1.8, GOLD)
	-- each board sticks out from the post toward the way it points
	arrowBoard(m, "ToTeaGarden", CFrame.new(at + Vector3.new(6, 15, 0)), Vector3.new(11, 2.4, 0.4), "TEA GARDEN", true, Color3.fromRGB(196, 232, 186))
	arrowBoard(m, "ToPitHall", CFrame.new(at + Vector3.new(-6, 11.6, 0)), Vector3.new(11, 2.4, 0.4), "YOUR PIT", false, Color3.fromRGB(226, 206, 246))
	arrowBoard(m, "ToHeights", CFrame.new(at + Vector3.new(5, 8.2, 0)) * CFrame.Angles(0, 0, math.rad(4)), Vector3.new(9, 2, 0.4), "THE HEIGHTS ?", true, Color3.fromRGB(246, 226, 190))
	m.Parent = folder
end

local function buildArch(folder, name, x, cfg, title, sub, color)
	local m = Instance.new("Model")
	m.Name = name
	local y = 100
	local w = cfg.archHalfWidth
	for _, z in { -w, w } do
		cyl(m, "Pillar", Vector3.new(x, y, z), 24, 2.4, color)
		ball(m, "Knob", Vector3.new(x, y + 24.8, z), 3.2, GOLD)
	end
	local beam = part(m, { Name = "Beam", Size = Vector3.new(1.2, 4.4, w * 2 + 2), Position = Vector3.new(x, y + 22, 0), Color = CREAM })
	local towardSandbox = if x > 0 then Enum.NormalId.Left else Enum.NormalId.Right
	faceText(beam, towardSandbox, title, INK)
	faceText(beam, if towardSandbox == Enum.NormalId.Left then Enum.NormalId.Right else Enum.NormalId.Left, sub, INK)
	m.Parent = folder
end

local function buildBeacon(folder, cfg)
	local m = Instance.new("Model")
	m.Name = "PitBeacon"
	local at = cfg.beacon
	local h = cfg.beaconHeight
	local stone = Color3.fromRGB(176, 160, 196)
	cyl(m, "Base", at, h, 9, stone, { CanCollide = true, CanQuery = true, Material = Enum.Material.Slate })
	-- a teapot on top: body, lid, spout and a glowing curl of steam
	ball(m, "Pot", at + Vector3.new(0, h + 6, 0), 16, Color3.fromRGB(214, 120, 150), { Material = Enum.Material.SmoothPlastic })
	cyl(m, "Lid", at + Vector3.new(0, h + 13, 0), 2, 7, GOLD)
	part(m, { Name = "Spout", Shape = Enum.PartType.Cylinder, Size = Vector3.new(12, 2.6, 2.6), Color = Color3.fromRGB(214, 120, 150),
		CFrame = CFrame.new(at + Vector3.new(9, h + 9, 0)) * CFrame.Angles(0, 0, math.rad(40)) })
	local steam = ball(m, "Steam", at + Vector3.new(14, h + 16, 0), 4, Color3.fromRGB(255, 238, 200), { Material = Enum.Material.Neon })
	local light = Instance.new("PointLight")
	light.Range = 40
	light.Brightness = 2
	light.Color = Color3.fromRGB(255, 220, 170)
	light.Parent = steam
	billboard(steam, "THE PIT HALL", 6, 1500, UDim2.fromOffset(300, 46), GOLD)
	m.Parent = folder
end

local function buildRing(folder, cfg)
	local m = Instance.new("Model")
	m.Name = "SleepingRing"
	m:SetAttribute("Mystery", "tg.sleeping_ring") -- reserved for the discovery prototype (not active)
	local c = cfg.ring
	local n = 7
	for i = 1, n do
		local a = (i / n) * math.pi * 2
		local pos = c + Vector3.new(math.cos(a) * cfg.ringRadius, 0, math.sin(a) * cfg.ringRadius)
		local hgt = 2.2 + (i % 3) * 0.7
		cyl(m, "Stem" .. i, pos, hgt, 0.9, Color3.fromRGB(226, 220, 236))
		ball(m, "Cap" .. i, pos + Vector3.new(0, hgt, 0), 2.6, Color3.fromRGB(70, 82, 110))
		ball(m, "Glass" .. i, pos + Vector3.new(0, hgt * 0.6, 0), 4.4, Color3.fromRGB(200, 230, 255),
			{ Material = Enum.Material.Glass, Transparency = 0.6 })
	end
	local plaque = part(m, { Name = "Plaque", Size = Vector3.new(3, 1.6, 0.3), Color = Color3.fromRGB(120, 110, 130),
		CFrame = CFrame.new(c + Vector3.new(0, 1.4, 0)) * CFrame.Angles(math.rad(-25), 0, 0) })
	billboard(plaque, "Something sleeps here.\nIt is afraid of the dark.", 3.2, 45, UDim2.fromOffset(280, 54), Color3.fromRGB(220, 230, 255))
	m.Parent = folder
end

-- The March Hare's Tea Cart (Milestone 5, slice 2): a striped cart with a canopy, a teapot sign and the Hare.
local function buildCart(folder, cfg)
	local m = Instance.new("Model")
	m.Name = "TeaCart"
	local at = cfg.cart
	local wood = Color3.fromRGB(168, 112, 70)
	local stripeA, stripeB = Color3.fromRGB(232, 92, 110), Color3.fromRGB(252, 240, 222)
	part(m, { Name = "Counter", Size = Vector3.new(12, 4, 5), Position = at + Vector3.new(0, 2.6, 0), Color = wood })
	for i, x in { -5, 5 } do
		cyl(m, "Wheel" .. i, at + Vector3.new(x, 0, -2.8), 0.6, 4.2, Color3.fromRGB(90, 60, 40))
	end
	for _, x in { -5.6, 5.6 } do
		for _, z in { -2.2, 2.2 } do
			part(m, { Name = "Pole", Size = Vector3.new(0.5, 7, 0.5), Position = at + Vector3.new(x, 8, z), Color = wood })
		end
	end
	for i = 0, 5 do -- striped canopy
		part(m, { Name = "Stripe", Size = Vector3.new(2.2, 0.4, 6.4), Position = at + Vector3.new(-5.5 + i * 2.2, 11.6, 0),
			Color = if i % 2 == 0 then stripeA else stripeB })
	end
	-- wares on the counter: tiny kettle, lamp, slab and cabinet
	cyl(m, "WareKettle", at + Vector3.new(-4, 4.6, 0), 1.2, 1.4, Color3.fromRGB(196, 120, 90))
	cyl(m, "WareLampStem", at + Vector3.new(-1.5, 4.6, 0), 1.4, 0.4, CREAM)
	ball(m, "WareLampCap", at + Vector3.new(-1.5, 6.2, 0), 1.3, Color3.fromRGB(236, 96, 120), { Material = Enum.Material.Neon })
	part(m, { Name = "WareSlab", Size = Vector3.new(2, 0.3, 2), Position = at + Vector3.new(1.3, 4.75, 0), Color = Color3.fromRGB(60, 60, 70) })
	part(m, { Name = "WareCabinet", Size = Vector3.new(1.1, 2.2, 1.1), Position = at + Vector3.new(4, 5.7, 0), Color = Color3.fromRGB(180, 210, 230), Material = Enum.Material.Glass, Transparency = 0.3 })
	-- the March Hare, behind the counter
	local fur = Color3.fromRGB(184, 150, 116)
	local hare = ball(m, "Hare", at + Vector3.new(0, 5.6, 3.6), 4, fur)
	hare:SetAttribute("NpcId", "npc.march_hare") -- GuideClient: F opens this keeper's shop
	ball(m, "HareHead", at + Vector3.new(0, 8.6, 3.4), 3, fur)
	for _, x in { -0.8, 0.8 } do
		part(m, { Name = "Ear", Size = Vector3.new(0.7, 3.4, 0.4), CFrame = CFrame.new(at + Vector3.new(x, 11.2, 3.6)) * CFrame.Angles(0, 0, math.rad(x * 12)), Color = fur })
	end
	part(m, { Name = "Hat", Size = Vector3.new(0.3, 0.3, 0.3), Position = at + Vector3.new(0, 10.2, 3.4), Color = INK })
	local sign = part(m, { Name = "Sign", Size = Vector3.new(9, 2.2, 0.3), Position = at + Vector3.new(0, 13.4, -1), Color = CREAM })
	faceText(sign, Enum.NormalId.Front, "TEA CART", INK)
	faceText(sign, Enum.NormalId.Back, "TEA CART", INK)
	billboard(hare, "The March Hare's Tea Cart", 12.5, 140, UDim2.fromOffset(280, 34), GOLD)
	m.Parent = folder
end

function B.build(cfg)
	local c = table.clone(B.DEFAULTS)
	for k, v in cfg or {} do
		c[k] = v
	end
	local world = workspace:FindFirstChild("World")
	assert(world, "Workspace.World is missing")
	local old = world:FindFirstChild("StarterArea")
	if old then
		old:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "StarterArea"
	buildDormouse(folder, c)
	buildSignpost(folder, c)
	buildArch(folder, "TeaGardenArch", c.teaArchX, c, "THE TEA GARDEN", "BACK TO THE MIDDLE", Color3.fromRGB(134, 196, 138))
	buildArch(folder, "PitHallArch", c.pitArchX, c, "YOUR PIT  \u{00B7}  THE PIT HALL", "BACK TO THE MIDDLE", Color3.fromRGB(176, 140, 214))
	buildBeacon(folder, c)
	buildRing(folder, c)
	buildCart(folder, c)
	folder.Parent = world
	return folder
end

return B
