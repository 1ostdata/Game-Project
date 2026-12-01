-- Sessions: player lifecycle, spawn generations and locations (hub, sandbox, match), command intake
-- (validation + rate limits), ring-out routing, respawn, disconnect cleanup, and the server step order.
-- Studio-only test participants ("bots") use the same session shape with no Player and server-owned
-- physics, so match logic can be exercised without a second client.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Ctx = require(script.Parent.Context)
local Factory = require(script.Parent.FighterFactory)
local Authority = require(script.Parent.Authority)
local AbilityService = require(script.Parent.AbilityService)
local Combat = require(script.Parent.Combat)
local Effects = require(script.Parent.Effects)
local RuleService = require(script.Parent.RuleService)
local S, Logic, Net, Units = Ctx.S, Ctx.Logic, Ctx.Net, Ctx.Units

local Sessions = {}
local sessions = Ctx.sessions
local rayParams = Ctx.CG.worldRayParams()
local MatchService = nil
local botCount = 0

function Sessions.bindMatch(m)
	MatchService = m
end

local function debugAllowed(): boolean
	return RunService:IsStudio() and Ctx.workspaceRoot:GetAttribute("DebugEnabled") == true
end

local function newSession(player: Player?, bot)
	return {
		player = player,
		isBot = bot ~= nil,
		name = if player then player.Name else bot.name,
		userId = if player then player.UserId else bot.userId,
		fighterKey = if player then tostring(player.UserId) else "Bot" .. tostring(-bot.userId),
		gen = 0,
		lastSeq = 0,
		alive = false,
		ready = bot ~= nil,
		location = "hub",
		heroId = Ctx.DEFAULT_HERO,
		form = "Walk",
		model = nil,
		root = nil,
		actorId = nil,
		grapple = nil,
		slam = nil,
		empowered = false,
		history = {},
		allowances = {},
		corrections = 0,
		dropped = 0,
		bucket = { tokens = S.CmdBurst, t = os.clock() },
		lastMoveT = 0,
		lastMove = Vector3.zero,
		holdPos = nil,
		effects = {},
		cooldowns = {},
		scales = Ctx.Params.DefaultScales,
		P = Ctx.Params.build(nil, nil),
	}
end

function Sessions.isPresent(s): boolean
	for _, x in sessions do
		if x == s then
			return true
		end
	end
	return false
end

local function spawnCFrame(s, spec): CFrame
	if spec.cframe then
		return spec.cframe
	end
	-- spawn markers sit on the floor; the collider centre is placed one radius of the spawn form above it
	local marker = spec.marker or (Ctx.locations[s.location] or Ctx.locations.hub).marker
	return Ctx.markerFloorCF(marker, Logic.formRadius(s.form, S))
end

-- Effective movement params: hero overrides + rule scales (movementParams / cooldown hooks), clamped.
function Sessions.refreshParams(s)
	local scales = RuleService.value("movementParams", { subject = s }, { gravityScale = 1, jumpScale = 1, cooldownScale = 1 })
	scales.gravityScale = RuleService.clampScale("gravityScale", scales.gravityScale, s)
	scales.jumpScale = RuleService.clampScale("jumpScale", scales.jumpScale, s)
	-- cooldown scale is sent for client prediction only; the server computes each cooldown via the hook
	scales.cooldownScale = RuleService.clampScale("cooldownScale", RuleService.value("cooldown", { subject = s }, 1), s)
	s.scales = table.freeze(scales)
	s.P = Ctx.Params.build(s.hero and s.hero.stats.movementOverrides, scales)
	if s.root then
		local vf = s.root:FindFirstChild("GravityComp")
		if vf then
			vf.Force = Factory.gravityForce(S.FighterMass, s.P.FighterGravity)
		end
	end
	Ctx.send(s, "Params", { gen = s.gen, heroId = s.heroId, scales = s.scales })
	Ctx.event("Params", { player = s.name, gravityScale = scales.gravityScale, jumpScale = scales.jumpScale, cooldownScale = scales.cooldownScale, gravity_ms2 = Units.toMeters(s.P.FighterGravity) })
end

function Sessions.sendFull(s)
	if not s.alive or s.isBot then
		return
	end
	Ctx.send(s, "Full", {
		gen = s.gen,
		form = s.form,
		modelName = s.model.Name,
		spawnCF = s.root.CFrame,
		location = s.location,
		heroId = s.heroId,
		scales = s.scales,
		cooldowns = AbilityService.cooldownSnapshot(s),
		serverTime = Ctx.now(),
	})
end

