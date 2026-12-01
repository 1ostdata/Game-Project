-- MatchService: hub queues, the round state machine, elimination scoring, results, arena reset,
-- and return to the hub. Server-owned and driven entirely by the mode registry and RuleService.
--
-- Resolution rules (Ringfall defaults; other modes supply their own rules table):
--   * Eliminations reported during one server tick are resolved together at the end of that tick.
--     If that batch removes every remaining fighter, the round is a draw (no point awarded).
--   * Each elimination is scored once per (round, player); repeated ring-out frames are ignored.
--   * Disconnecting or leaving mid-round counts as an elimination for that round and removes the
--     player from later rounds. If fewer than minPlayers remain after a round, the match ends and
--     the remaining fighter wins by forfeit.
--   * Players who queue while a match is running wait for the next match (late join = next match).
--   * A lobby countdown cancels if the queue drops below minPlayers.
local RunService = game:GetService("RunService")

local Ctx = require(script.Parent.Context)
local RuleService = require(script.Parent.RuleService)
local Effects = require(script.Parent.Effects)
local Logic, S, Units = Ctx.Logic, Ctx.S, Ctx.Units

local MatchService = {}
local Sessions = nil
local queues = {}
local queueOrder = {}
local match = nil
local matchCounter = 0

local function sendTo(s, kind: string, data)
	if s.player and s.player.Parent then
		Ctx.Remotes.MatchUpdate:FireClient(s.player, kind, data)
	end
end

function MatchService.init(sessionsModule)
	Sessions = sessionsModule
	for _, mode in Ctx.Registries.Modes:list() do
		for _, entry in mode.hubEntries or {} do
			if not entry.studioOnly or RunService:IsStudio() then
				local preset = if entry.preset then (mode.presets or {})[entry.preset] else nil
				assert(entry.preset == nil or preset, "unknown preset " .. tostring(entry.preset))
				local q = { key = entry.id, entry = entry, mode = mode, preset = preset, list = {}, countdownEndsAt = nil, kiosk = nil }
				queues[entry.id] = q
				table.insert(queueOrder, q)
			end
		end
	end
end

function MatchService.queues()
	return queueOrder
end

function MatchService.current()
	return match
end

local function queueOf(s)
	for _, q in queueOrder do
		for i, x in q.list do
			if x == s then
				return q, i
			end
		end
	end
	return nil, nil
end
MatchService.queueOf = queueOf

local function participant(s)
	return match and match.participants[s]
end

function MatchService.isParticipant(s): boolean
	local p = participant(s)
	return p ~= nil and not p.left
end

