-- Controller: input, client prediction, reconciliation, and the single movement writer for the
-- local fighter. Ability input is kit-driven: input -> slot -> ability definition -> handler.
-- Handlers with a client predictor (kit.form, kit.grapple, kit.slam) respond on the next step;
-- any other handler is sent as a generic slot activation and resolved by the server.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ModeHub = ReplicatedStorage:WaitForChild("ModeHub")
local Shared = ModeHub:WaitForChild("Shared")
local Remotes = ModeHub:WaitForChild("Remotes")
local Units = require(Shared:WaitForChild("Units"))
local Config = require(Shared:WaitForChild("MovementConfig"))
local Logic = require(Shared:WaitForChild("MovementLogic"))
local CG = require(Shared:WaitForChild("CollisionGroups"))
local Net = require(Shared:WaitForChild("Net"))
local Params = require(Shared:WaitForChild("Params"))
local Registries = require(Shared:WaitForChild("Registries"))

local S = Params.build(nil, nil) -- effective movement table; rebuilt from hero overrides + rule scales
local UP = Vector3.yAxis
local player = Players.LocalPlayer

local Controller = {}
Controller.mouseFree = false
Controller.spectateCF = nil
Controller.Spawned = Instance.new("BindableEvent")
Controller.LocalBoop = Instance.new("BindableEvent") -- (hitId, point, dir, targetModel, dv): predicted hit-confirm, same step
Controller.LocalBoopResult = Instance.new("BindableEvent") -- (hitId, ok): server verdict for a predicted hit
Controller.LocalWallBounce = Instance.new("BindableEvent") -- (point, normal, kind)
Controller.FireballChanged = Instance.new("BindableEvent") -- (lit): predicted Fireball transition
Controller.BoopPoweredChanged = Instance.new("BindableEvent") -- (powered, fireball): this ball can / can no longer deliver a boop

local st = {
	gen = 0,
	seq = 0,
	model = nil :: Model?,
	root = nil :: BasePart?,
	form = "Walk",
	heroId = nil :: string?,
	kit = nil :: any,
	location = "hub",
	scales = Params.DefaultScales,
	cooldowns = {},
	freeze = nil :: any,
	stunUntil = 0,
	chimeUntil = 0,
	grapple = nil :: any,
	slam = nil :: any,
	empowered = false,
	grounded = false,
	groundNormal = UP,
	lastGroundedT = -1,
	lastJumpT = -1,
	clearance = nil :: number?,
	jumpBufferT = -1,
	holdPos = nil :: Vector3?,
	pausedUntil = 0,
	pending = {},
	impulses = {},
	impulseQueue = Vector3.zero,
	yaw = 0,
	pitch = math.rad(-12),
	facing = 0,
	moveOverride = nil :: Vector2?,
	grappleHeld = false,
	lastMoveSent = Vector3.zero,
	lastMoveSentT = 0,
	fps = 60,
	frameBurnMs = 0,
	lastDeny = "-",
	lastDenyT = 0,
	lastSlamClearance = nil :: number?,
	events = {},
	record = nil :: any,
	cheat = nil :: any,
	testLock = false, -- Studio playtests: ignore live keyboard/mouse so scripted runs are repeatable
	wish = Vector3.zero,
	knock = nil :: any, -- { id, untilT }: server launch in flight, input steering suspended
	boop = { prev = nil, tgtPrev = {}, pairs = {}, pending = {}, counter = 0 },
	wallImpact = nil :: any, -- { normal, t, into, vIn }: latest wall impact with pre-impact velocity
	lastBounce = nil :: any,
	nextWallBounceT = 0,
	jumpWaitWall = false,
	lastGrappleAttachT = -1,
	releaseTangent = nil :: Vector3?,
	stats = { formSwaps = 0, superBounces = 0, boopsSeen = 0, impulsesApplied = 0, corrections = 0, slamPulses = 0, boopsPredicted = 0, boopsConfirmed = 0, boopsRejected = 0, wallBounces = 0 },
}
Controller.state = st

local rayParams = CG.worldRayParams()
local overlapParams = CG.worldOverlapParams()
local fitProbe: Part

local function clock(): number
	return os.clock()
end
local function serverNow(): number
	return workspace:GetServerTimeNow()
end
local function radius(): number
	return Logic.formRadius(st.form, S)
end
local function m(studs: number?): number?
	return if studs then Units.toMeters(studs) else nil
end

local function logEvent(kind: string, data: any)
	table.insert(st.events, { t = clock(), kind = kind, data = data })
	if #st.events > 400 then
		table.remove(st.events, 1)
	end
end

local function send(action: string, payload: any): number
	st.seq += 1
	Remotes.InputCommand:FireServer(st.gen, st.seq, action, payload or {})
	return st.seq
end

local function deny(action: string, reason: string)
	st.lastDeny = action .. ": " .. reason
	st.lastDenyT = clock()
	logEvent("LocalDeny", { action = action, reason = reason })
end

---------------------------------------------------------------- hero, kit, params
local function rebuildParams(heroId: string?, scales)
	local hero = heroId and Registries.Heroes:get(heroId)
	st.scales = scales or Params.DefaultScales
	S = Params.build(hero and hero.stats.movementOverrides, st.scales)
	-- Studio tuning experiments (ClientTest "tune"): reapplied over every rebuild; empty in live play
	if st.tuneOverrides and next(st.tuneOverrides) then
		S = table.clone(S) -- Params.build returns a frozen table
		for key, value in st.tuneOverrides do
			S[key] = value
		end
	end
	st.fireballThreshold = S.FireballSpeedThreshold
end

local function resolveKit(heroId: string?)
	local hero = heroId and Registries.Heroes:get(heroId)
	if not hero then
		st.kit = nil
		return
	end
	local kit = { hero = hero, slots = {}, byHandler = {} }
	for slot, abilityId in hero.slots do
		local a = Registries.Abilities:get(abilityId)
		kit.slots[slot] = a
		kit.byHandler[a.handler] = a
	end
	for _, abilityId in hero.passives do
		local a = Registries.Abilities:get(abilityId)
		kit.byHandler[a.handler] = kit.byHandler[a.handler] or a
	end
	st.kit = kit
end

local function ready(ability): boolean
	return serverNow() >= (st.cooldowns[ability.id] or 0)
end

local function predictCooldown(ability)
	st.cooldowns[ability.id] = serverNow() + ability.cooldown * (st.scales.cooldownScale or 1)
end

local function frozen(): boolean
	return st.freeze ~= nil and serverNow() < st.freeze.untilT
end

local function stunned(): boolean
	return serverNow() < st.stunUntil
end

local function actionDenial(): string
	return if frozen() then "frozen" elseif stunned() then "stunned" else "knocked"
end

local function canAct(): boolean
	return not frozen() and not stunned() and not (st.knock and clock() < st.knock.untilT)
end

local function applyFormLocal(form: string)
	local root = st.root
	if not root then
		return
	end
	root.Size = Vector3.one * (if form == "Roll" then S.RollDiameter else S.WalkDiameter)
	root.CustomPhysicalProperties = Logic.formPhysics(form, S)
	st.form = form
	st.boop.prev = nil -- form change is a sweep discontinuity
end

local function grappleAbility()
	return st.kit and st.kit.byHandler["kit.grapple"]
end

local function releaseGrapple(reason: string, notifyServer: boolean)
	if not st.grapple then
		return
	end
	local attached = clock() >= (st.grapple.attachAt or 0)
	if st.grapple.taut and attached then
		st.releaseTangent = st.grapple.anchor -- next step: leftover rope pull becomes tangential speed
	end
	if attached and st.empowered then
		Logic.fireballRelease(st, clock(), S) -- an already-lit tether keeps Fireball for PostReleaseFireball
		logEvent("FireballPostRelease", { reason = reason, untilT = st.postReleaseUntil })
	end
	st.grapple = nil
	if notifyServer then
		send("GrappleRelease", {})
	end
	local a = grappleAbility()
	if a then
		predictCooldown(a)
	end
	local v = if st.root then st.root.AssemblyLinearVelocity else Vector3.zero
	logEvent("GrappleRelease", { reason = reason, speed_ms = m(v.Magnitude), h_ms = m(Logic.horizontal(v).Magnitude), vel = v })
end

---------------------------------------------------------------- predicted handlers
local function tryForm(ability): boolean
	local root = st.root
	if not root then
		return false
	end
	if not canAct() then
		deny("Form", actionDenial())
		return false
	end
	if st.slam and st.slam.phase ~= "landed" then
		deny("Form", "slamming")
		return false
	end
	if not ready(ability) then
		deny("Form", "cooldown")
		return false
	end
	local target = if st.form == "Walk" then "Roll" else "Walk"
	local rOld, rNew = Logic.formRadius(st.form, S), Logic.formRadius(target, S)
	local p = root.Position
	local center = p
	if st.grounded then
		center = p + UP * (rNew - rOld) -- keep the collider bottom on the ground
	end
	if not Logic.fits(center, rNew, fitProbe, overlapParams, S) then
		deny("Form", "clearance")
		return false
	end
	-- applied at the start of the next simulation step by the single movement writer (applyFormStep)
	st.pendingForm = { target = target, center = center, ability = ability, offset = center - p }
	predictCooldown(ability)
	return true
end

local function tryGrapple(ability, aimPoint: Vector3?): boolean
	local root = st.root
	if not root then
		return false
	end
	if not canAct() then
		deny("Grapple", actionDenial())
		return false
	end
	if st.form ~= "Roll" then
		deny("Grapple", "form")
		return false
	end
	if st.slam and st.slam.phase ~= "landed" then
		deny("Grapple", "slamming")
		return false
	end
	if st.grapple then
		return false
	end
	if not ready(ability) then
		deny("Grapple", "cooldown")
		return false
	end
	local p = root.Position
	local target: Vector3
	if aimPoint then
		target = aimPoint
	else
		local camCF = workspace.CurrentCamera.CFrame
		local reach = S.GrappleRange + (camCF.Position - p).Magnitude + 2
		local hit = workspace:Raycast(camCF.Position, camCF.LookVector * reach, rayParams)
		if not hit then
			deny("Grapple", "noTarget")
			return false
		end
		target = hit.Position
	end
	local delta = target - p
	if delta.Magnitude < 1e-3 then
		deny("Grapple", "tooClose")
		return false
	end
	local los = workspace:Raycast(p, delta.Unit * (delta.Magnitude + Units.toStuds(0.5)), rayParams)
	if not los or (los.Position - target).Magnitude > Units.toStuds(0.6) then
		deny("Grapple", "los")
		return false
	end
	local anchor = los.Position
	local accept, surface = Logic.classifyGrappleSurface(los.Position, los.Normal, los.Instance, delta, rayParams, S)
	st.lastGrappleSurface = surface
	if not accept then
		deny("Grapple", "surface:" .. surface)
		logEvent("GrappleSurface", { ok = false, kind = surface, normal = los.Normal, instance = los.Instance and los.Instance.Name })
		return false
	end
	local dist = (anchor - p).Magnitude
	if dist > S.GrappleRange then
		deny("Grapple", string.format("range %.2fm", Units.toMeters(dist)))
		return false
	end
	if dist < S.GrappleAttachMin then
		deny("Grapple", "tooClose")
		return false
	end
	local seq = send("GrappleFire", { origin = p, anchor = anchor })
	-- the claw flies to the anchor first (rope drawn immediately); tension starts at attachAt
	local attachAt = clock() + dist / S.GrappleClawSpeed
	-- deadline stamped once at attachment (claw flight excluded); nothing later can restart it
	st.grapple = { anchor = anchor, len = dist, floor = Logic.castFloor(dist, radius(), S), t0 = clock(), attachAt = attachAt, deadline = attachAt + S.GrappleMaxTime, seq = seq, confirmed = false, taut = false, maxSpeed = 0, surface = surface }
	logEvent("GrappleSurface", { ok = true, kind = surface, normal = los.Normal, instance = los.Instance and los.Instance.Name, dist_m = m(dist) })
	st.lastGrappleAttachT = clock()
	logEvent("GrappleFire", { seq = seq, dist_m = m(dist), anchor = anchor })
	return true
