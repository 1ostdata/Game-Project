-- Combat: server-authoritative boops and slam pulses, impact identity, and the instrumented test dummies.
-- Fighter-Fighter physical collision is disabled, so no rigid-body contact can stall or bounce either ball.
-- Boops:
--   * player attackers: the attacking client sweeps its own path, plays the hit-confirm locally and sends a
--     BoopReport (hitId, target, contact samples). Combat.onReport matches it against the server's accepted
--     history of BOTH balls (time of contact, not arrival), checks Fireball state at contact, line of sight,
--     and the per-pair cooldown + separation rearm, then commits exactly once per hitId.
--   * server-owned attackers (test bots): the same sweep runs here on server positions.
-- Launch maths is Logic.boopLaunch (shared with presentation). Every knockback runs through RuleService's
-- knockback pipeline and is clamped to the mode bounds before the victim's single physics owner applies it
-- (server ApplyImpulse = AssemblyMass * dv for dummies/bots, owning client for players).
local Ctx = require(script.Parent.Context)
local Authority = require(script.Parent.Authority)
local Factory = require(script.Parent.FighterFactory)
local RuleService = require(script.Parent.RuleService)
local Effects = require(script.Parent.Effects)
local S, M, Logic, Units = Ctx.S, Ctx.M, Ctx.Logic, Ctx.Units

local Combat = {}
local actors = {} -- [actorId] = actor
local dummies = {} -- [actorId] = actor
local records = {} -- slam: ["|slam<id>|victim|"] = impactId
local pairs_ = {} -- [attackerId][victimId] = { separated, lastContactT, lastHitId }
local reports = {} -- pending boop reports (waiting for history)
local byModel = {} -- [Model] = actor
local impactCounter = 0
local rayParams = Ctx.CG.worldRayParams()
local HIST_SECONDS = S.BoopHistorySeconds
Combat.actors = actors
Combat.pairs = pairs_

local function actorRadius(a): number
	if a.kind == "dummy" then
		return S.RollDiameter * 0.5
	end
	return Logic.formRadius(a.session.form, a.session.P or S)
end

local function nextImpactId(): string
	impactCounter += 1
	return "I" .. impactCounter
end

function Combat.register(actor)
	actor.hist = {}
	actor.knockUntil = 0
	actors[actor.id] = actor
	byModel[actor.model] = actor
end

-- Despawn / leave: drop the actor, every pair it is part of, its slam records and pending reports.
function Combat.unregister(id: string)
	local a = actors[id]
	if a then
		byModel[a.model] = nil
	end
	actors[id] = nil
	dummies[id] = nil
	pairs_[id] = nil
	for _, row in pairs_ do
		row[id] = nil
	end
	local needle = "|" .. id .. "|"
	for key in records do
		if string.find(key, needle, 1, true) then
			records[key] = nil
		end
	end
	for i = #reports, 1, -1 do
		if reports[i].attId == id or reports[i].vicId == id then
			table.remove(reports, i)
		end
	end
end

local function pairState(attId: string, vicId: string)
	local row = pairs_[attId]
	if not row then
		row = {}
		pairs_[attId] = row
	end
	local p = row[vicId]
	if not p then
		p = { separated = true, lastContactT = -math.huge, lastHitId = nil }
		row[vicId] = p
	end
	return p
end

local function contactReach(att, vic): number
	return actorRadius(att) + actorRadius(vic) + S.BoopHitboxRadius
end

-- Victim knockback state: for VictimAirControlDampingDuration the victim's input steering, braking and
-- glide friction are suspended so the launch is not erased on the next step; gravity and world collisions
-- stay active. Keyed by impactId so an older expiry can never clear a newer launch.
function Combat.applyKnockback(vic, dv: Vector3, impactId: string)
	local s = vic.session
	local dur = S.VictimAirControlDampingDuration
	local now = os.clock()
	vic.knockUntil = now + dur
	vic.knockId = impactId
	if s then
		s.knockFrom = now
		s.knockUntil = now + dur
	end
	if vic.kind == "dummy" or (s and s.isBot) then
		-- server-owned victim: booped wall response for this launch (fresh contact state, escape re-armed)
		vic.slide = { untilT = now + math.max(dur, S.BoopedWallSlideWindow), state = { faces = {}, escapeArmed = true, escapes = 0 } }
		vic.root:ApplyImpulse(Units.impulseFor(vic.root.AssemblyMass, dv))
	else
		Authority.grant(s, dv.Magnitude, now - 0.1, now + 1.0, "knockback")
		Ctx.send(s, "Impulse", { gen = s.gen, impactId = impactId, dv = dv, knock = dur })
	end
	local model = vic.model
	model:SetAttribute("Impacts", (model:GetAttribute("Impacts") or 0) + 1)
	model:SetAttribute("LastImpactId", impactId)
	model:SetAttribute("LastDv_ms", Units.toMeters(dv.Magnitude))
end

local function damage(vic, amount: number)
	local model = vic.model
	model:SetAttribute("Health", math.max(0, (model:GetAttribute("Health") or 100) - amount))
end

