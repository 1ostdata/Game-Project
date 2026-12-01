-- Util: plain-data helpers shared by the economy server and client (deep copy, deep equality, number checks).
local Util = {}

function Util.deepCopy(v)
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, x in v do
		out[Util.deepCopy(k)] = Util.deepCopy(x)
	end
	return out
end

function Util.deepEqual(a, b): boolean
	if a == b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	for k, v in a do
		if not Util.deepEqual(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

-- A finite whole number no larger than `limit` in size (default 2^53, the largest exact integer).
function Util.isWhole(n, limit: number?): boolean
	return type(n) == "number" and n == n and math.abs(n) <= (limit or 2 ^ 53) and n % 1 == 0
end

function Util.count(t): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

return Util