-- Spawn (or relocate) a fighter. Every spawn increments the generation, which invalidates all
-- commands from the previous spawn.
function Sessions.spawnAt(s, spec)
	spec = spec or {}
	if s.player and not s.player.Parent then
		return
	end
	if s.alive then
		Sessions.despawn(s, "relocate")
	end
	s.location = spec.location or s.location or "hub"
	local heroId = spec.heroId or (if s.location == "match" then s.heroId else Ctx.DEFAULT_HERO)
	local hero = Ctx.Registries.Heroes:get(heroId) or Ctx.Registries.Heroes:get(Ctx.DEFAULT_HERO)
	s.heroId = hero.id
	s.gen += 1
	s.lastSeq = 0
	s.form = Ctx.Registries.defaultForm(hero) -- Bellwether: "Roll" on the Pier, in Practice, and in Ringfall
	s.holdPos = nil
	s.allowances = {}
	s.effects = {}
	s.inHazard = nil
	s.prevHazardPos = nil
	s.lastCorrectionT, s.probationUntil = nil, nil
	s.lastMove, s.lastMoveT = Vector3.zero, 0
	s.knockUntil, s.knockFrom = 0, nil
	s.boopResults = {}
	s.nextWallBounce = 0
	AbilityService.setupFighter(s, hero)
	for _, ruleId in hero.ruleHooks or {} do
		RuleService.add(ruleId, "fighter", s)
	end
	local cf = spawnCFrame(s, spec)
	local model, root = Factory.build({
		name = "Fighter_" .. s.fighterKey,
		kind = "Fighter",
		ownerUserId = s.userId,
		gen = s.gen,
		form = s.form,
		cframe = cf,
		hero = hero,
	})
	model:SetAttribute("Location", s.location)
	model:SetAttribute("DisplayName", s.name)
	model.Parent = Ctx.fighters
	if s.player then
		root:SetNetworkOwner(s.player)
		s.player.ReplicationFocus = root
	else
		root:SetNetworkOwner(nil)
	end
	s.model, s.root = model, root
	s.actorId = "F" .. s.fighterKey .. "_" .. s.gen
	Combat.register({ id = s.actorId, kind = "fighter", model = model, root = root, session = s })
	s.alive = true
	Sessions.refreshParams(s)
	Authority.reset(s, cf, Vector3.zero)
	RuleService.notify("onSpawn", { subject = s })
	Ctx.event("Spawn", { player = s.name, gen = s.gen, location = s.location, hero = s.heroId })
	if s.ready then
		Sessions.sendFull(s)
	end
end

-- Invalidate everything tied to the current spawn: constraints, locks, hit records, effects, modifiers.
function Sessions.despawn(s, reason: string)
	if not s.alive then
		return
	end
	AbilityService.despawn(s, reason)
	s.alive = false
	s.holdPos = nil
	RuleService.removeOwner(s, "despawn")
	if s.actorId then
		Combat.unregister(s.actorId)
	end
	if s.model then
		s.model:Destroy()
	end
	s.model, s.root = nil, nil
	s.effects = {}
	if s.player then
		pcall(function()
			if s.player.Parent then
				s.player.ReplicationFocus = nil
			end
		end)
	end
	Ctx.event("Despawn", { player = s.name, reason = reason, gen = s.gen })
end

function Sessions.respawnLater(s, reason: string)
	Sessions.despawn(s, reason)
	local gen = s.gen
	task.delay(S.RespawnDelay, function()
		if Sessions.isPresent(s) and not s.alive and s.gen == gen then
			Sessions.spawnAt(s, { location = s.location })
		end
	end)
end

local function allow(s, action: string): boolean
	local now = os.clock()
	local b = s.bucket
	b.tokens = math.min(S.CmdBurst, b.tokens + (now - b.t) * S.CmdRate)
	b.t = now
	if action == "Move" then
		if now - s.lastMoveT < 1 / (S.MoveSendRate * 1.5) then
			return false
		end
		s.lastMoveT = now
	end
	if b.tokens < 1 then
		return false
	end
	b.tokens -= 1
	return true
end

