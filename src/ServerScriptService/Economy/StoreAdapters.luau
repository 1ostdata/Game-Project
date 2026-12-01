-- StoreAdapters: one interface over real DataStores and an in-memory store (Studio without API access, tests).
--   adapter:update(key, transform) -> ok, newValueOrError
--       transform(old) returns the new value, or nil to leave the stored value unchanged
--   adapter:get(key) -> ok, valueOrError
-- transform may run more than once (DataStore retries it on write conflicts), so it must not have side
-- effects beyond setting local result flags.
local DataStoreService = game:GetService("DataStoreService")
local Util = require(game:GetService("ReplicatedStorage"):WaitForChild("Economy"):WaitForChild("Util"))

local A = {}

---------------------------------------------------------------- in-memory
local Memory = {}
Memory.__index = Memory

function A.memory()
	-- failNext: number of upcoming calls that fail on purpose (tests use it to simulate outages)
	return setmetatable({ kind = "memory", data = {}, failNext = 0, writes = 0 }, Memory)
end

function Memory:update(key, transform)
	if self.failNext > 0 then
		self.failNext -= 1
		return false, "simulatedFailure"
	end
	local ok, new = pcall(transform, Util.deepCopy(self.data[key]))
	if not ok then
		return false, tostring(new)
	end
	if new == nil then
		return true, nil
	end
	self.data[key] = Util.deepCopy(new) -- copies stand in for DataStore serialization
	self.writes += 1
	return true, Util.deepCopy(new)
end

function Memory:get(key)
	return true, Util.deepCopy(self.data[key])
end

---------------------------------------------------------------- DataStore
local DS = {}
DS.__index = DS

function A.datastore(name: string, retries: number?)
	return setmetatable({ kind = "datastore", store = DataStoreService:GetDataStore(name), retries = retries or 3 }, DS)
end

function DS:update(key, transform)
	local lastErr
	for attempt = 1, self.retries do
		local transformErr
		local ok, res = pcall(function()
			return self.store:UpdateAsync(key, function(old)
				local ok2, new = pcall(transform, old)
				if not ok2 then
					transformErr = new
					return nil
				end
				return new
			end)
		end)
		if transformErr then
			return false, tostring(transformErr)
		end
		if ok then
			return true, res
		end
		lastErr = res
		if attempt < self.retries then
			task.wait(2 ^ (attempt - 1))
		end
	end
	return false, tostring(lastErr)
end

function DS:get(key)
	return pcall(function()
		return self.store:GetAsync(key)
	end)
end

-- True when this server can reach DataStores (always on live servers; in Studio only with API access on).
function A.dataStoresReachable(): boolean
	return (pcall(function()
		DataStoreService:GetDataStore("_economy_probe"):GetAsync("probe")
	end))
end

return A
