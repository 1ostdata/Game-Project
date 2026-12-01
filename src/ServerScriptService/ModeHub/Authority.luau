-- Authority: accepted motion history, movement envelope validation, and corrections.
-- The client network-owns and writes its fighter's velocity; the server samples the replicated state
-- every Heartbeat and checks finite values, speed gain and displacement over a window, and hard caps.
-- A violation that persists past ValConfirmTime is corrected to the last accepted state.
-- Movement constants come from the fighter's effective params (s.P), so rule modifiers such as
-- gravity changes are validated with the same numbers the client predicts with.
local Ctx = require(script.Parent.Context)
local Effects = require(script.Parent.Effects)
local S, Logic, Net, Units = Ctx.S, Ctx.Logic, Ctx.Net, Ctx.Units

local Authority = {}
local HISTORY_SECONDS = 1.0

function Authority.reset(s, cf: CFrame, vel: Vector3?)
	local sample = { t = os.clock(), pos = cf.Position, cf = cf, vel = vel or Vector3.zero }
	s.history = { sample }
	s.suspect = nil
	s.lastGood = sample
end

-- Allowance: extra speed (studs/s) the envelope accepts during [t0, t1].
-- axis = "vertical" (jump, slam) never widens the horizontal cap; "any" (knockback, debug) does.
function Authority.grant(s, amountStuds: number, t0: number, t1: number, kind: string, axis: string?)
	table.insert(s.allowances, { t0 = t0, t1 = t1, amount = amountStuds, kind = kind, axis = axis or "any" })
end

local function allowanceIn(s, a: number, b: number, horizontalOnly: boolean?): number
	local sum = 0
	for _, al in s.allowances do
		if al.t1 >= a and al.t0 <= b and not (horizontalOnly and al.axis == "vertical") then
			sum += al.amount
		end
	end
	return sum
end

local function sampleAtOrBefore(s, t: number)
	local h = s.history
	for i = #h, 1, -1 do
		if h[i].t <= t then
			return h[i]
		end
	end
	return nil
end

-- A client-claimed position must lie near the accepted motion history of the last 0.6 s. The client
-- can be ahead of replication, so each sample is extrapolated along its own velocity for up to
-- ValClaimLead seconds; the claim must sit within tolerance of that bounded segment.
function Authority.claimOk(s, pos: Vector3, extraStuds: number?): boolean
	local now = os.clock()
	local tol = S.ValClaimTolerance + (extraStuds or 0)
	local h = s.history
	for i = #h, 1, -1 do
		local smp = h[i]
		if now - smp.t > 0.6 then
			break
		end
		local a = smp.pos
		local d = smp.vel * S.ValClaimLead
		local dd = d:Dot(d)
		local tt = if dd > 1e-6 then math.clamp((pos - a):Dot(d) / dd, 0, 1) else 0
		if (pos - (a + d * tt)).Magnitude <= tol + smp.vel.Magnitude * 0.05 then
			return true
		end
	end
	return false
end