local function onCommand(player: Player, gen: any, seq: any, action: any, payload: any)
	local s = sessions[player]
	if not s then
		return
	end
	if action == "Ready" then
		s.ready = true
		Sessions.sendFull(s)
		return
	end
	if type(action) ~= "string" or not Net.Actions[action] then
		return
	end
	if not allow(s, action) then
		s.dropped += 1
		return
	end
	if not s.alive or gen ~= s.gen then
		Ctx.event("StaleCommand", { player = s.name, action = action, gen = gen, current = s.gen, alive = s.alive })
		return
	end
	if type(seq) ~= "number" or seq % 1 ~= 0 or seq <= s.lastSeq or seq > s.lastSeq + 10000 then
		Ctx.event("BadSeq", { player = s.name, action = action, seq = seq, last = s.lastSeq })
		return
	end
	s.lastSeq = seq
	if type(payload) ~= "table" then
		payload = {}
	end

	if action == "Move" then
		local w = payload.wish
		if Net.vec(w, 1.01) then
			s.lastMove = w
		end
	elseif action == "Jump" then
		if Net.vec(payload.pos, Net.WORLD_LIMIT) and Authority.claimOk(s, payload.pos) then
			local t = os.clock()
			local normal = payload.wallNormal
			local bounced = false
			-- wall bounce (grounded or airborne): the claimed wall must exist within reach along -normal
			if Net.vec(normal, 1.01) and normal.Magnitude > 0.99 then
				local wall = Logic.wallProbe(payload.pos, Logic.formRadius(s.form, s.P), -normal, rayParams, s.P.WallBounceMaxDist)
				if s.form == "Roll" and not s.slam and not Effects.get(s, "freeze") and not Effects.get(s, "stun")
					and t >= (s.nextWallBounce or 0) - 0.05 and wall and wall.normal:Dot(normal) > 0.9 then
					bounced = true
					s.nextWallBounce = t + s.P.WallBounceCooldown
					local away = payload.away
					local boosted = Net.vec(away, 1.01) and Logic.horizontal(away):Dot(wall.normal) >= s.P.WallBounceAwayDot
					local up = math.clamp(if type(payload.up) == "number" then payload.up else 0, if boosted then s.P.WallBounceAwayUp else s.P.WallBounceUpwardVelocity, s.P.WallJumpUpMax)
					Authority.grant(s, up, t - 0.3, t + 0.5, "wallBounce", "vertical")
					Ctx.event("WallBounce", { player = s.name, kind = payload.bounceKind, normal = wall.normal })
				else
					Ctx.event("WallBounceRejected", { player = s.name, wall = wall ~= nil, cooldown = t < (s.nextWallBounce or 0) - 0.05 })
				end
			end
			if not bounced then
				local gp = Logic.groundProbe(payload.pos, Logic.formRadius(s.form, s.P), rayParams, Units.toStuds(1.0))
				if gp then
					local up = s.P.JumpSpeed
					local g = s.grapple
					if g and g.floor < s.P.MinGrappleLength and (g.anchor - payload.pos).Magnitude <= s.P.MinGrappleLength and s.lastGood then
						up = Logic.pivotJump(s.lastGood.vel, g.anchor - payload.pos, s.P).Y
					elseif payload.kind == "superBounce" and type(payload.up) == "number" then
						up = math.clamp(payload.up, up, s.P.SuperBounceMaxUp) -- energy-bounded on the client; vertical allowance only
					elseif payload.kind == "toronto" and type(payload.up) == "number" and g then
						-- Toronto Kick: only with an attached rope to an anchor high enough above the claimed position
						local off = g.anchor - payload.pos
						local elev = if off.Magnitude > 1e-3 then math.deg(math.asin(math.clamp(off.Y / off.Magnitude, -1, 1))) else 0
						if elev >= s.P.TorontoKickMinElevationDeg - 2 then
							up = math.clamp(payload.up, up, s.P.TorontoKickMaxUp)
						end
					end
					Authority.grant(s, up, t - 0.3, t + 0.5, "jump", "vertical")
				else
					Ctx.event("JumpNoGround", { player = s.name })
				end
			end
		end
	elseif action == "BoopReport" then
		Combat.onReport(s, seq, payload)
	elseif action == "FireballCancel" then
		-- downgrade only: the owner reports a hard reversal; the server drops Fireball and latches it off
		if s.empowered then
			Logic.fireballCancel(s, "reversal")
			Ctx.event("FireballCancel", { player = s.name, reason = "reversal" })
		end
	elseif action == "DebugHero" then
		local hero = type(payload.heroId) == "string" and Ctx.Registries.Heroes:get(payload.heroId)
		if debugAllowed() and s.location ~= "match" and hero and (hero.sandboxOnly or hero.id == Ctx.DEFAULT_HERO) then
			Sessions.spawnAt(s, { location = "sandbox", heroId = hero.id })
		end
	elseif action == "DebugHold" then
		if debugAllowed() and Net.vec(payload.pos, Net.WORLD_LIMIT) then
			s.holdPos = payload.pos
			Ctx.event("DebugHold", { player = s.name, pos = payload.pos })
		end
	elseif action == "DebugRelease" then
		if debugAllowed() and s.holdPos then
			s.holdPos = nil
			local t = os.clock()
			Authority.grant(s, Units.toStuds(40), t - 0.1, t + 0.25, "debug")
			s.probationUntil = t + 0.3 -- a debug teleport release can never authorize combat
			Authority.reset(s, s.root.CFrame, s.root.AssemblyLinearVelocity)
		end
	elseif action == "MoveDummySpawn" then
		-- sandbox practice bind (G): move the movable test dummy's spawn point to where the player aimed
		if s.location == "sandbox" and s.alive and Net.vec(payload.pos, Net.WORLD_LIMIT) then
			local now = os.clock()
			if now - (s.lastDummyMoveT or 0) >= 0.25 then
				s.lastDummyMoveT = now
				local ok = Combat.moveDummySpawn(s, payload.pos)
				Ctx.send(s, "DummyPlaced", { gen = s.gen, ok = ok })
			end
		end
	elseif action == "DebugRespawn" then
		if debugAllowed() and s.location ~= "match" then
			Sessions.respawnLater(s, "debug")
		end
	else
		AbilityService.onAction(s, action, seq, payload)
	end
