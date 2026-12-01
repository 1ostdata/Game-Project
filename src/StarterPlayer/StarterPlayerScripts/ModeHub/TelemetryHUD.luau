-- TelemetryHUD: Milestone 1 telemetry, kept as part of the sandbox regression fixture.
-- Only visible while the local fighter is in the practice sandbox.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("ModeHub"):WaitForChild("Shared")
local Units = require(Shared:WaitForChild("Units"))
local Logic = require(Shared:WaitForChild("MovementLogic"))

local HUD = {}

function HUD.start(Controller)
	local st = Controller.state
	local player = Players.LocalPlayer
	local gui = Instance.new("ScreenGui")
	gui.Name = "ModeHubTelemetry"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromOffset(470, 250)
	label.Position = UDim2.fromOffset(12, 12)
	label.BackgroundColor3 = Color3.fromRGB(14, 16, 22)
	label.BackgroundTransparency = 0.3
	label.TextColor3 = Color3.fromRGB(230, 235, 240)
	label.Font = Enum.Font.Code
	label.TextSize = 14
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Top
	label.Text = ""
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 8)
	pad.PaddingTop = UDim.new(0, 6)
	pad.Parent = label
	label.Parent = gui
	gui.Parent = player:WaitForChild("PlayerGui")

	local acc = 0
	RunService.RenderStepped:Connect(function(dt)
		acc += dt
		if acc < 0.1 then
			return
		end
		acc = 0
		label.Visible = st.location == "sandbox"
		if not label.Visible then
			return
		end
		local root = st.root
		local v = if root then root.AssemblyLinearVelocity else Vector3.zero
		local h = Units.toMeters(Logic.horizontal(v).Magnitude)
		local now = workspace:GetServerTimeNow()
		local model = st.model
		-- cooldowns live per ability ID; look the ability up through the hero kit by handler
		local function cd(handler: string): string
			local ability = st.kit and st.kit.byHandler[handler]
			if not ability then
				return "n/a"
			end
			return string.format("%.1fs", math.max(0, (st.cooldowns[ability.id] or 0) - now))
		end
		local lines = {
			"PRACTICE SANDBOX  (regression telemetry)",
			string.format("fps %3d  ping %3d ms  gen %d", math.floor(st.fps + 0.5), math.floor(player:GetNetworkPing() * 1000 + 0.5), st.gen),
			string.format("form %-4s  accepted %-4s  grounded %s", st.form, tostring(model and model:GetAttribute("Form") or "-"), st.grounded and "yes" or "no"),
			string.format("H %6.2f m/s (%6.2f st/s)  V %6.2f m/s", h, Logic.horizontal(v).Magnitude, Units.toMeters(v.Y)),
			string.format("clearance %s  empowered %s  server %s", st.clearance and string.format("%.2f m", Units.toMeters(st.clearance)) or "void", st.empowered and "YES" or "no", tostring(model and model:GetAttribute("Empowered") or false)),
			string.format("grapple %s  taut %s  cd %s", st.grapple and (st.grapple.confirmed and "accepted" or "predicted") or "none", tostring(st.grapple and st.grapple.taut or "-"), cd("kit.grapple")),
			string.format("slam %s  cd %s  last clr %s", st.slam and st.slam.phase or "idle", cd("kit.slam"), st.lastSlamClearance and string.format("%.3f m", Units.toMeters(st.lastSlamClearance)) or "-"),
			string.format("impacts on me %d  boops seen %d  corrections %d", model and model:GetAttribute("Impacts") or 0, st.stats.boopsSeen, st.stats.corrections),
			"last deny: " .. st.lastDeny,
			"WASD move  Space jump  hold RMB to grapple",
			"Ctrl/C Toll Drop  Alt free mouse",
		}
		label.Text = table.concat(lines, "\n")
	end)
end

return HUD