---------------------------------------------------------------- queues
function MatchService.pushQueues()
	for _, q in queueOrder do
		local status
		if match and match.queueKey == q.key then
			status = "inProgress"
		elseif match then
			status = "arenaBusy"
		elseif q.countdownEndsAt then
			status = "starting"
		else
			status = "waiting"
		end
		if q.kiosk then
			q.kiosk:SetAttribute("Queued", #q.list)
			q.kiosk:SetAttribute("Status", status)
		end
		for i, s in q.list do
			sendTo(s, "queue", {
				entryId = q.key,
				label = q.entry.label,
				position = i,
				count = #q.list,
				minPlayers = q.mode.rules.minPlayers,
				status = status,
				endsAt = q.countdownEndsAt,
			})
		end
	end
end

function MatchService.joinQueue(s, key: string): boolean
	local q = queues[key]
	if not q or MatchService.isParticipant(s) then
		return false
	end
	local cur = queueOf(s)
	if cur == q then
		return true
	end
	if cur then
		MatchService.leaveQueue(s, "switch")
	end
	table.insert(q.list, s)
	Ctx.event("QueueJoin", { player = s.name, entry = key, count = #q.list, matchRunning = match ~= nil })
	MatchService.pushQueues()
	return true
end

function MatchService.leaveQueue(s, reason: string): boolean
	local q, i = queueOf(s)
	if not q then
		return false
	end
	table.remove(q.list, i)
	sendTo(s, "queueLeft", { entryId = q.key, reason = reason })
	Ctx.event("QueueLeave", { player = s.name, entry = q.key, reason = reason, count = #q.list })
	MatchService.pushQueues()
	return true
end

function MatchService.toggleQueue(s, key: string): boolean
	local q = queueOf(s)
	if q and q.key == key then
		return MatchService.leaveQueue(s, "toggle")
	end
	return MatchService.joinQueue(s, key)
end

---------------------------------------------------------------- state broadcast
local function snapshot(m, forS)
	local scores = {}
	for _, s in m.order do
		local p = m.participants[s]
		table.insert(scores, { name = p.name, wins = p.wins, kos = p.kos, alive = p.alive, left = p.left })
	end
	local mods = {}
	for _, e in RuleService.list() do
		if e.scope == "match" or e.scope == "round" then
			table.insert(mods, e.displayName)
		end
	end
	local p = forS and m.participants[forS]
	return {
		matchId = m.id,
		mode = m.mode.displayName,
		label = m.entry.label,
		phase = m.phase,
		round = m.round,
		maxRounds = m.rules.maxRounds,
		roundsToWin = m.rules.roundsToWin,
		endsAt = m.phaseEndsAt,
		scores = scores,
		feed = m.feed,
		you = p and { alive = p.alive, cause = p.eliminatedCause, wins = p.wins },
		result = m.lastResult,
		matchResult = m.matchResult,
		modifiers = mods,
		spectateCF = m.arena.spectateCF,
	}
end
MatchService.snapshot = snapshot

local function broadcast(m)
	for _, s in m.order do
		if not m.participants[s].left then
			sendTo(s, "match", snapshot(m, s))
		end
	end
end

local function aliveList(m)
	local out = {}
	for _, s in m.order do
		local p = m.participants[s]
		if p.alive then
			table.insert(out, p)
		end
	end
	return out
end

local function activeCount(m): number
	local n = 0
	for _, s in m.order do
		if not m.participants[s].left then
			n += 1
		end
	end
	return n
end

---------------------------------------------------------------- rounds
function MatchService.startRound()
	local m = match
	m.round += 1
	m.roundId += 1
	m.lastResult = nil
	m.feed = {}
	local ids = {}
	for _, id in (m.mode.roundModifiers or {})[m.round] or {} do
		table.insert(ids, id)
	end
	if m.preset and m.preset.roundModifiers then
		for _, id in m.preset.roundModifiers[m.round] or {} do
			table.insert(ids, id)
		end
	end
	for _, id in ids do
		RuleService.add(id, "round")
	end
	local remaining = table.clone(m.arena.spawns)
	local first = 1 + (m.round - 1) % #remaining
	local assigned = { table.remove(remaining, first) }
	-- Give each subsequent fighter the spawn farthest from their nearest opponent.
	while #assigned < activeCount(m) do
		local best, farthest = 1, -1
		for j, spot in remaining do
			local nearest = math.huge
			for _, used in assigned do
				nearest = math.min(nearest, (spot.Position - used.Position).Magnitude)
			end
			if nearest > farthest then best, farthest = j, nearest end
		end
		table.insert(assigned, table.remove(remaining, best))
	end
	local i = 0
	for _, s in m.order do
		local p = m.participants[s]
		if not p.left then
			i += 1
			local marker = assigned[i]
			p.roundSpawn = marker
			p.lastPush = nil
			p.alive = true
			p.eliminatedCause = nil
			Sessions.spawnAt(s, { location = "match", heroId = m.mode.defaultHero, marker = marker })
			Effects.apply(s, "freeze", m.rules.freezeSeconds, { pos = s.root.Position })
		end
	end
	RuleService.notify("onRoundStart", { match = m, round = m.round })
	m.phase = "countdown"
	m.phaseEndsAt = Ctx.now() + m.rules.freezeSeconds
	Ctx.event("RoundStart", { match = m.id, round = m.round, fighters = i, roundModifiers = table.concat(ids, ",") })
	broadcast(m)
end

local function start(q)
	local rules = q.mode.rules
	local arena = Ctx.arenas[q.mode.arena]
	assert(arena, "missing arena " .. tostring(q.mode.arena))
	local list = {}
	local capacity = math.min(rules.maxPlayers, #arena.spawns)
	assert(capacity >= rules.minPlayers, "Arena needs more spawn markers")
	while #q.list > 0 and #list < capacity do
		table.insert(list, table.remove(q.list, 1))
	end
	matchCounter += 1
	match = {
		id = matchCounter,
		mode = q.mode,
		entry = q.entry,
		preset = q.preset,
		rules = rules,
		queueKey = q.key,
		arena = arena,
		participants = {},
		order = {},
		round = 0,
		roundId = 0,
		phase = "starting",
		phaseEndsAt = nil,
		pending = {},
		pendingSet = {},
		scored = {},
		eliminations = {},
		feed = {},
		results = {},
	}
	Ctx.match = match
	for _, s in list do
		match.participants[s] = { session = s, name = s.name, userId = s.userId, wins = 0, kos = 0, alive = false, eliminatedCause = nil, left = false }
		table.insert(match.order, s)
	end
	for _, id in q.mode.modifiers or {} do
		RuleService.add(id, "match")
	end
	if q.preset then
		for _, id in q.preset.modifiers or {} do
			RuleService.add(id, "match")
		end
	end
	Ctx.event("MatchStart", { id = match.id, entry = q.key, players = #list })
	MatchService.startRound()
	MatchService.pushQueues()
end

-- Report a fighter out (ringout, hazard, disconnect, left). Returns true if tracked or handled.
function MatchService.reportOut(s, cause: string): boolean
	local m = match
	local p = m and m.participants[s]
	if not p or not p.alive then
		return false
	end
	if m.phase ~= "countdown" and m.phase ~= "fight" then
		return false
	end
	local key = m.roundId .. ":" .. s.fighterKey
	if m.scored[key] or m.pendingSet[key] then
		return true
	end
	if cause == "ringout" and m.rules.elimination and m.rules.elimination.ringOut == false then
		Sessions.spawnAt(s, { location = "match", heroId = s.heroId, marker = p.roundSpawn })
		return true
	end
	if cause ~= "disconnect" and cause ~= "left" then
		-- elimination hook runs before the elimination is committed and may cancel it
		local ok, reason = RuleService.gate("elimination", { match = m, subject = s, cause = cause })
		if not ok then
			Ctx.event("EliminationCancelled", { player = p.name, cause = cause, reason = reason })
			if cause == "ringout" and s.alive then
				Sessions.spawnAt(s, { location = "match", heroId = s.heroId, marker = p.roundSpawn })
			end
			return true
		end
	end
	m.pendingSet[key] = true
	table.insert(m.pending, { s = s, p = p, cause = cause, key = key })
	return true
end

function MatchService.endRound(result)
	local m = match
	result.round = m.round
	m.lastResult = result
	table.insert(m.results, result)
	m.phase = "roundEnd"
	m.phaseEndsAt = Ctx.now() + m.rules.roundEndSeconds
	RuleService.notify("onRoundEnd", { match = m, round = m.round, result = result })
	RuleService.removeScope("round", "roundEnd")
	for _, s in m.order do
		if s.alive and s.location == "match" and s.root then
			-- hold the survivor in place so nothing after the result changes it; params drop round modifiers
			Effects.apply(s, "freeze", m.rules.roundEndSeconds + 1, { pos = s.root.Position })
			Sessions.refreshParams(s)
		end
	end
	Ctx.event("RoundEnd", { match = m.id, round = m.round, kind = result.kind, winner = result.winnerName, reason = result.reason })
	broadcast(m)
end

local function resolvePending(m)
	if #m.pending == 0 then
		return
	end
	local aliveBefore = #aliveList(m)
	local batch = m.pending
	m.pending, m.pendingSet = {}, {}
	for _, e in batch do
		e.p.alive = false
		e.p.eliminatedCause = e.cause
		m.scored[e.key] = true
		local rules = m.rules
		local push = e.p.lastPush
		local attacker = nil
		if (e.cause == "ringout" or e.cause == "hazard") and push and push.round == m.round and push.gen == e.s.gen
			and Ctx.now() - push.at <= (rules.knockoutCreditSeconds or 0) then
			attacker = push.attacker.name
			push.attacker.kos += 1
		end
		e.p.lastPush = nil
		local item = { round = m.round, name = e.p.name, cause = e.cause, attacker = attacker, expiresAt = Ctx.now() + (rules.feedSeconds or 5) }
		table.insert(m.eliminations, item)
		table.insert(m.feed, item)
		Ctx.event("Elimination", { match = m.id, round = m.round, player = e.p.name, cause = e.cause, batch = #batch })
		if e.s.alive and e.s.location == "match" then
			Sessions.despawn(e.s, "eliminated")
		end
	end
	local alive = aliveList(m)
	if #alive == 1 then
		alive[1].wins += 1
		MatchService.endRound({ kind = "win", winnerName = alive[1].name, text = alive[1].name .. " wins the round" })
	elseif #alive == 0 then
		local simultaneous = #batch >= 2 and aliveBefore >= 2
		MatchService.endRound({ kind = "draw", reason = if simultaneous then "simultaneous" else "none", text = "Draw: the last fighters fell together" })
	else
		broadcast(m)
	end
end

local function checkHazards(m)
	for _, s in m.order do
		local p = m.participants[s]
		if p.alive and s.alive and s.root and not s.suspect then
			local pos = s.root.Position
			local previous = if s.hazardCorrections == s.corrections and not s.holdPos and os.clock() >= (s.probationUntil or 0) then s.prevHazardPos or pos else pos
			s.prevHazardPos = pos
			s.hazardCorrections = s.corrections
			local inside = nil
			for _, h in m.arena.hazards do
				local r = h:GetAttribute("RadiusStuds") or 0
				local c = h.Position
				if Logic.crossesHazard(previous, pos, c, r, -(m.rules.hazardBottomStuds or 2), h:GetAttribute("HeightStuds") or m.rules.hazardHeightStuds or 8) then
					inside = h
					break
				end
			end
			if inside and s.inHazard ~= inside then
				s.inHazard = inside
				local res = RuleService.value("hazardEntry", { subject = s, hazard = inside, match = m }, {
					effect = inside:GetAttribute("Effect") or m.rules.hazardDefault,
					hazardId = inside:GetAttribute("HazardId"),
				})
				Ctx.event("HazardEntry", { player = p.name, hazard = res.hazardId, effect = res.effect })
				if res.effect == "eliminate" and m.rules.elimination.hazard then
					MatchService.reportOut(s, "hazard")
				elseif res.effect == "stunPush" then
					Effects.apply(s, "stun", m.rules.hazardStunSeconds or 1)
					local out = Logic.horizontal(pos - inside.Position)
					out = if out.Magnitude > 1e-3 then out.Unit else Vector3.xAxis
					Ctx.hooks.knockSession(s, out * Units.toStuds(m.rules.hazardPushOut or 8) + Vector3.yAxis * Units.toStuds(m.rules.hazardPushUp or 4), "hazardPush")
				end
			elseif not inside then
				s.inHazard = nil
			end
		end
	end
end

local function afterRound(m)
	local rules = m.rules
	local active = activeCount(m)
	local leader, tie = nil, false
	for _, s in m.order do
		local p = m.participants[s]
		if not p.left then
			if not leader or p.wins > leader.wins then
				leader, tie = p, false
			elseif p.wins == leader.wins then
				tie = true
			end
		end
	end
	local decided = (leader ~= nil and leader.wins >= rules.roundsToWin) or m.round >= rules.maxRounds or active < rules.minPlayers
	if not decided then
		MatchService.startRound()
		return
	end
	local mr
	if active < rules.minPlayers then
		local remaining = nil
		for _, s in m.order do
			if not m.participants[s].left then
				remaining = m.participants[s]
			end
		end
		mr = if remaining then { kind = "forfeit", winnerName = remaining.name, text = remaining.name .. " wins: the other fighters left" } else { kind = "abandoned", text = "Match abandoned" }
	elseif leader and not tie then
		mr = { kind = "win", winnerName = leader.name, text = leader.name .. " wins the match" }
	else
		mr = { kind = "draw", text = "The match is a draw" }
	end
	m.matchResult = mr
	m.phase = "matchEnd"
	m.phaseEndsAt = Ctx.now() + rules.matchEndSeconds
	Ctx.event("MatchEnd", { match = m.id, kind = mr.kind, winner = mr.winnerName, rounds = m.round })
	broadcast(m)
end

local function finish(m)
	RuleService.removeScope("round", "matchEnd")
	RuleService.removeScope("match", "matchEnd")
	match = nil
	Ctx.match = nil
	local returned = 0
	for _, s in m.order do
		local p = m.participants[s]
		if not p.left and Sessions.isPresent(s) then
			sendTo(s, "matchEnded", { matchId = m.id, result = m.matchResult })
			Sessions.spawnAt(s, { location = "hub" })
			returned += 1
		end
	end
	Ctx.event("ReturnToHub", { match = m.id, players = returned })
	MatchService.pushQueues()
end

function MatchService.step(_dt)
	local now = Ctx.now()
	if not match then
		for _, q in queueOrder do
			local need = q.mode.rules.minPlayers
			if #q.list >= need then
				if not q.countdownEndsAt then
					q.countdownEndsAt = now + q.mode.rules.lobbyCountdown
					Ctx.event("LobbyCountdown", { entry = q.key, players = #q.list })
					MatchService.pushQueues()
				elseif now >= q.countdownEndsAt then
					q.countdownEndsAt = nil
					start(q)
					return
				end
			elseif q.countdownEndsAt then
				q.countdownEndsAt = nil
				Ctx.event("LobbyCountdownCancelled", { entry = q.key, reason = "insufficientPlayers" })
				MatchService.pushQueues()
			end
		end
		return
	end
	local m = match
	if m.phase == "countdown" or m.phase == "fight" then
		if m.phase == "countdown" and now >= m.phaseEndsAt then
			m.phase = "fight"
			m.phaseEndsAt = if m.rules.fightSeconds then now + m.rules.fightSeconds else nil
			for _, s in m.order do
				if m.participants[s].alive and s.alive then
					Effects.clear(s, "freeze")
				end
			end
			Ctx.event("Fight", { match = m.id, round = m.round })
			broadcast(m)
		end
		if m.phase == "fight" then
			checkHazards(m)
		end
		resolvePending(m)
		if m.phase == "fight" and m.phaseEndsAt and now >= m.phaseEndsAt then
			MatchService.endRound({ kind = "draw", reason = "time", text = "Time expired · round drawn" })
		end
	elseif m.phase == "roundEnd" and now >= m.phaseEndsAt then
		afterRound(m)
	elseif m.phase == "matchEnd" and now >= m.phaseEndsAt then
		finish(m)
	end
end

---------------------------------------------------------------- leaving
function MatchService.onSessionRemoved(s, reason: string)
	MatchService.leaveQueue(s, reason)
	local p = participant(s)
	if p and not p.left then
		p.left = true
		if p.alive then
			MatchService.reportOut(s, reason)
		end
		Ctx.event("ParticipantLeft", { player = p.name, reason = reason, phase = match.phase })
		broadcast(match)
	end
end

function MatchService.leaveMatch(s): boolean
	local p = participant(s)
	if not p or p.left then
		return false
	end
	local id = match.id
	MatchService.onSessionRemoved(s, "left")
	sendTo(s, "matchEnded", { matchId = id, result = { kind = "left", text = "You left the match" } })
	Sessions.spawnAt(s, { location = "hub" })
	return true
end

function MatchService.debugState()
	local m = match
	if not m then
		return { active = false }
	end
	local parts = {}
	for _, s in m.order do
		local p = m.participants[s]
		table.insert(parts, { name = p.name, wins = p.wins, alive = p.alive, left = p.left, cause = p.eliminatedCause })
	end
	local scored = 0
	for _ in m.scored do
		scored += 1
	end
	return { active = true, id = m.id, entry = m.queueKey, phase = m.phase, round = m.round, participants = parts, results = m.results, eliminations = m.eliminations, scored = scored, matchResult = m.matchResult }
end

return MatchService
