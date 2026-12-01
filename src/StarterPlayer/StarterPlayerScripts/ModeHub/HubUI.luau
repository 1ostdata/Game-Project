-- HubUI: only what's needed to join, play, read the result, and leave.
-- Interact prompt near kiosks (E), queue status, round/score line, countdown and result banner,
-- and a Leave button. Match state comes from the server's MatchUpdate messages.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ModeHub = ReplicatedStorage:WaitForChild("ModeHub")
local Remotes = ModeHub:WaitForChild("Remotes")
local Units = require(ModeHub:WaitForChild("Shared"):WaitForChild("Units"))

local HubUI = {}
local INTERACT_RANGE = Units.toStuds(5)

local function textLabel(parent: Instance, name: string, size: UDim2, pos: UDim2, anchor: Vector2, textSize: number, bold: boolean)
	local t = Instance.new("TextLabel")
	t.Name = name
	t.Size = size
	t.Position = pos
	t.AnchorPoint = anchor
	t.BackgroundColor3 = Color3.fromRGB(14, 18, 26)
	t.BackgroundTransparency = 0.3
	t.TextColor3 = Color3.new(1, 1, 1)
	t.Font = if bold then Enum.Font.GothamBold else Enum.Font.Gotham
	t.TextSize = textSize
	t.TextWrapped = true
	t.Text = ""
	t.Visible = false
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = t
	t.Parent = parent
	return t
end

