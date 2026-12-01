-- Uid: persistent unique IDs for valuable item instances. Only the server mints them.
local HttpService = game:GetService("HttpService")

local Uid = {}

function Uid.new(): string
	return HttpService:GenerateGUID(false)
end

local PATTERN = "^" .. string.rep("%x", 8) .. "%-" .. string.rep("%x", 4) .. "%-" .. string.rep("%x", 4) .. "%-"
	.. string.rep("%x", 4) .. "%-" .. string.rep("%x", 12) .. "$"

function Uid.valid(s): boolean
	return type(s) == "string" and s:match(PATTERN) ~= nil
end

return Uid