end

local computeWish

local function trySlam(ability): boolean
	local root = st.root
	if not root then
		return false
	end
	if not canAct() then
		deny("Slam", actionDenial())
		return false
	end
	if st.form ~= "Roll" then
		deny("Slam", "form")
		return false
	end
	if st.slam then
		deny("Slam", "active")
		return false
	end
	if not ready(ability) then
		deny("Slam", "cooldown")
		return false
	end
	local p = st.holdPos or root.Position
	-- eligibility before any lift: clearance from collider bottom along gravity to valid ground
	local pr = Logic.probe(p, radius(), rayParams, S.SlamProbeMax)
	local clearance = if pr then pr.clearance else nil
	st.lastSlamClearance = clearance
	local ok, reason = Logic.slamClearanceOk(clearance, S)
	local wish = computeWish()
	local dir = if wish.Magnitude > 0.01 then wish.Unit else Vector3.new(-math.sin(st.yaw), 0, -math.cos(st.yaw))
	local recovery = not pr and not st.grounded and Logic.recoveryCheck(p, dir, radius(), rayParams, S).ok
	if not ok and not recovery then
		deny("Slam", if clearance then string.format("%s %.3fm", reason, Units.toMeters(clearance)) else reason)
		return false
	end
	if st.holdPos then
		st.holdPos = nil
		send("DebugRelease", {})
	end
	if st.grapple then
		releaseGrapple("slam", false)
	end
	local seq = send("Slam", { pos = p, dir = dir })
	st.slam = { phase = "lift", dir = dir, origin = p, recovery = recovery, t0 = clock(), seq = seq, id = nil, clearance = clearance, applyKeep = true, maxUp = -math.huge, minDown = math.huge, liftFrames = 0, descentFrames = 0 }
	logEvent("SlamStart", { seq = seq, clearance_m = m(clearance) })
	return true
end

-- input -> slot -> ability -> handler
local function activateSlot(slot: string, began: boolean, aim: Vector3?): boolean
	local kit = st.kit
	if not kit or not st.root then
		return false
	end
	local ability = kit.slots[slot]
	if not ability then
		if began then
			deny(slot, "empty slot")
		end
		return false
	end
	local h = ability.handler
	if h == "kit.grapple" then
		if began then
			st.grappleHeld = true
			return tryGrapple(ability, aim)
		end
		st.grappleHeld = false
		releaseGrapple("input", true)
		return true
	end
	if not began then
		return false
	end
	if h == "kit.form" then
		return tryForm(ability)
	elseif h == "kit.slam" then
		return trySlam(ability)
	end
	if not canAct() then
		deny(ability.displayName, actionDenial())
		return false
	end
	local seq = send("Ability", { slot = slot })
	st.pending[seq] = { action = "Ability", abilityId = ability.id }
	logEvent("AbilityRequest", { slot = slot, ability = ability.id, seq = seq })
	return true
end
Controller.activateSlot = activateSlot

---------------------------------------------------------------- input
computeWish = function(): Vector3
	local x, z = 0, 0
	if st.moveOverride then
		x, z = st.moveOverride.X, st.moveOverride.Y
	elseif st.testLock then
		x, z = 0, 0
	elseif not UserInputService:GetFocusedTextBox() then
		if UserInputService:IsKeyDown(Enum.KeyCode.W) or UserInputService:IsKeyDown(Enum.KeyCode.Up) then
			z += 1
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.S) or UserInputService:IsKeyDown(Enum.KeyCode.Down) then
			z -= 1
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.D) or UserInputService:IsKeyDown(Enum.KeyCode.Right) then
			x += 1
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.A) or UserInputService:IsKeyDown(Enum.KeyCode.Left) then
			x -= 1
		end
		if UserInputService:GetGamepadConnected(Enum.UserInputType.Gamepad1) then
			for _, inp in UserInputService:GetGamepadState(Enum.UserInputType.Gamepad1) do
				if inp.KeyCode == Enum.KeyCode.Thumbstick1 and inp.Position.Magnitude > 0.15 then
					x += inp.Position.X
					z += inp.Position.Y
				end
			end
		end
	end
	if stunned() then
		return Vector3.zero
	end
	local fwd = Vector3.new(-math.sin(st.yaw), 0, -math.cos(st.yaw))
	local right = Vector3.new(math.cos(st.yaw), 0, -math.sin(st.yaw))
	local w = fwd * z + right * x
	if w.Magnitude > 1 then
		w = w.Unit
	end
	return w
end

local SLOT_ACTIONS = {
	MH_Primary = "Primary",
	MH_Secondary = "Secondary",
	MH_Mobility = "Mobility",
	MH_Utility = "Utility",
	MH_Ultimate = "Ultimate",
}

-- Sandbox G bind: move the movable test dummy's spawn point to the floor you are aiming at (mouse / screen
-- centre), or DummyPlaceAhead in front of you when not aiming at floor. The server validates and respawns it.
local function placeDummy()
	if not st.root or st.location ~= "sandbox" then
		return
	end
	local cam = workspace.CurrentCamera
	local ml = UserInputService:GetMouseLocation()
	local ray = cam:ViewportPointToRay(ml.X, ml.Y)
	local reach = S.DummyPlaceRange + (cam.CFrame.Position - st.root.Position).Magnitude -- S is in studs
	local hit = workspace:Raycast(ray.Origin, ray.Direction * reach, rayParams)
	local pos
	if hit and hit.Normal.Y >= 0.7 then
		pos = hit.Position
	else
		local fwd = Vector3.new(-math.sin(st.yaw), 0, -math.cos(st.yaw))
		pos = st.root.Position + fwd * S.DummyPlaceAhead
	end
	send("MoveDummySpawn", { pos = pos })
	logEvent("DummyPlaceRequest", { pos = pos, aimed = hit ~= nil })
end
Controller.placeDummy = placeDummy

local function onAction(name: string, state: Enum.UserInputState, _input: InputObject)
	if st.testLock then
		return Enum.ContextActionResult.Sink
	end
	local slot = SLOT_ACTIONS[name]
	if state == Enum.UserInputState.Begin then
		if name == "MH_Jump" then
			st.jumpBufferT = clock()
			-- only a press made in the air arms the held-jump landing hop; jumping from the ground and holding
			-- still lands normally (and is heard)
			st.jumpHeld = not st.grounded
		elseif name == "MH_FreeMouse" then
			Controller.mouseFree = not Controller.mouseFree
		elseif name == "MH_PlaceDummy" then
			placeDummy()
		elseif slot then
			activateSlot(slot, true)
		end
	elseif state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
		if name == "MH_Jump" then
			st.jumpHeld = false
		end
		if slot then
			activateSlot(slot, false)
		end
	end
	return Enum.ContextActionResult.Sink
end

local function bindInputs()
	local P = 3000
	ContextActionService:BindActionAtPriority("MH_Jump", onAction, false, P, Enum.KeyCode.Space, Enum.KeyCode.ButtonA)
	ContextActionService:BindActionAtPriority("MH_Mobility", onAction, false, P, Enum.UserInputType.MouseButton2, Enum.KeyCode.ButtonR2)
	ContextActionService:BindActionAtPriority("MH_Utility", onAction, false, P, Enum.KeyCode.LeftControl, Enum.KeyCode.C, Enum.KeyCode.ButtonB)
	ContextActionService:BindActionAtPriority("MH_FreeMouse", onAction, false, P, Enum.KeyCode.LeftAlt)
	ContextActionService:BindActionAtPriority("MH_PlaceDummy", onAction, false, P, Enum.KeyCode.G, Enum.KeyCode.DPadDown)
end

-- Primary fire is bound to the left mouse button only while the current hero has a Primary ability,
-- so an empty slot never swallows clicks meant for the UI.
local function rebindKitInputs()
	ContextActionService:UnbindAction("MH_Primary")
	if st.kit and st.kit.slots.Primary then
		ContextActionService:BindActionAtPriority("MH_Primary", onAction, false, 3000, Enum.UserInputType.MouseButton1, Enum.KeyCode.ButtonR1)
	end
	ContextActionService:UnbindAction("MH_Secondary")
	if st.kit and st.kit.slots.Secondary then
		ContextActionService:BindActionAtPriority("MH_Secondary", onAction, false, 3000, Enum.KeyCode.X, Enum.KeyCode.ButtonX)
	end
end

---------------------------------------------------------------- boop prediction (attacker side)
local function knocked(t: number): boolean
	return st.knock ~= nil and t < st.knock.untilT
end

-- Cached target list: rebuilt only when a watched folder changes (or every 0.5 s as a safety net), so the
-- 240 Hz step does no GetChildren / FindFirstChild / table allocation.
local boopCache, boopCacheT, boopCacheDirty, boopWatched = {}, -math.huge, true, {}
local function boopTargets(t: number)
	if not boopCacheDirty and t - boopCacheT < 0.5 then
		return boopCache
	end
	boopCacheDirty, boopCacheT = false, t
	table.clear(boopCache)
	local ws = workspace:FindFirstChild("ModeHub")
	if not ws then
		return boopCache
	end
	for _, folderName in { "Fighters", "TestActors" } do
		local folder = ws:FindFirstChild(folderName)
		if folder then
			if not boopWatched[folder] then
				boopWatched[folder] = true
				local function dirty() boopCacheDirty = true end
				folder.ChildAdded:Connect(dirty)
				folder.ChildRemoved:Connect(dirty)
				folder.Destroying:Connect(function() boopWatched[folder] = nil; boopCacheDirty = true end)
			end
			for _, mdl in folder:GetChildren() do
				if mdl:IsA("Model") then
					local r = mdl:FindFirstChild("Root")
					if r and r:IsA("BasePart") then
						table.insert(boopCache, { model = mdl, root = r })
					else
						boopCacheDirty = true -- root not streamed yet: look again next step
					end
				end
			end
		end
	end
	return boopCache
end

