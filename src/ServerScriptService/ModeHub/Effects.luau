-- Effects: server-owned timed status effects per fighter (freeze, stun, ability buffs).
-- The owning client is told the end time for prediction; the server stays authoritative.
local Ctx = require(script.Parent.Context)

local Effects = {}

function Effects.apply(s, kind: string, duration: number, data: { [string]: any }?)
	local untilT = Ctx.now() + duration
	s.effects[kind] = { untilT = untilT, data = data or {} }
	if s.model then
		s.model:SetAttribute("Effect_" .. kind, true)
	end
	Ctx.send(s, "Effect", { gen = s.gen, kind = kind, untilT = untilT, data = data or {} })
	Ctx.event("Effect", { player = s.name, kind = kind, duration = duration })
end

function Effects.get(s, kind: string)
	local e = s.effects and s.effects[kind]
	if e and Ctx.now() < e.untilT then
		return e
	end
	return nil
end

function Effects.active(s, kind: string): boolean
	return Effects.get(s, kind) ~= nil
end

function Effects.clear(s, kind: string)
	if s.effects and s.effects[kind] then
		s.effects[kind] = nil
		if s.model then
			s.model:SetAttribute("Effect_" .. kind, false)
		end
		Ctx.send(s, "EffectEnd", { gen = s.gen, kind = kind })
	end
end

function Effects.step(s)
	if not s.effects then
		return
	end
	local now = Ctx.now()
	for kind, e in s.effects do
		if now >= e.untilT then
			s.effects[kind] = nil
			if s.model then
				s.model:SetAttribute("Effect_" .. kind, false)
			end
		end
	end
end

return Effects
