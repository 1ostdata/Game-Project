-- GuideClient: optional guidance for new players (Milestone 5). Presentation only: the server decides progress
-- and pays rewards (Economy.Commissions); this script shows them.
--   * Objective tracker (left): the current commission step, its progress (your own gathering and your Pit's
--     bonus are counted separately) and a hint. J hides or reopens it; "Skip guidance" turns it off. Skipping
--     never loses rewards: progress still counts and rewards still arrive.
--   * Guide characters: with your ball near one, press F to talk. Talking is optional.
--   * Step messages when a step is done, with what you received and what to do next.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Economy = ReplicatedStorage:WaitForChild("Economy")
local R = require(Economy:WaitForChild("Registries"))
local State = require(script.Parent:WaitForChild("EconomyState"))
local remotes = Economy:WaitForChild("Remotes")
local guideRemote = remotes:WaitForChild("Guide")
local guideEvent = remotes:WaitForChild("GuideEvent")
local player = Players.LocalPlayer
local Controller = require(player:WaitForChild("PlayerScripts"):WaitForChild("ModeHub"):WaitForChild("Controller"))

local INK = Color3.fromRGB(245, 238, 255)
local DIM = Color3.fromRGB(184, 174, 204)
local GOLD = Color3.fromRGB(255, 214, 120)
local GOOD = Color3.fromRGB(130, 232, 150)
local PANEL = Color3.fromRGB(30, 24, 44)

---------------------------------------------------------------- helpers
local function make(class: string, props, parent: Instance?)
	local o = Instance.new(class)
	for k, v in props do
		o[k] = v
	end
	o.Parent = parent
	return o
end
local function corner(p, r)
	make("UICorner", { CornerRadius = UDim.new(0, r or 8) }, p)
end
local function label(parent, props)
	local t = make("TextLabel", {
		BackgroundTransparency = 1, Font = Enum.Font.Gotham, TextSize = 14, TextColor3 = INK,
		TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true,
	}, parent)
	for k, v in props do
		t[k] = v
	end
	return t
end
local function button(parent, text, props)
	local b = make("TextButton", {
		BackgroundColor3 = Color3.fromRGB(70, 56, 100), TextColor3 = INK, Font = Enum.Font.GothamBold, TextSize = 13,
		Text = text, AutoButtonColor = true,
	}, parent)
	corner(b, 6)
	for k, v in props do
		b[k] = v
	end
	return b
end

local function nameOf(id: string): string
	local d = R.Items:get(id) or R.Currencies:get(id)
	return d and d.name or id
end

local function rewardText(rw): string
	local parts = {}
	for _, id in (rw and rw.items) or {} do
		table.insert(parts, nameOf(id))
	end
	for id, n in (rw and rw.currencies) or {} do
		table.insert(parts, n .. " " .. nameOf(id))
	end
	for id, n in (rw and rw.stacks) or {} do
		table.insert(parts, n .. " " .. nameOf(id))
	end
	return table.concat(parts, " + ")
end

local function progressText(step, have, need): string
	local v = step.verify
	have, need = have or 0, need or 1
	if v.kind == "gathered" then
		if v.source == "base" then
			return string.format("Gathered by you: %d / %d %s", have, need, nameOf(v.item))
		end
		return string.format("Extra from your Pit: %d / %d %s\n(only the \"+ Pit\" part of a pickup counts here)", have, need, nameOf(v.item))
	elseif v.kind == "installed" then
		return string.format("Installed in your Pit: %d / %d %s", have, need, nameOf(v.item))
	elseif v.kind == "effectLink" then
		if have >= need then
			return string.format("A %s is boosting a %s: yes", nameOf(v.source), nameOf(v.target))
		end
		return string.format("A %s boosting a %s: not yet", nameOf(v.source), nameOf(v.target))
	end
	return ""
end

local function guideView()
	local s = State.snapshot
	return s and s.guide
end