end

local function onPlayerAdded(player: Player)
	if sessions[player] then
		return
	end
	local s = newSession(player, nil)
	sessions[player] = s
	-- players start on the round practice platform (Sandbox) so booping works straight away
	Sessions.spawnAt(s, { location = "sandbox" })
end

local function removeSession(key, reason: string)
	local s = sessions[key]
	if not s then
		return
	end
	if MatchService then
		MatchService.onSessionRemoved(s, reason)
	end
	Sessions.despawn(s, reason)
	sessions[key] = nil
end

---------------------------------------------------------------- Studio test participants
function Sessions.addBot(name: string?)
	botCount += 1
	local botName = name or ("TestBot" .. botCount)
	local key = "bot:" .. botName
	assert(sessions[key] == nil, "bot exists: " .. botName)
	local s = newSession(nil, { name = botName, userId = -botCount })
	sessions[key] = s
	Sessions.spawnAt(s, { location = "hub" })
	return s
end

function Sessions.getBot(name: string)
	return sessions["bot:" .. name]
end

function Sessions.removeBot(name: string, reason: string?)
	removeSession("bot:" .. name, reason or "disconnect")
end

function Sessions.findByName(name: string)
	for _, s in sessions do
		if s.name == name then
			return s
		end
	end
	return nil
end

-- Server-owned test participant physics: glide friction, freeze hold, optional scripted drive.
function Sessions.botStep(s, dt: number)
	local root = s.root
	local v = root.AssemblyLinearVelocity
	s.lastGood = { t = os.clock(), pos = root.Position, cf = root.CFrame, vel = v }
	local frozen = Effects.get(s, "freeze")
	if frozen then
		root.AssemblyLinearVelocity = Vector3.zero
		if frozen.data.pos then
			root.CFrame = CFrame.new(frozen.data.pos) * root.CFrame.Rotation
		end
		return
	end
	local gp = Logic.groundProbe(root.Position, Logic.formRadius(s.form, s.P), rayParams, S.GroundProbeExtra)
	local grounded = gp ~= nil and gp.gap <= S.GroundProbeExtra
	local knocked = os.clock() < (s.knockUntil or 0) -- launch in flight: no drive, no glide friction
	if knocked then
		return
	end
	if s.botDrive and os.clock() < s.botDrive.untilT then
		local wish = s.botDrive.wish
		local nv = if s.form == "Walk" then Logic.stepWalk(v, wish, grounded, dt, s.P) else Logic.stepRoll(v, wish, grounded, if gp then gp.normal else Vector3.yAxis, dt, s.P)
		root.AssemblyLinearVelocity = nv
	elseif grounded then
		local vh = Logic.horizontal(v)
		local mag = vh.Magnitude
		if mag > 1e-3 then
			local k = math.max(0, mag - s.P.RollFriction * 2 * dt) / mag
			root.AssemblyLinearVelocity = Vector3.new(vh.X * k, v.Y, vh.Z * k)
		end
	end
end

function Sessions.start()
	Ctx.Remotes.InputCommand.OnServerEvent:Connect(onCommand)
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(function(player)
		removeSession(player, "disconnect")
	end)
	for _, p in Players:GetPlayers() do
		onPlayerAdded(p)
	end
	RunService.Heartbeat:Connect(function(dt)
		local now = os.clock()
		for _, s in sessions do
			if s.alive and s.root then
				Effects.step(s)
				if s.root.Position.Y < Ctx.killY then
					if s.location == "match" and MatchService and MatchService.isParticipant(s) then
						if not MatchService.reportOut(s, "ringout") then
							Sessions.despawn(s, "ringoutAfterRound")
						end
					else
						Sessions.respawnLater(s, "ringout")
					end
				else
					if s.isBot then
						Sessions.botStep(s, dt)
					else
						Authority.step(s, now)
					end
					if s.alive and s.root then
						AbilityService.step(s, now)
					end
				end
			end
		end
		Combat.step(dt)
		if MatchService then
			MatchService.step(dt)
		end
	end)
end

Sessions.all = sessions
return Sessions