-- Struck-ball lead. Replicated physics of another ball reaches this client ~0.3-0.45 s after the server
-- launches it, so a boop would read as late and a follow-up pass would be aimed at a stale ball. From the
-- hit step this client runs a ghost of the struck ball: it starts where the ball was drawn at the hit, with
-- its velocity then plus the Logic.boopLaunch dv, and is stepped with the same rules the ball's owner runs
-- (world contact that keeps the along-surface part, Logic.knockWall for the booped wall response with its
-- once-per-face bounce, RollCoastDecel ground drag after VictimAirControlDampingDuration; gravity analytic,
-- never below the hit height). A straight-line guess that is only clamped at a wall pins the drawn ball to
-- the wall while the real one has already rebounded or slid on, and the later catch-up reads as a second
-- launch; the ghost bounces and slides when the real ball does.
-- For the first LEAD_ANCHOR_AFTER seconds the ghost itself is drawn (the replicated ball's first response
-- is an extrapolated burst, a stall, then a catch-up, which says nothing reliable about the lag). The replicated
-- ball shows the server's path L late, so L is measured by where the replicated displacement sits on the
-- ghost's recent path; once it is known the drawn ball blends onto replicated + (ghost(now) - ghost(now - L)):
-- anchored to the replicated ball (any prediction error lasts at most L) and carrying exactly the motion,
-- bounce included, of the last L.
-- It shrinks to zero by itself once the ball has stopped. World-clamped by one spherecast per led ball per
-- step. A rejected hit or BoopVisualPredictTime expiry eases back. The lead feeds this client's boop sweep
-- (what you see is what you hit) and Presentation's shell weld; physics is never touched.
-- Replication lag per struck ball, learned from the first launch that reaches this client and reused for
-- every later hit on it (so chained hits hand over at a known time instead of re-detecting on a ball that is
-- still answering the previous hit).
local leadLag = setmetatable({}, { __mode = "k" })
local LEAD_MEASURE_AFTER = 0.25 -- s after the hit before the replicated ball is used to measure the lag
local LEAD_ANCHOR_AFTER = 0.45 -- s after the hit before the drawn ball is anchored to the replicated one
local LEAD_ANCHOR_BLEND = 0.4 -- s to blend from the drawn ghost onto the anchored form

-- analytic height of the struck ball above the hit height, tau seconds after the hit
local function leadY(pr, tau: number): number
	if tau <= 0 then
		return 0
	end
	return math.max(0, pr.dv.Y * tau - 0.5 * S.FighterGravity * tau * tau)
end

-- ghost position (hit height) tau seconds after the hit; before the hit, the path the ball was on
local function ghostAt(pr, tau: number): Vector3
	if tau <= 0 then
		return pr.p0 + pr.v0 * tau
	end
	local gh = pr.ghost.hist
	for i = #gh, 1, -1 do
		local x = gh[i]
		if x.tau <= tau then
			local y = gh[i + 1]
			if not y then
				return x.p
			end
			return x.p:Lerp(y.p, (tau - x.tau) / math.max(y.tau - x.tau, 1e-6))
		end
	end
	return gh[1].p
end

-- one step of the struck ball as its owner simulates it (server Heartbeat order for dummies and bots:
-- physics move, then Combat.dummyStep drag, then Logic.knockWall)
local function ghostStep(pr, t: number, dt: number)
	local g = pr.ghost
	local r = pr.root.Size.X * 0.5
	local tk = S.VictimAirControlDampingDuration
	g.tau += dt
	local v = g.v
	local d = v * dt
	if d.Magnitude > 1e-4 then
		-- world contact: stop at the surface and keep only the along-surface part (frictionless, inelastic
		-- ball, like the solver); lifted clear of the floor like Logic.wallProbe
		local hit = workspace:Spherecast(g.p + UP * (r * 0.15), r, d, rayParams)
		if hit and math.abs(hit.Normal.Y) < 0.7 then
			local n = Logic.horizontal(hit.Normal)
			n = if n.Magnitude > 1e-3 then n.Unit else -d.Unit
			g.p += d.Unit * math.max(0, hit.Distance - 0.02)
			local vn = v:Dot(n)
			if vn < 0 then
				v -= n * vn
			end
		else
			g.p += d
		end
	end
	if g.tau >= tk and leadY(pr, g.tau) <= 0.05 then
		local sp = v.Magnitude
		if sp > 1e-3 then
			v *= math.max(0, sp - S.RollCoastDecel * dt) / sp
		end
	end
	if g.tau < math.max(tk, S.BoopedWallSlideWindow) then
		v = Logic.horizontal((Logic.knockWall(g.wall, v, g.p, r, dt, rayParams, t, S)))
	end
	g.v = v
	local gh = g.hist
	gh[#gh + 1] = { tau = g.tau, p = g.p }
	local keep = g.tau - S.BoopVisualLeadMax - 0.25
	while #gh > 2 and gh[2].tau < keep do
		table.remove(gh, 1)
	end
end

-- prevH = the launch velocity: ghostStep's contact solver runs before Logic.knockWall, so a ball launched
-- while touching a wall would otherwise have its into-wall speed removed before the wall response sees it
local function newGhost(p0: Vector3, v: Vector3)
	return { p = p0, v = v, tau = 0, hist = { { tau = 0, p = p0 } }, wall = { faces = {}, escapeArmed = true, escapes = 0, prevH = v } }
end

local function leadStep(pr, t: number, dt: number): Vector3?
	local root = pr.root
	local tau = t - pr.t0
	local pos = root.Position
	-- replicated velocity from a 0.12 s window of replicated positions: AssemblyLinearVelocity of a
	-- non-owned ball reads even later than its position, and a per-step difference is too noisy
	local h = pr.hist
	h[#h + 1] = { t = t, pos = pos }
	while #h > 2 and t - h[2].t >= 0.12 do
		table.remove(h, 1)
	end
	if t - h[1].t > 0.03 then
		pr.vEst = (pos - h[1].pos) / (t - h[1].t)
	end
	ghostStep(pr, t, dt)
	local g = pr.ghost
	local want = Vector3.zero
	if not pr.cancel and tau < S.BoopVisualPredictTime then
		local rep = pos - pr.rep0
		if not pr.respT and (rep - pr.v0 * tau).Magnitude > 0.6 then
			-- the replicated ball answered: it left the path it was on at the hit
			pr.respT = tau
			pr.lagT = tau
		end
		if not pr.respT and tau > S.BoopVisualLeadMax then
			pr.cancel = true -- the replicated ball never responded (cancelled or blocked launch): ease back
		else
			-- measure L while the ball is clearly moving: the replicated displacement (less the pre-hit drift
			-- over L) is matched to the ghost's displacement L ago; the candidate nearest the current estimate
			-- wins ties, so a path that doubles back off a wall cannot flip it
			if pr.respT and tau >= LEAD_MEASURE_AFTER and tau < 1.0 and g.v.Magnitude > Units.toStuds(1.5) then
				local dh = Logic.horizontal(rep - pr.v0 * (pr.lag or 0))
				if dh.Magnitude > Units.toStuds(2) then
					local best, bestL = math.huge, nil
					for _, x in g.hist do
						local L = tau - x.tau
						if L >= 0.03 and L <= S.BoopVisualLeadMax then
							local e = (Logic.horizontal(x.p - pr.p0) - dh).Magnitude
							if pr.lag then
								e += math.abs(L - pr.lag) * Units.toStuds(2)
							end
							if e < best then
								best, bestL = e, L
							end
						end
					end
					if bestL then
						pr.lag = if pr.lag then pr.lag + (bestL - pr.lag) * math.min(1, dt / 0.15) else bestL
						leadLag[pr.model] = pr.lag
					end
				end
			end
			local yNow = leadY(pr, tau)
			local pre = g.p + UP * yNow - pos -- draw the ghost itself
			if pr.lag and pr.respT and tau >= LEAD_ANCHOR_AFTER then
				pr.anchorT = pr.anchorT or tau
				local L = pr.lag
				local post = (g.p - ghostAt(pr, tau - L)) + UP * (yNow - leadY(pr, tau - L))
				want = pre:Lerp(post, math.clamp((tau - pr.anchorT) / LEAD_ANCHOR_BLEND, 0, 1))
			else
				want = pre
			end
		end
	end
	-- never lead further than the ball could travel in the maximum lag (guards against any estimate spike)
	local cap = Logic.horizontal(pr.v0 + pr.dv).Magnitude * S.BoopVisualLeadMax + Units.toStuds(1)
	if want.Magnitude > cap then
		want = want.Unit * cap
	end
	-- the target is continuous from the hit on (ghost, then the same ghost anchored to the replicated ball),
	-- so it is followed tightly; only the ease-back is soft
	pr.off = pr.off:Lerp(want, 1 - math.exp(-dt / (if want == Vector3.zero then 0.1 else 0.008)))
	if (pr.cancel or tau >= S.BoopVisualPredictTime) and pr.off.Magnitude < 0.05 then
		return nil
	end
	local off = pr.off
	if off.Magnitude > 0.05 then
		local hit = workspace:Spherecast(pos, root.Size.X * 0.45, off, rayParams)
		if hit then
			off = off.Unit * math.max(0, hit.Distance - 0.05)
		end
	end
	pr.maxOff = math.max(pr.maxOff or 0, off.Magnitude)
	return off
end

-- Sweep this step's actual displacement (previous centre -> current centre, plus a short world-blocked
-- lookahead) against each target's own previous -> current path (Logic.sweepContact: exact, so a target
-- crossed between frames is still found; each target is evaluated independently, one root per actor so
-- limbs/accessories cannot multiply hits). The first eligible contact per pair plays the hit-confirm in this
-- step and sends one BoopReport. Pair rearm needs BOTH PerTargetBoopCooldown and separation by RearmDistanceMargin.
-- Eligibility (Logic.boopEligible): Fireball lit, or a chained boop within DoubleBoopWindow of this attacker's
-- last boop above BoopChainMinSpeed (W&S / strafe double boops keep working after the S-check drops Fireball).
-- The world-blocked lookahead Spherecast runs only when the unblocked sweep already reaches a target.
-- The single "can this ball deliver a boop right now" gate: Fireball lit, or a DoubleBoopWindow chain
-- (Logic.boopEligible), in Roll form, not knocked/frozen, with the empowered passive. predictBoops uses it
-- for the hit and st.boopPowered (the sustained powered aura / trail / loop) is the same value, so a ball
-- that can boop always looks and sounds powered and stops the moment it can't.
local function boopGate(t: number, hSpeed: number): (boolean, boolean)
	local b = st.boop
	local canBoop, chained = Logic.boopEligible(st.empowered, hSpeed, t, b.lastBoopT, b.chainUsed, S)
	local ok = canBoop and st.form == "Roll" and not knocked(t)
		and not frozen() and st.kit ~= nil and st.kit.byHandler["passive.empowered"] ~= nil
	return ok, chained
end