function HubUI.start(Controller)
	local st = Controller.state
	local player = Players.LocalPlayer
	local gui = Instance.new("ScreenGui")
	gui.Name = "ModeHubUI"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	local prompt = textLabel(gui, "Prompt", UDim2.fromOffset(480, 44), UDim2.new(0.5, 0, 1, -110), Vector2.new(0.5, 0.5), 20, true)
	local status = textLabel(gui, "Status", UDim2.fromOffset(660, 34), UDim2.new(0.5, 0, 0, 14), Vector2.new(0.5, 0), 18, true)
	local scores = textLabel(gui, "Scores", UDim2.fromOffset(660, 28), UDim2.new(0.5, 0, 0, 52), Vector2.new(0.5, 0), 16, false)
	local feed = textLabel(gui, "KOFeed", UDim2.new(0.8, 0, 0, 66), UDim2.new(0.5, 0, 0, 85), Vector2.new(0.5, 0), 15, false)
	feed.BackgroundTransparency = 1
	feed.TextStrokeTransparency = 0.3
	feed.TextYAlignment = Enum.TextYAlignment.Top
	local banner = textLabel(gui, "Banner", UDim2.fromOffset(760, 96), UDim2.new(0.5, 0, 0.36, 0), Vector2.new(0.5, 0.5), 34, true)
	banner.BackgroundTransparency = 0.45
	local leave = Instance.new("TextButton")
	leave.Name = "Leave"
	leave.Size = UDim2.fromOffset(150, 40)
	leave.Position = UDim2.new(1, -16, 0, 14)
	leave.AnchorPoint = Vector2.new(1, 0)
	leave.BackgroundColor3 = Color3.fromRGB(150, 50, 50)
	leave.TextColor3 = Color3.new(1, 1, 1)
	leave.Font = Enum.Font.GothamBold
	leave.TextSize = 18
	leave.Text = "Leave"
	leave.Visible = false
	local lc = Instance.new("UICorner")
	lc.CornerRadius = UDim.new(0, 8)
	lc.Parent = leave
	leave.Parent = gui
	local hint = textLabel(gui, "Hint", UDim2.fromOffset(260, 24), UDim2.new(1, -16, 0, 58), Vector2.new(1, 0), 13, false)
	hint.Text = "Alt frees the mouse"
	gui.Parent = player:WaitForChild("PlayerGui")

	local state = { queue = nil, match = nil, endedResult = nil, endedAt = 0, fightAt = 0 }
	local interactables, lastScan, nearest = {}, 0, nil

	local function now(): number
		return workspace:GetServerTimeNow()
	end

	local function scan()
		interactables = {}
		local root = workspace:FindFirstChild("ModeHub")
		if not root then
			return
		end
		for _, d in root:GetDescendants() do
			if d:IsA("BasePart") and d:GetAttribute("Interact") then
				table.insert(interactables, d)
			end
		end
	end

	local function promptText(part: BasePart): string
		local kind = part:GetAttribute("Interact")
		if kind == "Queue" then
			local label = part:GetAttribute("Label") or "mode"
			if state.queue and state.queue.entryId == part:GetAttribute("EntryId") then
				return "[E] Leave queue: " .. label
			end
			return string.format("[E] Join %s  (%d/%d queued)", label, part:GetAttribute("Queued") or 0, part:GetAttribute("MinPlayers") or 2)
		elseif kind == "Sandbox" then
			return "[E] Practice sandbox"
		elseif kind == "ReturnHub" then
			return "[E] Return to the Pier"
		end
		return "[E] " .. tostring(kind)
	end

	local function statusText(t: number): string
		local m = state.match
		if m then
			local s = string.format("%s  ·  Round %d of %d  ·  first to %d", m.label, m.round, m.maxRounds, m.roundsToWin)
			if m.phase == "fight" and m.endsAt then
				local left = math.max(0, math.ceil(m.endsAt - t))
				s ..= string.format("  ·  %d:%02d", math.floor(left / 60), left % 60)
			end
			if #m.modifiers > 0 then
				s ..= "  ·  " .. table.concat(m.modifiers, ", ")
			end
			return s
		end
		local q = state.queue
		if q then
			if q.status == "starting" and q.endsAt then
				return string.format("%s  ·  starting in %d", q.label, math.max(0, math.ceil(q.endsAt - t)))
			elseif q.status == "arenaBusy" or q.status == "inProgress" then
				return q.label .. "  ·  a match is in progress; you're in line for the next one"
			end
			return string.format("%s  ·  queued %d of %d  ·  waiting for players", q.label, q.count, q.minPlayers)
		end
		return ""
	end

	local function scoresText(): string
		local m = state.match
		if not m then
			return ""
		end
		local parts = {}
		for _, sc in m.scores do
			local name = if sc.name == player.Name then "You" else sc.name
			local tag = if sc.left then " (left)" elseif not sc.alive and (m.phase == "fight" or m.phase == "countdown") then " (out)" else ""
			table.insert(parts, string.format("%s  %dW %dKO%s", name, sc.wins, sc.kos or 0, tag))
		end
		return table.concat(parts, "   ·   ")
	end

	local function feedText(t: number): string
		local m = state.match
		if not m or not m.feed then return "" end
		local out = {}
		for i = #m.feed, 1, -1 do
			local e = m.feed[i]
			if e.expiresAt <= t or #out >= 3 then break end
			local ending = if e.cause == "hazard" then "hit the vent" elseif e.cause == "ringout" then "fell off the ring" else "left the round"
			table.insert(out, if e.attacker then string.format("%s knocked out %s", e.attacker, e.name) else e.name .. " " .. ending)
		end
		return table.concat(out, "\n")
	end

	local function bannerText(t: number): string
		local m = state.match
		if m then
			if m.phase == "countdown" and m.endsAt then
				return string.format("Round %d\n%d", m.round, math.max(1, math.ceil(m.endsAt - t)))
			elseif m.phase == "fight" then
				if t - state.fightAt < 1.2 then
					return "ROLL!"
				end
				if m.you and not m.you.alive then
					return "Eliminated (" .. tostring(m.you.cause) .. ")  ·  spectating"
				end
				return ""
			elseif m.phase == "roundEnd" and m.result then
				return m.result.text
			elseif m.phase == "matchEnd" and m.matchResult then
				return m.matchResult.text .. "\nReturning to the Pier..."
			end
		end
		if state.endedResult and t - state.endedAt < 4 then
			return state.endedResult.text
		end
		return ""
	end

	local function texts()
		local t = now()
		return {
			prompt = if nearest then promptText(nearest) else "",
			status = statusText(t),
			scores = scoresText(),
			feed = feedText(t),
			banner = bannerText(t),
			leave = if leave.Visible then leave.Text else "",
			phase = state.match and state.match.phase,
			round = state.match and state.match.round,
			result = state.match and state.match.result and state.match.result.text,
			matchResult = state.match and state.match.matchResult and state.match.matchResult.text,
			endedResult = state.endedResult and state.endedResult.text,
			queue = state.queue and (state.queue.entryId .. ":" .. state.queue.status),
			youAlive = state.match and state.match.you and state.match.you.alive,
		}
	end
	Controller.ui = { state = state, texts = texts }

	local function interact()
		if nearest then
			Remotes.HubCommand:FireServer("Interact", { target = nearest })
		end
	end
	ContextActionService:BindActionAtPriority("MH_Interact", function(_, inputState)
		if inputState == Enum.UserInputState.Begin and not st.testLock then
			interact()
		end
		return Enum.ContextActionResult.Sink
	end, false, 3000, Enum.KeyCode.E, Enum.KeyCode.DPadUp)

	leave.Activated:Connect(function()
		if state.match then
			Remotes.HubCommand:FireServer("LeaveMatch", {})
		elseif state.queue then
			Remotes.HubCommand:FireServer("LeaveQueue", {})
		end
	end)

	Remotes.MatchUpdate.OnClientEvent:Connect(function(kind: string, data)
		if kind == "queue" then
			state.queue = data
		elseif kind == "queueLeft" then
			state.queue = nil
		elseif kind == "match" then
			if data.phase == "fight" and (not state.match or state.match.phase ~= "fight") then
				state.fightAt = now()
			end
			state.match = data
			state.queue = nil
			local spectating = data.you and not data.you.alive
			Controller.spectateCF = if spectating then data.spectateCF else nil
		elseif kind == "matchEnded" then
			state.match = nil
			state.endedResult = data.result
			state.endedAt = now()
			Controller.spectateCF = nil
		end
	end)

	local acc = 0
	RunService.RenderStepped:Connect(function(dt)
		acc += dt
		if acc < 0.1 then
			return
		end
		acc = 0
		local t = os.clock()
		if t - lastScan > 1 then
			lastScan = t
			scan()
		end
		nearest = nil
		local root = st.root
		if root and root.Parent and not state.match then
			local best = INTERACT_RANGE
			for _, part in interactables do
				if part.Parent then
					local d = (part.Position - root.Position).Magnitude
					if d < best then
						best, nearest = d, part
					end
				end
			end
		end
		local tx = texts()
		prompt.Text = tx.prompt
		prompt.Visible = tx.prompt ~= ""
		status.Text = tx.status
		status.Visible = tx.status ~= ""
		feed.Text = tx.feed
		feed.Visible = tx.feed ~= ""
		scores.Text = tx.scores
		scores.Visible = tx.scores ~= ""
		banner.Text = tx.banner
		banner.Visible = tx.banner ~= ""
		leave.Visible = state.match ~= nil or state.queue ~= nil
		leave.Text = if state.match then "Leave match" else "Leave queue"
		hint.Visible = leave.Visible and not Controller.mouseFree and st.root ~= nil and st.root.Parent ~= nil
	end)
end

return HubUI