-- Rule pipeline, clamp, then commit. Returns the committed velocity change, or nil if cancelled.
local function commit(att, vic, info)
	local ctx = { attacker = att and att.session, victim = vic.session, subject = vic.session, info = info }
	info = RuleService.value("knockback", ctx, info)
	ctx.info = info
	if info.cancel then
		Ctx.event("KnockbackCancelled", { impactId = info.impactId, victim = vic.id })
		return nil
	end
	local scale = RuleService.clampScale("knockbackScale", info.scale, ctx.subject or ctx.attacker)
	local dv = Logic.clampMag(info.dv * scale, Units.toStuds(RuleService.bounds(ctx.subject or ctx.attacker).knockbackMax))
	info.appliedScale = scale
	info.final = dv
	Combat.applyKnockback(vic, dv, info.impactId)
	local m = Ctx.match
	if dv.Magnitude > 0 and m and m.phase == "fight" and att and att.session and vic.session and att ~= vic then
		local attacker, victim = m.participants[att.session], m.participants[vic.session]
		if attacker and victim and attacker.alive and victim.alive and not attacker.left and not victim.left then
			victim.lastPush = { attacker = attacker, at = Ctx.now(), round = m.round, gen = vic.session.gen }
		end
	end
	if (info.stun or 0) > 0 and vic.session then
		Effects.apply(vic.session, "stun", info.stun)
	end
	RuleService.notify("impact", ctx)
	return dv
end

-- Commit one accepted boop. attVel = attacker velocity before contact; attPos / tgtPos = centres at the
-- accepted contact time. Exactly one call per accepted hit (the pair state and hitId guard the callers).
function Combat.launch(att, vic, attVel: Vector3, attPos: Vector3, tgtPos: Vector3, contactT: number, source: string, hitId: string?)
	local s = att.session
	local impactId = nextImpactId()
	local tgtVel = vic.root.AssemblyLinearVelocity
	local dvRaw, dir, K = Logic.boopLaunch(attVel, attPos, tgtPos, tgtVel, S, if vic.kind == "dummy" then S.DummyKnockbackScale else nil)
	local info = { kind = "boop", impactId = impactId, dv = dvRaw, scale = 1, stun = 0, attacker = s, victim = vic.session }
	local dv = commit(att, vic, info)
	local point = attPos:Lerp(tgtPos, actorRadius(att) / math.max((tgtPos - attPos).Magnitude, actorRadius(att) + 1e-3))
	if dv then
		local p = pairState(att.id, vic.id)
		p.separated = false
		p.rearmedAt = nil
		p.outSince = nil
		p.checkPastSeparation = true
		p.lastContactT = contactT
		p.lastHitId = hitId or impactId
		att.lastBoopT = math.max(att.lastBoopT or -math.huge, contactT) -- opens this attacker's DoubleBoopWindow chain
		damage(vic, M.BoopDamage)
		Ctx.hooks.creditUlt(s, "boop", 1)
		Ctx.Remotes.WorldEvent:FireAllClients("Boop", { impactId = impactId, hitId = hitId, attacker = att.model, victim = vic.model, pos = point, dir = dir, dv = dv })
		if s and s.isBot and att.root then
			-- server-owned attacker: keep pre-contact carry minus the configured loss, applied once
			local v = att.root.AssemblyLinearVelocity
			local vh = Logic.horizontal(v)
			local keep = Logic.horizontal(attVel).Magnitude * S.AttackerMomentumRetention
			if vh.Magnitude > keep and vh.Magnitude > 1e-3 then
				vh *= keep / vh.Magnitude
				att.root.AssemblyLinearVelocity = Vector3.new(vh.X, v.Y, vh.Z)
			end
		end
	end
	Ctx.event("Boop", {
		impactId = impactId,
		hitId = hitId,
		source = source,
		attacker = att.id,
		victim = vic.id,
		attackerSpeed_ms = Units.toMeters(Logic.horizontal(attVel).Magnitude),
		k_ms = Units.toMeters(K),
		dir = dir,
		scale = info.appliedScale,
		dv_ms = dv and Units.toMeters(dv.Magnitude) or 0,
		latency_ms = (os.clock() - contactT) * 1000,
		notes = info.notes,
	})
	return impactId, dv
end

function Combat.slamPulse(s, slamId: number, point: Vector3, bank: number?): number
	local att = actors[s.actorId]
	local count = 0
	local detail = {}
	for _, vic in actors do
		if vic ~= att and vic.root and vic.root.Parent then
			local off = vic.root.Position - point
			if off.Magnitude <= S.SlamRadius + actorRadius(vic) then
				local key = "|slam" .. slamId .. "|" .. vic.id .. "|"
				if not records[key] then
					local impactId = nextImpactId()
					records[key] = impactId
					local out = Logic.horizontal(off)
					out = if out.Magnitude > 1e-3 then out.Unit else Vector3.zero
					local info = {
						kind = "slam",
						impactId = impactId,
						dv = Vector3.yAxis * S.SlamLaunchUp + out * S.SlamLaunchOut,
						scale = 1,
						stun = 0,
						attacker = s,
						victim = vic.session,
						bank = bank,
					}
					local dv = commit(att, vic, info)
					if dv then
						damage(vic, M.SlamDamage)
						count += 1
						table.insert(detail, string.format("%s:%.2f%s", vic.id, Units.toMeters(dv.Magnitude), info.notes and (" " .. info.notes) or ""))
					end
				end
			end
		end
	end
	if count > 0 then
		Ctx.hooks.creditUlt(s, "slamHit", count)
	end
	Ctx.Remotes.WorldEvent:FireAllClients("SlamImpact", { slamId = slamId, pos = point, attacker = s.model, victims = count })
	if #detail > 0 then
		Ctx.event("SlamVictims", { slamId = slamId, victims = table.concat(detail, "; ") })
	end
	return count