local function predictBoops(t: number, p: Vector3, measured: Vector3, dt: number, r: number): boolean
	local b = st.boop
	local a0 = b.prev or p
	b.prev = p
	if (p - a0).Magnitude > math.max(measured.Magnitude * dt * 3, Units.toStuds(3)) then
		a0 = p -- teleport / correction: no swept credit across the jump
		b.tgtPrev = {}
	end
	b.lead = b.lead or {}
	b.leadOff = b.leadOff or {}
	b.leadPos = b.leadPos or {}
	for mdl, pr in b.lead do
		local off = if pr.root.Parent then leadStep(pr, t, dt) else nil
		b.leadOff[mdl] = off
		-- absolute drawn centre: Presentation re-derives the shell offset from the root position at render
		-- time, so a replication update landing after this step cannot add a one-frame jump
		b.leadPos[mdl] = off and pr.root.Position + off
		if not off then
			b.lead[mdl] = nil
		end
	end
	local hSpeed = Logic.horizontal(measured).Magnitude
	local eligible, chained = boopGate(t, hSpeed)
	local ext = measured * dt * S.SweepLookaheadFactor
	if ext.Magnitude > S.BoopLookaheadMax then
		ext = ext.Unit * S.BoopLookaheadMax
	end
	local a1 = p + ext
	local blockedChecked = ext.Magnitude <= 1e-3
	local any = false
	b.stamp = (b.stamp or 0) + 1
	local stamp = b.stamp
	b.seen = b.seen or {}
	local seen = b.seen
	for _, tg in boopTargets(t) do
		local mdl, troot = tg.model, tg.root
		if mdl == st.model or not troot.Parent then
			continue
		end
		seen[mdl] = stamp
		local b1 = troot.Position + (b.leadOff[mdl] or Vector3.zero)
		local b0 = b.tgtPrev[mdl] or b1
		b.tgtPrev[mdl] = b1
		if (b1 - b0).Magnitude > math.max(troot.AssemblyLinearVelocity.Magnitude * dt * 3, Units.toStuds(3)) then
			b0 = b1 -- target teleported / respawned: no swept credit across the jump
		end
		local pair = b.pairs[mdl]
		if not pair then
			pair = { separated = true, lastHitT = -math.huge, outFor = 0 }
			b.pairs[mdl] = pair
		end
		local R = r + troot.Size.X * 0.5 + S.BoopHitboxRadius
		local rearmRadius = Logic.boopRearmRadius(r, troot.Size.X * 0.5, S)
		local freshEntry = not pair.lastHitId or (a0 - b0).Magnitude > R
		if eligible and freshEntry and pair.separated and t - pair.lastHitT >= S.PerTargetBoopCooldown then
			local f = Logic.sweepContact(a0, a1, b0, b1, R)
			if f and not blockedChecked then
				-- clamp the lookahead to the world once, only now that a contact is possible
				blockedChecked = true
				local hit = workspace:Spherecast(p, r * 0.95, ext, rayParams)
				if hit then
					a1 = p + ext.Unit * math.max(0, hit.Distance - 0.05)
					f = Logic.sweepContact(a0, a1, b0, b1, R)
				end
			end
			if f then
				local ap, tp = a0:Lerp(a1, f), b0:Lerp(b1, f)
				local d = tp - ap
				local los = if d.Magnitude > 1e-3 then workspace:Raycast(ap, d, rayParams) else nil
				if not (los and los.Distance < d.Magnitude - troot.Size.X * 0.25) then
					pair.separated = false
					pair.outFor = 0
					pair.lastHitT = t
					b.lastBoopT = t
					b.chainUsed = if chained then (b.chainUsed or 0) + 1 else 0
					b.counter += 1
					local hitId = tostring(st.gen) .. "-" .. tostring(b.counter)
					b.pending[hitId] = { t = t, model = mdl, chained = chained }
					pair.lastHitId = hitId
					b.lastTarget = mdl
					st.stats.boopsPredicted += 1
					-- victim velocity as this client best knows it: the led estimate for a ball it is already leading
					local prevLead = b.lead[mdl]
					local v0 = if prevLead then (if prevLead.ghost and not prevLead.cancel then prevLead.ghost.v else prevLead.vEst) else troot.AssemblyLinearVelocity
					local isDummy = mdl.Parent ~= nil and mdl.Parent.Name == "TestActors"
					local dvPred, dir = Logic.boopLaunch(measured, ap, tp, v0, S, if isDummy then S.DummyKnockbackScale else nil)
					local point = if d.Magnitude > 1e-3 then ap + d.Unit * math.min(r, d.Magnitude) else ap
					if S.BoopVisualPredictTime > 0 then
						local off0 = b.leadOff[mdl] or Vector3.zero
						local v0h = Logic.horizontal(v0)
						local known = leadLag[mdl]
						local p0 = troot.Position + off0
						b.lead[mdl] = {
							root = troot, model = mdl, t0 = t, dv = dvPred, p0 = p0, v0 = v0h, off = off0,
							vEst = v0h, rep0 = troot.Position, hist = { { t = t, pos = troot.Position } }, hitId = hitId,
							ghost = newGhost(p0, v0h + Logic.horizontal(dvPred)),
							-- a ball whose lag is already known is anchored to it from the hit (no re-detection mid-flight)
							lag = known, lagT = known,
						}
					end
					Controller.LocalBoop:Fire(hitId, point, dir, mdl, dvPred)
					send("BoopReport", { hitId = hitId, target = mdl, attPos = ap, tgtPos = tp, attVel = measured })
					logEvent("BoopPredicted", { hitId = hitId, target = mdl.Name, f = f, h_ms = m(Logic.horizontal(measured).Magnitude), dir = dir })
					any = true
				end
			end
		end
		-- rearm: the target (as drawn) must be outside the ring continuously for RearmHoldTime, so a one-step
		-- estimate spike can never re-arm a pair that is still overlapping
		if not pair.separated and pair.lastHitT ~= t then
			-- until the replicated ball has actually answered the hit, the drawn (predicted) ball is only a
			-- guess: the target counts as outside only if BOTH the drawn and the replicated ball are outside
			local sepD = (p - b1).Magnitude
			local lp = b.lead[mdl]
			if lp and not (lp.lag and t - lp.t0 >= lp.lagT + 0.12) then
				sepD = math.min(sepD, (p - troot.Position).Magnitude)
			end
			if sepD > rearmRadius then
				pair.outFor = (pair.outFor or 0) + dt
				if pair.outFor >= S.RearmHoldTime then
					pair.separated = true
				end
			else
				pair.outFor = 0
			end
		end
	end
	for mdl in b.tgtPrev do
		if seen[mdl] ~= stamp then
			b.tgtPrev[mdl] = nil
			b.pairs[mdl] = nil
			seen[mdl] = nil
			if b.lastTarget == mdl then b.lastTarget = nil end
		end
	end
	for id, pd in b.pending do
		if t - pd.t > 1.5 then
			b.pending[id] = nil
			local pr = b.pairs[pd.model]
			if pr and pr.lastHitId == id then
				pr.lastHitT = -math.huge -- timeout: the next genuine pass may register
			end
			logEvent("BoopTimeout", { hitId = id })
		end
	end
	return any
end

-- Same wall again only after touching the ground or attaching the grapple; a different wall is fine.
local function wallAllowed(normal: Vector3): boolean
	local lb = st.lastBounce
	if not lb then
		return true
	end
	local same = normal:Dot(lb.normal) >= 0.8 or (lb.first and normal:Dot(lb.first) >= 0.8) or (lb.second and normal:Dot(lb.second) >= 0.8)
	if not same then
		return true
	end
	-- genuine reset: touching the ground or attaching the grapple re-arms that contact
	return st.lastGroundedT > lb.t + 0.05 or st.lastGrappleAttachT > lb.t
end

-- Form swap inside the movement step. Roll -> Crab/Walk: end grapple and Fireball, clear stored roll /
-- rebound / wall carry, and remove horizontal roll speed and any upward roll boost in this same predicted
-- step (gravity continues while airborne). Walk -> Roll never restores banked speed.
local function applyFormStep(root: BasePart, v: Vector3, p: Vector3): (Vector3, Vector3)
	local pf = st.pendingForm
	st.pendingForm = nil
	local prevForm = st.form
	local vBefore = v
	applyFormLocal(pf.target)
	if pf.offset.Magnitude > 1e-4 then
		p += pf.offset
		root.CFrame = CFrame.new(p) * root.CFrame.Rotation
	end
	if pf.target ~= "Roll" then
		if st.grapple then
			releaseGrapple("form", false)
		end
		Logic.fireballCancel(st, "form")
		st.empowered = false
		st.releaseTangent, st.approachSpeed, st.approachSampleT = nil, nil, nil
		st.wall, st.awayTime, st.awayWish, st.wallImpact, st.slopeContact = nil, nil, nil, nil, nil
		v = Vector3.new(0, math.min(v.Y, S.FormCutoffKeepY), 0)
	end
	local seq = send("Form", { form = pf.target, pos = p })
	st.pending[seq] = { action = "Form", prevForm = prevForm, abilityId = pf.ability.id }
	st.stats.formSwaps += 1
	logEvent("Form", { from = prevForm, to = pf.target, seq = seq, vBefore = vBefore / Units.STUDS_PER_METER, vAfter = v / Units.STUDS_PER_METER, grounded = st.grounded })
	return v, p
end

---------------------------------------------------------------- simulation step (single movement writer)
local function holdAtPosition(root: BasePart, pos: Vector3)
	st.boop.prev = nil
	root.CFrame = CFrame.new(pos) * root.CFrame.Rotation
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	local pr = Logic.probe(pos, radius(), rayParams, S.SlamProbeMax)
	st.clearance = if pr then pr.clearance else nil
	st.grounded = false
end