local function guideCall(action: string)
	task.spawn(function()
		local ok, res = pcall(guideRemote.InvokeServer, guideRemote, action)
		if not ok or type(res) ~= "table" or not res.ok then
			warn("[Guide] " .. action .. " failed: " .. tostring(if ok and type(res) == "table" then res.err else res))
		end
	end)
end

---------------------------------------------------------------- UI
local gui = make("ScreenGui", { Name = "Guide", ResetOnSpawn = false, DisplayOrder = 42, ZIndexBehavior = Enum.ZIndexBehavior.Sibling }, player:WaitForChild("PlayerGui"))

-- objective tracker
local tracker = make("Frame", {
	Name = "Tracker", Position = UDim2.new(0, 12, 0.5, -150), Size = UDim2.fromOffset(300, 10), AutomaticSize = Enum.AutomaticSize.Y,
	BackgroundColor3 = PANEL, BackgroundTransparency = 0.12, Visible = false,
}, gui)
corner(tracker, 10)
make("UIPadding", { PaddingTop = UDim.new(0, 10), PaddingBottom = UDim.new(0, 10), PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12) }, tracker)
make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 5) }, tracker)
local tHeader = label(tracker, { Name = "Header", LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 16), TextSize = 12, TextColor3 = GOLD, Font = Enum.Font.GothamBold })
local tTitle = label(tracker, { Name = "Title", LayoutOrder = 2, Size = UDim2.new(1, 0, 0, 20), TextSize = 17, Font = Enum.Font.GothamBold })
local tProgress = label(tracker, { Name = "Progress", LayoutOrder = 3, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextColor3 = GOOD })
local tHint = label(tracker, { Name = "Hint", LayoutOrder = 4, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextColor3 = DIM, TextSize = 13 })
local tButtons = make("Frame", { Name = "Buttons", LayoutOrder = 5, Size = UDim2.new(1, 0, 0, 24), BackgroundTransparency = 1 }, tracker)
local hideBtn = button(tButtons, "Hide  (J)", { Size = UDim2.new(0.45, -4, 1, 0) })
local skipBtn = button(tButtons, "Skip guidance", { Size = UDim2.new(0.55, -4, 1, 0), Position = UDim2.new(0.45, 4, 0, 0), BackgroundColor3 = Color3.fromRGB(60, 46, 70) })

-- small chip shown while the tracker is hidden
local chip = button(gui, "J  Guide", {
	Name = "Chip", Position = UDim2.new(0, 12, 0.5, -150), Size = UDim2.fromOffset(84, 24), Visible = false,
	BackgroundColor3 = PANEL, BackgroundTransparency = 0.15, TextColor3 = DIM,
})

-- "F  Talk" prompt and dialogue
local prompt = make("TextLabel", {
	Name = "TalkPrompt", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -190), Size = UDim2.fromOffset(0, 30),
	AutomaticSize = Enum.AutomaticSize.X, BackgroundColor3 = PANEL, BackgroundTransparency = 0.1, TextColor3 = GOLD,
	Font = Enum.Font.GothamBold, TextSize = 15, Visible = false,
}, gui)
corner(prompt, 8)
local dialog = make("Frame", {
	Name = "Dialog", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -170), Size = UDim2.fromOffset(560, 10),
	AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = PANEL, BackgroundTransparency = 0.06, Visible = false,
}, gui)
corner(dialog, 12)
make("UIPadding", { PaddingTop = UDim.new(0, 12), PaddingBottom = UDim.new(0, 12), PaddingLeft = UDim.new(0, 16), PaddingRight = UDim.new(0, 16) }, dialog)
make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8) }, dialog)
local dName = label(dialog, { LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 18), Font = Enum.Font.GothamBold, TextSize = 15, TextColor3 = GOLD })
local dText = label(dialog, { LayoutOrder = 2, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextSize = 16 })
local dButtons = make("Frame", { LayoutOrder = 3, Size = UDim2.new(1, 0, 0, 26), BackgroundTransparency = 1 }, dialog)
local okBtn = button(dButtons, "Thanks  (F)", { Size = UDim2.fromOffset(130, 26) })
local guideBtn = button(dButtons, "Show guidance", { Size = UDim2.fromOffset(150, 26), Position = UDim2.fromOffset(140, 0), BackgroundColor3 = Color3.fromRGB(60, 46, 70) })

