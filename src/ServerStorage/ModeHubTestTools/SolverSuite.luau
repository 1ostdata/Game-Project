-- Studio test tooling only (temporary): numerical checks of the SHARED solver (MovementLogic) at fixed
-- step rates. Pure integration p += v*dt (no Roblox physics), gravity applied explicitly where relevant.
return function(Logic, rates)
	local Config = Logic.Config
	local S, K = Config.S, 3.57
	local UP = Vector3.yAxis
	local out = {}
	local function line(s) table.insert(out, s) end
	local function m(x) return x / K end
	for _, hz in rates do
		local dt = 1 / hz
		line(string.format("== %d Hz (dt %.4f s)", hz, dt))
		-- R1 ground orbit at the ordinary floor (6 m) and a close cast (2.4 m), 20 m/s, 3 s, no drive
		for _, R in { 6, 2.4 } do
			local anchor = Vector3.zero
			local p = Vector3.new(R * K, 0, 0)
			local v = Vector3.new(0, 0, 20 * K)
			local len = R * K
			local maxErr, minSpeed, maxSpeed = 0, math.huge, 0
			for _ = 1, math.floor(3 / dt) do
				v = Logic.grappleStep(v, p, anchor, len, dt, S, true)
				p += v * dt
				local err = math.abs((p - anchor).Magnitude - len)
				maxErr = math.max(maxErr, err)
				minSpeed = math.min(minSpeed, v.Magnitude); maxSpeed = math.max(maxSpeed, v.Magnitude)
			end
			local rel = Logic.releaseVelocity(v, p, anchor)
			local n = (p - anchor).Unit
			line(string.format("R1 orbit r=%.1f m @20 m/s 3 s: rope-length error max %.4f m; speed %.3f..%.3f m/s; release speed %.3f m/s, radial %.4f m/s",
				R, m(maxErr), m(minSpeed), m(maxSpeed), m(rel.Magnitude), m(rel:Dot(n))))
		end
		-- R2 low-anchor suspension: anchor 2.5 m above, ball hanging with 5 m/s sideways, gravity 17.5, 2 s
		do
			local anchor = Vector3.new(0, 2.5 * K, 0)
			local len = 2.5 * K
			local p = Vector3.zero
			local v = Vector3.new(5 * K, 0, 0)
			local maxStretch, minD, outward = 0, math.huge, 0
			local e0 = 0.5 * v:Dot(v) + S.FighterGravity * p.Y
			local passes, lastSide = 0, 1
			for _ = 1, math.floor(2 / dt) do
				v -= UP * S.FighterGravity * dt
				v = Logic.grappleStep(v, p, anchor, len, dt, S, true)
				p += v * dt
				local d = (p - anchor).Magnitude
				maxStretch = math.max(maxStretch, d - len); minD = math.min(minD, d)
				local side = if p.X >= 0 then 1 else -1
				if side ~= lastSide then passes += 1; lastSide = side end
			end
			local e1 = 0.5 * v:Dot(v) + S.FighterGravity * p.Y
			line(string.format("R2 low anchor (2.5 m) hang, 5 m/s sideways, 2 s: peak stretch %.4f m, min distance %.3f m (slack ok), passes underneath %d, energy change %+.2f%%",
				m(maxStretch), m(minD), passes, (e1 - e0) / e0 * 100))
		end
		-- R3 slack -> taut catch at 6 m moving straight out at 8 m/s with 4 m/s sideways: no ejection / no gain
		do
			local anchor = Vector3.zero
			local len = 6 * K
			local p = Vector3.new(5.5 * K, 0, 0)
			local v = Vector3.new(8 * K, 0, 4 * K)
			local maxD, maxSpeed = 0, 0
			for _ = 1, math.floor(1 / dt) do
				v = Logic.grappleStep(v, p, anchor, len, dt, S, true)
				p += v * dt
				maxD = math.max(maxD, (p - anchor).Magnitude); maxSpeed = math.max(maxSpeed, v.Magnitude)
			end
			line(string.format("R3 slack->taut catch: max distance %.3f m (len 6), max speed %.3f m/s (tangential in 4.00), outward speed after %.3f m/s",
				m(maxD), m(maxSpeed), m(v:Dot((p - anchor).Unit))))
		end
		-- D1 drag from 15 m/s, no input, 1 s: ground coast vs airborne decay (gravity ignored for horizontal)
		do
			local vg = Vector3.new(15 * K, 0, 0)
			local va = vg
			for _ = 1, math.floor(1 / dt) do
				vg = Logic.stepRoll(vg, Vector3.zero, true, UP, dt, S)
				va = Logic.stepRoll(va, Vector3.zero, false, UP, dt, S)
			end
			line(string.format("D1 15 m/s no input 1 s: ground %.3f m/s, air %.3f m/s", m(vg.Magnitude), m(Vector3.new(va.X, 0, va.Z).Magnitude)))
		end
		-- F1 post-release Fireball: lit at release, then speed below exit; extinguish time vs 1.5 s
		do
			local st = { empowered = true }
			local t = 0
			Logic.fireballRelease(st, t, S)
			local offT
			local slow = Vector3.new(11 * K, 0, 0)
			while t < 3 do
				t += dt
				local lit = Logic.wallFireball(st, slow, Vector3.zero, "Roll", S, nil, t)
				st.empowered = lit
				if not lit and not offT then offT = t end
			end
			local st2 = { empowered = false }
			Logic.fireballRelease(st2, 0, S)
			line(string.format("F1 lit release then 11 m/s: Fireball off at %.4f s (target 1.5, step %.4f); unlit release grants window: %s",
				offT or -1, dt, tostring(st2.postReleaseUntil ~= nil)))
		end
		-- F2 steering: broad curve (input 60 deg off travel), hard reversal (180), camera-only (no input)
		do
			local function run(wishFn)
				local st = { empowered = true }
				local v = Vector3.new(16 * K, 0, 0)
				local t = 0
				local cancelAt
				for _ = 1, math.floor(1 / dt) do
					t += dt
					local w = wishFn(v)
					if st.empowered and Logic.reversalCheck(st, w, v, false, t, S) then
						Logic.fireballCancel(st, "reversal"); cancelAt = cancelAt or t
					end
					if w.Magnitude > 0.01 then
						v = Logic.groundDrive(Logic.horizontal(v), w, dt, S, function(speed) return speed end, true)
					end
					local lit, why = Logic.wallFireball(st, v, Vector3.zero, "Roll", S, nil, t)
					if st.empowered and not lit and why == "reversal" then cancelAt = cancelAt or t end
					st.empowered = lit
				end
				return cancelAt, st.empowered, m(v.Magnitude)
			end
			local c1, l1, s1 = run(function(v) local h = v.Unit return (CFrame.Angles(0, math.rad(60), 0) * h) end)
			local c2, l2, s2 = run(function(v) return -Vector3.xAxis end)
			local c3, l3, s3 = run(function() return Vector3.zero end)
			line(string.format("F2 broad curve: cancel %s, lit at 1 s %s | hard reversal: cancel at %s s (window %.2f), lit %s, speed %.2f | camera-only yaw (no input): cancel %s, lit %s",
				tostring(c1), tostring(l1), c2 and string.format("%.3f", c2) or "never", S.FireballReversalWindow, tostring(l2), s2, tostring(c3), tostring(l3)))
		end
		-- G1 grapple deadline: attach at t=0.1 (claw), release step vs attach + 5 s
		do
			local attachAt = 0.1
			local deadline = attachAt + S.GrappleMaxTime
			local t, rel = 0, nil
			while t < 7 do
				t += dt
				if t >= deadline and not rel then rel = t end
			end
			line(string.format("G1 deadline: attach %.2f s, released at %.4f s (attach + %.4f s; one step = %.4f)", attachAt, rel, rel - attachAt, dt))
		end
	end
	-- rate-independent closed forms
	local n = Vector3.new(-1, 0, 0)
	local function fmtv(v) return string.format("(%.2f, %.2f, %.2f) |h| %.2f", m(v.X), m(v.Y), m(v.Z), m(Vector3.new(v.X, 0, v.Z).Magnitude)) end
	line("W1 flat wall 10 m/s head-on: " .. fmtv(Logic.wallBounceVelocity(Vector3.new(10 * K, 0, 0), n, S, false)))
	line("W2 flat wall S-boosted from rest: " .. fmtv(Logic.wallBounceVelocity(Vector3.zero, n, S, true)))
	line("W3 angled 30 deg approach 12 m/s: " .. fmtv(Logic.wallBounceVelocity(Vector3.new(math.cos(math.rad(30)), 0, math.sin(math.rad(30))) * 12 * K, n, S, false)))
	local sloped = Vector3.new(-math.cos(math.rad(25)), math.sin(math.rad(25)), 0)
	line("W4 sloped (25 deg back-lean) 12 m/s: " .. fmtv(Logic.wallBounceVelocity(Vector3.new(12 * K, 0, 0), n, S, false, sloped)) .. "; 6 m/s: " .. fmtv(Logic.wallBounceVelocity(Vector3.new(6 * K, 0, 0), n, S, false, sloped)))
	local cn = (Vector3.new(-1, 0, 0) + Vector3.new(0, 0, -1)).Unit
	line("W5 corner (two faces, combined normal) 12 m/s diagonal: " .. fmtv(Logic.wallBounceVelocity(Vector3.new(1, 0, 1).Unit * 12 * K, cn, S, false)))
	for _, sp in { 4, 8, 10, 14, 18, 20 } do
		local nn = Vector3.new(-math.sin(math.rad(30)), math.cos(math.rad(30)), 0)
		local v = Vector3.new(sp * K, 0, 0)
		local into = -v:Dot(nn)
		local sb = Logic.superBounce(v, nn, into, S)
		line(string.format("SB 30 deg surface, approach %d m/s (into %.2f): %s", sp, m(into), sb and fmtv(sb) or "no bonus (ordinary jump)"))
	end
	return table.concat(out, "\n")
end