local function step(dt: number)
	local root = st.root
	if not root or not root.Parent then
		return
	end
	local t = clock()
	if st.holdPos then
		holdAtPosition(root, st.holdPos)
		return
	end
	if frozen() then
		holdAtPosition(root, st.freeze.pos)
		return
	elseif st.freeze then
		st.freeze = nil
	end
	if t < st.pausedUntil then
		st.boop.prev = nil
		return -- correction in flight: the server holds the assembly briefly
	end

	local measured = root.AssemblyLinearVelocity
	local v = measured
	if st.carryCheck then
		local cc = st.carryCheck
		st.carryCheck = nil
		local post = Logic.horizontal(measured).Magnitude
		logEvent("AttackerCarry", { hit = cc.hitId, pre_ms = m(cc.pre), written_ms = m(cc.written), post_ms = m(post), expected = S.AttackerMomentumRetention, observed = if cc.pre > 1e-3 then post / cc.pre else nil })
	end
	if st.impulseQueue.Magnitude > 0 then
		root:ApplyImpulse(Units.impulseFor(root.AssemblyMass, st.impulseQueue))
		st.impulseQueue = Vector3.zero
		v = root.AssemblyLinearVelocity
	end
	local p = root.Position
	if st.pendingForm then
		v, p = applyFormStep(root, v, p)
	end
	local r = radius()

	local wasGrounded = st.grounded
	local gp = Logic.groundProbe(p, r, rayParams, S.GroundProbeExtra)
	local slopeOk = gp ~= nil and gp.normal.Y >= math.cos(math.rad(S.MaxWalkSlopeDeg))
	st.grounded = gp ~= nil and gp.gap <= S.GroundProbeExtra and slopeOk and (t - st.lastJumpT > S.JumpGroundLockout)
	if st.grounded then
		st.lastGroundedT = t
		st.groundNormal = gp.normal
		st.lastGroundNormal = gp.normal
	else
		st.groundNormal = UP
	end
	local cp = Logic.probe(p, r, rayParams, S.SlamProbeMax)
	st.clearance = if cp then cp.clearance else nil

	if st.releaseTangent then
		v = Logic.releaseVelocity(v, p, st.releaseTangent)
		st.releaseTangent = nil
	end
	local boopedThisStep = predictBoops(t, p, measured, dt, r)

	local slam = st.slam
	if slam and slam.phase ~= "landed" then
		-- end the wind-up on the step its timer expires, so descent velocity is written this step (no extra lift frame)
		if slam.phase == "lift" and t - slam.t0 >= (if slam.recovery then S.SlamRecoverSurgeTime else S.SlamLiftTime) then
			slam.phase = "descent"
			slam.tDesc = t
		end
		if slam.phase == "lift" then
			slam.liftFrames += 1
			if slam.liftFrames > 1 then
				slam.maxUp = math.max(slam.maxUp, measured.Y)
			end
			if slam.applyKeep then
				v = Vector3.new(v.X * S.SlamHorizontalKeep, v.Y, v.Z * S.SlamHorizontalKeep)
				slam.applyKeep = false
			end
			-- compensate one step of fighter gravity so the post-step velocity equals the signed target
			v = Vector3.new(v.X, S.SlamLiftSpeed + S.FighterGravity * dt, v.Z)
			if slam.recovery then
				v = Logic.recoveryVelocity("surge", slam.dir, 0, S) + UP * S.FighterGravity * dt
			else
				local forward = math.max(v:Dot(slam.dir), S.SlamRecoverDescentForward)
				v += slam.dir * (forward - v:Dot(slam.dir))
			end
		else
			slam.descentFrames += 1
			if slam.descentFrames > 1 and not st.grounded then
				slam.minDown = math.min(slam.minDown, measured.Y)
			end
			if st.grounded then
				slam.phase = "landed"
				slam.tLand = t
				send("SlamLand", { slamId = slam.id, pos = p })
				logEvent("SlamLand", { seq = slam.seq, id = slam.id, maxUp_ms = m(slam.maxUp), minDown_ms = m(slam.minDown) })
				v = Vector3.new(v.X, math.max(v.Y, 0), v.Z)
			else
				local h = Logic.horizontal(v)
				local wish = computeWish()
				if wish.Magnitude > 0.01 then
					h = Logic.moveToward(h, wish * S.SlamSteerSpeed, S.SlamSteerAccel * dt)
				elseif slam.recovery then
					h = slam.dir * S.SlamRecoverDescentForward
				end
				if slam.recovery and dt > 0 then
					local offset = Logic.horizontal(p - slam.origin)
					local goal = Logic.clampMag(offset + h * dt, S.SlamRecoverReach)
					h = Logic.clampMag((goal - offset) / dt, S.SlamSteerSpeed)
				end
				v = h + UP * (S.SlamDescentSpeed + S.FighterGravity * dt)
			end
		end
	elseif knocked(t) then
		-- launch in flight: no input steering, braking or glide friction; gravity and collisions continue,
		-- and an attached rope still constrains (no drive)
		st.wish = Vector3.zero
		local g = st.grapple
		if g and t >= (g.attachAt or 0) then
			v, g.taut = Logic.grappleStep(v, p, g.anchor, g.len, dt, S, true)
		end
		if st.jumpBufferT >= 0 and t - st.jumpBufferT > S.JumpBuffer then
			st.jumpBufferT = -1
		end
	else
		local wish = computeWish()
		st.wish = wish
		local wall
		if st.grounded and st.form == "Roll" then
			-- along travel, look one step ahead (speed x dt): at a low step rate the ball can go from clear of
			-- the wall to stopped against it in a single step, and the approach speed must still be sampled
			wall = Logic.wallProbe(p, r, wish, rayParams, S.WallProbeExtra)
				or Logic.wallProbe(p, r, measured, rayParams, S.WallProbeExtra + Logic.horizontal(measured).Magnitude * dt * 1.2)
			if wall and (wish:Dot(wall.normal) < -0.1 or measured:Dot(wall.normal) < -1) then
				local incoming = math.max(Logic.horizontal(measured).Magnitude, st.previousGroundSpeed or 0)
				if not st.approachSpeed or t - st.approachSampleT > S.ReboundInputWindow
					or not st.wall or wall.normal:Dot(st.wall.normal) < S.WallNormalAgreement or incoming >= st.approachSpeed then
					st.approachSpeed = incoming
					st.approachSampleT = t
					local mh0 = Logic.horizontal(measured)
					st.approachDir = if mh0.Magnitude > 0.5 then mh0.Unit else -wall.normal
				end
				st.wall = wall
				st.wallTime = t
			end
		end
		local recent = st.wall and t - st.wallTime <= S.WallContactGrace
		if recent and wish:Dot(st.wall.normal) >= S.WallBounceAwayDot then
			st.awayTime = t
			st.awayWish = wish
		end
		-- flat wall jump, rolling variant: a brief back tap just BEFORE reaching the wall (input against
		-- world travel) counts as the S of S-then-jump at the impact that follows
		do
			local mh = Logic.horizontal(measured)
			if mh.Magnitude >= S.WallBounceMinApproach and wish.Magnitude > 0.2 and wish.Unit:Dot(mh.Unit) <= -S.WallBounceAwayDot then
				st.backTapT = t
				st.backTapWish = wish
			end
		end
		-- hard reversal cancels Fireball, attached or not (pressing the opposite way while grappled stops
		-- it too); a verified wall contact keeps its own rebound path
		local wallRecent = recent or (st.wallImpact ~= nil and t - st.wallImpact.t <= S.WallImpactMemory)
		if st.empowered and Logic.reversalCheck(st, wish, measured, wallRecent, t, S) then
			Logic.fireballCancel(st, "reversal") -- reported once below, at the stored transition
		end
		local g = st.grapple
		if g and t >= (g.deadline or math.huge) then
			releaseGrapple("timeout", true)
			g = nil
		end
		if g and t < (g.attachAt or 0) then
			g = nil -- claw still in flight: ordinary roll this step
		end
		if g then
			-- grapple rebound (capture 2026-11-25_02-30-52): drive in with W, LET GO of W before the hit, and the
			-- wall bounces the ball back at ReboundRetention of the approach (12.75 -> 6.06, 13.47 -> 6.36). Holding
			-- into the wall at the hit gives no bounce (the wall just stops you). Nothing springs back on its own:
			-- holding S/A afterwards lets the grapple drive pull you away (Fireball at 15), then let go of grapple.
			local nW = st.wall and Logic.horizontal(st.wall.normal)
			if recent and st.approachSpeed and t - st.approachSampleT <= S.ReboundInputWindow
				and st.approachSpeed >= S.ReboundMinSpeed and (st.wall.gap or 0) <= S.WallProbeExtra
				and nW.Magnitude > 1e-3 and (st.approachDir or -nW.Unit):Dot(nW.Unit) < -0.3
				and not (wish.Magnitude > 0.01 and wish.Unit:Dot(nW.Unit) < -0.1) then
				local n = nW.Unit
				local din = st.approachDir or -n
				local away = wish.Magnitude > 0.01 and wish.Unit:Dot(n) >= S.GrappleReboundAwayDot
				local dir = if away then wish.Unit else (din - n * (2 * din:Dot(n))).Unit
				local exitSpeed = math.min(S.GrappleCap, st.approachSpeed * S.ReboundRetention)
				v = dir * exitSpeed + UP * v.Y
				g.reboundLimit, g.reboundTarget = nil, nil
				g.reboundMin = S.GrappleReboundMin
				g.bounced = true
				logEvent("Rebound", { in_ms = m(st.approachSpeed), out_ms = m(exitSpeed), away = away })
				st.approachSpeed = nil
			end

			-- Toronto Kick bookkeeping: horizontal speed away from the anchor at the moment the rope is taut is
			-- what the catch removes; remember the largest recent value for a quick jump
			do
				local off = p - g.anchor
				local hOff = Logic.horizontal(off)
				if off.Magnitude >= g.len - 0.3 and hOff.Magnitude > 1e-3 then
					local back = Logic.horizontal(measured):Dot(hOff.Unit)
					if back >= S.TorontoKickMinCatch and (not g.kickT or t - g.kickT > S.TorontoKickWindow or back > g.kickBack) then
						g.kickBack, g.kickT = back, t
					end
					-- jump pressed together with the cast (claw still flying): the kick lands on the catch step
					if g.kickPendingT and t - g.kickPendingT <= S.TorontoKickWindow and back >= S.TorontoKickMinCatch then
						local kv = Logic.torontoKick(v, g.anchor - p, back, S)
						if kv then
							v = kv
							send("Jump", { pos = p, kind = "toronto", up = kv.Y })
							logEvent("TorontoKick", { catch_ms = m(back), age = t - g.kickPendingT, up_ms = m(kv.Y), pending = true })
							logEvent("Jump", { kind = "toronto", up_ms = m(kv.Y), h_ms = m(Logic.horizontal(v).Magnitude) })
							g.kickT = nil
						end
						g.kickPendingT = nil
					end
				end
			end
			v, g.taut = Logic.stepGrappled(v, p, g, wish, st.grounded, wall, dt, S)
			g.maxSpeed = math.max(g.maxSpeed, measured.Magnitude)
		elseif st.form == "Walk" then
			v = Logic.stepWalk(v, wish, st.grounded, dt, S)
		else
			-- holding jump through a landing re-arms it on the landing step (falling off a ledge with jump held)
			if st.jumpHeld and not wasGrounded and st.grounded and st.jumpBufferT < 0 and t - st.lastJumpT > S.JumpBuffer then
				st.jumpBufferT = t
				st.jumpHeld = false -- one landing hop per press (holding does not bunny-hop)
			end
			local hopLanding = not wasGrounded and st.grounded and st.jumpBufferT >= 0
				and t - st.jumpBufferT <= S.JumpBuffer and not stunned()
			if hopLanding then
				-- a buffered hop on the landing step replaces the landing: no landing cue (stealth drop)
				st.softLandT = t
			end
			if not hopLanding then
				v = Logic.stepRoll(v, wish, st.grounded, st.groundNormal, dt, S)
			end
		end
		st.previousGroundSpeed = if st.grounded then Logic.horizontal(measured).Magnitude else 0
		-- wall impact tracking (grounded or airborne): probe ahead along the measured horizontal velocity far
		-- enough to see the wall one step before contact, so the pre-impact velocity is kept even though the
		-- wall then zeroes the into-wall component (balls have zero restitution)
		if st.form == "Roll" then
			local mh = Logic.horizontal(measured)
			local reach = S.WallProbeExtra + mh.Magnitude * dt * 1.5
			local w2 = if mh.Magnitude > 0.5 then Logic.wallProbe(p, r, mh, rayParams, reach, S.WallJumpMaxNormalY) else nil
			if w2 then
				local into = -measured:Dot(w2.normal)
				-- a second face along the remaining travel in the same step = corner (one resolved launch)
				local along = mh - w2.normal * mh:Dot(w2.normal)
				local w3 = if along.Magnitude > 0.5 then Logic.wallProbe(p, r, along, rayParams, reach, S.WallJumpMaxNormalY) else nil
				local wi = st.wallImpact
				if into > 0.5 then
					if wi and t - wi.t < S.WallImpactMemory and wi.normal:Dot(w2.normal) > S.WallNormalAgreement then
						wi.t = t
						if into > wi.into then
							wi.into, wi.vIn, wi.full = into, measured, w2.full
						end
					elseif wi and t - wi.t < S.WallImpactMemory and wi.normal:Dot(w2.normal) <= S.CornerNormalAgreement then
						wi.corner = w2.normal -- second face of a corner within the same impact window
						wi.t = t
					else
						st.wallImpact = { normal = w2.normal, full = w2.full, t = t, into = into, vIn = measured, instance = w2.instance }
						wi = st.wallImpact
					end
					if w3 and w3.normal:Dot(w2.normal) <= S.CornerNormalAgreement then
						st.wallImpact.corner = w3.normal
					end
				end
			end
			-- tilted contact ahead (ramp foot, stair seam, edge of a small object): keep the pre-contact
			-- into-surface speed for a buffered super bounce
			if mh.Magnitude > 1 then
				local hit = workspace:Spherecast(p, r * 0.98, mh.Unit * (mh.Magnitude * dt * 1.5 + 0.1), rayParams)
				if hit then
					local slope = math.deg(math.acos(math.clamp(hit.Normal.Y, -1, 1)))
					local into = -measured:Dot(hit.Normal)
					if slope >= S.SuperBounceMinSlopeDeg and slope <= S.SuperBounceMaxSlopeDeg and into > 0.5 then
						local sc = st.slopeContact
						if sc and t - sc.t < S.SuperBounceContactMemory and into <= sc.into then
							sc.t = t
						else
							st.slopeContact = { normal = hit.Normal, t = t, into = into, slope = slope, instance = hit.Instance }
						end
					end
				end
			end
		end
		if st.jumpBufferT >= 0 and not stunned() then
			local pressAge = t - st.jumpBufferT
			local onGround = st.grounded or (t - st.lastGroundedT <= S.CoyoteTime)
			local wi = st.wallImpact
			local bNormal, bKind, vIn
			if st.form == "Roll" and t >= st.nextWallBounceT and not (st.slam and st.slam.phase ~= "landed") then
				if wi and wi.into >= S.WallBounceMinApproach and math.abs(wi.t - st.jumpBufferT) <= S.WallBounceInputBuffer
					and t - wi.t <= S.WallBounceInputBuffer + dt and wallAllowed(wi.normal) and (not wi.corner or wallAllowed(wi.corner)) then
					-- (1) Space within WallBounceInputBuffer before or after a real impact: reflect the pre-impact velocity.
					-- A corner (two faces in one impact window) resolves as ONE launch off the combined normal.
					local n = if wi.corner then (wi.normal + wi.corner).Unit else wi.normal
					bNormal, bKind, vIn = n, if wi.corner then "corner" else "impact", Vector3.new(wi.vIn.X, v.Y, wi.vIn.Z)
					st.bounceFull = if wi.corner then nil else wi.full
					st.bounceSecond = wi.corner
				elseif onGround and pressAge <= S.JumpBuffer and recent and st.awayTime and t - st.awayTime <= S.WallBounceGrace
					and wallAllowed(st.wall.normal) then
					-- (2) S then Space off a wall the ball was pressing into (works from rest)
					bNormal, bKind, vIn = st.wall.normal, "away", v
				end
			end
			if bNormal then
				local tapped = st.backTapT ~= nil and t - st.backTapT <= S.WallBounceGrace and st.backTapWish ~= nil
					and st.backTapWish:Dot(bNormal) >= S.WallBounceAwayDot
				local away = if wish:Dot(bNormal) >= S.WallBounceAwayDot then wish elseif tapped then st.backTapWish else st.awayWish
				local boosted = away and away:Dot(bNormal) >= S.WallBounceAwayDot and
					(wish:Dot(bNormal) >= S.WallBounceAwayDot or tapped or (st.awayTime and t - st.awayTime <= S.WallBounceGrace))
				v = Logic.wallBounceVelocity(vIn, bNormal, S, boosted, if bKind == "impact" then st.bounceFull else nil)
				send("Jump", { pos = p, wallNormal = bNormal, bounceKind = bKind, away = if boosted then away else nil, up = v.Y })
				st.stats.wallBounces += 1
				st.lastBounce = { normal = bNormal, second = if bKind == "corner" then st.bounceSecond else nil, first = if bKind == "corner" then st.wallImpact and st.wallImpact.normal else nil, t = t }
				st.bounceFull, st.bounceSecond = nil, nil
				st.nextWallBounceT = t + S.WallBounceCooldown
				Controller.LocalWallBounce:Fire(p - bNormal * r, bNormal, bKind)
				logEvent("WallBounce", { kind = bKind, normal = bNormal, inH_ms = m(Logic.horizontal(vIn).Magnitude), out = v / Units.STUDS_PER_METER, pressAge = pressAge })
				st.wall, st.awayTime, st.approachSpeed, st.wallImpact = nil, nil, nil, nil
				st.jumpBufferT = -1
				st.jumpWaitWall = false
				st.lastJumpT = t
				st.lastGroundedT = -1
				st.grounded = false
			else
				local window = if st.jumpWaitWall then math.max(S.JumpBuffer, S.WallBounceInputBuffer + dt) else S.JumpBuffer
				if onGround and pressAge <= window then
					-- an impact predicted inside the buffer holds the ordinary jump so the bounce can take it
					local waitWall = false
					if st.form == "Roll" and pressAge < S.WallBounceInputBuffer and t >= st.nextWallBounceT then
						local mh = Logic.horizontal(measured)
						if mh.Magnitude >= S.WallBounceMinApproach then
							local ahead = Logic.wallProbe(p, r, mh, rayParams, mh.Magnitude * (S.WallBounceInputBuffer - pressAge) + S.WallProbeExtra)
							waitWall = ahead ~= nil and -mh:Dot(ahead.normal) >= S.WallBounceMinApproach and wallAllowed(ahead.normal)
						end
					end
					if waitWall then
						st.jumpWaitWall = true
					else
						local sc = st.slopeContact
						if (not sc or t - sc.t > S.SuperBounceContactMemory) and st.form == "Roll" then
							-- jump pressed just before the contact: look ahead along travel for the tilted surface
							local mh = Logic.horizontal(measured)
							if mh.Magnitude > 1 then
								local hit = workspace:Spherecast(p, r * 0.98, mh.Unit * (mh.Magnitude * S.SuperBounceContactMemory + 0.1), rayParams)
								if hit then
									local slope = math.deg(math.acos(math.clamp(hit.Normal.Y, -1, 1)))
									if slope >= S.SuperBounceMinSlopeDeg and slope <= S.SuperBounceMaxSlopeDeg then
										sc = { normal = hit.Normal, t = t, into = -measured:Dot(hit.Normal), slope = slope, instance = hit.Instance }
									end
								end
							end
						end
						local scLive = sc ~= nil and t - sc.t <= S.SuperBounceContactMemory
						if st.form == "Roll" and st.lastGroundNormal then
							-- riding a ramp toward its crest (grounded or within coyote time): the uphill part of the
							-- horizontal travel (against the tilted ground normal) is the into-surface speed; resting on
							-- the slope gives zero
							local gn = st.lastGroundNormal
							local slope = math.deg(math.acos(math.clamp(gn.Y, -1, 1)))
							local into = -Logic.horizontal(measured):Dot(gn)
							-- keep whichever contact carries more into-surface speed: the lookahead along the ramp
							-- reads ~0 for a ball already riding the slope
							if slope >= S.SuperBounceMinSlopeDeg and slope <= S.SuperBounceMaxSlopeDeg and into > 0
								and (not scLive or into > sc.into) then
								sc = { normal = gn, t = t, into = into, slope = slope, instance = "ramp" }
							end
						end
						local sb = if sc and t - sc.t <= S.SuperBounceContactMemory and st.form == "Roll" then Logic.superBounce(v, sc.normal, sc.into, S) else nil
						local kind = "jump"
						local kick = if not sb and g and g.kickT and t - g.kickT <= S.TorontoKickWindow
							then Logic.torontoKick(v, g.anchor - p, g.kickBack, S) else nil
						if kick then
							logEvent("TorontoKick", { catch_ms = m(g.kickBack), age = t - g.kickT, up_ms = m(kick.Y) })
							v = kick
							kind = "toronto"
							g.kickT = nil
						elseif sb then
							v = sb
							kind = "superBounce"
							st.stats.superBounces += 1
							logEvent("SuperBounce", { into_ms = m(sc.into), slope = sc.slope, up_ms = m(v.Y), h_ms = m(Logic.horizontal(v).Magnitude), instance = sc.instance and sc.instance.Name })
							st.slopeContact = nil
						elseif g and g.floor < S.MinGrappleLength and (g.anchor - p).Magnitude <= S.MinGrappleLength then
							v = Logic.pivotJump(v, g.anchor - p, S)
							kind = "pivot"
						else
							v = Vector3.new(v.X, math.max(v.Y, S.JumpSpeed), v.Z)
							if st.grapple and not g then
								st.grapple.kickPendingT = t -- claw in flight: a Toronto Kick may complete on the catch
							end
						end
						send("Jump", { pos = p, kind = kind, up = v.Y })
						logEvent("Jump", { kind = kind, up_ms = m(v.Y), h_ms = m(Logic.horizontal(v).Magnitude) })
						st.wall, st.awayTime, st.approachSpeed = nil, nil, nil
						st.jumpBufferT = -1
						st.jumpWaitWall = false
						st.lastJumpT = t
						st.lastGroundedT = -1
						st.grounded = false
					end
				elseif pressAge > math.max(window, S.WallBounceInputBuffer + dt) then
					st.jumpBufferT = -1
					st.jumpWaitWall = false
				end
			end
		end
	end
	if boopedThisStep then
		-- attacker carry: keep AttackerMomentumRetention of the pre-contact speed, once per step, never adding
		local vh = Logic.horizontal(v)
		local pre = Logic.horizontal(measured).Magnitude
		local keep = pre * S.AttackerMomentumRetention
		if vh.Magnitude > keep and vh.Magnitude > 1e-3 then
			vh *= keep / vh.Magnitude
			v = Vector3.new(vh.X, v.Y, vh.Z)
		end
		-- measured again at the start of the next step (same simulation phase as `pre`)
		st.carryCheck = { hitId = st.boop.counter, pre = pre, written = Logic.horizontal(v).Magnitude }
	end

	-- booped victim against walls / corners (Fix A): only during the launch's slide window, never while
	-- grappled, slamming or on a step that took a voluntary wall bounce
	local ks = st.knockSlide
	if ks then
		if t >= ks.untilT or st.form ~= "Roll" then
			st.knockSlide = nil
		elseif not st.grapple and not (st.slam and st.slam.phase ~= "landed") and not (st.lastBounce and st.lastBounce.t == t) then
			local info
			v, info = Logic.knockWall(ks.state, v, p, r, dt, rayParams, t, S)
			if info then
				logEvent("BoopedWall", { kind = info.kind, inward_ms = info.inward and m(info.inward), tanIn_ms = info.tangentIn and m(info.tangentIn), tanOut_ms = info.tangentOut and m(info.tangentOut), escapes = ks.state.escapes })
			end
		else
			ks.state.prevH = Logic.horizontal(v)
		end
	end

	if st.cheat and t < st.cheat.untilT then
		v = st.cheat.v -- test-only exploit simulation (server must correct)
	end
	if v.Y < -S.TerminalFall then
		v = Vector3.new(v.X, -S.TerminalFall, v.Z)
	end
	if not Net.vec(v) then
		v = Vector3.zero
	end
	root.AssemblyLinearVelocity = v

	local vh = Logic.horizontal(v)
	if vh.Magnitude > (if st.form == "Walk" then 0.5 else 1) then
		st.facing = math.atan2(-vh.X, -vh.Z)
	end
	local ao = root:FindFirstChild("Upright")
	if ao then
		(ao :: AlignOrientation).CFrame = CFrame.Angles(0, st.facing, 0)
	end
	local wasLit = st.empowered
	-- airborne re-ignition latch (Fix C): a supported landing or a fresh server-accepted attachment re-arms
	local gA = st.grapple
	local attachId = if gA and gA.confirmed and t >= (gA.attachAt or 0) then gA.seq else nil
	local latchedBefore = st.airLatch ~= nil
	Logic.fireballAirLatchUpdate(st, st.grounded, attachId, S)
	local lit, why = false, "kit"
	if st.kit ~= nil and st.kit.byHandler["passive.empowered"] ~= nil then
		if knocked(t) or stunned() then
			lit, why = false, if stunned() then "stun" else "knocked"
		else
			lit, why = Logic.wallFireball(st, measured, p, st.form, S, rayParams, t)
		end
	end
	st.empowered = lit
	Logic.fireballAirLatchNote(st, wasLit, lit, st.grounded, attachId, gA and gA.attachAt, t, S)
	if (st.airLatch ~= nil) ~= latchedBefore then
		logEvent("AirLatch", { on = st.airLatch ~= nil, attachId = attachId, h_ms = m(Logic.horizontal(measured).Magnitude) })
	end
	st.lastAttachIdSeen, st.lastAttachAtSeen = attachId, gA and gA.attachAt
	if lit ~= wasLit then
		-- one stored transition + reason; combat eligibility, aura and sound all read st.empowered
		st.fireballReason = why
		st.fireballChangedT = t
		if not lit and why == "reversal" then
			send("FireballCancel", { reason = "reversal" })
			logEvent("FireballCancel", { reason = "reversal", h_ms = m(Logic.horizontal(measured).Magnitude) })
		end
		logEvent("Fireball", { on = lit, reason = why, h_ms = m(Logic.horizontal(measured).Magnitude), grappling = st.grapple ~= nil })
		Controller.FireballChanged:Fire(lit, why)
	end
	-- powered = what the NEXT step's predictBoops will allow (same gate, this step's Fireball state)
	local powered = (boopGate(t, Logic.horizontal(measured).Magnitude))
	if powered ~= (st.boopPowered == true) then
		st.boopPowered = powered
		logEvent("BoopPowered", { on = powered, fireball = st.empowered, h_ms = m(Logic.horizontal(measured).Magnitude) })
		Controller.BoopPoweredChanged:Fire(powered, st.empowered)
	end

	local wish = st.wish or Vector3.zero
	if ((wish - st.lastMoveSent).Magnitude > 0.05 and t - st.lastMoveSentT >= 1 / S.MoveSendRate) or t - st.lastMoveSentT >= S.MoveKeepAlive then
		send("Move", { wish = wish, yaw = st.yaw })
		st.lastMoveSent = wish
		st.lastMoveSentT = t
	end

	local rec = st.record
	if rec and #rec.samples < 8000 then
		table.insert(rec.samples, {
			t = t - rec.t0,
			h = Units.toMeters(Logic.horizontal(measured).Magnitude),
			vy = Units.toMeters(measured.Y),
			x = Units.toMeters(p.X),
			y = Units.toMeters(p.Y),
			z = Units.toMeters(p.Z),
			form = st.form,
			g = st.grounded,
			emp = st.empowered,
			semp = if st.model then st.model:GetAttribute("Empowered") else nil,
			taut = if st.grapple then st.grapple.taut else nil,
			yaw = math.deg(st.yaw),
			dt = dt,
		})
	end