-- step messages
local stack = make("Frame", {
	Name = "Messages", AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 110), Size = UDim2.fromOffset(560, 200),
	BackgroundTransparency = 1,
}, gui)
make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6), HorizontalAlignment = Enum.HorizontalAlignment.Center }, stack)
local msgOrder = 0
local function message(title: string, body: string?, seconds: number?)
	msgOrder += 1
	local f = make("Frame", {
		LayoutOrder = msgOrder, Size = UDim2.fromOffset(540, 10), AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = Color3.fromRGB(44, 34, 66), BackgroundTransparency = 0.05,
	}, stack)
	corner(f, 10)
	make("UIPadding", { PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8), PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14) }, f)
	make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 3) }, f)
	label(f, { LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 20), Font = Enum.Font.GothamBold, TextSize = 17, TextColor3 = GOLD, Text = title, TextXAlignment = Enum.TextXAlignment.Center })
	if body and body ~= "" then
		label(f, { LayoutOrder = 2, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, Text = body, TextXAlignment = Enum.TextXAlignment.Center })
	end
	task.delay(seconds or 7, function()
		f:Destroy()
	end)
end

---------------------------------------------------------------- tracker
local localHidden = nil -- optimistic local state until the server snapshot confirms it

local function currentCommission()
	local v = guideView()
	for _, c in if v then v.commissions else {} do
		local def = R.Commissions:get(c.id)
		if def and c.started and not c.done then
			return def, c
		end
	end
	return nil
end

local function waitingLine(): string
	local s = State.snapshot
	local n = s and s.pit and s.pit.waiting
	return if n then string.format("\nAll Pit bays are busy: you are #%d in line for the next one.", n) else ""
end

-- After a commission is finished, its optional "ideas" (Milestone 5 slice 2) take the tracker's place.
local function finishedWithIdeas()
	local v = guideView()
	for _, c in if v then v.commissions else {} do
		local def = R.Commissions:get(c.id)
		if def and c.done and def.ideas and #def.ideas > 0 then
			return def
		end
	end
	return nil
end

