-- CameraRig: one persistent camera target (the fighter Root) through form swaps.
-- Orbit with mouse delta, smoothed focus, collision pull-in, fixed FOV (no shake, no FOV kicks).
-- Runs every render step right after the default camera priority.
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("ModeHub"):WaitForChild("Shared")
local Units = require(Shared:WaitForChild("Units"))
local CG = require(Shared:WaitForChild("CollisionGroups"))

local CameraRig = {}
local UP = Vector3.yAxis
local tuning = require(Shared.MovementConfig).Camera

function CameraRig.start(Controller)
	local st = Controller.state
	local rayParams = CG.worldRayParams()
	local focus: Vector3? = nil
	local dist = Units.toStuds(4.5)
	local snap = true

	Controller.Spawned.Event:Connect(function()
		snap = true
	end)

	RunService:BindToRenderStep("MH_Camera", Enum.RenderPriority.Camera.Value + 1, function(dt)
		local root = st.root
		local cam = workspace.CurrentCamera
		if not root or not root.Parent then
			-- eliminated: spectate the arena from the server-provided camera
			if Controller.spectateCF then
				cam.CameraType = Enum.CameraType.Scriptable
				cam.CFrame = cam.CFrame:Lerp(Controller.spectateCF, 1 - math.exp(-6 * dt))
				UserInputService.MouseBehavior = Enum.MouseBehavior.Default
			end
			snap = true
			return
		end
		cam.CameraType = Enum.CameraType.Scriptable
		if st.testLock then
			-- scripted playtest: camera yaw/pitch come only from the test API
			UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		elseif Controller.mouseFree then
			UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		else
			UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
			local md = UserInputService:GetMouseDelta()
			st.yaw -= md.X * tuning.mouseRadiansPerPixel
			st.pitch = math.clamp(st.pitch - md.Y * tuning.mouseRadiansPerPixel, math.rad(tuning.minPitchDegrees), math.rad(tuning.maxPitchDegrees))
		end
		if not st.testLock and UserInputService:GetGamepadConnected(Enum.UserInputType.Gamepad1) then
			for _, inp in UserInputService:GetGamepadState(Enum.UserInputType.Gamepad1) do
				if inp.KeyCode == Enum.KeyCode.Thumbstick2 and inp.Position.Magnitude > tuning.stickDeadzone then
					st.yaw -= inp.Position.X * tuning.stickYawRadiansPerSecond * dt
					st.pitch = math.clamp(st.pitch + inp.Position.Y * tuning.stickPitchRadiansPerSecond * dt, math.rad(tuning.minPitchDegrees), math.rad(tuning.maxPitchDegrees))
				end
			end
		end

		local target = root.Position + UP * Units.toStuds(if st.form == "Roll" then 0.9 else 1.1)
		if snap or not focus or (focus - target).Magnitude > Units.toStuds(10) then
			focus = target
			snap = false
		end
		focus = (focus :: Vector3):Lerp(target, 1 - math.exp(-30 * dt))
		local desiredDist = Units.toStuds(if st.form == "Roll" then 6.0 else 4.5)
		dist += (desiredDist - dist) * (1 - math.exp(-8 * dt))

		local rot = CFrame.Angles(0, st.yaw, 0) * CFrame.Angles(st.pitch, 0, 0)
		local f = focus :: Vector3
		local desired = f - rot.LookVector * dist
		local hit = workspace:Raycast(f, desired - f, rayParams)
		if hit then
			desired = hit.Position + hit.Normal * 0.6
		end
		cam.CFrame = CFrame.new(desired) * rot
		cam.FieldOfView = tuning.baseFovDegrees
	end)
end

return CameraRig
