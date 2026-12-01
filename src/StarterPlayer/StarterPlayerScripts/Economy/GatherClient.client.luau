-- GatherClient: presentation only for gathering spots (Milestone 2). The server decides every pickup; this
-- script hides a spot for this player until its timer ends, spins the tokens, and shows reward messages.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Economy = ReplicatedStorage:WaitForChild("Economy")
local R = require(Economy:WaitForChild("Registries"))
local remote = Economy:WaitForChild("Remotes"):WaitForChild("Gather")
local player = Players.LocalPlayer

-- The place streams the world in and out, so a spot's instance can arrive late or be replaced: parts are
-- looked up each frame instead of cached, and a newly streamed copy of a spot replaces the old entry.
local nodes = {} -- [nodeId] = { model, base, spin }
local hiddenUntil = {} -- [nodeId] = server time

local function register(inst: Instance)
	local id = inst:GetAttribute("NodeId")
	local typeId = inst:GetAttribute("NodeType")
	if type(id) ~= "string" or (nodes[id] and nodes[id].model == inst) then
		return
	end
	local def = R.NodeTypes:get(typeId)
	local base = if inst:IsA("Model") then inst:GetPivot() elseif inst:IsA("BasePart") then inst.CFrame else nil
	nodes[id] = { model = inst, base = base, spin = def ~= nil and def.gate == "touch" }
end

local function setVisible(n, visible: boolean)
	local v = if visible then 0 else 1
	if n.model:IsA("BasePart") then
		n.model.LocalTransparencyModifier = v
	end
	for _, p in n.model:GetDescendants() do
		if p:IsA("BasePart") then
			p.LocalTransparencyModifier = v
		end
	end
end

task.spawn(function()
	local world = workspace:WaitForChild("World", 60)
	if not world then
		return
	end
	for _, d in world:GetDescendants() do
		if d:GetAttribute("NodeType") then
			register(d)
		end
	end
	world.DescendantAdded:Connect(function(d)
		task.defer(function()
			if d:GetAttribute("NodeType") then
				register(d)
			end
		end)
	end)
end)

---------------------------------------------------------------- reward messages
local gui = Instance.new("ScreenGui")
gui.Name = "GatherToasts"
gui.ResetOnSpawn = false
gui.DisplayOrder = 40
gui.Parent = player:WaitForChild("PlayerGui")
local stack = Instance.new("Frame")
stack.AnchorPoint = Vector2.new(0.5, 1)
stack.Position = UDim2.new(0.5, 0, 1, -110)
stack.Size = UDim2.fromOffset(460, 200)
stack.BackgroundTransparency = 1
stack.Parent = gui
local layout = Instance.new("UIListLayout")
layout.VerticalAlignment = Enum.VerticalAlignment.Bottom
layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Padding = UDim.new(0, 4)
layout.Parent = stack
local order = 0

local function toast(text: string, color: Color3?)
	order += 1
	local label = Instance.new("TextLabel")
	label.LayoutOrder = order
	label.AutomaticSize = Enum.AutomaticSize.X
	label.Size = UDim2.fromOffset(0, 28)
	label.BackgroundColor3 = Color3.fromRGB(30, 24, 44)
	label.BackgroundTransparency = 0.15
	label.TextColor3 = color or Color3.fromRGB(245, 238, 255)
	label.Font = Enum.Font.GothamBold
	label.TextSize = 15
	label.Text = "  " .. text .. "  "
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 8)
	c.Parent = label
	label.Parent = stack
	task.delay(2.6, function()
		for i = 1, 10 do
			label.TextTransparency = i / 10
			label.BackgroundTransparency = 0.15 + 0.85 * i / 10
			task.wait(0.03)
		end
		label:Destroy()
	end)
end

local function describe(rewards, bonus): string
	local parts = {}
	bonus = bonus or {}
	local function extra(map, id): string
		local b = map and map[id]
		return if b and b > 0 then string.format(" (+%d Pit)", b) else ""
	end
	for id, n in rewards.currencies or {} do
		local c = R.Currencies:get(id)
		table.insert(parts, string.format("+%d %s%s", n, c and c.name or id, extra(bonus.currencies, id)))
	end
	for id, n in rewards.stacks or {} do
		local d = R.Items:get(id)
		table.insert(parts, string.format("+%d %s%s", n, d and d.name or id, extra(bonus.stacks, id)))
	end
	for _, id in rewards.items or {} do
		local d = R.Items:get(id)
		table.insert(parts, (d and d.name or id) .. "!")
	end
	return if #parts > 0 then table.concat(parts, "  ·  ") else "nothing this time"
end

remote.OnClientEvent:Connect(function(msg)
	if type(msg) ~= "table" then
		return
	end
	if msg.kind == "init" then
		hiddenUntil = {}
		for id, t in msg.ready or {} do
			hiddenUntil[id] = t
		end
	elseif msg.kind == "collected" then
		hiddenUntil[msg.nodeId] = msg.readyAt
		local hasItem = msg.rewards and msg.rewards.items and #msg.rewards.items > 0
		toast((msg.name or "Collected") .. ":  " .. describe(msg.rewards or {}, msg.bonus), if hasItem then Color3.fromRGB(255, 214, 110) else nil)
	elseif msg.kind == "capped" then
		toast("Gathering limit reached for this minute", Color3.fromRGB(255, 170, 150))
	elseif msg.kind == "failed" then
		toast("Could not collect: " .. tostring(msg.reason), Color3.fromRGB(255, 140, 140))
	end
end)

---------------------------------------------------------------- visibility and spin
RunService.RenderStepped:Connect(function()
	local now = workspace:GetServerTimeNow()
	local angle = (os.clock() * 1.6) % (2 * math.pi)
	for id, n in nodes do
		if not n.model.Parent then
			continue -- streamed out; a fresh copy re-registers when it streams back in
		end
		local t = hiddenUntil[id]
		local visible = not t or now >= t
		if t and visible then
			hiddenUntil[id] = nil
		end
		setVisible(n, visible)
		if visible and n.spin and n.base then
			local cf = n.base * CFrame.Angles(0, angle, 0)
			if n.model:IsA("Model") then
				n.model:PivotTo(cf)
			else
				n.model.CFrame = cf
			end
		end
	end
end)