end

---------------------------------------------------------------- server messages
local function onFull(data)
	st.wall, st.awayTime, st.approachSpeed, st.previousGroundSpeed = nil, nil, nil, nil
	st.pendingForm, st.postReleaseUntil, st.cancelLatch, st.slopeContact, st.reverseSince = nil, nil, nil, nil, nil
	st.airLatch, st.knockSlide, st.carryCheck = nil, nil, nil
	st.fireballDirection, st.fireballUntil = nil, nil
	st.knock, st.wallImpact, st.lastBounce, st.releaseTangent = nil, nil, nil, nil
	st.nextWallBounceT, st.jumpWaitWall = 0, false
	st.boop = { prev = nil, tgtPrev = {}, pairs = {}, pending = {}, counter = st.boop.counter }
	st.fireballDirection, st.fireballUntil = nil, nil
	st.jumpBufferT, st.lastGroundedT, st.lastJumpT = -1, -1, -1
	st.awayWish, st.wish = nil, Vector3.zero
	st.grappleHeld, st.grounded = false, false
	st.gen = data.gen
	st.seq = 0
	st.pending = {}
	st.impulses = {}
	st.impulseQueue = Vector3.zero
	st.grapple = nil
	st.slam = nil
	st.empowered = false
	st.boopPowered = false
	st.holdPos = nil
	st.pausedUntil = 0
	st.cheat = nil
	st.freeze = nil
	st.stunUntil = 0
	st.chimeUntil = 0
	st.form = data.form
	st.location = data.location or "hub"
	st.heroId = data.heroId
	rebuildParams(data.heroId, data.scales)
	resolveKit(data.heroId)
	rebindKitInputs()
	st.cooldowns = data.cooldowns or {}
	st.model, st.root = nil, nil
	Controller.spectateCF = nil
	local gen = data.gen
	local folder = workspace:WaitForChild("ModeHub"):WaitForChild("Fighters")
	task.spawn(function()
		local deadline = clock() + 15
		local model
		repeat
			model = folder:FindFirstChild(data.modelName)
			if model and model:GetAttribute("Gen") ~= gen then
				model = nil
			end
			if not model then
				task.wait()
			end
		until model or clock() > deadline or st.gen ~= gen
		if st.gen ~= gen or not model then
			return
		end
		local root = model:WaitForChild("Root", 5)
		if not root or st.gen ~= gen then
			return
		end
		st.model, st.root = model, root
		local _, yaw = data.spawnCF:ToEulerAnglesYXZ()
		st.yaw = yaw
		st.facing = yaw
		st.pitch = math.rad(-12)
		logEvent("Spawn", { gen = gen, location = st.location, hero = st.heroId })
		Controller.Spawned:Fire(model)
	end)
