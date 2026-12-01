-- EconomyState: the latest profile snapshot the server sent this client. A read-only mirror: the server is
-- the only authority, and nothing here can change a balance or an item.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local remotes = ReplicatedStorage:WaitForChild("Economy"):WaitForChild("Remotes")
local changed = Instance.new("BindableEvent")

local State = {
	snapshot = nil,
	Changed = changed.Event,
}

remotes:WaitForChild("Sync").OnClientEvent:Connect(function(snap)
	State.snapshot = snap
	changed:Fire(snap)
end)

-- Developer commands (Studio playtests and admins only; the server re-checks every call).
function State.dev(cmd: string, args)
	return remotes:WaitForChild("Dev"):InvokeServer(cmd, args)
end

return State