end

-- Direct knockback for rule effects (e.g. a hazard that pushes instead of eliminating).
function Combat.knockSession(s, dv: Vector3, tag: string)
	local a = s.actorId and actors[s.actorId]
	if not a then
		return
	end
	local impactId = nextImpactId()
	Combat.applyKnockback(a, dv, impactId)
	Ctx.event("DirectKnockback", { player = s.name, tag = tag, impactId = impactId })
end

---------------------------------------------------------------- dummies (sandbox regression fixture)
local function makeReadout(model: Model, root: BasePart)
	local bb = Instance.new("BillboardGui")
	bb.Name = "Readout"
	bb.Size = UDim2.fromOffset(230, 54)
	bb.StudsOffset = Vector3.new(0, S.RollDiameter * 0.95, 0)
	bb.MaxDistance = 300
	bb.LightInfluence = 0
	bb.Adornee = root
	local tl = Instance.new("TextLabel")
	tl.Name = "Text"
	tl.Size = UDim2.fromScale(1, 1)
	tl.BackgroundColor3 = Color3.fromRGB(20, 22, 28)
	tl.BackgroundTransparency = 0.25
	tl.TextColor3 = Color3.new(1, 1, 1)
	tl.Font = Enum.Font.Code
	tl.TextSize = 14
	tl.Text = ""
	tl.Parent = bb
	bb.Parent = model
	return tl
end

local function dummyCFrame(marker: BasePart): CFrame
	local floorY = marker.Position.Y - marker.Size.Y / 2
	return CFrame.new(marker.Position.X, floorY + S.RollDiameter * 0.5 + 0.05, marker.Position.Z)
end

-- Dummy spawn points: any BasePart in Workspace named "DummySpawn_<name>" (or tagged "DummySpawn").
-- Place one in Edit mode (duplicate an existing marker, move it, rename it), or add / delete one during Play:
-- a dummy appears or disappears with its marker. Duplicate names get a numeric suffix.
local CollectionService = game:GetService("CollectionService")
local dummyByMarker = {} -- [marker] = actor

local function isDummyMarker(inst: Instance): boolean
	return inst:IsA("BasePart") and (string.sub(inst.Name, 1, 11) == "DummySpawn_" or CollectionService:HasTag(inst, "DummySpawn"))
		and not (Ctx.testActors and inst:IsDescendantOf(Ctx.testActors))
end

function Combat.spawnDummy(marker: BasePart)
	if dummyByMarker[marker] then
		return dummyByMarker[marker]
	end
	local base = "Dummy_" .. (string.gsub(marker.Name, "^DummySpawn_", ""))
	local name, n = base, 1
	while dummies["D_" .. name] do
		n += 1
		name = base .. "_" .. n
	end
	local model, root = Factory.build({ name = name, kind = "Dummy", form = "Roll", cframe = dummyCFrame(marker) })
	model.Parent = Ctx.testActors
	root:SetNetworkOwner(nil)
	local actor = { id = "D_" .. name, kind = "dummy", model = model, root = root, marker = marker }
	actor.label = makeReadout(model, root)
	Combat.register(actor)
	dummies[actor.id] = actor
	dummyByMarker[marker] = actor
	Ctx.event("DummySpawned", { dummy = actor.id, marker = marker:GetFullName() })
	return actor
end

-- In-game "place dummy" bind (sandbox only): moves ONE dummy's spawn marker to the requested floor point and
-- respawns that dummy there. The movable dummy is the marker with attribute Movable = true (DummySpawn_Plate
-- by default); without one, the first dummy found is used.
function Combat.moveDummySpawn(s, pos: Vector3): boolean
	local marker, actor
	for m, a in dummyByMarker do
		if m:GetAttribute("Movable") == true then
			marker, actor = m, a
			break
		end
		marker, actor = marker or m, actor or a
	end
	if not marker or not s.root then
		return false
	end
	if (pos - s.root.Position).Magnitude > S.DummyPlaceRange then -- S is in studs
		return false
	end
	-- snap to walkable floor under the point (never inside walls or mid-air)
	local hit = workspace:Raycast(pos + Vector3.new(0, Units.toStuds(3), 0), Vector3.new(0, -Units.toStuds(10), 0), rayParams)
	if not hit or hit.Normal.Y < 0.7 then
		return false
	end
	marker.Position = Vector3.new(hit.Position.X, hit.Position.Y + marker.Size.Y / 2, hit.Position.Z)
	Combat.resetDummy(actor, false)
	Ctx.event("DummyMoved", { player = s.name, dummy = actor.id, pos = marker.Position })
	return true
end

function Combat.removeDummy(marker: BasePart)
	local a = dummyByMarker[marker]
	if not a then
		return
	end
	dummyByMarker[marker] = nil
	Combat.unregister(a.id)
	if a.model then
		a.model:Destroy()
	end
	Ctx.event("DummyRemoved", { dummy = a.id })
end

