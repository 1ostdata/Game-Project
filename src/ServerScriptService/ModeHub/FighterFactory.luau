-- FighterFactory: builds the single physical assembly for a fighter or test dummy.
-- Root = smooth Ball collider (Fighter group). Cosmetics come from the hero definition and are
-- massless, non-colliding and non-queryable; each client hides the inactive form locally.
-- Roll form look (every fighter, bot and dummy): a two-tone capsule ball, clear on one half and tinted in
-- one colour per account on the other, with the owner's Roblox avatar inside. The whole capsule rolls as one
-- piece (no-slip spin, so the coloured half travels over the top and under the avatar as the ball rolls and
-- stays wherever it stopped), while the avatar stays upright, faces the travel direction and runs on the
-- bottom of the ball (Presentation sets its weld each frame and animates it locally on every client).
local Players = game:GetService("Players")
local ServerStorage = game:GetService("ServerStorage")
local Ctx = require(script.Parent.Context)
local S, Logic, CG, Units = Ctx.S, Ctx.Logic, Ctx.CG, Ctx.Units

local Factory = {}

-- unit-diameter lower bowl (sphere cut 0.08 D below its centre); its CFrame origin is the sphere centre
local CUP_TEMPLATE = ServerStorage:WaitForChild("ModeHubAssets"):WaitForChild("BallCup")
local CUP_CUT = -0.08 -- cut plane, fraction of the diameter below the centre (matches the template)
local GLASS_SCALE = 0.99 -- glass diameter / collider diameter
local CUP_SCALE = 0.965 -- cup diameter / collider diameter (inside the glass, no z-fighting)
local AVATAR_HEIGHT = 0.9 -- summed R15 body-part height / collider diameter (joints overlap: stands ~0.7 D tall)
local AVATAR_MIN_FIT = 0.75 -- smallest scale (of the target size) used to fit accessories inside the glass

local SHAPES = { Ball = Enum.PartType.Ball, Block = Enum.PartType.Block, Cylinder = Enum.PartType.Cylinder }

local function toStuds(cf: CFrame): CFrame
	return CFrame.new(cf.Position * Units.STUDS_PER_METER) * cf.Rotation
end

local function weld(p0: BasePart, p1: BasePart, name: string, c0: CFrame?): Weld
	local w = Instance.new("Weld")
	w.Name = name
	w.Part0 = p0
	w.Part1 = p1
	w.C0 = c0 or CFrame.identity
	w.Parent = p1
	return w
end

local function makeCosmetic(spec): Part
	local p = Instance.new("Part")
	p.Name = spec.name
	p.Shape = SHAPES[spec.shape] or Enum.PartType.Block
	p.Size = spec.size * Units.STUDS_PER_METER
	p.Color = spec.color
	p.Material = spec.material
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Transparency = 0
	p.CastShadow = true
	CG.applyCosmetic(p)
	p:SetAttribute("CosmeticForm", spec.form)
	return p
end

-- One saturated colour per account: golden-ratio hue spread, so neighbouring ids land far apart on the
-- colour wheel. Bots and dummies (no account) hash their name instead, so they keep a stable colour too.
function Factory.ballColor(userId: number?, name: string?): Color3
	local key = userId or 0
	if key <= 0 then
		key = 0
		local s = name or ""
		for i = 1, #s do
			key = (key * 31 + string.byte(s, i)) % 2147483647
		end
	end
	local hue = (key * 0.6180339887498949) % 1
	return Color3.fromHSV(hue, 0.78, 0.95)
end

-- upright parts carry their rest offset from the ball centre; Presentation adds yaw (and the struck-ball
-- lead) on top of it every frame
local function uprightWeld(root: BasePart, p: BasePart, name: string, base: CFrame): Weld
	local w = weld(root, p, name, base)
	w:SetAttribute("UprightBase", base)
	return w
end

