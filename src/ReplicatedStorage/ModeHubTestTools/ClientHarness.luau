-- Studio test tooling only (temporary): client-side trial drivers. Inputs go through ClientTest
-- (setMove / setYaw / press), i.e. the normal controller path; hold/release only places the ball.
local RunService = game:GetService("RunService")
return function()
	local f = game.ReplicatedStorage.ModeHub:WaitForChild("ClientTest", 10)
	local K = 3.57
	local O = Vector3.new(1600, 100, 0)
	local H = {}
	shared.H = H
	H.f, H.K, H.O = f, K, O
	function H.P(x, y, z) return O + Vector3.new(x * K, y * K, z * K) end
	function H.sm(p) return (p - O) / K end
	function H.root() local mm = workspace.ModeHub.Fighters:FindFirstChild("Fighter_" .. game.Players.LocalPlayer.UserId) return mm and mm:FindFirstChild("Root") end
	function H.yawFor(d) return math.deg(math.atan2(-d.X, -d.Z)) end
	function H.enterSandbox()
		local kiosk
		for _, d in workspace.ModeHub:GetDescendants() do if d:IsA("BasePart") and d:GetAttribute("Interact") == "Sandbox" then kiosk = d end end
		f:Invoke("lockInput", true)
		f:Invoke("hold", kiosk.Position + Vector3.new(0, 0, 3 * K)); f:Invoke("release"); task.wait(0.3)
		f:Invoke("hub", "Interact", { target = kiosk }); task.wait(2.5)
		return f:Invoke("status").location
	end
	function H.targetRoot(name)
		local mm = workspace.ModeHub.TestActors:FindFirstChild(name) or workspace.ModeHub.Fighters:FindFirstChild(name)
		return mm and mm:FindFirstChild("Root")
	end
	function H.events(since, pat)
		local out = {}
		for _, e in f:Invoke("events", since) do if not pat or tostring(e.kind):find(pat) then table.insert(out, e) end end
		return out
	end
	function H.throttle(ms)
		if H.burn then H.burn:Disconnect(); H.burn = nil end
		if ms and ms > 0 then
			H.burn = RunService.Heartbeat:Connect(function() local t = os.clock() while os.clock() - t < ms / 1000 do end end)
		end
	end
	function H.driveBy(zLane, aim, opts)
		opts = opts or {}
		f:Invoke("setMove", nil)
		f:Invoke("hold", H.P(opts.startX or 19, 1.11, zLane)); f:Invoke("release"); task.wait(0.8)
		f:Invoke("setYaw", H.yawFor(Vector3.new(1, 0, 0)))
		local t0 = os.clock()
		f:Invoke("press", "GrappleDown", H.P(40, 1.1, zLane))
		f:Invoke("setMove", Vector2.new(0, 1))
		local phase, tFlip = 0, nil
		local T = H.P(aim.X, 1.1, aim.Z)
		while os.clock() - t0 < (opts.maxT or 5) do
			RunService.PostSimulation:Wait()
			local r = H.root(); if not r then break end
			local p = r.Position
			if phase == 0 and (p.X - O.X) / K >= 38.6 then
				phase = 1; tFlip = os.clock()
				f:Invoke("setYaw", H.yawFor(Vector3.new(T.X - p.X, 0, T.Z - p.Z).Unit))
			elseif phase == 1 and os.clock() > tFlip + 0.1 then
				phase = 2; f:Invoke("press", "GrappleUp")
				if opts.onRelease then opts.onRelease() end
			elseif phase == 2 then
				if opts.frame and opts.frame(r) == "stop" then break end
			end
		end
		f:Invoke("setMove", nil)
	end
	-- One drive-by. Records the attacker path (for swept ground truth) and the local / server outcome.
	function H.boopTrial(zLane, targetName, label, opts)
		opts = opts or {}
		task.wait(opts.pre or 2.5)
		local tRoot = H.targetRoot(targetName)
		local tgt = H.sm(tRoot.Position)
		local aim = opts.aimAt or Vector3.new(tgt.X, 0, tgt.Z)
		if opts.lateral then
			local from = Vector3.new(38.6, 0, zLane)
			local d = (aim - from).Unit
			local perp = Vector3.new(-d.Z, 0, d.X)
			aim = aim + perp * opts.lateral
			aim = from + (aim - from).Unit * ((aim - from).Magnitude + 10)
		end
		local tContact, tConfirm, tMoveP, hBefore, hAfter, minD, fwdAt = nil, nil, nil, nil, nil, 99, nil
		local worldBoops, worldDir = 0, nil
		local c2 = game.ReplicatedStorage.ModeHub.Remotes.WorldEvent.OnClientEvent:Connect(function(kind, data)
			if kind == "Boop" and data.victim == tRoot.Parent then worldBoops += 1; worldDir = data.dir; tConfirm = tConfirm or os.clock() end
		end)
		local ev0 = f:Invoke("clock")
		local p0 = tRoot.Position
		local path = {}
		local frames, t0f = 0, nil
		H.driveBy(zLane, aim, { maxT = 6, onRelease = opts.onRelease, frame = function(r)
			frames += 1; t0f = t0f or os.clock()
			local p = r.Position
			local v = r.AssemblyLinearVelocity
			table.insert(path, { a = p, b = tRoot.Position })
			local h = Vector3.new(v.X, 0, v.Z).Magnitude / K
			local dp = tRoot.Position
			local dist = (p - dp).Magnitude / K
			minD = math.min(minD, dist)
			if not tContact and dist <= 2.45 then tContact = os.clock(); hBefore = hBefore or h; fwdAt = fwdAt or Vector3.new(v.X, 0, v.Z).Unit end
			if not tMoveP and (dp - p0).Magnitude / K > 0.15 then tMoveP = os.clock() end
			if not fwdAt and minD < 4.5 then fwdAt = Vector3.new(v.X, 0, v.Z).Unit; hBefore = h end
			if not hAfter and tContact and os.clock() - tContact > 0.25 then hAfter = h end
			if (tContact and os.clock() - tContact > (opts.after or 0.9)) or (not tContact and minD < 5 and dist > minD + 6) then return "stop" end
			if opts.frame then return opts.frame(r) end
		end })
		c2:Disconnect()
		task.wait(0.35)
		local c, rej, tCue, tRes = {}, "", nil, nil
		for _, e in H.events(ev0) do
			local k = tostring(e.kind); c[k] = (c[k] or 0) + 1
			if k == "BoopPredicted" and e.data.target == tRoot.Parent.Name then tCue = tCue or e.t; c.cueOnTarget = (c.cueOnTarget or 0) + 1 end
			if k == "BoopResult" then tRes = tRes or e.t; if not e.data.ok then rej ..= tostring(e.data.reason) .. " " end end
		end
		-- swept ground truth over consecutive recorded frames (relative motion, reach 2.45 m + 0.3 m lookahead band)
		local sweptHit, endpointHit, borderline = false, false, false
		for i = 1, #path - 1 do
			local a0, a1, b0, b1 = path[i].a, path[i + 1].a, path[i].b, path[i + 1].b
			local r0 = (a0 - b0) / K
			local d = ((a1 - a0) - (b1 - b0)) / K
			local dd = d:Dot(d)
			local tt = if dd > 1e-9 then math.clamp(-r0:Dot(d) / dd, 0, 1) else 0
			local mind = (r0 + d * tt).Magnitude
			if mind <= 2.40 then sweptHit = true end
			if mind > 2.40 and mind <= 2.50 then borderline = true end
			if ((a1 - b1) / K).Magnitude <= 2.45 or ((a0 - b0) / K).Magnitude <= 2.45 then endpointHit = true end
		end
		local cs = {} for k, v in c do if tostring(k):find("Boop") then table.insert(cs, k .. "=" .. v) end end table.sort(cs)
		local ang = "-"
		if worldDir and fwdAt then
			local wd = Vector3.new(worldDir.X, 0, worldDir.Z).Unit
			local side = fwdAt:Cross(wd).Y
			ang = string.format("%.0f deg %s", math.deg(math.acos(math.clamp(wd:Dot(fwdAt), -1, 1))), side > 0 and "left" or "right")
		end
		local fps = (t0f and frames > 1) and frames / math.max(os.clock() - t0f, 1e-3) or 0
		local function ms(a, ref) ref = ref or tContact; return a and ref and string.format("%+.0f ms", (a - ref) * 1000) or "none" end
		H.last = { worldBoops = worldBoops, counts = c, rej = rej, minD = minD, cue = (c.cueOnTarget or 0) > 0, sweptHit = sweptHit, endpointHit = endpointHit, borderline = borderline, fps = fps }
		return string.format("%s [%.0f fps]: speed %s, min sampled dist %.2f m, swept-hit %s, endpoint-hit %s | cue %s (n=%d), result %s, confirm %s, victim moves %s | launches %d | carry ratio %s | launch %s | %s %s",
			label, fps, hBefore and string.format("%.2f", hBefore) or "-", minD, tostring(sweptHit), tostring(endpointHit), ms(tCue), c.cueOnTarget or 0, ms(tRes), ms(tConfirm), ms(tMoveP), worldBoops,
			(hAfter and hBefore) and string.format("%.3f", hAfter / hBefore) or "-", ang, table.concat(cs, ","), rej)
	end
	-- W&S chase (video 2:40): launch at the target in Fireball holding W; after each local hit hold S for
	-- opts.brake s (the speed check), then W steering straight at the target again. opts.max stops after N cues.
	function H.chase(targetName, opts)
		opts = opts or {}
		local brakeT, window, speed = opts.brake or 0.25, opts.window or 1.6, opts.speed or 19
		local tRoot = H.targetRoot(targetName)
		local tp = H.sm(tRoot.Position)
		local start = tp - Vector3.new(opts.run or 22, 0, 0)
		f:Invoke("setMove", nil)
		f:Invoke("hold", H.P(start.X, 1.11, start.Z)); task.wait(0.3)
		f:Invoke("setYaw", H.yawFor(Vector3.new(1, 0, 0)))
		local ev0 = f:Invoke("clock")
		local world = {}
		local c2 = game.ReplicatedStorage.ModeHub.Remotes.WorldEvent.OnClientEvent:Connect(function(kind, data)
			if kind == "Boop" and data.victim == tRoot.Parent then table.insert(world, os.clock()) end
		end)
		f:Invoke("release", Vector3.new(speed, 0, 0)); f:Invoke("setMove", Vector2.new(0, 1))
		local seen, lastHit, mode, t0 = 0, nil, "in", os.clock()
		local frames, minClose = 0, 99
		while os.clock() - t0 < (opts.maxT or 5) do
			RunService.PostSimulation:Wait()
			frames += 1
			local r = H.root(); if not r then break end
			local ev = H.events(ev0, "BoopPredicted")
			if #ev > seen then seen = #ev; lastHit = os.clock(); mode = "brake"; f:Invoke("setMove", Vector2.new(0, -1)) end
			if mode == "brake" and os.clock() - lastHit > brakeT then mode = "chase"; f:Invoke("setMove", Vector2.new(0, 1)) end
			if mode ~= "brake" then
				-- aim where the player sees the ball: replicated root + the controller's struck-ball lead
				local lead = f:Invoke("leadDebug")[tRoot.Parent.Name]
				local d = tRoot.Position + (lead and lead.off or Vector3.zero) - r.Position
				if Vector3.new(d.X, 0, d.Z).Magnitude > 0.1 then f:Invoke("setYaw", H.yawFor(Vector3.new(d.X, 0, d.Z).Unit)) end
			end
			if lastHit and os.clock() - lastHit > window then break end
			if opts.max and seen >= opts.max and os.clock() - lastHit > 0.3 then break end
		end
		f:Invoke("setMove", nil)
		task.wait(0.4)
		c2:Disconnect()
		local lines, cues, oks, rej, lat, cueT, gaps, prevCue = {}, 0, 0, {}, {}, {}, {}, nil
		for _, e in H.events(ev0) do
			local k = tostring(e.kind)
			if k == "BoopPredicted" then
				cues += 1; cueT[e.data.hitId] = e.t
				if prevCue then table.insert(gaps, math.floor((e.t - prevCue) * 1000 + 0.5)) end
				prevCue = e.t
				table.insert(lines, string.format("%.2f cue %.1f", e.t - ev0, e.data.h_ms or -1))
			end
			if k == "BoopResult" then
				if e.data.ok then oks += 1 else table.insert(rej, tostring(e.data.reason)) end
				if cueT[e.data.hitId] then table.insert(lat, math.floor((e.t - cueT[e.data.hitId]) * 1000 + 0.5)) end
				table.insert(lines, string.format("%.2f res %s", e.t - ev0, e.data.ok and "ok" or tostring(e.data.reason)))
			end
			if k == "Fireball" then table.insert(lines, string.format("%.2f FB %s", e.t - ev0, tostring(e.data.on))) end
		end
		return { cues = cues, oks = oks, world = #world, rej = rej, lat = lat, gaps = gaps, log = table.concat(lines, " | ") }
	end
	function H.orbit(seconds, r0)
		f:Invoke("setMove", nil); f:Invoke("press", "GrappleUp")
		task.wait(2.3)
		local a0 = math.rad(200)
		f:Invoke("hold", H.P(20 + r0 * math.cos(a0), 1.11, 24 + r0 * math.sin(a0))); f:Invoke("release"); task.wait(0.5)
		local ev0 = f:Invoke("clock")
		local anchorPt = H.P(20 + 0.5 * math.cos(a0), 1.1, 24 + 0.5 * math.sin(a0))
		local function tan(p) local a = math.atan2(p.Z - anchorPt.Z, p.X - anchorPt.X) return Vector3.new(math.sin(a), 0, -math.cos(a)) end
		f:Invoke("setYaw", H.yawFor(tan(H.root().Position)))
		f:Invoke("press", "GrappleDown", anchorPt)
		f:Invoke("setMove", Vector2.new(0, 1))
		local t0 = os.clock()
		while os.clock() - t0 < seconds do
			RunService.PostSimulation:Wait()
			local r = H.root(); if not r then break end
			f:Invoke("setYaw", H.yawFor(tan(r.Position)))
		end
		f:Invoke("setMove", nil); f:Invoke("press", "GrappleUp")
		task.wait(0.4)
		local lines = {}
		for _, e in H.events(ev0) do
			local k = tostring(e.kind)
			if k:find("Boop") then table.insert(lines, string.format("%.2f %s %s %s", e.t - ev0, k, tostring(e.data.target or e.data.hitId), tostring(e.data.reason or ""))) end
		end
		return table.concat(lines, " | ")
	end
	return H
end