function Combat.resetDummy(d, clearCount: boolean?)
	local root = d.root
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	root.CFrame = dummyCFrame(d.marker)
	d.prevPos, d.curPos = root.Position, root.Position
	d.hist = {}
	d.knockUntil = 0
	pairs_[d.id] = nil
	for _, row in pairs_ do
		row[d.id] = nil
	end
	if clearCount then
		d.model:SetAttribute("Impacts", 0)
		d.model:SetAttribute("Health", 100)
		d.model:SetAttribute("LastImpactId", nil)
		d.model:SetAttribute("LastDv_ms", nil)
	end
end

function Combat.resetAllDummies(clearCount: boolean?)
	for _, d in dummies do
		Combat.resetDummy(d, clearCount)
	end
end

function Combat.dummySummary()
	local out = {}
	for id, d in dummies do
		out[id] = {
			impacts = d.model:GetAttribute("Impacts"),
			lastImpactId = d.model:GetAttribute("LastImpactId"),
			lastDv_ms = d.model:GetAttribute("LastDv_ms"),
			health = d.model:GetAttribute("Health"),
			pos = d.root.Position,
		}
	end
	return out
end

local function dummyStep(d, dt: number)
	local root = d.root
	if not root or not root.Parent then
		return
	end
	if root.Position.Y < Ctx.killY then
		Ctx.event("DummyRingOut", { dummy = d.id })
		Combat.resetDummy(d, false)
		return
	end
	local gp = Logic.groundProbe(root.Position, S.RollDiameter * 0.5, rayParams, S.GroundProbeExtra)
	if gp and gp.gap <= S.GroundProbeExtra and os.clock() >= (d.knockUntil or 0) then
		local v = root.AssemblyLinearVelocity
		local vh = Logic.horizontal(v)
		local mag = vh.Magnitude
		if mag > 1e-3 then
			-- coasts like a hands-off fighter (RollCoastDecel) so dummy multi-boop tests match a real victim
			local k = math.max(0, mag - S.RollCoastDecel * dt) / mag
			root.AssemblyLinearVelocity = Vector3.new(vh.X * k, v.Y, vh.Z * k)
		end
	end
	local m = d.model
	d.label.Text = string.format("%s\nimpacts %d  last %s  dv %.1f m/s\nHP %d", d.id, m:GetAttribute("Impacts") or 0, tostring(m:GetAttribute("LastImpactId") or "-"), m:GetAttribute("LastDv_ms") or 0, m:GetAttribute("Health") or 0)
end

-- Arena rim: any part with attribute RespawnsTestBots = true sends a test dummy or Studio test bot that
-- touches it back to its spawn (dummy: its own DummySpawn marker; bot: Sandbox.Markers.BotSpawn).
-- Players are never affected. Contact is an exact ball-vs-box distance test each server step (fighter
-- roots have CanTouch off, so Touched never fires for them).
local rimParts: { BasePart } = {}
local RIM_MARGIN = Units.toStuds(0.12)
local function touchingRim(pos: Vector3, radius: number): boolean
	for _, w in rimParts do
		if w.Parent then
			local lp = w.CFrame:PointToObjectSpace(pos)
			local h = w.Size * 0.5
			local c = Vector3.new(math.clamp(lp.X, -h.X, h.X), math.clamp(lp.Y, -h.Y, h.Y), math.clamp(lp.Z, -h.Z, h.Z))
			if (lp - c).Magnitude <= radius + RIM_MARGIN then
				return true
			end
		end
	end
	return false
end
local function rimTouched(a)
	if a.rimT and os.clock() - a.rimT < 0.3 then
		return
	end
	if a.kind == "dummy" then
		a.rimT = os.clock()
		task.defer(function()
			Combat.resetDummy(a, false)
			Ctx.event("RimRespawn", { actor = a.id })
		end)
	elseif a.session and a.session.isBot and a.root then
		local marker = Ctx.sandbox and Ctx.sandbox.Markers:FindFirstChild("BotSpawn")
		if not marker then
			return
		end
		a.rimT = os.clock()
		task.defer(function()
			local root = a.root
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
			root.CFrame = Ctx.markerFloorCF(marker, actorRadius(a))
			a.prevPos, a.curPos = root.Position, root.Position
			a.hist, a.slide, a.knockUntil = {}, nil, 0
			a.session.knockUntil = 0
			pairs_[a.id] = nil
			for _, row in pairs_ do
				row[a.id] = nil
			end
			Ctx.event("RimRespawn", { actor = a.id })
		end)
	end
end

function Combat.init()
	Ctx.hooks.slamPulse = Combat.slamPulse
	local function hookRim(inst: Instance)
		if inst:IsA("BasePart") and inst:GetAttribute("RespawnsTestBots") == true then
			table.insert(rimParts, inst)
		end
	end
	for _, inst in workspace:GetDescendants() do
		hookRim(inst)
	end
	workspace.DescendantAdded:Connect(hookRim)
	Ctx.hooks.knockSession = Combat.knockSession
	for _, inst in workspace:GetDescendants() do
		if isDummyMarker(inst) then
			Combat.spawnDummy(inst)
		end
	end
	-- live: a marker added during Play spawns its dummy, a deleted marker removes it
	workspace.DescendantAdded:Connect(function(inst)
		if string.sub(inst.Name, 1, 11) == "DummySpawn_" or CollectionService:HasTag(inst, "DummySpawn") then
			task.defer(function()
				if inst.Parent and isDummyMarker(inst) then
					Combat.spawnDummy(inst)
				end
			end)
		end
	end)
	workspace.DescendantRemoving:Connect(function(inst)
		if dummyByMarker[inst] then
			Combat.removeDummy(inst)
		end
	end)