function Authority.latest(s)
	return s.history[#s.history]
end

-- A state is acceptable as a correction target only if it is inside the hard caps with no allowances.
local function withinHardCaps(v: Vector3): boolean
	return Logic.horizontal(v).Magnitude <= S.ValHardCapH and v.Y <= S.ValHardCapUp
end

function Authority.correct(s, reason: string, info: any)
	local root = s.root
	local good = s.lastGood
	if not root or not good then
		return
	end
	s.corrections += 1
	local gen = s.gen
	local now = os.clock()
	-- never restore an over-cap velocity; repeated corrections in quick succession restore at rest
	local restoreVel = good.vel
	if not withinHardCaps(restoreVel) or (s.lastCorrectionT and now - s.lastCorrectionT < 1.0) then
		restoreVel = Vector3.zero
	end
	s.lastCorrectionT = now
	s.probationUntil = now + 0.5 -- no qualifying combat contacts right after a correction
	pcall(function()
		root:SetNetworkOwner(nil)
	end)
	root.AssemblyLinearVelocity = restoreVel
	root.AssemblyAngularVelocity = Vector3.zero
	root.CFrame = good.cf
	Authority.reset(s, good.cf, restoreVel)
	Ctx.event("Correction", { player = s.name, reason = reason, info = info, gen = gen, count = s.corrections })
	Ctx.send(s, "Correction", {
		gen = gen,
		ackSeq = s.lastSeq,
		cf = good.cf,
		vel = restoreVel,
		form = s.form,
		grappling = s.grapple ~= nil,
		reason = reason,
	})
	task.delay(S.ValOwnershipDelay, function()
		if s.gen == gen and s.alive and root.Parent and s.player and s.player.Parent then
			pcall(function()
				root:SetNetworkOwner(s.player)
			end)
		end
	end)
end

function Authority.step(s, now: number)
	local root = s.root
	if not root or not root.Parent then
		return
	end
	local cf = root.CFrame
	local v = root.AssemblyLinearVelocity
	local p = cf.Position
	if not (Net.vec(p) and Net.vec(v)) then
		Authority.correct(s, "nonfinite", nil)
		return
	end
	local sample = { t = now, pos = p, cf = cf, vel = v }
	local h = s.history
	table.insert(h, sample)
	while #h > 2 and now - h[1].t > HISTORY_SECONDS do
		table.remove(h, 1)
	end
	for i = #s.allowances, 1, -1 do
		if s.allowances[i].t1 < now - 2 then
			table.remove(s.allowances, i)
		end
	end

	if s.holdPos then -- Studio debug hold: the hold position is the accepted state
		s.suspect = nil
		s.lastGood = sample
		return
	end
	local frozen = Effects.get(s, "freeze")
	if frozen then
		-- frozen fighters must stay at the freeze position
		local fpos = frozen.data.pos or p
		local anchor = { t = now, pos = fpos, cf = CFrame.new(fpos) * cf.Rotation, vel = Vector3.zero }
		s.lastGood = anchor
		s.suspect = nil
		if (p - fpos).Magnitude > Units.toStuds(1.0) and not (s.lastCorrectionT and os.clock() - s.lastCorrectionT < 0.5) then
			Authority.correct(s, "frozen", { dist_m = Units.toMeters((p - fpos).Magnitude) })
		end
		return
	end

	local P = s.P or S
	local violation, info = nil, nil
	local old = sampleAtOrBefore(s, now - S.ValWindow)
	if old and old ~= sample then
		local dtw = now - old.t
		-- grappled ground drive peaks at GrappleFireballAccel; airborne swings may add GrappleBoost
		local allowRate = P.FighterGravity + (if s.grapple then math.max(P.GrappleDriveAccel, P.GrappleFireballAccel) + P.GrappleBoost else P.RollAccel)
		local extra = allowanceIn(s, old.t, now) -- only allowances active during this window
		local allowed = allowRate * dtw * (1 + S.ValTolerance) + S.ValSlackSpeed + extra
		local gain = v.Magnitude - old.vel.Magnitude
		if gain > allowed then
			violation, info = "accel", { gain_ms = Units.toMeters(gain), allowed_ms = Units.toMeters(allowed) }
		end
		local disp = (p - old.pos).Magnitude
		local maxDisp = math.max(v.Magnitude, old.vel.Magnitude) * dtw * (1 + S.ValTolerance) + S.ValTeleportSlack + extra * dtw
		if disp > maxDisp then
			violation, info = "teleport", { disp_m = Units.toMeters(disp), allowed_m = Units.toMeters(maxDisp) }
		end
	end
	local recentExtra = allowanceIn(s, now - S.ValWindow, now)
	local recentExtraH = allowanceIn(s, now - S.ValWindow, now, true)
	local hs = Logic.horizontal(v).Magnitude
	if hs > S.ValHardCapH + recentExtraH then
		violation, info = "hcap", { h_ms = Units.toMeters(hs) }
	end
	if v.Y > S.ValHardCapUp + recentExtra then
		violation, info = "vcap", { vy_ms = Units.toMeters(v.Y) }
	end

	if violation then
		if not s.suspect then
			s.suspect = { since = now, reason = violation, info = info, count = 1 }
		else
			s.suspect.count += 1
			if now - s.suspect.since >= S.ValConfirmTime and s.suspect.count >= 2 then
				Authority.correct(s, violation, info)
				return
			end
		end
	else
		if s.suspect and now - s.suspect.since > S.ValConfirmTime * 2 then
			s.suspect = nil
		end
		-- promote to the accepted state only when clean AND inside the hard caps without allowances
		if not s.suspect and withinHardCaps(v) then
			s.lastGood = sample
		end
	end
end

return Authority