end

local function onAck(data)
	local p = st.pending[data.seq]
	st.pending[data.seq] = nil
	local d = data.data or {}
	if d.abilityId and d.cooldownEnd then
		st.cooldowns[d.abilityId] = d.cooldownEnd
	end
	if data.action == "GrappleFire" then
		local g = st.grapple
		if g and g.seq == data.seq then
			g.anchor = d.anchor -- adopt the server-accepted anchor
			g.floor = d.floor or g.floor
			g.len = math.max(g.reboundMin or g.floor, math.min(g.len, d.len))
			g.confirmed = true
		end
	elseif data.action == "Slam" then
		local sl = st.slam
		if sl and sl.seq == data.seq then
			sl.id = d.slamId
			sl.serverClearance = d.clearance_m
		end
	end
	logEvent("Ack", { action = data.action, seq = data.seq, data = d, hadPending = p ~= nil })
end

local function onReject(data)
	local p = st.pending[data.seq]
	st.pending[data.seq] = nil
	if data.action == "Form" and p then
		applyFormLocal(p.prevForm) -- revert prediction; no replay of effects
		st.cooldowns[p.abilityId] = 0
	elseif data.action == "GrappleFire" then
		if st.grapple and st.grapple.seq == data.seq then
			st.grapple = nil
		end
	elseif data.action == "Slam" then
		if st.slam and st.slam.seq == data.seq then
			st.slam = nil
		end
	end
	st.lastDeny = "server " .. tostring(data.action) .. ": " .. tostring(data.reason)
	st.lastDenyT = clock()
	logEvent("Reject", { action = data.action, seq = data.seq, reason = data.reason, data = data.data })
end

local function onCorrection(data)
	local root = st.root
	st.stats.corrections += 1
	if root then
		root.CFrame = data.cf
		root.AssemblyLinearVelocity = data.vel
	end
	if data.form ~= st.form then
		applyFormLocal(data.form)
	end
	if not data.grappling then
		st.grapple = nil
	end
	st.cheat = nil
	st.boop.prev = nil
	st.pausedUntil = clock() + S.ValOwnershipDelay + 0.05
	logEvent("Correction", { reason = data.reason, ackSeq = data.ackSeq, seq = st.seq })
end

local function interruptFireball()
	st.fireballDirection, st.fireballUntil = nil, nil
	if st.empowered then
		-- knocked / stunned / frozen out of a lit Fireball in the air: same air latch as any other loss
		Logic.fireballAirLatchNote(st, true, false, st.grounded, st.lastAttachIdSeen, st.lastAttachAtSeen, clock(), S)
		st.empowered = false
		Controller.FireballChanged:Fire(false)
	end
end

local function onImpulse(data)
	if st.impulses[data.impactId] then
		return
	end
	st.impulses[data.impactId] = true
	st.impulseQueue += data.dv
	if (data.knock or 0) > 0 then
		interruptFireball()
		st.slam = nil
		st.knock = { id = data.impactId, untilT = clock() + data.knock } -- newest launch owns the state
		-- booped wall response for this launch (fresh contact state: a new launch re-arms the corner escape)
		st.knockSlide = { untilT = clock() + math.max(data.knock, S.BoopedWallSlideWindow), state = { faces = {}, escapeArmed = true, escapes = 0 } }
	end
	st.stats.impulsesApplied += 1
	logEvent("Impulse", { impactId = data.impactId, dv_ms = m(data.dv.Magnitude) })
end

local function onStateUpdate(kind: string, data)
	if kind == "Full" then
		onFull(data)
		return
	end
	if type(data) ~= "table" or data.gen ~= st.gen then
		return -- stale generation
	end
	if kind == "Ack" then
		onAck(data)
	elseif kind == "Reject" then
		onReject(data)
	elseif kind == "Correction" then
		onCorrection(data)
	elseif kind == "Impulse" then
		onImpulse(data)
	elseif kind == "Params" then
		rebuildParams(data.heroId, data.scales)
		logEvent("Params", { gravityScale = data.scales.gravityScale, jumpScale = data.scales.jumpScale, cooldownScale = data.scales.cooldownScale })
	elseif kind == "Effect" then
		if data.kind == "freeze" or data.kind == "stun" then interruptFireball() end
		if data.kind == "freeze" then
			st.freeze = { untilT = data.untilT, pos = data.data.pos or (st.root and st.root.Position) }
		elseif data.kind == "stun" then
			st.stunUntil = data.untilT
		elseif data.kind == "chime" then
			st.chimeUntil = data.untilT
		end
		logEvent("Effect", { kind = data.kind, untilT = data.untilT })
	elseif kind == "EffectEnd" then
		if data.kind == "freeze" then
			st.freeze = nil
		elseif data.kind == "stun" then
			st.stunUntil = 0
		elseif data.kind == "chime" then
			st.chimeUntil = 0
		end
		logEvent("EffectEnd", { kind = data.kind })
	elseif kind == "DummyPlaced" then
		logEvent("DummyPlaced", { ok = data.ok })
	elseif kind == "Cooldown" then
		st.cooldowns[data.abilityId] = data.endsAt
		logEvent("Cooldown", { ability = data.abilityId, endsAt = data.endsAt })
	elseif kind == "GrappleReleased" then
		if data.reason ~= "input" then
			st.grapple = nil
		end
		if data.abilityId then
			st.cooldowns[data.abilityId] = data.cooldownEnd
		end
		logEvent("GrappleReleasedSrv", { reason = data.reason })
	elseif kind == "BoopResult" then
		local b = st.boop
		local pd = b.pending[data.hitId]
		b.pending[data.hitId] = nil
		if data.ok then
			if not data.duplicate then
				st.stats.boopsConfirmed += 1
			end
		else
			st.stats.boopsRejected += 1
			local pr = pd and b.pairs[pd.model]
			if pr and pr.lastHitId == data.hitId then
				pr.lastHitT = -math.huge -- rejected: the next genuine pass may register (separation still required)
			end
			if pd and b.lastBoopT == pd.t then
				b.lastBoopT = nil -- a rejected hit never opens a DoubleBoopWindow chain
			end
			if pd and pd.chained then
				b.chainUsed = math.max(0, (b.chainUsed or 0) - 1)
			end
			for _, pr in b.lead or {} do
				if pr.hitId == data.hitId then
					pr.cancel = true -- rejected: the led ball eases back onto the replicated one
				end
			end
		end
		if not data.duplicate then
			Controller.LocalBoopResult:Fire(data.hitId, data.ok == true)
		end
		logEvent("BoopResult", { hitId = data.hitId, ok = data.ok, reason = data.reason, impactId = data.impactId, duplicate = data.duplicate })
	elseif kind == "SlamResolved" then
		local sl = st.slam
		logEvent("SlamResolved", { slamId = data.slamId, maxUp_ms = sl and m(sl.maxUp), minDown_ms = sl and m(sl.minDown) })
		st.slam = nil
		if data.abilityId then
			st.cooldowns[data.abilityId] = data.cooldownEnd
		end
		st.stats.slamPulses += 1
	elseif kind == "SlamAborted" then
		logEvent("SlamAborted", { slamId = data.slamId, reason = data.reason })
		st.slam = nil
		if data.abilityId then
			st.cooldowns[data.abilityId] = data.cooldownEnd
		end
	end