end

---------------------------------------------------------------- history, rearm, and server-side sweep
local function histAt(h, t: number): (Vector3?, Vector3?, boolean?)
	local n = #h
	if n == 0 or t < h[1].t then
		return nil, nil, nil
	end
	for i = n, 1, -1 do
		local x = h[i]
		if x.t <= t then
			local y = h[i + 1]
			if not y then
				return x.pos, x.vel, x.ok
			end
			local f = (t - x.t) / math.max(y.t - x.t, 1e-6)
			return x.pos:Lerp(y.pos, f), x.vel:Lerp(y.vel, f), x.ok and (f == 0 or y.ok)
		end
	end
	return nil, nil, nil
end

local function eligibleAttacker(att): boolean
	local s = att.session
	return att.kind == "fighter" and s ~= nil and s.alive and s.form == "Roll" and s.kit ~= nil
		and s.kit.byHandler["passive.empowered"] ~= nil
end

local function blocked(a: Vector3, b: Vector3, vic): boolean
	local delta = b - a
	local dist = delta.Magnitude
	if dist < 1e-3 then
		return false
	end
	local hit = workspace:Raycast(a, delta, rayParams)
	return hit ~= nil and hit.Distance < dist - actorRadius(vic) * 0.5
end

-- Replication lag of an actor's history: a client-owned ball's samples show where it was ~lag ago, while a
-- server-owned dummy / bot is current. Comparing the two at the same server time made a chasing attacker
-- look metres behind its target, which falsely re-armed the pair (double boop without leaving the ring).
-- Separation is therefore measured with the victim's history shifted by the lag difference.
local function lagOf(a): number
	if a.kind == "dummy" or (a.session and a.session.isBot) then
		return 0
	end
	return a.repLag or S.BoopDefaultLag
end

local function victimAligned(att, vic, t: number): (Vector3?, boolean?)
	local pos, _, ok = histAt(vic.hist, t - (lagOf(att) - lagOf(vic)))
	return pos, ok
end

