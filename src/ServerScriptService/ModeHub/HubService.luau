-- HubService: builds one entry kiosk per registered mode entry (driven by the mode registry) and
-- validates hub interactions (queue toggle, sandbox, return to the Pier, leave queue/match).
local Players = game:GetService("Players")
local Ctx = require(script.Parent.Context)
local Units = Ctx.Units

local HubService = {}
local MatchService, Sessions
local lastCmd = {}

local function smooth(p: BasePart)
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
end

local function buildKiosk(parent: Instance, q, anchor: BasePart): BasePart
	local floorY = anchor.Position.Y - anchor.Size.Y / 2
	local k = Instance.new("Part")
	k.Name = "Entry_" .. q.key
	k.Anchored = true
	k.Size = Vector3.new(Units.toStuds(1.2), Units.toStuds(2.4), Units.toStuds(1.2))
	k.CFrame = CFrame.new(anchor.Position.X, floorY + k.Size.Y / 2, anchor.Position.Z) * anchor.CFrame.Rotation
	k.Color = Color3.fromRGB(40, 52, 66)
	k.Material = Enum.Material.Metal
	k.CollisionGroup = Ctx.CG.Arena
	smooth(k)
	k:SetAttribute("Interact", "Queue")
	k:SetAttribute("EntryId", q.key)
	k:SetAttribute("ModeId", q.mode.id)
	k:SetAttribute("Label", q.entry.label)
	k:SetAttribute("MinPlayers", q.mode.rules.minPlayers)
	k:SetAttribute("Queued", 0)
	k:SetAttribute("Status", "waiting")
	local cap = Instance.new("Part")
	cap.Name = "Cap"
	cap.Anchored = true
	cap.Size = Vector3.new(Units.toStuds(1.3), Units.toStuds(0.15), Units.toStuds(1.3))
	cap.CFrame = k.CFrame * CFrame.new(0, k.Size.Y / 2 + cap.Size.Y / 2, 0)
	cap.Color = if q.preset then Color3.fromRGB(120, 200, 255) else Color3.fromRGB(255, 190, 70)
	cap.Material = Enum.Material.Neon
	Ctx.CG.applyCosmetic(cap)
	cap.Parent = k
	local bb = Instance.new("BillboardGui")
	bb.Name = "Label"
	bb.Size = UDim2.fromScale(Units.toStuds(2.6), Units.toStuds(0.8))
	bb.StudsOffset = Vector3.new(0, Units.toStuds(2.3), 0)
	bb.MaxDistance = 250
	bb.LightInfluence = 0
	local t = Instance.new("TextLabel")
	t.Name = "Text"
	t.Size = UDim2.fromScale(1, 1)
	t.BackgroundTransparency = 0.25
	t.BackgroundColor3 = Color3.fromRGB(18, 24, 32)
	t.TextColor3 = Color3.new(1, 1, 1)
	t.Font = Enum.Font.GothamBold
	t.TextScaled = true
	t.Text = q.entry.label .. "\n" .. q.mode.tagline
	t.Parent = bb
	bb.Adornee = k
	bb.Parent = k
	k.Parent = parent
	return k
end

local function onHubCommand(player: Player, action: any, payload: any)
	local s = Ctx.sessions[player]
	if not s then
		return
	end
	local now = os.clock()
	if lastCmd[player] and now - lastCmd[player] < 0.2 then
		return
	end
	lastCmd[player] = now
	if type(payload) ~= "table" then
		payload = {}
	end
	if action == "Interact" then
		local target = payload.target
		if typeof(target) ~= "Instance" or not target:IsA("BasePart") or not target:IsDescendantOf(Ctx.workspaceRoot) then
			return
		end
		local kind = target:GetAttribute("Interact")
		if type(kind) ~= "string" then
			return
		end
		if not (s.alive and s.root) or (s.root.Position - target.Position).Magnitude > Units.toStuds(6) then
			Ctx.event("InteractRejected", { player = s.name, target = target.Name, reason = "distance" })
			return
		end
		if kind == "Queue" then
			MatchService.toggleQueue(s, target:GetAttribute("EntryId"))
		elseif kind == "Sandbox" then
			if not MatchService.isParticipant(s) then
				Sessions.spawnAt(s, { location = "sandbox" })
			end
		elseif kind == "ReturnHub" then
			if not MatchService.isParticipant(s) then
				Sessions.spawnAt(s, { location = "hub" })
			end
		end
	elseif action == "LeaveQueue" then
		MatchService.leaveQueue(s, "button")
	elseif action == "LeaveMatch" then
		MatchService.leaveMatch(s)
	end
end

function HubService.init(matchService, sessions)
	MatchService, Sessions = matchService, sessions
	local entries = Ctx.hub:FindFirstChild("Entries")
	if not entries then
		entries = Instance.new("Folder")
		entries.Name = "Entries"
		entries.Parent = Ctx.hub
	end
	entries:ClearAllChildren()
	local anchors = {}
	for _, m in Ctx.hub.Markers:GetChildren() do
		if string.sub(m.Name, 1, 12) == "EntryAnchor_" then
			table.insert(anchors, m)
		end
	end
	table.sort(anchors, function(a, b)
		return a.Name < b.Name
	end)
	for i, q in MatchService.queues() do
		local anchor = anchors[i]
		if not anchor then
			warn("[MH] no hub anchor left for mode entry " .. q.key)
			break
		end
		q.kiosk = buildKiosk(entries, q, anchor)
	end
	Ctx.Remotes.HubCommand.OnServerEvent:Connect(onHubCommand)
	Players.PlayerRemoving:Connect(function(p)
		lastCmd[p] = nil
	end)
	MatchService.pushQueues()
end

return HubService