local function buildCapsule(model: Model, root: BasePart, d: number, color: Color3, form: string)
	local glassD = d * GLASS_SCALE
	local glass = Instance.new("Part")
	glass.Name = "RollShell" -- Presentation spins the part with this name (no-slip roll)
	glass.Shape = Enum.PartType.Ball
	glass.Size = Vector3.one * glassD
	-- SmoothPlastic, not the Glass material: Roblox does not draw transparent parts behind Glass-material
	-- parts, which would hide the tinted cup entirely
	glass.Material = Enum.Material.SmoothPlastic
	glass.Color = color:Lerp(Color3.new(1, 1, 1), 0.8)
	glass.Transparency = 0.8
	glass.Reflectance = 0.25
	glass.CastShadow = false
	glass.TopSurface, glass.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
	CG.applyCosmetic(glass)
	glass:SetAttribute("CosmeticForm", form)
	glass.CFrame = root.CFrame
	glass.Parent = model
	weld(root, glass, "ShellWeld")

	-- lower cup: tinted glass in the account colour (the avatar's legs show through it)
	local cupD = d * CUP_SCALE
	local cup = CUP_TEMPLATE:Clone()
	cup.Name = "BallCup"
	cup.Size = cup:GetAttribute("UnitSize") * cupD
	cup.UsePartColor = true
	cup.Color = color
	cup.Material = Enum.Material.SmoothPlastic
	cup.Transparency = 0.45
	cup.Reflectance = 0.15
	cup.CastShadow = false
	CG.applyCosmetic(cup)
	cup:SetAttribute("CosmeticForm", form)
	cup.CFrame = glass.CFrame
	cup.Parent = model
	weld(glass, cup, "CupWeld") -- rolls with the glass
end

-- The owner's avatar (a default one for bots and dummies), scaled to stand on the inside of the cup.
-- Purely visual: every part is a massless, non-colliding, non-queryable cosmetic welded to the root, the
-- Humanoid's state machine is off (it applies no forces), and the server's Animator is removed so each
-- client animates it locally from the ball's motion. Loads asynchronously; the ball works without it.
-- standing height from the R15 body chain (accessories and unassembled joint positions don't skew it)
local BODY_CHAIN = { "Head", "UpperTorso", "LowerTorso", "LeftUpperLeg", "LeftLowerLeg", "LeftFoot" }
local function bodyHeight(rig: Model): number
	local h = 0
	for _, name in BODY_CHAIN do
		local p = rig:FindFirstChild(name)
		if p and p:IsA("BasePart") then
			h += p.Size.Y
		end
	end
	return h
end

local function attachAvatar(model: Model, root: BasePart, d: number, userId: number?)
	-- deferred: the caller parents the model right after build, and a default avatar can build without
	-- yielding at all
	task.defer(function()
		local desc: HumanoidDescription? = nil
		if userId and userId > 0 then
			local ok, res = pcall(Players.GetHumanoidDescriptionFromUserId, Players, userId)
			if ok then
				desc = res
			end
		end
		local ok, rig = pcall(Players.CreateHumanoidModelFromDescription, Players, desc or Instance.new("HumanoidDescription"), Enum.HumanoidRigType.R15)
		if not ok or not rig then
			warn("[MH] avatar build failed for", model.Name, rig)
			return
		end
		if not root:IsDescendantOf(workspace) then
			rig:Destroy() -- despawned while loading
			return
		end
		rig.Name = "Avatar"
		local hum = rig:FindFirstChildOfClass("Humanoid")
		local hrp = rig:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not hum or not hrp then
			rig:Destroy()
			return
		end
		hum.EvaluateStateMachine = false
		hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		hum.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
		hum.BreakJointsOnDeath = false
		hum.RequiresNeck = false
		local animator = hum:FindFirstChildOfClass("Animator")
		if animator then
			animator:Destroy()
		end
		-- the avatar's own animation pack: the built rig's Animate script already holds the ids from the
		-- HumanoidDescription. Keep them as attributes (clients play them) before the script is removed.
		local animate = rig:FindFirstChild("Animate")
		if animate then
			for key, folder in { idle = "idle", walk = "walk", run = "run", jump = "jump", fall = "fall" } do
				local f = animate:FindFirstChild(folder)
				local anim = f and f:FindFirstChildWhichIsA("Animation")
				if anim and anim.AnimationId ~= "" then
					rig:SetAttribute("Anim_" .. key, anim.AnimationId)
				end
			end
		end
		for _, x in rig:GetDescendants() do
			if x:IsA("BaseScript") then
				x:Destroy()
			end
		end
		local height = bodyHeight(rig)
		if height > 1e-3 then
			rig:ScaleTo(rig:GetScale() * d * AVATAR_HEIGHT / height)
		end
		local fitted = rig:GetScale()
		for _, p in rig:GetDescendants() do
			if p:IsA("BasePart") then
				local tr = p.Transparency
				CG.applyCosmetic(p)
				p.Transparency = tr
				p.Anchored = false
				p.CastShadow = p ~= hrp
			end
		end
		-- feet on the inside bottom of the cup (HipHeight is HRP bottom to floor, and scales with the rig)
		local feetBelowHrp = hum.HipHeight + hrp.Size.Y * 0.5
		local innerBottom = -d * CUP_SCALE * 0.5 + d * 0.03
		local base = CFrame.new(0, innerBottom + feetBelowHrp, 0)
		rig:PivotTo(root.CFrame * base * hrp.CFrame:ToObjectSpace(rig:GetPivot()))
		rig.Parent = model
		local w = uprightWeld(root, hrp, "AvatarWeld", base)
		-- fit inside the glass: tall hats or wide accessories shrink the whole avatar (box corners, so this errs
		-- on the safe side), but never below AVATAR_MIN_FIT of the target size. Only the part above the rim is
		-- checked: the feet always sit at the bottom of the sphere, hidden inside the opaque cup.
		local limit = d * GLASS_SCALE * 0.5 * 0.97
		local cutY = root.Position.Y + CUP_CUT * d * CUP_SCALE
		for _ = 1, 2 do
			local far = 0
			for _, p in rig:GetDescendants() do
				if p:IsA("BasePart") and p ~= hrp then
					local h = p.Size * 0.5
					for _, c in { Vector3.new(1, 1, 1), Vector3.new(1, 1, -1), Vector3.new(1, -1, 1), Vector3.new(1, -1, -1), Vector3.new(-1, 1, 1), Vector3.new(-1, 1, -1), Vector3.new(-1, -1, 1), Vector3.new(-1, -1, -1) } do
						local corner = p.CFrame * (h * c)
						if corner.Y > cutY then
							far = math.max(far, (corner - root.Position).Magnitude)
						end
					end
				end
			end
			if far <= limit then
				break
			end
			local k = math.max(AVATAR_MIN_FIT * fitted / rig:GetScale(), limit / far)
			if k >= 0.999 then
				break
			end
			rig:ScaleTo(rig:GetScale() * k)
			base = CFrame.new(0, innerBottom + hum.HipHeight + hrp.Size.Y * 0.5, 0)
			w.C0 = base
			w:SetAttribute("UprightBase", base)
		end
	end)
end

function Factory.gravityForce(mass: number, fighterGravity: number?): Vector3
	-- fighter-specific gravity relative to the existing Workspace gravity
	return Vector3.new(0, mass * (workspace.Gravity - (fighterGravity or S.FighterGravity)), 0)
end

function Factory.setFormVisuals(model: Model, form: string)
	model:SetAttribute("Form", form)
end

-- opts: { name, kind = "Fighter"|"Dummy", ownerUserId, gen, form, cframe, hero }
function Factory.build(opts): (Model, Part)
	local hero = opts.hero
	local model = Instance.new("Model")
	model.Name = opts.name
	model.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	model:SetAttribute("Kind", opts.kind)
	model:SetAttribute("HeroId", hero and hero.id or "")
	model:SetAttribute("OwnerUserId", opts.ownerUserId or 0)
	model:SetAttribute("Gen", opts.gen or 0)
	model:SetAttribute("Form", opts.form)
	model:SetAttribute("Empowered", false)
	model:SetAttribute("Grappling", false)
	model:SetAttribute("GrappleAnchor", Vector3.zero)
	model:SetAttribute("Slamming", false)
	model:SetAttribute("Health", hero and hero.stats.health or 100)
	model:SetAttribute("Impacts", 0)
	model:SetAttribute("UltCharge", 0)

	local d = if opts.form == "Roll" then S.RollDiameter else S.WalkDiameter
	local root = Instance.new("Part")
	root.Name = "Root"
	root.Shape = Enum.PartType.Ball
	root.Size = Vector3.one * d
	root.Transparency = 1
	root.CollisionGroup = CG.Fighter
	root.CanCollide = true
	root.CanTouch = false
	root.CanQuery = true
	root.TopSurface = Enum.SurfaceType.Smooth
	root.BottomSurface = Enum.SurfaceType.Smooth
	root.CustomPhysicalProperties = Logic.formPhysics(opts.form, S)
	root.CFrame = opts.cframe
	root.Parent = model
	model.PrimaryPart = root

	local att = Instance.new("Attachment")
	att.Name = "RootAtt"
	att.Parent = root

	local ao = Instance.new("AlignOrientation")
	ao.Name = "Upright"
	ao.Mode = Enum.OrientationAlignmentMode.OneAttachment
	ao.Attachment0 = att
	ao.RigidityEnabled = true
	ao.CFrame = opts.cframe.Rotation
	ao.Parent = root

	local vf = Instance.new("VectorForce")
	vf.Name = "GravityComp"
	vf.Attachment0 = att
	vf.RelativeTo = Enum.ActuatorRelativeTo.World
	vf.ApplyAtCenterOfMass = true
	vf.Force = Factory.gravityForce(S.FighterMass)
	vf.Parent = root

	-- roll form: the capsule ball (replaces any hero roll-form cosmetics); walker-form cosmetics stay
	local color = Factory.ballColor(opts.ownerUserId, opts.name)
	model:SetAttribute("BallColor", color)
	local forms = hero and hero.locomotion and hero.locomotion.forms
	local rollForm = if forms and table.find(forms, "Walk") then "Roll" else "Both"
	buildCapsule(model, root, S.RollDiameter, color, rollForm)
	if hero then
		for _, spec in hero.identity.cosmetics do
			if spec.form == "Walk" and not spec.spinRoot and not spec.spin then
				local p = makeCosmetic(spec)
				local c0 = toStuds(spec.offset)
				p.CFrame = root.CFrame * c0
				p.Parent = model
				weld(root, p, spec.name .. "Weld", c0)
			end
		end
	end
	attachAvatar(model, root, S.RollDiameter, opts.ownerUserId)

	return model, root
end

return Factory