-- Re-arm needs the pair apart by the ring radius continuously for RearmHoldTime (attacker time), measured
-- on lag-aligned accepted history.
local function updateRearm(att, vic, p, now: number)
	if p.separated then return end
	local radius = Logic.boopRearmRadius(actorRadius(att), actorRadius(vic), S)
	local function consider(sample)
		local other, accepted = victimAligned(att, vic, sample.t)
		if sample.ok and accepted and other and (sample.pos - other).Magnitude > radius then
			p.outSince = p.outSince or sample.t
			if sample.t - p.outSince >= S.RearmHoldTime then
				p.separated = true
				p.rearmedAt = sample.t
				return true
			end
		else
			p.outSince = nil
		end
		return false
	end
	-- A report can arrive after the fighters have already separated and returned.
	-- Check the intervening accepted samples once, then follow new samples normally.
	if p.checkPastSeparation then
		p.checkPastSeparation = nil
		p.outSince = nil
		for _, sample in att.hist do
			if sample.t > p.lastContactT and consider(sample) then
				return
			end
		end
		return
	end
	local a = att.hist[#att.hist]
	if a and a.t == now and now > p.lastContactT then
		consider(a)
	end
end

local function cooldownOk(p, t: number): boolean
	return t - p.lastContactT >= S.PerTargetBoopCooldown
end

-- Fireball counts as lit at contact if any accepted sample within BoopFireballGrace of it was lit: the
-- attacker's inputs (an S-check right after the hit) reach the server before its replicated position, so
-- the server can end Fireball a few frames before the contact shows up in history.
local function fireballNear(h, tc: number): boolean
	for i = #h, 1, -1 do
		local x = h[i]
		if x.t < tc - S.BoopFireballGrace then
			break
		end
		if x.ok and x.fireball and x.t <= tc + S.BoopFireballGrace then
			return true
		end
	end
	return false
end

-- Fireball or a DoubleBoopWindow chain (Logic.boopEligible), evaluated at the contact time. Marks
-- match.chained so the commit can count it against BoopChainMax.
local function boopAllowedAt(att, match): boolean
	if match.fireball or fireballNear(att.hist, match.t) then
		match.chained = false
		return true
	end
	local last = att.lastBoopT
	if last == nil or last >= match.t then
		return false
	end
	local ok = Logic.boopEligible(false, Logic.horizontal(match.attVel).Magnitude, match.t, last, att.chainUsed, S)
	match.chained = ok
	return ok
end

local function countChain(att, m)
	att.chainUsed = if m.chained then (att.chainUsed or 0) + 1 else 0
end

---------------------------------------------------------------- client hit reports
local MAX_HITID = 48

local function finishReport(r, ok: boolean, reason: string, impactId: string?)
	local s = r.s
	s.boopResults = s.boopResults or {}
	s.boopResults[r.hitId] = { ok = ok, reason = reason, impactId = impactId, t = os.clock() }
	Ctx.send(s, "BoopResult", { gen = s.gen, hitId = r.hitId, ok = ok, reason = reason, impactId = impactId })
	if not ok then
		Ctx.event("BoopRejected", { player = s.name, hitId = r.hitId, reason = reason, victim = r.vicId, wait_ms = (os.clock() - r.recv) * 1000, detail = r.detail })
	end
end

-- Returns "ok", match | "wait" | "reject", reason
local function evaluate(r)
	local Net = Ctx.Net
	local s = r.s
	local att = s.actorId and actors[s.actorId]
	local vic = actors[r.vicId]
	if not att or not s.alive or att.id ~= r.attId then
		return "reject", "attacker"
	end
	if not vic or vic == att or not vic.root or not vic.root.Parent or (vic.session and not vic.session.alive) then
		return "reject", "target"
	end
	if not eligibleAttacker(att) then
		return "reject", "kit"
	end
	local now = os.clock()
	if s.suspect ~= nil or now < (s.probationUntil or 0) then
		return "reject", "probation"
	end
	local p = pairState(att.id, vic.id)
	updateRearm(att, vic, p, now)
	local R = contactReach(att, vic)
	local ah, vh = att.hist, vic.hist
	-- the attacker saw the target up to ~one round trip late: allow the target's own travel over the last
	-- BoopValidationLatencyComp seconds (bounded), on top of the fixed validation slack
	local function tolAt(t: number): number
		local pNow = histAt(vh, t)
		local pThen = histAt(vh, t - S.BoopValidationLatencyComp) or (vh[1] and vh[1].pos)
		local travel = if pNow and pThen then (pNow - pThen).Magnitude else 0
		return S.BoopValidationTolerance + math.min(travel, S.BoopTargetTravelCap)
	end
	local tMin = math.max(now - S.BoopValidationWindow, p.lastContactT + 1e-3, p.rearmedAt or -math.huge)
	-- Every accepted-history segment whose swept relative path comes within reach (+ validation slack) is a
	-- candidate if it is recent (the attacker's replicated motion and its report travel the same path, so the
	-- contact must sit within BoopReportMaxAge of the report's arrival: an earlier lap past the same spot can
	-- never stand in for it) and agrees with the claim (contact point within ValClaimTolerance of the path,
	-- travel direction within 60 deg). The candidate nearest the claimed contact point wins; the contact time
	-- is taken there. The claim only selects among real contacts: it never creates one, and never aims or
	-- sizes the launch.
	local claimH = if Net.vec(r.attVel) then Logic.horizontal(r.attVel) else Vector3.zero
	local match, nearMiss, bestClaim = nil, false, math.huge
	tMin = math.max(tMin, r.recv - S.BoopReportMaxAge)
	-- one attacker segment x -> y (accepted samples or the lag-compensated projection) against the target's
	-- path b0 -> b1 over the same interval
	local function consider(x, y, b0: Vector3, b1: Vector3, fireball: boolean, projected: boolean)
		local tol = tolAt(math.min(y.t, now))
		local freshEntry = not p.lastHitId or (x.pos - b0).Magnitude > R
		local plausible = freshEntry and (b1 - b0).Magnitude <= math.max(vic.root.AssemblyLinearVelocity.Magnitude * (y.t - x.t) * 3, Units.toStuds(3))
		if not (plausible and Logic.sweepContact(x.pos, y.pos, b0, b1, R + tol)) then
			return
		end
		local seg = y.pos - x.pos
		local ss = seg:Dot(seg)
		local u = if ss > 1e-8 then math.clamp((r.attPos - x.pos):Dot(seg) / ss, 0, 1) else 0
		local onPath = x.pos + seg * u
		local tc = math.min(x.t + (y.t - x.t) * u, now)
		local tp = b0:Lerp(b1, u)
		local segH = Logic.horizontal(x.vel)
		local claimTol = S.ValClaimTolerance + segH.Magnitude * S.BoopClaimLead
		local agrees = claimH.Magnitude < 1 or segH.Magnitude < 1 or claimH.Unit:Dot(segH.Unit) > S.BoopDirectionDot
		if tc > tMin and (onPath - tp).Magnitude <= R + tol then
			local claimDist = (onPath - r.attPos).Magnitude
			if claimDist <= claimTol and agrees then
				if claimDist < bestClaim then
					bestClaim = claimDist
					match = { t = tc, attPos = onPath, tgtPos = tp, attVel = x.vel, fireball = fireball, projected = projected }
				end
			else
				nearMiss = true
				r.detail = string.format("claim %.2f/%.2f m agrees %s projected %s", Units.toMeters(claimDist), Units.toMeters(claimTol), tostring(agrees), tostring(projected))
			end
		end
	end
	for i = #ah - 1, 1, -1 do
		local x, y = ah[i], ah[i + 1]
		if y.t <= tMin then
			break
		end
		if x.ok and y.ok then
			local b0, _, ok0 = histAt(vh, x.t)
			local b1, _, ok1 = histAt(vh, y.t)
			if ok0 and ok1 and b0 and b1 then
				consider(x, y, b0, b1, x.fireball, false)
			end
		end
	end
	-- Lag compensation: the report usually arrives before the attacker's replicated position reaches the
	-- contact (~100 ms in Studio). Carry the newest accepted sample forward along its accepted velocity for
	-- at most BoopExtrapolateMax and match the claim on that path, so the confirm and the victim launch do
	-- not wait for replication. The claim still only selects a point on a path the server derived itself.
	local last = ah[#ah]
	if not match and last and last.ok and S.BoopExtrapolateMax > 0 then
		local tv = vh[#vh]
		local b0 = histAt(vh, last.t) or (tv and tv.pos)
		if tv and tv.ok and b0 then
			local gap = S.BoopExtrapolateMax
			local y = { t = last.t + gap, pos = last.pos + last.vel * gap }
			consider(last, y, b0, tv.pos + tv.vel * math.max(0, y.t - tv.t), last.fireball or s.empowered == true, true)
		end
	end
	if not match then
		if now - r.recv < S.BoopReportHold then
			return "wait" -- the replicated history may not have reached the contact yet
		end
		return "reject", if nearMiss then "claim" else "noContact"
	end
	-- geometry/state failures may just mean the newest contact has not replicated yet: keep waiting
	local hold = now - r.recv < S.BoopReportHold
	if not boopAllowedAt(att, match) then
		return if hold then "wait" else "reject", "fireball"
	end
	if (s.knockUntil or 0) > match.t + 0.05 and s.knockFrom and s.knockFrom <= match.t then
		return "reject", "knocked"
	end
	if blocked(match.attPos, match.tgtPos, vic) then
		return if hold then "wait" else "reject", "blocked"
	end
	if not p.separated then
		if not hold then
			-- diagnostics: closest / farthest lag-aligned distance since the last contact, and the lag used
			local lo, hi = math.huge, 0
			for _, sample in att.hist do
				if sample.t > p.lastContactT then
					local other = victimAligned(att, vic, sample.t)
					if other then
						local dd = (sample.pos - other).Magnitude
						lo, hi = math.min(lo, dd), math.max(hi, dd)
					end
				end
			end
			r.detail = string.format("aligned dist %.2f..%.2f m (ring %.2f) lag %.3f s lastContact %.2f s ago", Units.toMeters(lo), Units.toMeters(hi),
				Units.toMeters(Logic.boopRearmRadius(actorRadius(att), actorRadius(vic), S)), lagOf(att), now - p.lastContactT)
		end
		return if hold then "wait" else "reject", "overlap"
	end
	if not cooldownOk(p, match.t) then
		return "reject", "cooldown"
	end
	return "ok", match
end

function Combat.onReport(s, _seq: number, payload)
	local Net = Ctx.Net
	local hitId = payload.hitId
	if type(hitId) ~= "string" or #hitId == 0 or #hitId > MAX_HITID then
		return
	end
	s.boopResults = s.boopResults or {}
	local prev = s.boopResults[hitId]
	if prev then
		-- duplicate or late repeat: resend the original outcome, never commit again
		Ctx.send(s, "BoopResult", { gen = s.gen, hitId = hitId, ok = prev.ok, reason = prev.reason, impactId = prev.impactId, duplicate = true })
		Ctx.event("BoopDuplicate", { player = s.name, hitId = hitId })
		return
	end
	for _, r in reports do
		if r.s == s and r.hitId == hitId then
			Ctx.event("BoopDuplicate", { player = s.name, hitId = hitId, pending = true })
			return
		end
	end
	local target = payload.target
	local vic = typeof(target) == "Instance" and byModel[target] or nil
	local r = { s = s, hitId = hitId, attId = s.actorId, vicId = vic and vic.id, recv = os.clock(), attPos = payload.attPos, attVel = payload.attVel }
	-- learn this attacker's replication lag: how far ahead of its newest accepted sample the claimed
	-- contact lies, divided by its speed (smoothed, bounded)
	local attActor = s.actorId and actors[s.actorId]
	local last = attActor and attActor.hist[#attActor.hist]
	if last and last.ok and Net.vec(payload.attPos, Net.WORLD_LIMIT) then
		local vh = Logic.horizontal(last.vel)
		local sp = vh.Magnitude
		if sp > Units.toStuds(4) then
			local L = math.clamp(Logic.horizontal(payload.attPos - last.pos):Dot(vh / sp) / sp, 0, 0.35)
			attActor.repLag = if attActor.repLag then attActor.repLag + (L - attActor.repLag) * 0.3 else L
		end
	end
	if not vic or not Net.vec(payload.attPos, Net.WORLD_LIMIT) then
		finishReport(r, false, "bad")
		return
	end
	local verdict, m = evaluate(r)
	if verdict == "wait" then
		table.insert(reports, r)
	elseif verdict == "ok" then
		local impactId, dv = Combat.launch(actors[r.attId], vic, m.attVel, m.attPos, m.tgtPos, m.t, "report", hitId)
		if dv then countChain(actors[r.attId], m) end
		finishReport(r, dv ~= nil, if dv then "ok" else "cancelled", if dv then impactId else nil)
	else
		finishReport(r, false, m)
	end
end

local function processReports()
	for i = #reports, 1, -1 do
		local r = reports[i]
		local verdict, m = evaluate(r)
		if verdict ~= "wait" then
			table.remove(reports, i)
			if verdict == "ok" then
				local impactId, dv = Combat.launch(actors[r.attId], actors[r.vicId], m.attVel, m.attPos, m.tgtPos, m.t, "report", r.hitId)
				if dv then countChain(actors[r.attId], m) end
				finishReport(r, dv ~= nil, if dv then "ok" else "cancelled", if dv then impactId else nil)
			else
				finishReport(r, false, m)
			end
		end
	end
end

-- Replicated "powered" state = what this server would accept as a boop from the attacker right now, using
-- the same rules as evaluate/boopAllowedAt on the newest accepted sample: Fireball lit within
-- BoopFireballGrace (fireballNear), or a DoubleBoopWindow chain (Logic.boopEligible) at the sample's
-- speed, not knocked, eligible kit/form. Every client draws the sustained Fireball aura/trail/loop for
-- other players from this attribute, so a ball that can still score a Fireball boop always looks powered.
local function boopPoweredNow(a, now: number): boolean
	local s = a.session
	if not s or not eligibleAttacker(a) or now < (s.knockUntil or 0) then
		return false
	end
	local last = a.hist[#a.hist]
	if not last or not last.ok then
		return false
	end
	if fireballNear(a.hist, last.t) then
		return true
	end
	return (Logic.boopEligible(false, Logic.horizontal(last.vel).Magnitude, last.t, a.lastBoopT, a.chainUsed, S))
end

local function publishPowered(now: number)
	for _, a in actors do
		if a.session and a.model and a.model.Parent then
			local pw = boopPoweredNow(a, now)
			if pw ~= (a.powered == true) then
				a.powered = pw
				a.model:SetAttribute("BoopPowered", pw)
				Ctx.event("BoopPowered", { player = a.session.name, on = pw, fireball = a.session.empowered == true })
			end
		end
	end
end

---------------------------------------------------------------- per-step
function Combat.step(dt: number)
	local now = os.clock()
	for _, a in actors do
		if a.root and a.root.Parent then
			local p = a.root.Position
			a.prevPos = a.curPos or p
			a.curPos = p
			a.vel = a.root.AssemblyLinearVelocity
			local s = a.session
			local ok = s == nil or (not s.suspect and not s.holdPos and now >= (s.probationUntil or 0))
			table.insert(a.hist, { t = now, pos = p, vel = a.vel, ok = ok, fireball = ok and s ~= nil and s.empowered == true })
			while #a.hist > 2 and now - a.hist[1].t > HIST_SECONDS do
				table.remove(a.hist, 1)
			end
		end
	end
	for _, d in dummies do
		dummyStep(d, dt)
	end
	if #rimParts > 0 then
		for _, a in actors do
			if (a.kind == "dummy" or (a.session and a.session.isBot)) and a.root and a.root.Parent
				and touchingRim(a.root.Position, actorRadius(a)) then
				rimTouched(a)
			end
		end
	end
	-- booped wall response for server-owned victims (bots, dummies); players run the same Logic.knockWall
	-- on their own client
	for _, a in actors do
		local sl = a.slide
		if sl and a.root and a.root.Parent then
			if now >= sl.untilT then
				a.slide = nil
			else
				local v = a.root.AssemblyLinearVelocity
				local nv, info = Logic.knockWall(sl.state, v, a.root.Position, actorRadius(a), dt, rayParams, now, S)
				if (nv - v).Magnitude > 1e-3 then
					a.root.AssemblyLinearVelocity = nv
				end
				if info then
					Ctx.event("BoopedWall", { victim = a.id, kind = info.kind, inward_ms = info.inward and Units.toMeters(info.inward), tanIn_ms = info.tangentIn and Units.toMeters(info.tangentIn), tanOut_ms = info.tangentOut and Units.toMeters(info.tangentOut), escapes = sl.state.escapes })
				end
			end
		end
	end
	for attId, row in pairs_ do
		local att = actors[attId]
		if att then
			for vicId, pair in row do
				local vic = actors[vicId]
				if vic then updateRearm(att, vic, pair, now) end
			end
		end
	end
	processReports()
	publishPowered(now)
	-- server-owned attackers (test bots): same sweep, same pair rules, on server positions
	for _, att in actors do
		local s = att.session
		if s and s.isBot and s.alive and att.prevPos and eligibleAttacker(att) and s.empowered and now >= (s.knockUntil or 0) then
			for _, vic in actors do
				if vic ~= att and vic.prevPos and (vic.kind == "dummy" or (vic.session and vic.session.alive)) then
					local R = contactReach(att, vic)
					local jump = (vic.curPos - vic.prevPos).Magnitude > math.max(vic.vel.Magnitude * dt * 3, Units.toStuds(3))
					local f = if jump then nil else Logic.sweepContact(att.prevPos, att.curPos, vic.prevPos, vic.curPos, R)
					if f then
						local p = pairState(att.id, vic.id)
						local tc = now - dt * (1 - f)
						local ap, vp = att.prevPos:Lerp(att.curPos, f), vic.prevPos:Lerp(vic.curPos, f)
						local freshEntry = not p.lastHitId or (att.prevPos - vic.prevPos).Magnitude > R
						if freshEntry and p.separated and tc > (p.rearmedAt or -math.huge) and cooldownOk(p, tc) and not blocked(ap, vp, vic) then
							local pre = if #att.hist >= 2 then att.hist[#att.hist - 1].vel else att.vel
							Combat.launch(att, vic, pre, ap, vp, tc, "server", nil)
						end
					end
				end
			end
		end
	end
end

function Combat.recordCount(): number
	local n = 0
	for _ in records do
		n += 1
	end
	return n
end

return Combat
