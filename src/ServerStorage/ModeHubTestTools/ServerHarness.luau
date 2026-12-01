-- Studio test tooling only (temporary): server-side scenario helpers for the boop / tether / wall tests.
local RunService = game:GetService("RunService")
return function()
	local f = game.ServerStorage.ModeHubServerTest
	local K, O = 3.57, Vector3.new(1600, 100, 0)
	local SV = {}
	shared.SV = SV
	SV.f, SV.K, SV.O = f, K, O
	function SV.events(since, pat)
		local out = {}
		for _, e in f:Invoke("events") do if (e.t or 0) >= (since or 0) and (not pat or tostring(e.kind):find(pat)) then table.insert(out, e) end end
		return out
	end
	function SV.fmt(e)
		local s = string.format("%.3f %s", e.t or 0, tostring(e.kind))
		for kk, vv in (e.data or {}) do if type(vv) ~= "table" then s ..= " " .. kk .. "=" .. (type(vv) == "number" and string.format("%.2f", vv) or tostring(vv)) end end
		return s
	end
	function SV.place(x, z, y, name) f:Invoke("placeBot", name or "Vic", O + Vector3.new(x, y or 1.15, z) * K) end
	function SV.armVictim(from, push, timeout)
		local armT = os.clock()
		task.spawn(function()
			while os.clock() - armT < (timeout or 15) do
				task.wait()
				if #SV.events(armT, "DebugHold") > 0 then
					task.wait(1.1)
					f:Invoke("placeBot", "Vic", O + (from or Vector3.new(2, 1.15, 20)) * K)
					task.wait(0.1)
					f:Invoke("pushBot", "Vic", push or Vector3.new(19, 0, 0))
					return
				end
			end
		end)
	end
	SV.autoReset = true
	task.spawn(function()
		local last = os.clock()
		while SV.autoReset do
			task.wait(0.05)
			if #SV.events(last, "DebugHold") > 0 then
				last = os.clock()
				if SV.resetOnHold ~= false then f:Invoke("resetDummies") end
			end
		end
	end)
	function SV.doubleBoop(mode)
		local res = { mode = mode }
		local C = Vector3.new(19.53, 0, 23.83)
		local spot = C + Vector3.new(math.cos(math.rad(20)), 0, math.sin(math.rad(20))) * 2.6
		local t0 = os.clock()
		local placed, tPlace, t1
		while os.clock() - t0 < 14 do
			RunService.Heartbeat:Wait()
			local me = workspace.ModeHub.Fighters:FindFirstChild("Fighter_469973490")
			if not me then break end
			local r = me.Root
			local p = (r.Position - O) / K
			local v = r.AssemblyLinearVelocity / K
			local h = Vector3.new(v.X, 0, v.Z).Magnitude
			local ang = math.deg(math.atan2(p.Z - C.Z, p.X - C.X)) % 360
			if not placed and h >= 17.5 and math.abs(((ang - 200) + 180) % 360 - 180) < 20 then
				SV.place(spot.X, spot.Z); placed = true; tPlace = os.clock()
			end
			if placed and not t1 then
				for _, e in SV.events(tPlace, "^Boop$") do if tostring(e.data.victim):find("F%-") then t1 = e.t end end
			end
			if t1 then
				local dt = os.clock() - t1
				if mode == "relap" and not res.replaced and dt >= 0.25 then SV.place(spot.X, spot.Z); res.replaced = os.clock() - t1 end
				if mode == "early" and not res.replaced and dt >= 0.12 then
					local hd = Vector3.new(v.X, 0, v.Z).Unit
					local ahead = p + hd * 4.0
					SV.place(ahead.X, ahead.Z); res.replaced = os.clock() - t1
				end
				if mode == "overlap" and dt <= 1.6 then
					local bot = workspace.ModeHub.Fighters:FindFirstChild("Fighter_-1")
					if bot then bot.Root.AssemblyLinearVelocity = Vector3.zero; bot.Root.CFrame = CFrame.new(r.Position) end
				end
				if dt > 2.0 then break end
			end
		end
		local boops = {}
		for _, e in SV.events(tPlace or t0, "Boop") do table.insert(boops, SV.fmt(e)) end
		res.boops = boops
		SV.place(2, 30)
		SV.lastDouble = res
		return res
	end
	if not workspace.ModeHub.Fighters:FindFirstChild("Fighter_-1") then
		f:Invoke("addBot", "Vic")
		task.wait(0.5)
	end
	SV.place(2, 30)
	return SV
end
