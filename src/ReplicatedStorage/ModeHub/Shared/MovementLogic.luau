-- MovementLogic
-- Pure step functions and rules shared by client prediction and server validation.
-- Inputs/outputs are in studs: pass MovementConfig.S as `S`. No per-player mutable state lives here
-- (the density cache is derived from config alone).
local Logic = {}
-- The editable tuning table lives at the top of MovementConfig (canonical); exposed here so callers can use
-- MovementLogic.Config. MovementConfig never requires this module, so there is no require cycle.
Logic.Config = require(script.Parent.MovementConfig)
local UP = Vector3.yAxis
Logic.UP = UP

local function horizontal(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end
Logic.horizontal = horizontal

local function clampMag(v: Vector3, maxMag: number): Vector3
	local mag = v.Magnitude
	if mag > maxMag and mag > 1e-6 then
		return v * (maxMag / mag)
	end
	return v
end
Logic.clampMag = clampMag

local function moveToward(a: Vector3, b: Vector3, maxDelta: number): Vector3
	local d = b - a
	local dm = d.Magnitude
	if dm <= maxDelta or dm < 1e-6 then
		return b
	end
	return a + d * (maxDelta / dm)
end
Logic.moveToward = moveToward

-- Air control: input against travel brakes at `brake` (and only brakes that step); otherwise accelerate
-- along wish up to cap. Never raises horizontal speed above max(previous, cap).
local function airControl(vh: Vector3, wish: Vector3, dt: number, accel: number, brake: number, cap: number): Vector3
	local wm = math.min(wish.Magnitude, 1)
	if wm < 0.01 then
		return vh
	end
	local prevMag = vh.Magnitude
	local w = wish.Unit
	local along = vh:Dot(w)
	local c = cap * wm
	if along < 0 then
		vh += w * math.min(brake * dt, -along)
	elseif along < c then
		vh += w * math.min(accel * dt, c - along)
	end
	return clampMag(vh, math.max(prevMag, c))
end
Logic.airControl = airControl

-- Walker form. Scales every acceleration by dt (simulation time).
function Logic.stepWalk(v: Vector3, wish: Vector3, grounded: boolean, dt: number, S): Vector3
	local vh = horizontal(v)
	local wm = math.min(wish.Magnitude, 1)
	if grounded then
		local mag = vh.Magnitude
		if mag > S.WalkSpeed + 1e-3 then
			-- carried momentum (e.g. from roll form): decay toward walk speed, steer without adding speed
			local newMag = math.max(S.WalkSpeed, mag - S.WalkOverspeedDecay * dt)
			vh *= newMag / mag
			if wm > 0.01 then
				vh = clampMag(moveToward(vh, wish.Unit * newMag, S.WalkAccel * dt), newMag)
			end
		else
			local target = if wm > 0.01 then wish.Unit * (S.WalkSpeed * wm) else Vector3.zero
			local accel = if wm > 0.01 and vh:Dot(wish) >= 0 then S.WalkAccel else S.WalkBrake
			vh = moveToward(vh, target, accel * dt)
		end
	else
		vh = airControl(vh, wish, dt, S.WalkAirAccel, S.AirBrake, S.WalkSpeed)
	end
	return Vector3.new(vh.X, v.Y, vh.Z)
end

-- Target-velocity steering. Preserve earned overspeed, including after a grapple release,
-- but cap voluntary steering at this step's measured speed until it returns to cruise.
local function steer(vh: Vector3, wish: Vector3, cap: number, rate: number, brake: number, dt: number): Vector3
	local target = clampMag(wish, 1) * cap
	if target.Magnitude < 0.01 then
		return vh
	end
	if vh:Dot(target) < 0 then
		local axis = target.Unit
		return vh + axis * math.min(brake * dt, -vh:Dot(axis))
	end
	local goal = target.Unit * math.max(target.Magnitude, vh.Magnitude)
	return moveToward(vh, goal, rate * dt)
end

-- Rotate a unit heading toward a unit target by at most maxAngle radians (shortest way, about +Y).
local function rotateToward(dir: Vector3, target: Vector3, maxAngle: number): Vector3
	local c = math.clamp(dir:Dot(target), -1, 1)
	local angle = math.acos(c)
	if angle <= maxAngle or angle < 1e-4 then
		return target
	end
	local sign = if dir:Cross(target).Y >= 0 then 1 else -1
	return (CFrame.fromAxisAngle(UP, sign * maxAngle) * dir).Unit
end
Logic.rotateToward = rotateToward

-- Grounded heading-and-speed step shared by free roll and grappled drive. Reference behaviour:
--   input within RollBrakeAngleDeg of travel: the heading turns toward the input at RollGrip/speed rad/s
--     (speed-dependent steering) while speed changes independently of the turn;
--   input beyond RollBrakeAngleDeg: brake along travel at RollBrake, then re-aim once nearly stopped;
--   no input: handled by the caller.
-- speedRule(speed, aligned) returns the new speed for a non-braking step.
-- Free-roll grip: RollGrip up to RollGripFastFrom, easing to RollGripFast over RollGripFastBlend above it.
function Logic.rollGrip(speed: number, S): number
	local from, band = S.RollGripFastFrom, S.RollGripFastBlend
	if speed <= from then
		return S.RollGrip
	end
	local a = if band > 1e-6 then math.min(1, (speed - from) / band) else 1
	return S.RollGrip + (S.RollGripFast - S.RollGrip) * a
end

-- fastGrip: free roll passes true (speed-dependent grip); grappled drive keeps RollGrip at every speed.
local function groundDrive(vh: Vector3, wish: Vector3, dt: number, S, speedRule, fastGrip: boolean?): Vector3
	local w = wish.Unit
	local speed = vh.Magnitude
	if speed < 0.05 then
		return w * speedRule(speed, true)
	end
	local dir = vh / speed
	local cosA = dir:Dot(w)
	if cosA < math.cos(math.rad(S.RollBrakeAngleDeg)) then
		return dir * math.max(0, speed - S.RollBrake * dt)
	end
	local grip = if fastGrip then Logic.rollGrip(speed, S) else S.RollGrip
	dir = rotateToward(dir, w, (grip / math.max(speed, 1)) * dt)
	return dir * speedRule(speed, cosA >= math.cos(math.rad(S.RollHoldAngleDeg)))
end
Logic.groundDrive = groundDrive

-- Free roll. Ground: accel to RollCap; forward input (within RollHoldAngleDeg) keeps overspeed up to
-- RollHoldCap and relaxes anything above it toward RollHoldCap with time constant RollHoldTau; turning
-- input sheds overspeed at RollCoastDecel; no input coasts at the constant RollCoastDecel.
-- Air (reference capture dRLNKjxe6Xk: bhop 0:21-0:30, downward accel 0:34-0:39, stair accel 1:51-1:56):
--   forward input within RollHoldAngleDeg: at or below AirHoldCap speed bleeds at AirForwardDecay
--   (~0.6 m/s^2); above AirHoldCap it relaxes to AirHoldCap with RollHoldTau (a 23 m/s jump reads 18.25
--   0.1 s later); other input steers with the same slow bleed;
--   no input: AirDrag only (no ground friction: a coasting hop carries far more than a coasting roll),
--   overspeed above AirHoldCap bleeding at RollOverspeedDecay.
-- Nothing here adds speed.
-- Slopes still gain speed from the physical contact solver (the measured speed is the input each step).
function Logic.stepRoll(v: Vector3, wish: Vector3, grounded: boolean, groundNormal: Vector3, dt: number, S): Vector3
	local vh = horizontal(v)
	local wm = math.min(wish.Magnitude, 1)
	if not grounded then
		local speed = vh.Magnitude
		local aligned = wm > 0.01 and speed > 0.05 and wish.Unit:Dot(vh / speed) >= math.cos(math.rad(S.RollHoldAngleDeg))
		local cap
		if speed > S.AirHoldCap then
			cap = if aligned
				then S.AirHoldCap + (speed - S.AirHoldCap) * math.exp(-dt / S.RollHoldTau) - S.AirForwardDecay * dt
				else math.max(S.AirHoldCap, speed - S.RollOverspeedDecay * dt)
		elseif wm > 0.01 then
			cap = math.max(S.RollCap, speed - S.AirForwardDecay * dt)
		else
			cap = math.max(S.RollCap, speed) -- AirDrag below does the bleeding
		end
		if wm > 0.01 then
			vh = steer(vh, wish, S.RollCap, S.RollAirAccel, S.RollAirBrake, dt)
		else
			-- ordinary airborne decay with no input: gentler than ground coast, so air carry is longer
			vh = moveToward(vh, Vector3.zero, S.AirDrag * dt)
		end
		vh = clampMag(vh, cap)
		return Vector3.new(vh.X, v.Y, vh.Z)
	end
	if wm > 0.01 and vh.Magnitude <= S.RollCap * S.RollMomentumBand then
		-- base roll (at or below RollCap): momentum. Input accelerates the VELOCITY VECTOR toward wish x cap at
		-- RollAccel (RollBrake while the input opposes travel), so swapping keys bleeds speed: a 90 deg swap dips
		-- to ~70% of cruise and a reversal passes through zero. Fit to capture 2026-11-25_02-07-16 (WASD
		-- circles, W/S and A/D taps): shape correlation 0.52 vs 0.23 for free heading rotation.
		local target = wish.Unit * (S.RollCap * wm)
		local rate = if vh:Dot(wish) < 0 then S.RollBrake else S.RollAccel
		vh = moveToward(vh, target, rate * dt)
	elseif wm > 0.01 then
		local cap = S.RollCap * wm
		vh = groundDrive(vh, wish, dt, S, function(speed: number, aligned: boolean): number
			if speed < cap then
				return math.min(cap, speed + S.RollAccel * dt)
			end
			if aligned then
				-- forward input keeps earned overspeed but bleeds it gently back to cruise at RollForwardDecay
				-- (same rule as the airborne AirForwardDecay), ending exactly at the cap with no step at 10 m/s
				if speed > S.RollHoldCap then
					return math.max(cap, S.RollHoldCap + (speed - S.RollHoldCap) * math.exp(-dt / S.RollHoldTau) - S.RollForwardDecay * dt)
				end
				return math.max(cap, speed - S.RollForwardDecay * dt)
			end
			return math.max(cap, speed - S.RollCoastDecel * dt)
		end, true)
	else
		vh = moveToward(vh, Vector3.zero, S.RollCoastDecel * dt)
	end
	return Vector3.new(vh.X, v.Y, vh.Z)
end

-- Exact one-way rope (no spring). At or beyond the rope length, pick the radial velocity that lands the
-- next position on the sphere of radius len + stretch*exp(-GrappleShortTetherDamping*dt) given this step's
-- tangential travel, so a short tether swings on its circle at any frame rate without radial bounce. The rope
-- only pulls inward and does no work: a step that only curves the path keeps |v|; an outward radial component
-- (the catch) is removed inelastically and the tangential speed is kept. A slack rope exerts nothing.
function Logic.castFloor(distance: number, radius: number, S): number
	if distance >= S.MinGrappleLength then return S.MinGrappleLength end
	return math.min(distance, math.max(S.GrappleAttachMin, radius + S.ClosePivotClearance))
end

-- Toronto Kick: back away from a high anchor, grapple it, jump while the rope catches. The backing speed
-- the rope removed (catchSpeed, horizontal, away from the anchor) is redirected upward, energy-bounded:
-- up = min(TorontoKickMaxUp, sqrt(base^2 + (TorontoKickShare * catchSpeed)^2)). Returns nil when the anchor is
-- not high enough (elevation from the collider centre below TorontoKickMinElevationDeg) or nothing was caught.
function Logic.torontoKick(v: Vector3, offset: Vector3, catchSpeed: number, S): Vector3?
	local d = offset.Magnitude
	if d < 1e-3 or catchSpeed < S.TorontoKickMinCatch then
		return nil
	end
	if math.deg(math.asin(math.clamp(offset.Y / d, -1, 1))) < S.TorontoKickMinElevationDeg then
		return nil
	end
	local base = math.max(v.Y, S.JumpSpeed)
	local up = math.min(S.TorontoKickMaxUp, math.sqrt(base * base + (S.TorontoKickShare * catchSpeed) ^ 2))
	-- the backing speed is spent on the kick: drop the horizontal component moving away from the anchor so the
	-- rope catch cannot convert it a second time
	local h = horizontal(v)
	local hOff = horizontal(offset)
	if hOff.Magnitude > 1e-3 then
		local away = -hOff.Unit
		local out = h:Dot(away)
		if out > 0 then
			h -= away * out
		end
	end
	return h + UP * up
end

-- Convert earned horizontal energy into vertical velocity on a close, above-centre anchor.
function Logic.pivotJump(v: Vector3, offset: Vector3, S): Vector3
	local h = horizontal(v)
	local lift = math.max(v.Y, S.JumpSpeed)
	if offset.Y <= 0 or offset.Magnitude < 0.001 then return h + UP * lift end
	local transfer = h.Magnitude * S.PivotJumpShare * (offset.Y / offset.Magnitude)
	local up = math.max(lift, math.min(S.WallBounceAwayUp, math.sqrt(lift^2 + transfer^2)))
	local remaining = math.sqrt(math.max(0, h:Dot(h) - (up^2 - lift^2)))
	return clampMag(h, remaining) + UP * up
end

function Logic.grappleStep(v: Vector3, pos: Vector3, anchor: Vector3, len: number, dt: number, S, noBoost: boolean?): (Vector3, boolean)
	v = clampMag(v, S.GrappleCap)
	local r = pos - anchor
	local d = r.Magnitude
	if dt <= 0 or d < 1e-4 then return v, false end
	local n = r / d
	local target = len + math.max(0, d - len) * math.exp(-S.GrappleShortTetherDamping * dt)
	if d < len - 1e-3 and (r + v * dt).Magnitude <= len then return v, false end
	local radial = v:Dot(n)
	local tangent = v - n * radial
	local tanSpeed = tangent.Magnitude
	if tanSpeed > 0.5 and not noBoost then
		v += tangent.Unit * math.min(S.GrappleBoost * dt, math.max(0, S.GrappleCap - v.Magnitude))
	end
	if (r + v * dt).Magnitude <= target then return v, d >= len - 1e-3 end
	-- Solve |r + dt*v'| = target and |v'| = carry. This follows the circle even at
	-- low frame rates; only a genuine outward catch discards radial energy.
	local carry = v.Magnitude
	if radial > tanSpeed^2 * dt / d * 1.5 then carry = (v - n * radial).Magnitude end
	if tanSpeed < 1e-4 then
		return n * math.clamp(math.min(radial, (target - d) / dt), -S.GrappleCap, S.GrappleCap), true
	end
	if carry < math.abs(d - target) / dt then
		-- closing a residual stretch needs more radial speed than the ball carries (a slow ball resting at
		-- full extension, e.g. suspended against a wall): close it radially and keep the tangential travel,
		-- instead of spending the whole speed budget on the radial correction and dropping lateral input
		return clampMag(n * ((target - d) / dt) + tangent, S.GrappleCap), true
	end
	carry = math.min(carry, (d + target) / dt)
	local radialOut = (target^2 - d^2 - (carry * dt)^2) / (2 * d * dt)
	local along = math.sqrt(math.max(0, carry^2 - radialOut^2))
	return clampMag(n * radialOut + tangent.Unit * along, S.GrappleCap), true
end

-- Release of a taut rope: the inward component the constraint added this step becomes tangential speed,
-- so letting go of a short tether launches along the swing at the same speed (no radial loss, no gain).
function Logic.releaseVelocity(v: Vector3, pos: Vector3, anchor: Vector3): Vector3
	local offset = pos - anchor
	local d = offset.Magnitude
	if d < 1e-4 then
		return v
	end
	local n = offset / d
	local radial = v:Dot(n)
	if radial >= 0 then
		return v
	end
	-- only the small inward part the constraint adds while swinging is redirected; a ball heading toward
	-- the anchor (slack being taken up) keeps its velocity exactly
	if -radial > 0.3 * v.Magnitude then
		return v
	end
	local tangent = v - n * radial
	if tangent.Magnitude < 1e-3 then
		return v
	end
	return tangent.Unit * v.Magnitude
end

-- Grappled locomotion (Mooring Line attached). One step, in this order:
--   1. take up slack: the effective rope length shortens to the current anchor distance while the
--      fighter moves closer (never below MinGrappleLength) and never pays back out;
--   2. drive: held input accelerates up to GrappleCap. The ordinary RollCap clamp, roll steering damping
--      and overspeed decay do not run while attached, so nothing later erases this step's gain;
--      with no input on the ground, ordinary release-glide friction applies;
--   3. wall contact (grounded): input pointing away from a wall the fighter is moving into redirects the
--      horizontal velocity along that input at GrappleReboundRestitution x speed (steering authority to
--      start the return arc; never adds speed);
--   4. rope: at a taut rope, outward radial velocity is removed and stretch is closed (tangential kept);
--   5. tangential boost while taut; 6. total speed bounded by GrappleCap.
-- Distance and tension both use the same convention: collider centre to the accepted anchor point.
-- `g` is the caller's attachment state { anchor, len } (len is mutated).
function Logic.stepGrappled(v: Vector3, pos: Vector3, g, wish: Vector3, grounded: boolean, wall, dt: number, S): (Vector3, boolean, boolean)
	local r = pos - g.anchor
	local d = r.Magnitude
	local vh = horizontal(v)
	local wm = math.min(wish.Magnitude, 1)
	if wm > 0.01 then
		g.bounced = nil -- any input after a wall bounce hands control back to the drive
	end
	if wm > 0.01 then
		if grounded then
			-- reference: 19.2 m/s2 below Ringing speed, 38 m/s2 from Ringing speed to GrappleCap, RollCap ignored
			local top = S.GrappleCap * wm
			vh = groundDrive(vh, wish, dt, S, function(speed: number, _aligned: boolean): number
				if speed >= top then
					return math.max(top, speed - S.GrappleCapDecay * dt)
				end
				local a = if speed < S.FireballSpeedThreshold then S.GrappleDriveAccel else S.GrappleFireballAccel
				local nextSpeed = speed + a * dt
				if speed < S.FireballSpeedThreshold and nextSpeed > S.FireballSpeedThreshold then
					-- split the step at the threshold so the result does not depend on frame rate
					local used = (S.FireballSpeedThreshold - speed) / S.GrappleDriveAccel
					nextSpeed = S.FireballSpeedThreshold + S.GrappleFireballAccel * (dt - used)
				end
				return math.min(top, nextSpeed)
			end)
		else
			vh = steer(vh, wish, S.GrappleDriveSpeed, S.AirAccel, S.AirAccel, dt)
		end
	elseif grounded then
		-- a wall bounce with no input dies out quickly (capture 2026-11-25_02-30-52: 6.06 -> 0.09 in 0.45 s)
		vh = moveToward(vh, Vector3.zero, (if g.bounced then S.ReboundCoastDecel else S.GrappleCoastDecel) * dt)
	end
	local rebounded = false
	if wall and grounded and wm > 0.01 then
		local n = wall.normal
		local w = horizontal(wish)
		if w.Magnitude > 1e-3 then
			w = w.Unit
			if vh:Dot(n) < 0 and w:Dot(n) >= S.GrappleReboundAwayDot then
				vh = w * (horizontal(v).Magnitude * S.ReboundRetention)
				rebounded = true
			end
		end
	end
	if rebounded then
		-- no speed ceiling after the redirect: the grapple drive itself pulls the ball back up
		g.reboundMin = S.GrappleReboundMin
	end
	g.len = math.max(g.reboundMin or g.floor or S.MinGrappleLength, math.min(g.len, d))
	v = Vector3.new(vh.X, v.Y, vh.Z)
	local taut
	-- on the ground the drive already supplies the swing speed, so the tangential boost is airborne-only
	v, taut = Logic.grappleStep(v, pos, g.anchor, g.len, dt, S, grounded)
	if g.reboundLimit then
		local h = horizontal(v)
		if g.reboundTarget then
			-- spring back: speed follows the limit up to what the ball brought into the wall (never more)
			if h.Magnitude > 1e-3 then
				h = h.Unit * math.min(g.reboundLimit, g.reboundTarget)
			end
			g.reboundLimit += S.ReboundAccel * dt
			if g.reboundLimit >= g.reboundTarget then
				g.reboundLimit, g.reboundTarget, g.reboundNormal = nil, nil, nil
			end
		else
			h = clampMag(h, g.reboundLimit)
			g.reboundLimit = math.min(g.reboundLimit, h.Magnitude) + S.ReboundAccel * dt
			if g.reboundLimit >= S.GrappleCap then
				g.reboundLimit = nil
			end
		end
		v = h + UP * v.Y
	end
	return v, taut, rebounded
end

-- Horizontal wall probe: sweeps a slightly smaller sphere (lifted clear of the floor) a short way
-- along `dir`. Returns the near-vertical surface the collider is touching or about to touch.
function Logic.wallProbe(origin: Vector3, radius: number, dir: Vector3, params: RaycastParams, extra: number, maxNormalY: number?)
	local h = horizontal(dir)
	if h.Magnitude < 1e-3 then
		return nil
	end
	h = h.Unit
	local lift = radius * 0.15
	local res = workspace:Spherecast(origin + UP * lift, radius * 0.9, h * (radius * 0.1 + extra), params)
	if not res or math.abs(res.Normal.Y) > (maxNormalY or 0.35) then
		return nil
	end
	local n = horizontal(res.Normal)
	if n.Magnitude < 1e-3 then
		return nil
	end
	return { normal = n.Unit, full = res.Normal, position = res.Position, gap = res.Distance - radius * 0.1, instance = res.Instance }
end

-- Booped-victim wall response (shared by the victim's owner: client for players, server for bots and
-- dummies). Runs only while a knockback is active. Horizontal only: floors and ceilings stay with the
-- normal solver. state is per victim and is reset at every launch:
--   { faces = {{n, t}}, escapeArmed = true, escapes = 0, prevH = Vector3? }
-- One wall, incoming h (the pre-impact velocity: last step's horizontal velocity, because the solver may
-- already have removed the into-wall part this step), unit horizontal normal n into free space:
--   d = h.n, tangent = h - n*d
--   new contact:        h_out = tangent * BoopedWallSlideRetention + n * max(d, 0)      (once, on entry)
--                       plus n * (-d * BoopedWallBounce) once the ball is touching the face (subtle bounce)
--   continuing contact: remove only new into-wall speed (the tangent is not scaled again)
-- Every new face gets its own bounce, including a second face entered in the same step (only the slide
-- retention is applied once per step), and each face's pending bounce is kept separately. Giving the
-- bounce to whichever face the probe happened to find first made a corner hit exit along one wall or the
-- other depending on a fraction of a stud of approach; now both faces push back and the exit is stable.
-- Corner: two distinct faces (coplanar seams merged by WallNormalAgreement) in the same contact window.
-- If wedged (resolved speed < CornerWedgeSpeed) and the escape is armed, ONE velocity change of
-- CornerEscapeImpulse is added along the open bisector unit(n1 + n2) when a collider-sized sweep finds it
-- clear; when the normals nearly cancel (a corridor), both corridor directions are probed and the one
-- along the incoming travel (else +axis) wins. The escape re-arms only after all faces are left.
-- Returns the new velocity and an info table (or nil) describing a new contact / escape for logging.
function Logic.knockWall(state, v: Vector3, p: Vector3, r: number, dt: number, params: RaycastParams, now: number, S)
	local h = horizontal(v)
	local hIn = state.prevH or h
	local reach = S.WallProbeExtra + hIn.Magnitude * dt * 1.5
	local contacts = {}
	local function add(w)
		if not w then
			return
		end
		for _, c in contacts do
			if c.normal:Dot(w.normal) > S.WallNormalAgreement then
				return -- coplanar seam: same face
			end
		end
		table.insert(contacts, w)
	end
	if hIn.Magnitude > 0.5 then
		add(Logic.wallProbe(p, r, hIn, params, reach))
	end
	for _, f in state.faces do
		add(Logic.wallProbe(p, r, -f.n, params, S.WallProbeExtra + r * 0.2))
	end
	if #contacts >= 1 then
		local n = contacts[1].normal
		local along = hIn - n * hIn:Dot(n)
		if along.Magnitude > 0.5 then
			add(Logic.wallProbe(p, r, along, params, reach))
		end
	end
	local out = h
	local info = nil
	local retained = false
	local live = {}
	for _, c in contacts do
		local n = c.normal
		local known = false
		for _, f in state.faces do
			if f.n:Dot(n) > S.WallNormalAgreement then
				known = true
			end
		end
		-- the probe sees a face up to one step early: keep just enough inward speed to close the remaining
		-- gap this step, so the ball actually reaches the wall instead of stopping short of it
		local closing = math.max(0, c.gap or 0) / math.max(dt, 1e-3)
		local touching = (c.gap or 0) <= S.WallProbeExtra * 0.4
		if known then
			local d = out:Dot(n)
			if d < -closing then
				out -= n * (d + closing) -- continuing contact: newly inward speed only
			end
			local pbs = state.pendingBounces
			if pbs and touching then
				for i = #pbs, 1, -1 do
					local pb = pbs[i]
					if pb.n:Dot(n) > S.WallNormalAgreement then
						-- the bounce saved at entry fires once the ball actually reaches the face
						out += n * (pb.s - out:Dot(n)) -- normal part becomes exactly +s (drops any leftover gap closer)
						table.remove(pbs, i)
						info = info or {}
						info.kind = info.kind or "bounce"
						info.bounce = pb.s
					end
				end
			end
			table.insert(live, { n = n, t = now, gap = c.gap })
		else
			local src = if retained then out else hIn
			local d = src:Dot(n)
			if d < -0.05 then
				local tangent = src - n * d
				local inward = math.min(-d, closing)
				if retained then
					out = tangent - n * inward -- second face in the same step: the slide was already scaled once
				else
					-- tangent * retention + n * max(d, 0) (d < 0 here, so the into-wall part is removed), plus the gap closer
					out = tangent * S.BoopedWallSlideRetention + n * math.max(d, 0) - n * inward
					retained = true
				end
				-- subtle bounce: BoopedWallBounce x into-wall speed straight back out, once per new face
				local s = -d * (S.BoopedWallBounce or 0)
				if s > 0.05 then
					if touching then
						out += n * (s + inward) -- already at the wall: cancel the gap closer and push out
					else
						state.pendingBounces = state.pendingBounces or {}
						table.insert(state.pendingBounces, { n = n, s = s })
					end
				end
				info = info or {}
				info.kind = "entry"
				info.inward = -d
				info.tangentIn = tangent.Magnitude
				info.tangentOut = (out - n * out:Dot(n)).Magnitude
				table.insert(live, { n = n, t = now, gap = c.gap })
			end
		end
	end
	-- faces seen recently stay in the contact window even if this step's probe missed them
	for _, f in state.faces do
		local kept = false
		for _, l in live do
			if l.n:Dot(f.n) > S.WallNormalAgreement then
				kept = true
			end
		end
		if not kept and now - f.t <= S.BoopedWallContactWindow then
			table.insert(live, f)
		end
	end
	state.faces = live
	if #live == 0 then
		state.pendingBounces = nil
		state.escapeArmed = true -- separated from every face: the escape may fire again
	elseif #live >= 2 and state.escapeArmed and out.Magnitude < S.CornerWedgeSpeed then
		-- wedged = slow AND actually touching both distinct faces (not merely approaching the second one)
		local touch = S.WallProbeExtra * 0.4
		local n1, n2
		for i = 1, #live do
			for j = i + 1, #live do
				if not n1 and live[i].n:Dot(live[j].n) <= S.CornerNormalAgreement
					and (live[i].gap or 0) <= touch and (live[j].gap or 0) <= touch then
					n1, n2 = live[i].n, live[j].n
				end
			end
		end
		if n1 then
			local candidates = {}
			local bis = n1 + n2
			if bis.Magnitude > 0.3 then
				candidates = { bis.Unit }
			else
				local axis = UP:Cross(n1).Unit
				if (state.prevH or hIn):Dot(axis) < 0 then
					candidates = { -axis, axis }
				else
					candidates = { axis, -axis }
				end
			end
			for _, dir in candidates do
				local lift = r * 0.15
				local blocked = workspace:Spherecast(p + UP * lift, r * 0.9, dir * (r * 1.5 + S.WallProbeExtra), params)
				if not blocked then
					out += dir * S.CornerEscapeImpulse
					state.escapeArmed = false
					state.escapes = (state.escapes or 0) + 1
					info = info or {}
					info.kind = "escape"
					info.dir = dir
					break
				end
			end
		end
	end
	state.prevH = out
	return out + UP * v.Y, info
end

-- Grapple surface classification from the actual hit point and local normal (parts, meshes, terrain).
--   underside (normal.Y <= GrappleUndersideMaxNormalY) -> accept      (beams, ceilings, overhead anchors)
--   wall / riser / steep face (normal.Y < GrappleTopMinNormalY) -> accept
--   top face (platform top, floor, grass, stair tread) -> reject, unless the hit lies within GrappleLipBand of
--     an exposed edge on the shooter's side that drops at least GrappleLipMinDrop (the lip) -> accept
-- Authored overrides on the part or an ancestor: GrappleSurface = "exclude" rejects the whole part;
-- GrappleCrownNormalY = y rejects any hit whose normal.Y exceeds y (the crown of rounded geometry).
-- The decision uses the FIRST thing the cast hits, so a rejected foreground face can never pass a hook through.
local function authored(inst: Instance?, name: string)
	while inst and inst ~= workspace do
		local v = inst:GetAttribute(name)
		if v ~= nil then
			return v
		end
		inst = inst.Parent
	end
	return nil
end
function Logic.classifyGrappleSurface(hitPos: Vector3, normal: Vector3, instance: Instance?, aimDir: Vector3, params: RaycastParams, S): (boolean, string)
	if authored(instance, "GrappleSurface") == "exclude" then
		return false, "excluded"
	end
	local crown = authored(instance, "GrappleCrownNormalY")
	if type(crown) == "number" and normal.Y > crown then
		return false, "crown"
	end
	if normal.Y <= S.GrappleUndersideMaxNormalY then
		return true, "underside"
	end
	if normal.Y < S.GrappleTopMinNormalY then
		return true, "face"
	end
	-- top face: accept only an exposed lip - the hit lies within GrappleLipBand of an edge (toward or away
	-- from the shooter along the aim) beyond which the surface drops at least GrappleLipMinDrop
	local along = horizontal(aimDir)
	if along.Magnitude > 1e-3 then
		along = along.Unit
		for _, side in { -1, 1 } do
			local q = hitPos + along * (side * S.GrappleLipBand) + normal * 0.05
			local below = workspace:Raycast(q, Vector3.new(0, -S.GrappleLipMinDrop, 0), params)
			if not below then
				return true, "lip"
			end
		end
	end
	return false, "top"
end

-- Fireball state shared by prediction and validation. One stored transition + reason per change:
--   "speed"       lit by horizontal speed with hysteresis (enter FireballSpeedThreshold, stay >= FireballExitSpeed)
--   "wallGrace"   kept briefly after a wall stops a lit ball (FireballWallGrace)
--   "postRelease" kept for PostReleaseFireball after an already-lit tether releases (any release path)
--   cancelled ("reversal", "form", "stun"...) through Logic.fireballCancel: stays dark until speed drops below
--   FireballExitSpeed, so a hard reversal cannot relight on the same pass.
function Logic.fireballRelease(state, now: number, S)
	if state.empowered then
		state.postReleaseUntil = now + S.PostReleaseFireball
	end
end
function Logic.fireballCancel(state, reason: string)
	state.cancelLatch = reason
	state.postReleaseUntil, state.fireballUntil, state.fireballDirection = nil, nil, nil
end

-- Airborne re-ignition latch (shared by the owning client and the server; both call these with their own
-- grounded state and their own server-accepted attachment id). Eligibility only: velocity is never touched.
--   set:   a lit Fireball goes dark (expired, cancelled, slow, knocked) while airborne. The id of the
--          accepted attachment held at that moment is remembered (nil = no rope).
--   clear: a supported landing (ground within the walkable slope; a wall graze is not a landing), or, with
--          RequireFreshGrappleForFireballReignition, a DIFFERENT accepted attachment. Holding the same rope,
--          dipping below / re-crossing the threshold, a rejected cast or a duplicate ack never clear it.
--   effect: while set, a dark ball cannot ignite; every other Fireball rule is unchanged.
function Logic.fireballAirLatchUpdate(state, supported: boolean, attachId: number?, S)
	if supported then
		state.airLatch = nil
	elseif state.airLatch and S.RequireFreshGrappleForFireballReignition and attachId ~= nil and attachId ~= state.airLatch.attachId then
		state.airLatch = nil
	end
end
-- attachedAt / now: the attachment counts as "held at the loss" only if it had been attached for at least
-- FireballLatchAttachGrace. The server sees the loss ~0.1-0.2 s late (motion replicates slower than
-- commands), so a rope the client cast right AFTER the loss would otherwise look already-held there and
-- the two sides would disagree about whether it re-arms.
function Logic.fireballAirLatchNote(state, wasLit: boolean, lit: boolean, supported: boolean, attachId: number?, attachedAt: number?, now: number?, S)
	if wasLit and not lit and not supported then
		local held = attachId
		if held and attachedAt and now and S and now - attachedAt < S.FireballLatchAttachGrace then
			held = nil
		end
		state.airLatch = { attachId = held }
	end
end
-- Hard open-space reversal: movement input held more than FireballReversalAngleDeg from WORLD travel for
-- FireballReversalWindow with no wall contact. No input (camera-only yaw) never counts.
function Logic.reversalCheck(state, wish: Vector3, velocity: Vector3, wallRecent: boolean, now: number, S): boolean
	local h = horizontal(velocity)
	local w = horizontal(wish)
	if wallRecent or w.Magnitude < 0.2 or h.Magnitude < 1 or w.Unit:Dot(h.Unit) > math.cos(math.rad(S.FireballReversalAngleDeg)) then
		state.reverseSince = nil
		return false
	end
	state.reverseSince = state.reverseSince or now
	return now - state.reverseSince >= S.FireballReversalWindow
end

-- Super bounce / high jump: a buffered jump while touching a tilted surface (ramp crest, stair seam, edge
-- of a small object) converts a bounded share of the into-surface approach speed upward. Energy-bounded:
-- the horizontal speed pays for the extra height. Below SuperBounceMinSpeed it is an ordinary jump.
function Logic.superBounce(v: Vector3, normal: Vector3, intoSpeed: number, S): Vector3?
	local slope = math.deg(math.acos(math.clamp(normal.Y, -1, 1)))
	if slope < S.SuperBounceMinSlopeDeg or slope > S.SuperBounceMaxSlopeDeg or intoSpeed < S.SuperBounceMinSpeed then
		return nil
	end
	local h = horizontal(v)
	local base = math.max(v.Y, S.JumpSpeed)
	local up = math.min(S.SuperBounceMaxUp, base + S.SuperBounceShare * (intoSpeed - S.SuperBounceMinSpeed) * (1 + math.sin(math.rad(slope))))
	local remaining = math.sqrt(math.max(0, h:Dot(h) - (up * up - base * base)))
	return clampMag(h, remaining) + UP * up
end

-- Wall bounce, resolved by script (balls have zero restitution and friction):
--   vh_out = reflect(vh_in, normal) * WallBounceSpeedRetention     (incoming = pre-impact velocity)
--   away component raised to at least WallBounceNormalImpulse      (velocity floor, m/s)
--   vy_out = max(vy_in, WallBounceUpwardVelocity)                  (target, never lowers a rise)
-- fullNormal (optional): the unflattened contact normal of a sloped wall; a back-leaning face converts
-- WallJumpUpShare x into-speed x normal.Y upward on top of the base launch, bounded by WallJumpUpMax.
-- Travel along the surface is retained (x WallBounceSpeedRetention); outward speed is held in
-- [WallBounceNormalImpulse, WallBounceMaxAway].
function Logic.wallBounceVelocity(vIn: Vector3, normal: Vector3, S, boosted: boolean?, fullNormal: Vector3?): Vector3
	local vh = horizontal(vIn)
	local into = vh:Dot(normal)
	local reflected = if into < 0 then vh - normal * (2 * into) else vh
	local out = reflected * S.WallBounceSpeedRetention
	local away = out:Dot(normal)
	out += normal * (math.clamp(away, S.WallBounceNormalImpulse, S.WallBounceMaxAway) - away)
	local base = if boosted then S.WallBounceAwayUp else S.WallBounceUpwardVelocity
	local slopeBonus = if fullNormal and fullNormal.Y > 0 then S.WallJumpUpShare * math.max(0, -into) * fullNormal.Y else 0
	local up = math.min(S.WallJumpUpMax, math.max(vIn.Y, base + slopeBonus))
	return Vector3.new(out.X, up, out.Z)
end

-- Boop eligibility shared by the attacking client and the server validator: Fireball lit, or a chained
-- boop inside DoubleBoopWindow of this attacker's previous accepted boop while above BoopChainMinSpeed,
-- at most BoopChainMax chained boops since the last Fireball boop. Returns (eligible, chained).
function Logic.boopEligible(fireball: boolean, hSpeed: number, t: number, lastBoopT: number?, chainUsed: number?, S): (boolean, boolean)
	if fireball then
		return true, false
	end
	local ok = lastBoopT ~= nil and t - lastBoopT <= S.DoubleBoopWindow and hSpeed >= S.BoopChainMinSpeed
		and (chainUsed or 0) < S.BoopChainMax
	return ok, ok
end

function Logic.boopRearmRadius(attackerRadius: number, targetRadius: number, S): number
	return attackerRadius + targetRadius + S.BoopHitboxRadius + S.RearmDistanceMargin
end

-- Continuous sphere-vs-sphere contact over one step, both centres moving linearly (a0->a1, b0->b1).
-- R = sum of radii + generosity. Returns the first contact fraction in [0, 1] (0 = overlapping at the
-- start), or nil. Exact for any displacement, so a target crossed between frames cannot be skipped.
function Logic.sweepContact(a0: Vector3, a1: Vector3, b0: Vector3, b1: Vector3, R: number): number?
	local r0 = a0 - b0
	local c = r0:Dot(r0) - R * R
	if c <= 0 then
		return 0
	end
	local d = (a1 - a0) - (b1 - b0)
	local aa = d:Dot(d)
	if aa < 1e-10 then
		return nil
	end
	local bb = 2 * r0:Dot(d)
	local disc = bb * bb - 4 * aa * c
	if disc < 0 then
		return nil
	end
	local t = (-bb - math.sqrt(disc)) / (2 * aa)
	if t < 0 or t > 1 then
		return nil
	end
	return t
end

-- Boop launch from accepted contact geometry (studs). attVel = attacker velocity before contact,
-- attPos / tgtPos = centres at contact, tgtVel = victim velocity now (for the lift target).
--   forward = unit(horizontal attVel); away = unit(horizontal tgtPos - attPos)
--   dir = unit((1 - BoopRadialWeight) * forward + BoopRadialWeight * away)
--   fallbacks: no horizontal speed -> away; coincident centres -> forward; blend nearly cancels -> forward
--   K = min(BoopKnockbackMax, BaseKnockbackForce + BoopSpeedScale * max(0, speed - FireballSpeedThreshold))
--   horizontal targets an outgoing speed along dir (no stacking across multi-boops):
--     add = max(K - along, BoopStackFloor * K), along = horizontal(tgtVel) . dir
--   dv = dir * add + up * max(0, UpwardLiftImpulse - tgtVel.Y)  (vertical targets an outgoing minimum)
-- Fireball eligibility and K use horizontal speed; the direction is always horizontal, so a steep
-- swing aims along its ground track while its vertical speed never counts toward eligibility.
-- kScale (optional) multiplies the horizontal launch speed K for this victim (test dummies: DummyKnockbackScale).
function Logic.boopLaunch(attVel: Vector3, attPos: Vector3, tgtPos: Vector3, tgtVel: Vector3, S, kScale: number?): (Vector3, Vector3, number)
	local vh = horizontal(attVel)
	local speed = vh.Magnitude
	local awayV = horizontal(tgtPos - attPos)
	local fwd = if speed > S.FireballSpeedThreshold * 0.03 then vh / speed else nil
	local away = if awayV.Magnitude > 0.05 then awayV.Unit else nil
	local w = S.BoopRadialWeight
	local dir
	if fwd and away then
		local blend = fwd * (1 - w) + away * w
		dir = if blend.Magnitude > 0.2 then blend.Unit else fwd
	else
		dir = fwd or away or Vector3.xAxis
	end
	local K = math.min(S.BoopKnockbackMax, S.BaseKnockbackForce + S.BoopSpeedScale * math.max(0, speed - S.FireballSpeedThreshold)) * (kScale or 1)
	local lift = math.max(0, S.UpwardLiftImpulse - tgtVel.Y)
	-- a second / third boop on a ball already flying along dir tops it up to K instead of adding K again, so
	-- every boop in a chain launches the same way (a small floor keeps each hit visible)
	local along = horizontal(tgtVel):Dot(dir)
	local add = math.max(K - along, S.BoopStackFloor * K)
	return dir * add + UP * lift, dir, K
end

-- Toll Drop ledge recovery trajectory: a surge phase that carries forward and slightly up, then a
-- fast descent that keeps carrying forward until the bounded horizontal reach is used up.
function Logic.recoveryVelocity(phase: string, dir: Vector3, traveled: number, S): Vector3
	if phase == "surge" then
		return dir * S.SlamRecoverSurgeSpeed + UP * S.SlamRecoverSurgeUp
	end
	local fwd = if traveled < S.SlamRecoverReach then S.SlamRecoverDescentForward else 0
	return dir * fwd + UP * S.SlamDescentSpeed
end

-- Sweeps the ball (radius x 0.98) along the recovery trajectory. Valid only if the path first touches
-- an upward-facing surface; a sidewall hit or no landing within reach rejects. No height requirement
-- applies to the landing surface (that would recreate the original bug).
function Logic.recoveryCheck(pos: Vector3, dir: Vector3, radius: number, params: RaycastParams, S)
	local step = 1 / 30
	local p = pos
	local t = 0
	local traveled = 0
	local maxT = S.SlamRecoverSurgeTime + S.SlamRecoverMaxDescentTime
	local cosMax = math.cos(math.rad(S.MaxWalkSlopeDeg))
	while t < maxT do
		local phase = if t < S.SlamRecoverSurgeTime then "surge" else "descent"
		local delta = Logic.recoveryVelocity(phase, dir, traveled, S) * step
		local hDelta = horizontal(delta)
		local hd = hDelta.Magnitude
		if traveled + hd > S.SlamRecoverReach then
			local allowed = math.max(0, S.SlamRecoverReach - traveled)
			delta = Vector3.new(0, delta.Y, 0) + (if hd > 1e-6 then hDelta * (allowed / hd) else Vector3.zero)
			hd = allowed
		end
		local res = workspace:Spherecast(p, radius * 0.98, delta, params)
		if res then
			local frac = res.Distance / math.max(delta.Magnitude, 1e-6)
			local travelAtHit = traveled + hd * frac
			if res.Normal.Y >= cosMax then
				return { ok = true, landing = res.Position, travel = travelAtHit, time = t + step * frac, reason = "ok" }
			end
			return { ok = false, travel = travelAtHit, reason = "blocked" }
		end
		p += delta
		traveled += hd
		t += step
	end
	return { ok = false, travel = traveled, reason = "noLanding" }
end

-- Empowered roll with hysteresis on horizontal (qualifying travel) speed.
function Logic.empoweredNext(current: boolean, horizontalSpeed: number, form: string, S): boolean
	if form ~= "Roll" then
		return false
	end
	if current then
		return horizontalSpeed >= S.FireballExitSpeed
	end
	return horizontalSpeed >= S.FireballSpeedThreshold
end

-- Slam clearance rule. clearance is in studs from collider bottom along gravity to valid ground,
-- or nil when no ground exists within SlamProbeMax (void): no ground -> rejected.
function Logic.wallFireball(state, velocity, pos, form, S, params, now): (boolean, string)
	local h = horizontal(velocity)
	if form ~= "Roll" then
		state.fireballDirection, state.fireballUntil, state.postReleaseUntil = nil, nil, nil
		return false, "form"
	end
	if state.cancelLatch then
		if h.Magnitude < S.FireballExitSpeed then
			state.cancelLatch = nil
		else
			return false, tostring(state.cancelLatch)
		end
	end
	if state.postReleaseUntil then
		if now < state.postReleaseUntil then
			return true, "postRelease"
		end
		-- window over: the release window is a minimum, not a time limit. A ball that is still at or above
		-- FireballExitSpeed simply stays lit on speed (same hysteresis as any speed-lit Fireball) for as long as
		-- it keeps that speed; below it, Fireball goes out normally. (Previously it was forced out here even at
		-- full speed, so a held Fireball always died 1.5 s after letting go of the grapple.)
		state.postReleaseUntil = nil
		state.fireballDirection, state.fireballUntil = nil, nil
		if h.Magnitude >= S.FireballExitSpeed then
			state.fireballDirection = h.Unit
			return true, "speed"
		end
		return false, "expired"
	end
	if not state.empowered and state.airLatch then
		-- went dark in the air: no relight until a supported landing or a fresh accepted attachment
		state.fireballDirection, state.fireballUntil = nil, nil
		return false, "airLatch"
	end
	if Logic.empoweredNext(state.empowered, h.Magnitude, form, S) then
		state.fireballDirection = h.Unit
		state.fireballUntil = nil
		return true, "speed"
	end
	if state.empowered then
		if state.fireballDirection then
			local wall = Logic.wallProbe(pos, Logic.formRadius(form, S), state.fireballDirection, params, S.WallBounceMaxDist)
			state.fireballDirection = nil
			if wall then state.fireballUntil = now + S.FireballWallGrace end
		end
		if state.fireballUntil ~= nil and now < state.fireballUntil then
			return true, "wallGrace"
		end
	end
	state.fireballDirection, state.fireballUntil = nil, nil
	if state.empowered and state.reverseSince ~= nil and now - state.reverseSince <= S.FireballReversalWindow + 0.3 then
		-- the reversal brake took the ball below the exit speed before FireballReversalWindow elapsed:
		-- the cause is the reversal, so record it (and latch) once instead of reporting "slow"
		state.reverseSince = nil
		return false, "reversal"
	end
	return false, "slow"
end

function Logic.slamClearanceOk(clearance: number?, S): (boolean, string)
	if clearance == nil then
		return false, "noGround"
	end
	if clearance < S.SlamMinClearance then
		return false, "clearance"
	end
	return true, "ok"
end

-- Point probe straight down from the collider centre: clearance = distance from collider bottom to ground.
function Logic.probe(origin: Vector3, radius: number, params: RaycastParams, extra: number)
	local res = workspace:Raycast(origin, Vector3.new(0, -(radius + extra), 0), params)
	if not res then
		return nil
	end
	return { clearance = (origin.Y - res.Position.Y) - radius, normal = res.Normal, position = res.Position, instance = res.Instance }
end

-- Sphere probe for grounded state (catches edges the centre ray would miss).
function Logic.groundProbe(origin: Vector3, radius: number, params: RaycastParams, extra: number)
	local lift = radius * 0.1
	local r = radius * 0.9
	local res = workspace:Spherecast(origin + UP * lift, r, Vector3.new(0, -(lift + radius * 0.1 + extra), 0), params)
	if not res then
		return nil
	end
	return { gap = res.Distance - lift - radius * 0.1, normal = res.Normal, position = res.Position, instance = res.Instance }
end

function Logic.formRadius(form: string, S): number
	return (if form == "Roll" then S.RollDiameter else S.WalkDiameter) * 0.5
end

-- Per-form density so assembly mass is identical in both forms.
local densityCache: { [string]: number } = {}
function Logic.formPhysics(form: string, S): PhysicalProperties
	local d = if form == "Roll" then S.RollDiameter else S.WalkDiameter
	local cacheKey = string.format("%s:%.4f:%.2f", form, d, S.FighterMass)
	local density = densityCache[cacheKey]
	if not density then
		local p = Instance.new("Part")
		p.Shape = Enum.PartType.Ball
		p.Size = Vector3.one * d
		p.CustomPhysicalProperties = PhysicalProperties.new(1, 0, 0, 100, 100)
		local ok, mass = pcall(function()
			return p:GetMass()
		end)
		p:Destroy()
		if not ok or mass <= 0 then
			mass = (4 / 3) * math.pi * (d * 0.5) ^ 3
		end
		density = math.clamp(S.FighterMass / mass, 0.01, 100)
		densityCache[cacheKey] = density
	end
	return PhysicalProperties.new(density, 0, 0, 100, 100)
end

-- Exact clearance check for a sphere of `radius` at `center` against world geometry.
function Logic.fits(center: Vector3, radius: number, probe: BasePart, params: OverlapParams, S): boolean
	local d = 2 * (radius - S.FitEpsilon)
	probe.Size = Vector3.new(d, d, d)
	probe.CFrame = CFrame.new(center)
	return #workspace:GetPartsInPart(probe, params) == 0
end

-- Segment against a closed vertical cylinder. Clip height first so a diagonal overflight stays clear.
function Logic.crossesHazard(a: Vector3, b: Vector3, center: Vector3, radius: number, bottom: number, top: number): boolean
	local start = a - center
	local delta = b - a
	local lo, hi = 0, 1
	if math.abs(delta.Y) < 1e-6 then
		if start.Y < bottom or start.Y > top then return false end
	else
		local t1, t2 = (bottom - start.Y) / delta.Y, (top - start.Y) / delta.Y
		lo = math.max(lo, math.min(t1, t2))
		hi = math.min(hi, math.max(t1, t2))
		if lo > hi then return false end
	end
	local length2 = delta.X^2 + delta.Z^2
	local t = if length2 > 1e-9 then math.clamp(-(start.X * delta.X + start.Z * delta.Z) / length2, lo, hi) else lo
	return (start.X + t * delta.X)^2 + (start.Z + t * delta.Z)^2 <= radius^2
end

return Logic