local function refreshTracker()
	local v = guideView()
	local hidden = if localHidden ~= nil then localHidden else (v and v.hidden)
	local def, c = currentCommission()
	if v and not def then
		local done = finishedWithIdeas()
		if done then
			tracker.Visible = not hidden
			chip.Visible = hidden == true
			skipBtn.Visible = false
			tHeader.Text = "WHAT NEXT?  \u{00B7}  all optional"
			tTitle.Text = "Ideas"
			tProgress.Text = ""
			local lines = {}
			for _, line in done.ideas do
				table.insert(lines, "\u{2022} " .. line)
			end
			tHint.Text = table.concat(lines, "\n")
			return
		end
	end
	if not v or not def then
		tracker.Visible = false
		chip.Visible = false
		return
	end
	skipBtn.Visible = true
	tracker.Visible = not hidden
	chip.Visible = hidden == true
	local step = def.steps[c.index]
	tHeader.Text = string.format("%s  ·  step %d of %d", string.upper(def.name), c.index, #def.steps)
	tTitle.Text = step.title
	tProgress.Text = progressText(step, c.have, c.need)
	tHint.Text = step.hint .. (if step.verify.kind == "installed" then waitingLine() else "")
end

local function setHidden(h: boolean)
	localHidden = h
	refreshTracker()
	local v = guideView()
	guideCall(if h then "hide" elseif v and v.skipped then "resume" else "show")
end

hideBtn.MouseButton1Click:Connect(function()
	setHidden(true)
end)
chip.MouseButton1Click:Connect(function()
	setHidden(false)
end)
local function skipGuidance()
	localHidden = true
	refreshTracker()
	guideCall("skip")
	message("Guidance off", "Press J any time to bring it back. Your progress and rewards still count.", 5)
end
skipBtn.MouseButton1Click:Connect(skipGuidance)

State.Changed:Connect(function()
	local v = guideView()
	if v and localHidden ~= nil and v.hidden == localHidden then
		localHidden = nil -- the server agrees now
	end
	refreshTracker()
end)

---------------------------------------------------------------- guide characters
local npcParts = {} -- { { def, part } }
local function findNpcs()
	table.clear(npcParts)
	local world = workspace:FindFirstChild("World")
	for _, d in if world then world:GetDescendants() else {} do
		local id = d:GetAttribute("NpcId")
		local def = id and R.Npcs:get(id)
		if def and d:IsA("BasePart") then
			table.insert(npcParts, { def = def, part = d })
		end
	end
end
findNpcs()
local world = workspace:WaitForChild("World", 10)
if world then
	world.DescendantAdded:Connect(function(d)
		if d:GetAttribute("NpcId") then
			task.defer(findNpcs)
		end
	end)
end

local nearNpc = nil
local talkingTo = nil
local idleIndex = 0

local function npcLine(def): string
	local v = guideView()
	for _, c in if v then v.commissions else {} do
		local com = R.Commissions:get(c.id)
		if com and com.giver == def.id then
			if not c.started then
				return com.intro or def.idle[1]
			elseif not c.done then
				local step = com.steps[c.index]
				return (if c.index == 1 and com.intro then com.intro .. "\n\n" else "") .. (step.talk or step.hint)
			elseif com.outro and idleIndex == 0 then
				idleIndex = 1
				return com.outro
			elseif def.after and #def.after > 0 then
				idleIndex = idleIndex % #def.after + 1
				return def.after[idleIndex]
			end
		end
	end
	local idle = def.idle or { "..." }
	idleIndex = idleIndex % #idle + 1
	return idle[idleIndex]
end

local function openDialog(def)
	talkingTo = def
	dName.Text = def.name
	dText.Text = npcLine(def)
	local v = guideView()
	local hidden = if localHidden ~= nil then localHidden else (v and v.hidden == true)
	guideBtn.Text = if hidden then "Show guidance" else "Hide guidance"
	dialog.Visible = true
	prompt.Visible = false
end

local function closeDialog()
	talkingTo = nil
	dialog.Visible = false
end

okBtn.MouseButton1Click:Connect(closeDialog)

-- shopkeepers (Milestone 5 slice 2): F opens their shop in ShopClient instead of a conversation
local function shopClient()
	return script.Parent:FindFirstChild("ShopClient")
end
local function shopOpen(): boolean
	local sc = shopClient()
	local f = sc and sc:FindFirstChild("IsOpen")
	return f ~= nil and f:Invoke() == true
end
local function openShop(n)
	local sc = shopClient()
	local ev = sc and sc:FindFirstChild("Open")
	if ev then
		ev:Fire(n.def.shop, n.part)
	end
end
guideBtn.MouseButton1Click:Connect(function()
	local v = guideView()
	local hidden = if localHidden ~= nil then localHidden else (v and v.hidden == true)
	setHidden(not hidden)
	closeDialog()
end)

-- While build mode pauses the ball (the controller's input lock), the build panels use the left side, so the
-- tracker moves to the lower right.
local TRACKER_POS = tracker.Position
local TRACKER_BUILD_POS = UDim2.new(1, -312, 1, -74) -- bottom edge just above the ability HUD
RunService.Heartbeat:Connect(function()
	local building = Controller.state.testLock == true
	local pos = if building then TRACKER_BUILD_POS else TRACKER_POS
	if tracker.Position ~= pos then
		local anchor = if building then Vector2.new(0, 1) else Vector2.zero
		tracker.Position, tracker.AnchorPoint = pos, anchor
		chip.Position, chip.AnchorPoint = pos, anchor
	end
	local root = Controller.state.root
	local best, bestD = nil, math.huge
	if root and root.Parent and not Controller.state.testLock then
		for _, n in npcParts do
			if n.part.Parent then
				local d = (n.part.Position - root.Position).Magnitude
				if d <= n.def.talkRadius and d < bestD then
					best, bestD = n, d
				end
			end
		end
	end
	nearNpc = best
	if talkingTo and (not best or best.def ~= talkingTo) then
		closeDialog()
	end
	prompt.Visible = best ~= nil and talkingTo == nil and not shopOpen()
	if best then
		prompt.Text = if best.def.shop then "   F   Browse " .. (R.Shops:get(best.def.shop) and R.Shops:get(best.def.shop).name or best.def.name) .. "   "
			else "   F   Talk to " .. best.def.name .. "   "
	end
end)

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.KeyCode == Enum.KeyCode.F then
		if talkingTo then
			closeDialog()
		elseif nearNpc and nearNpc.def.shop then
			openShop(nearNpc) -- toggles the shop panel (ShopClient)
		elseif nearNpc then
			openDialog(nearNpc.def)
		end
	elseif input.KeyCode == Enum.KeyCode.J then
		local v = guideView()
		if not v then
			return
		end
		local hidden = if localHidden ~= nil then localHidden else v.hidden
		setHidden(not hidden)
	end
end)

---------------------------------------------------------------- step messages
local received = {} -- step messages this session (read by the Studio test hook)
guideEvent.OnClientEvent:Connect(function(msg)
	if type(msg) ~= "table" or type(msg.result) ~= "table" then
		return
	end
	local r = msg.result
	local def = R.Commissions:get(r.commission)
	if not def then
		return
	end
	if msg.kind == "stepFailed" then
		message("Couldn't complete the step", "Reason: " .. tostring(r.err) .. ". It will be tried again.", 6)
		return
	end
	local step
	for _, s in def.steps do
		if s.id == r.step then
			step = s
		end
	end
	if not step then
		return
	end
	table.insert(received, { step = r.step, last = r.last })
	local got = rewardText(step.rewards)
	local v = guideView()
	local skipped = v and v.skipped
	local nextStep = def.steps[(r.index or 0) + 1]
	local body = if got ~= "" then "Received: " .. got .. "." else ""
	if r.last then
		message("Commission complete!", body .. (if def.outro and not skipped then "\n" .. def.outro else ""), 12)
	else
		if nextStep and not skipped then
			body ..= (if body ~= "" then "\n" else "") .. "Next: " .. nextStep.title .. ". " .. nextStep.hint
		end
		message(step.title .. ": done", body, 9)
	end
end)

refreshTracker()

-- test hook (Studio playtests only): lets automated checks read what the player sees and press the guide keys
if RunService:IsStudio() then
	local hook = Instance.new("BindableFunction")
	hook.Name = "GuideClientTest"
	hook.OnInvoke = function(cmd)
		if cmd == "state" then
			local s = State.snapshot
			return {
				guide = guideView(),
				tracker = tracker.Visible and (tTitle.Text .. " | " .. tProgress.Text) or nil,
				chip = chip.Visible,
				prompt = prompt.Visible and prompt.Text or nil,
				dialog = dialog.Visible and dText.Text or nil,
				received = received,
				stacks = s and s.stacks,
				currencies = s and s.currencies,
				instances = s and s.instances,
				pit = s and s.pit,
			}
		elseif cmd == "talk" then
			if nearNpc and not talkingTo then
				openDialog(nearNpc.def)
			end
			return dialog.Visible and dText.Text or nil
		elseif cmd == "pressF" then -- the same as pressing F
			if talkingTo then
				closeDialog()
			elseif nearNpc and nearNpc.def.shop then
				openShop(nearNpc)
				return "shop"
			elseif nearNpc then
				openDialog(nearNpc.def)
				return dText.Text
			end
			return nil
		elseif cmd == "close" then
			closeDialog()
			return true
		elseif cmd == "toggle" then
			local v = guideView()
			setHidden(not (if localHidden ~= nil then localHidden else (v and v.hidden == true)))
			return localHidden
		elseif cmd == "skip" then
			skipGuidance()
			return true
		end
		return nil
	end
	hook.Parent = script
end
