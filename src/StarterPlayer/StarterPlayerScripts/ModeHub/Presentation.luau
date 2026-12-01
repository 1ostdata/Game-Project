-- Presentation (stripped): the minimum needed to read the ball. No sounds, no particles, no auras,
-- trails, bursts, flashes or hitstop. Kept: shell no-slip roll, form cosmetics, the grapple rope line,
-- the boop separation ring, the orange shell tint above OrangeTintSpeed, and the struck-ball lead offset
-- (so the attacker sees the target where it can be hit). Never touches physics, input or networking.
-- Boop glow: the ball glows whenever it can deliver a boop right now: Fireball lit (lights at 15 m/s, stays
-- to 13 m/s), the 1.5 s after releasing a lit grapple, the brief wall grace, or a chained boop (>= 7.5 m/s
-- within 1.75 s of the last accepted boop). It reads the same gate that awards the hit: st.boopPowered for
-- your own ball, the server's BoopPowered attribute for everyone else.
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ModeHub = ReplicatedStorage:WaitForChild("ModeHub")
local Shared = ModeHub:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("MovementConfig"))
local Logic = require(Shared:WaitForChild("MovementLogic"))
local CG = require(Shared:WaitForChild("CollisionGroups"))
local S = Config.S

local Presentation = {}

function Presentation.start(Controller)
	local st = Controller.state
	local wsRoot = workspace:WaitForChild("ModeHub")
	local fighters = wsRoot:WaitForChild("Fighters")
	local actors = wsRoot:WaitForChild("TestActors")
	local fx = Instance.new("Folder")
	fx.Name = "LocalFX"
	fx.Parent = wsRoot:WaitForChild("Runtime")
	local visuals = {}
	Controller.cues = {} -- kept for the ClientTest status table (no cues are played any more)

	local ring = Instance.new("CylinderHandleAdornment")
	ring.Name = "BoopSeparation"
	ring.Height = 0.065
	ring.Transparency = 0.22
	ring.Visible = false
	ring.Parent = fx
	local clear = Color3.fromRGB(102, 222, 173)
	local inside = Color3.fromRGB(255, 174, 83)

	local function updateSeparationRing()
		local root = st.root
		local active = root and root.Parent and st.location ~= "hub" and st.form == "Roll"
			and st.kit and st.kit.byHandler["passive.empowered"] ~= nil
		ring.Visible = active == true
		ring.Adornee = if active then root else nil
		if not active then return end
		local target = st.boop.lastTarget
		local other = target and target:FindFirstChild("Root")
		local targetRadius = if other then other.Size.X * 0.5 else S.RollDiameter * 0.5
		local radius = Logic.boopRearmRadius(root.Size.X * 0.5, targetRadius, S)
		ring.Radius = radius
		ring.InnerRadius = radius - 0.15
		ring.CFrame = root.CFrame.Rotation:Inverse() * CFrame.new(0, 0.12 - root.Size.Y * 0.5, 0) * CFrame.Angles(math.pi / 2, 0, 0)
		local pair = target and st.boop.pairs[target]
		ring.Color3 = if pair and not pair.separated then inside else clear
	end

	local function getVis(model: Model)
		local v = visuals[model]
		if v then
			return v
		end
		local anchorPart = Instance.new("Part")
		anchorPart.Name = "RopeAnchor"
		anchorPart.Anchored = true
		anchorPart.Transparency = 1
		anchorPart.Size = Vector3.one * 0.2
		CG.applyCosmetic(anchorPart)
		anchorPart.Parent = fx
		local a1 = Instance.new("Attachment")
		a1.Parent = anchorPart
		local beam = Instance.new("Beam")
		beam.Attachment1 = a1
		beam.Width0, beam.Width1 = 0.45, 0.45
		beam.FaceCamera = true
		beam.Segments = 1
		beam.Color = ColorSequence.new(Color3.fromRGB(255, 190, 60))
		beam.Enabled = false
		beam.Parent = anchorPart
		local root = model:FindFirstChild("Root")
		local ropeOut = Instance.new("Attachment")
		ropeOut.Name = "RopeOut"
		ropeOut.Parent = root
		beam.Attachment0 = ropeOut
		local glow = Instance.new("Highlight")
		glow.Name = "BoopGlow"
		glow.FillColor = Color3.fromRGB(255, 226, 110)
		glow.OutlineColor = Color3.fromRGB(255, 250, 215)
		glow.DepthMode = Enum.HighlightDepthMode.Occluded
		glow.Enabled = false
		glow.Adornee = model
		glow.Parent = fx
		v = { shellRot = CFrame.identity, anchorPart = anchorPart, beam = beam, ropeOut = ropeOut, glow = glow, glowAmt = 0 }
		visuals[model] = v
		return v
	end

	-- cosmetic parts carry a CosmeticForm attribute ("Roll", "Walk" or "Both") from the hero definition
	local function applyFormVisibility(model: Model, form: string)
		for _, p in model:GetChildren() do
			if p:IsA("BasePart") then
				local cf = p:GetAttribute("CosmeticForm")
				if cf then
					p.LocalTransparencyModifier = if cf == "Both" or cf == form then 0 else 1
				end
			end
		end
	end

	local rollRayParams = CG.worldRayParams()

	-- The avatar's own animation pack (Anim_<key> attributes the server copies from the rig's Animate script),
	-- falling back to Roblox's standard R15 set. Played locally on the avatar inside every ball (the server
	-- removes its Animator, so nothing here replicates and each client animates every ball from its own view).
	local DEFAULT_ANIMS = {
		idle = "rbxassetid://507766666",
		walk = "rbxassetid://507777826",
		run = "rbxassetid://507767714",
		jump = "rbxassetid://507765000",
		fall = "rbxassetid://507767968",
	}
	local ANIM_WALK_FROM = 1.5 -- studs/s: below this the avatar idles
	local ANIM_RUN_FROM = 14 -- studs/s: above this it runs (walk in between)

	-- Avatar motion: it walks / runs whichever way the ball travels (it turns to face any direction of motion,
	-- never spins on its own) and leans forward into the run, climbing the inside of the ball like a hamster
	-- wheel. All local, cosmetic only.
	local LEAN_MAX = math.rad(28) -- forward lean at LEAN_FULL speed
	local LEAN_FULL = 60 -- studs/s
	local TURN_RATE = 18 -- 1/s: how fast the avatar turns to face a new direction of travel

	-- the parts that stay upright inside the rolling capsule: the avatar's root (AvatarWeld), plus any part
	-- welded with an UprightWeld; each weld carries its rest offset in the UprightBase attribute. The cup is
	-- welded to the glass and rolls with it, around the avatar.
	local function collectUprights(model: Model, vis)
		local list = {}
		for _, c in model:GetChildren() do
			if c:IsA("BasePart") then
				local w = c:FindFirstChild("UprightWeld")
				if w and w:IsA("Weld") then
					table.insert(list, w)
				end
			elseif c.Name == "Avatar" and c:IsA("Model") then
				local hrp = c:FindFirstChild("HumanoidRootPart")
				local w = hrp and hrp:FindFirstChild("AvatarWeld")
				if w and w:IsA("Weld") then
					table.insert(list, w)
				end
			end
		end
		vis.uprights = list
		vis.uprightChildren = #model:GetChildren()
		vis.uprightAvatar = model:FindFirstChild("Avatar")
	end

	local function avatarTracks(vis, hum: Humanoid, avatar: Model)
		local a = vis.anim
		if a and a.hum == hum then
			return a
		end
		if a then
			for _, t in a.tracks do
				t:Stop(0)
			end
		end
		local animator = hum:FindFirstChildOfClass("Animator")
		if not animator then
			animator = Instance.new("Animator")
			animator.Parent = hum
		end
		a = { hum = hum, tracks = {}, cur = nil }
		for key, fallback in DEFAULT_ANIMS do
			local own = avatar:GetAttribute("Anim_" .. key)
			local anim = Instance.new("Animation")
			anim.AnimationId = if type(own) == "string" and own ~= "" then own else fallback
			local ok, track = pcall(animator.LoadAnimation, animator, anim)
			if ok and track then
				track.Looped = true
				track.Priority = if key == "idle" then Enum.AnimationPriority.Idle else Enum.AnimationPriority.Movement
				a.tracks[key] = track
			end
		end
		vis.anim = a
		return a
	end

	-- Struck-ball lead: the Controller predicts where a ball it just booped really is (replicated physics shows
	-- it ~0.3-0.45 s late); only the shell weld is offset, the physical root is never touched. The Controller
	-- publishes the absolute drawn centre; the offset is taken against the root as it is now, at render time.
	local function leadOffset(model: Model, root: BasePart): Vector3
		local lp = st.boop and st.boop.leadPos
		local p = lp and lp[model]
		if p then
			return p - root.Position
		end
		local lo = st.boop and st.boop.leadOff
		return lo and lo[model] or Vector3.zero
	end

	local function update(model: Model, dt: number)
		local root = model:FindFirstChild("Root") :: BasePart?
		if not root then
			return
		end
		local vis = getVis(model)
		local isLocal = model == st.model
		local form = if isLocal then st.form else (model:GetAttribute("Form") or "Roll")
		local grappling, anchor
		if isLocal then
			grappling = st.grapple ~= nil
			anchor = st.grapple and st.grapple.anchor
		else
			grappling = model:GetAttribute("Grappling") == true
			anchor = model:GetAttribute("GrappleAnchor")
		end
		applyFormVisibility(model, form)
		local shell = model:FindFirstChild("RollShell")
		if shell and (form == "Roll" or shell:GetAttribute("CosmeticForm") == "Both") then
			local weld = shell:FindFirstChild("ShellWeld") :: Weld?
			if weld then
				-- no-slip visual roll: omega = tangential ground speed / visual radius about contact normal x travel.
				-- The speed is the drawn ball's actual movement this frame (smoothed), not the reported velocity: a
				-- ball pushed against a wall reports speed without moving and would spin in place. Teleports and
				-- respawns (a jump of more than 20 studs in one frame) count as no movement.
				local r = (shell :: BasePart).Size.X * 0.5
				local drawn = root.Position + (if isLocal then Vector3.zero else leadOffset(model, root))
				local step = if vis.prevDrawn then drawn - vis.prevDrawn else Vector3.zero
				vis.prevDrawn = drawn
				local vRaw = if dt > 1e-4 and step.Magnitude < 20 then step / dt else Vector3.zero
				vis.vRoll = (vis.vRoll or vRaw):Lerp(vRaw, 1 - math.exp(-dt / 0.05))
				local v = vis.vRoll
				local hit = workspace:Raycast(root.Position, Vector3.new(0, -(root.Size.Y * 0.5 + 0.6), 0), rollRayParams)
				if hit then
					local n = hit.Normal
					local vt = v - n * v:Dot(n)
					if vt.Magnitude > 0.5 then
						vis.spinAxis = n:Cross(vt.Unit)
						vis.spinRate = vt.Magnitude / r
					else
						vis.spinRate = 0
					end
				end
				if vis.spinAxis and (vis.spinRate or 0) > 0 then
					vis.shellRot = CFrame.fromAxisAngle(vis.spinAxis, vis.spinRate * dt) * vis.shellRot
				end
				local lead = if isLocal then Vector3.zero else leadOffset(model, root)
				weld.C0 = CFrame.new(root.CFrame:VectorToObjectSpace(lead)) * root.CFrame.Rotation:Inverse() * vis.shellRot
			end
		end
		-- the info bar above the ball (the server's Readout billboard, adorned to the root) rides with the drawn
		-- ball: same lead offset as the shell, set locally so it never replicates
		local readout = model:FindFirstChild("Readout")
		if readout and readout:IsA("BillboardGui") then
			local lead = if isLocal then Vector3.zero else leadOffset(model, root)
			if readout.StudsOffsetWorldSpace ~= lead then
				readout.StudsOffsetWorldSpace = lead
			end
		end
		-- upright interior: the avatar faces the travel direction (smoothed) and stays level while the whole
		-- two-tone capsule rolls around it, and rides the same struck-ball lead as the shell
		if not vis.uprights or vis.uprightChildren ~= #model:GetChildren() or vis.uprightAvatar ~= model:FindFirstChild("Avatar") then
			collectUprights(model, vis)
		end
		local vel = root.AssemblyLinearVelocity
		local hs = Vector3.new(vel.X, 0, vel.Z).Magnitude
		if #vis.uprights > 0 then
			if not vis.yaw then
				local look = root.CFrame.LookVector
				vis.yaw = math.atan2(-look.X, -look.Z)
			end
			-- omnidirectional: face whichever way the ball is travelling (forward, sideways or back), shortest turn
			if hs > 2 then
				local target = math.atan2(-vel.X, -vel.Z)
				local diff = (target - vis.yaw + math.pi) % (2 * math.pi) - math.pi
				vis.yaw += diff * (1 - math.exp(-dt * TURN_RATE))
			end
			local lead = if isLocal then Vector3.zero else leadOffset(model, root)
			local frame = CFrame.new(root.CFrame:VectorToObjectSpace(lead)) * root.CFrame.Rotation:Inverse() * CFrame.Angles(0, vis.yaw, 0)
			-- avatar only: lean into the run (rotating about the ball centre keeps the feet on the inside of the
			-- sphere, so it climbs the back wall like a hamster wheel)
			vis.lean = (vis.lean or 0) + (LEAN_MAX * math.clamp(hs / LEAN_FULL, 0, 1) - (vis.lean or 0)) * (1 - math.exp(-dt * 8))
			local avatarFrame = frame * CFrame.Angles(-vis.lean, 0, 0)
			for _, w in vis.uprights do
				local base = w:GetAttribute("UprightBase")
				if typeof(base) == "CFrame" then
					w.C0 = (if w.Name == "AvatarWeld" then avatarFrame else frame) * base
				end
			end
		end
		-- avatar animation from the ball's motion: idle / walk / run (speed-matched) on the ground, fall in the air
		local avatar = vis.uprightAvatar
		local hum = avatar and avatar:FindFirstChildOfClass("Humanoid")
		if hum then
			local visible = form == "Roll" or model:GetAttribute("Kind") == "Dummy"
			if visible ~= vis.avatarVisible then
				vis.avatarVisible = visible
				for _, p in avatar:GetDescendants() do
					if p:IsA("BasePart") or p:IsA("Decal") then
						p.LocalTransparencyModifier = if visible then 0 else 1
					end
				end
			end
			local a = avatarTracks(vis, hum, avatar)
			local ground = workspace:Raycast(root.Position, Vector3.new(0, -(root.Size.Y * 0.5 + 1.2), 0), rollRayParams)
			local want = if not ground then (if vel.Y > 4 then "jump" else "fall")
				elseif hs > ANIM_RUN_FROM then "run"
				elseif hs > ANIM_WALK_FROM then "walk"
				else "idle"
			if want ~= a.cur and a.tracks[want] then
				if a.cur and a.tracks[a.cur] then
					a.tracks[a.cur]:Stop(0.2)
				end
				a.tracks[want]:Play(0.2)
				a.cur = want
			end
			local tr = a.cur and a.tracks[a.cur]
			if tr then
				local sp = if a.cur == "run" then math.clamp(hs / 24, 0.7, 2.6) elseif a.cur == "walk" then math.clamp(hs / 8, 0.5, 1.6) else 1
				if math.abs(tr.Speed - sp) > 0.05 then
					tr:AdjustSpeed(sp)
				end
			end
		end
		-- speed tint: the shell turns orange whenever horizontal speed is above OrangeTintSpeed
		if shell and shell:IsA("BasePart") then
			if not vis.shellBase then
				vis.shellBase = shell.Color
				vis.tint = 0
			end
			local hv = root.AssemblyLinearVelocity
			local fast = Vector3.new(hv.X, 0, hv.Z).Magnitude > S.OrangeTintSpeed
			local tint = math.clamp(vis.tint + (if fast then dt else -dt) / math.max(S.OrangeTintFade, 1e-3), 0, 1)
			if tint ~= vis.tint or not vis.tintSet then
				vis.tint, vis.tintSet = tint, true
				shell.Color = vis.shellBase:Lerp(Color3.fromRGB(255, 120, 25), tint)
			end
		end
		-- boop glow (fades in/out over 0.08 s so it reads cleanly without flicker)
		do
			local powered = if isLocal then st.boopPowered == true else model:GetAttribute("BoopPowered") == true
			vis.glowAmt = math.clamp(vis.glowAmt + (if powered then dt else -dt) / 0.08, 0, 1)
			vis.glow.Enabled = vis.glowAmt > 0.01
			vis.glow.FillTransparency = 1 - 0.2 * vis.glowAmt -- light fill: the account colour of the cup still reads
			vis.glow.OutlineTransparency = 1 - vis.glowAmt
		end
		-- rope: from the ball surface facing the anchor; while the local claw is still flying the far end
		-- travels out to the anchor
		if grappling and anchor and vis.ropeOut.Parent == root then
			local center = root.Position
			local toA = anchor - center
			local dist = toA.Magnitude
			local far = anchor
			if isLocal and st.grapple and st.grapple.attachAt and os.clock() < st.grapple.attachAt then
				local span = math.max(st.grapple.attachAt - st.grapple.t0, 1e-3)
				far = center:Lerp(anchor, math.clamp((os.clock() - st.grapple.t0) / span, 0, 1))
			end
			if dist > 1e-3 then
				local rr = root.Size.X * 0.5
				vis.ropeOut.Position = root.CFrame:VectorToObjectSpace(toA.Unit * math.min(rr * 0.98, dist * 0.5))
			end
			vis.anchorPart.CFrame = CFrame.new(far)
			vis.beam.Enabled = (far - center).Magnitude > root.Size.X * 0.5
		else
			vis.beam.Enabled = false
		end
	end

	local folders = { fighters, actors }
	local frameNo = 0
	RunService:BindToRenderStep("MH_Presentation", Enum.RenderPriority.Camera.Value + 2, function(dt)
		frameNo += 1
		updateSeparationRing()
		for _, folder in folders do
			for _, model in folder:GetChildren() do
				if model:IsA("Model") then
					update(model, dt)
					local vis = visuals[model]
					if vis then vis.seenFrame = frameNo end
				end
			end
		end
		for model, vis in visuals do
			if vis.seenFrame ~= frameNo then
				vis.anchorPart:Destroy()
				vis.glow:Destroy()
				visuals[model] = nil
			end
		end
	end)
end

return Presentation
