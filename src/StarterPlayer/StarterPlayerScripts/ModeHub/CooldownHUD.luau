local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Units = require(game.ReplicatedStorage.ModeHub.Shared.Units)
local CooldownHUD = {}
local brass = Color3.fromRGB(250, 200, 117)
local mint = Color3.fromRGB(159, 226, 204)

local function makeCard(gui, name, key, offset)
	local card = Instance.new("Frame")
	card.Name = name
	card.AnchorPoint = Vector2.one
	card.Position = UDim2.new(1, -offset, 1, -16)
	card.Size = UDim2.fromOffset(112, 54)
	card.BackgroundColor3 = Color3.fromRGB(24, 34, 39)
	card.BackgroundTransparency = 0.12
	card.BorderSizePixel = 0
	card.Parent = gui
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = card
	local function label(id, y, size, font)
		local l = Instance.new("TextLabel")
		l.Name = id
		l.BackgroundTransparency = 1
		l.Position = UDim2.fromOffset(9, y)
		l.Size = UDim2.new(1, -16, 0, size + 5)
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.Font = font
		l.TextSize = size
		l.TextColor3 = Color3.fromRGB(233, 238, 238)
		l.Parent = card
		return l
	end
	label("Ability", 5, 13, Enum.Font.GothamMedium).Text = name .. "  ·  " .. key
	local status = label("Status", 23, 19, Enum.Font.GothamBold)
	status.Text = ""
	return card, status
end

function CooldownHUD.start(controller)
	local st = controller.state
	local gui = Instance.new("ScreenGui")
	gui.Name = "AbilityCooldowns"
	gui.ResetOnSpawn = false
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	local grapple, grappleText = makeCard(gui, "Grapple", "RMB", 135)
	local slam, slamText = makeCard(gui, "Slam", "Ctrl/C", 16)
	local speed = Instance.new("TextLabel")
	speed.Name = "FireballSpeed"
	speed.AnchorPoint = Vector2.one
	speed.Position = UDim2.new(1, -16, 1, -76)
	speed.Size = UDim2.fromOffset(231, 24)
	speed.BackgroundColor3 = Color3.fromRGB(24, 34, 39)
	speed.BackgroundTransparency = 0.12
	speed.BorderSizePixel = 0
	speed.Font = Enum.Font.GothamMedium
	speed.TextSize = 14
	speed.Text = ""
	speed.Visible = false
	speed.Parent = gui
	local function refresh(card, label, handler, active, now)
		local ability = st.kit and st.kit.byHandler[handler]
		card.Visible = ability ~= nil and st.root ~= nil and st.root.Parent ~= nil
		if not card.Visible then return end
		local left = (st.cooldowns[ability.id] or 0) - now
		local cooling = left > 0
		local value = active or (if cooling then string.format("%.1f s", math.ceil(left * 10) / 10) else "Ready")
		if label.Text ~= value then
			label.Text = value
			label.TextColor3 = if active or cooling then brass else mint
		end
	end
	RunService.RenderStepped:Connect(function()
		local now = workspace:GetServerTimeNow()
		speed.Visible = st.location == "match" and st.root ~= nil and st.root.Parent ~= nil and st.fireballThreshold ~= nil
		if speed.Visible then
			local v = st.root.AssemblyLinearVelocity
			local horizontal = Units.toMeters(Vector2.new(v.X, v.Z).Magnitude)
			speed.Text = string.format("%.1f m/s   ·   %s", horizontal, if st.empowered then "FIREBALL" else string.format("Fireball at %g", Units.toMeters(st.fireballThreshold)))
			speed.TextColor3 = if st.empowered then brass else mint
		end
		local line = st.grapple
		local state = line and (if os.clock() < (line.attachAt or 0) then "In flight" else "Attached")
		refresh(grapple, grappleText, "kit.grapple", state, now)
		refresh(slam, slamText, "kit.slam", st.slam and "Active", now)
	end)
end

return CooldownHUD