end

---------------------------------------------------------------- test API (Studio playtests only)
local function statusTable()
	local root = st.root
	local alive = root ~= nil and root.Parent ~= nil
	local v = if alive then root.AssemblyLinearVelocity else Vector3.zero
	return {
		gen = st.gen,
		location = st.location,
		hero = st.heroId,
		alive = alive,
		form = st.form,
		acceptedForm = if st.model then st.model:GetAttribute("Form") else nil,
		pos = if alive then root.Position else nil,
		h_ms = Units.toMeters(Logic.horizontal(v).Magnitude),
		vy_ms = Units.toMeters(v.Y),
		grounded = st.grounded,
		clearance_m = m(st.clearance),
		empowered = st.empowered,
		serverEmpowered = if st.model then st.model:GetAttribute("Empowered") else nil,
		boopPowered = st.boopPowered == true,
		serverBoopPowered = if st.model then st.model:GetAttribute("BoopPowered") else nil,
		grappling = st.grapple ~= nil,
		ropeLength_m = st.grapple and m(st.grapple.len),
		grappleConfirmed = st.grapple and st.grapple.confirmed,
		grappleAnchor = st.grapple and st.grapple.anchor,
		serverGrappleAnchor = if st.model then st.model:GetAttribute("GrappleAnchor") else nil,
		taut = st.grapple and st.grapple.taut,
		slam = st.slam and st.slam.phase,
		frozen = frozen(),
		stunned = stunned(),
		chime = serverNow() < st.chimeUntil,
		ult = if st.model then st.model:GetAttribute("UltCharge") else nil,
		gravity_ms2 = Units.toMeters(S.FighterGravity),
		jump_ms = Units.toMeters(S.JumpSpeed),
		cooldownScale = st.scales.cooldownScale,
		fps = st.fps,
		ping_ms = player:GetNetworkPing() * 1000,
		corrections = st.stats.corrections,
		impulses = st.stats.impulsesApplied,
		boopsSeen = st.stats.boopsSeen,
		boopsPredicted = st.stats.boopsPredicted,
		boopsConfirmed = st.stats.boopsConfirmed,
		boopsRejected = st.stats.boopsRejected,
		wallBounces = st.stats.wallBounces,
		knocked = st.knock ~= nil and clock() < st.knock.untilT,
		fireballReason = st.fireballReason,
		postReleaseLeft = if st.postReleaseUntil then math.max(0, st.postReleaseUntil - clock()) else nil,
		cancelLatch = st.cancelLatch,
		airLatch = st.airLatch ~= nil,
		serverAirLatch = if st.model then st.model:GetAttribute("FireballAirLatch") == true else nil,
		attachSeq = if st.grapple and st.grapple.confirmed then st.grapple.seq else nil,
		grappleAttached = st.grapple ~= nil and clock() >= (st.grapple.attachAt or 0),
		grappleDeadlineLeft = if st.grapple and st.grapple.deadline then st.grapple.deadline - clock() else nil,
		grappleFloor_m = st.grapple and m(st.grapple.floor),
		grappleSurface = st.lastGrappleSurface,
		formSwaps = st.stats.formSwaps,
		superBounces = st.stats.superBounces,
		cues = Controller.cues,
		lastDeny = st.lastDeny,
		mass = if alive then root.AssemblyMass else nil,
		size = if alive then root.Size.X else nil,
		camYawDeg = math.deg(st.yaw),
	}
end
Controller.status = statusTable

local function holdAt(pos: Vector3)
	send("DebugHold", { pos = pos })
	task.wait(0.15)
	st.holdPos = pos
	task.wait(0.5) -- let replication of the teleport reach the server's accepted history
end

local function onTest(cmd: string, a: any, b: any)
	if cmd == "status" then
		return statusTable()
	elseif cmd == "placeDummy" then
		placeDummy()
		return true
	elseif cmd == "leadDebug" then
		-- Studio test readout: current lead per led ball (studs offset + stats)
		local out = {}
		for mdl, pr in st.boop.lead or {} do
			out[mdl.Name] = { off = st.boop.leadOff[mdl], lag = pr.lag, cancel = pr.cancel, maxOff_m = pr.maxOff and Units.toMeters(pr.maxOff), age = os.clock() - pr.t0 }
		end
		return out
	elseif cmd == "hold" then
		holdAt(a)
		return statusTable()
	elseif cmd == "holdAtClearance" then
		local r = radius()
		local hit = workspace:Raycast(Vector3.new(b.X, b.Y + 200, b.Z), Vector3.new(0, -400, 0), rayParams)
		if not hit then
			return { error = "noGroundBelowReference" }
		end
		holdAt(Vector3.new(b.X, hit.Position.Y + r + Units.toStuds(a), b.Z))
		return statusTable()
	elseif cmd == "release" then
		st.holdPos = nil
		send("DebugRelease", {})
		if a and st.root then
			st.root.AssemblyLinearVelocity = a * Units.STUDS_PER_METER
		end
		return true
	elseif cmd == "rawSend" then
		local payload = b or {}
		local gen = payload.__gen or st.gen
		local seq = payload.__seq
		if seq == nil then
			st.seq += 1
			seq = st.seq
		end
		payload.__gen, payload.__seq = nil, nil
		Remotes.InputCommand:FireServer(gen, seq, a, payload)
		return seq
	elseif cmd == "lockInput" then
		st.testLock = a == true
		return true
	elseif cmd == "setMove" then
		st.moveOverride = a
		return true
	elseif cmd == "setYaw" then
		st.yaw = math.rad(a)
		return true
	elseif cmd == "slot" then
		return activateSlot(a, b ~= false)
	elseif cmd == "press" then
		-- M1 test names kept for the Gate 1 regression scripts
		if a == "Form" then
			return activateSlot("Secondary", true)
		elseif a == "Slam" then
			return activateSlot("Utility", true)
		elseif a == "Jump" then
			st.jumpBufferT = clock()
			return true
		elseif a == "JumpHold" then -- press and keep holding (same rule as the real key)
			st.jumpBufferT = clock()
			st.jumpHeld = not st.grounded
			return true
		elseif a == "JumpRelease" then
			st.jumpHeld = false
			return true
		elseif a == "GrappleDown" then
			return activateSlot("Mobility", true, b)
		elseif a == "GrappleUp" then
			return activateSlot("Mobility", false)
		end
	elseif cmd == "kit" then
		local out = {}
		if st.kit then
			for _, slot in { "Primary", "Secondary", "Mobility", "Utility", "Ultimate" } do
				local ab = st.kit.slots[slot]
				out[slot] = if ab then ab.id .. " (" .. ab.handler .. ")" else "(empty)"
			end
		end
		return out
	elseif cmd == "hub" then
		Remotes.HubCommand:FireServer(a, b or {})
		return true
	elseif cmd == "record" then
		st.record = { t0 = clock(), samples = {} }
		return true
	elseif cmd == "stopRecord" then
		local rec = st.record
		st.record = nil
		return if rec then rec.samples else {}
	elseif cmd == "events" then
		local out = {}
		for _, e in st.events do
			if not a or e.t >= a then
				table.insert(out, e)
			end
		end
		return out
	elseif cmd == "clock" then
		return clock()
	elseif cmd == "frameBurn" then
		st.frameBurnMs = a or 0
		return true
	elseif cmd == "cheat" then
		st.cheat = { v = a * Units.STUDS_PER_METER, untilT = clock() + (b or 0.5) }
		return true
	elseif cmd == "respawn" then
		send("DebugRespawn", {})
		return true
	elseif cmd == "ui" then
		return Controller.ui and Controller.ui.texts() or nil
	elseif cmd == "tuning" then
		return Config.tuningTable()
	elseif cmd == "tune" then
		-- Studio only: tune(key, valueInConfigUnits) overrides this client's prediction table for A/B runs;
		-- tune(key, nil) restores the config value. Converts with the same m->studs factor as the config.
		st.tuneOverrides = st.tuneOverrides or {}
		local m0, s0 = Config.M[a], Config.S[a]
		if type(m0) ~= "number" or type(s0) ~= "number" then
			return false
		end
		if table.isfrozen(S) then
			S = table.clone(S)
		end
		if b == nil then
			st.tuneOverrides[a] = nil
			S[a] = s0
		else
			local factor = if math.abs(m0) > 1e-9 then s0 / m0 else 1
			st.tuneOverrides[a] = b * factor
			S[a] = b * factor
		end
		return S[a]
	end
	return nil
end

---------------------------------------------------------------- start
function Controller.start()
	local ok, playerModule = pcall(function()
		return require(player:WaitForChild("PlayerScripts"):WaitForChild("PlayerModule", 5))
	end)
	if ok and playerModule then
		pcall(function()
			playerModule:GetControls():Disable()
		end)
	end

	fitProbe = Instance.new("Part")
	fitProbe.Name = "ClientFitProbe"
	fitProbe.Shape = Enum.PartType.Ball
	fitProbe.Anchored = true
	fitProbe.CanCollide = false
	fitProbe.CanQuery = false
	fitProbe.CanTouch = false
	fitProbe.Transparency = 1
	fitProbe.CollisionGroup = CG.Sensor
	fitProbe.Parent = workspace:WaitForChild("ModeHub"):WaitForChild("Runtime")

	bindInputs()
	Remotes.StateUpdate.OnClientEvent:Connect(onStateUpdate)
	Remotes.WorldEvent.OnClientEvent:Connect(function(kind: string, _data)
		if kind == "Boop" then
			st.stats.boopsSeen += 1
		end
	end)
	RunService.PreSimulation:Connect(step)
	RunService:BindToRenderStep("MH_FrameBurn", Enum.RenderPriority.First.Value, function(dt)
		st.fps = st.fps * 0.9 + (1 / math.max(dt, 1e-4)) * 0.1
		if st.frameBurnMs > 0 then
			local t0 = os.clock()
			while os.clock() - t0 < st.frameBurnMs / 1000 do
			end
		end
	end)

	if RunService:IsStudio() then
		local testFn = Instance.new("BindableFunction")
		testFn.Name = "ClientTest"
		testFn.OnInvoke = onTest
		testFn.Parent = ModeHub
	end

	Remotes.InputCommand:FireServer(0, 0, "Ready", {})
end

return Controller
