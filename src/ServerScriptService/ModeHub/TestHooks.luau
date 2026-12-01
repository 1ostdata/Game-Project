-- TestHooks: Studio-only server inspection and test participants for playtests.
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local Ctx = require(script.Parent.Context)
local RuleService = require(script.Parent.RuleService)

local TestHooks = {}

function TestHooks.start(Sessions, Combat, MatchService)
	if not RunService:IsStudio() then
		return
	end
	local bf = Instance.new("BindableFunction")
	bf.Name = "ModeHubServerTest"
	bf.OnInvoke = function(cmd: string, a: any, b: any)
		if cmd == "events" then
			local out = {}
			for _, e in Ctx.log do
				if not a or e.i > a then
					table.insert(out, e)
				end
			end
			return out
		elseif cmd == "lastIndex" then
			return Ctx.logIndex
		elseif cmd == "sessions" then
			local out = {}
			for _, s in Sessions.all do
				out[s.name] = {
					bot = s.isBot,
					gen = s.gen,
					alive = s.alive,
					location = s.location,
					hero = s.heroId,
					form = s.form,
					empowered = s.empowered,
					corrections = s.corrections,
					pos = s.root and s.root.Position,
					gravity_ms2 = Ctx.Units.toMeters(s.P.FighterGravity),
					jump_ms = Ctx.Units.toMeters(s.P.JumpSpeed),
					walk_ms = Ctx.Units.toMeters(s.P.WalkSpeed),
					scales = s.scales,
					ult = s.ultCharge,
					queue = (function()
						local q = MatchService.queueOf(s)
						return q and q.key
					end)(),
					vectorForceY = s.root and s.root.GravityComp.Force.Y,
				}
			end
			return out
		elseif cmd == "dummies" then
			return Combat.dummySummary()
		elseif cmd == "resetDummies" then
			Combat.resetAllDummies(true)
			return true
		elseif cmd == "records" then
			return Combat.recordCount()
		elseif cmd == "tuning" then
			return Ctx.Config.tuningTable()
		elseif cmd == "rules" then
			return RuleService.list()
		elseif cmd == "match" then
			return MatchService.debugState()
		elseif cmd == "registries" then
			local out = {}
			for _, k in { "Abilities", "Heroes", "Modes", "Rules" } do
				local ids = {}
				for _, d in Ctx.Registries[k]:list() do
					table.insert(ids, d.id)
				end
				out[k] = ids
			end
			local kiosks = {}
			for _, q in MatchService.queues() do
				table.insert(kiosks, q.key .. "=" .. tostring(q.kiosk and q.kiosk:GetFullName()))
			end
			out.Kiosks = kiosks
			return out
		elseif cmd == "addBot" then
			local s = Sessions.addBot(a)
			if b then
				MatchService.joinQueue(s, b)
			end
			return s.name
		elseif cmd == "queueBot" then
			local s = Sessions.getBot(a)
			return s and MatchService.joinQueue(s, b)
		elseif cmd == "removeBot" then
			Sessions.removeBot(a, b or "disconnect")
			return true
		elseif cmd == "pushBot" then
			local s = Sessions.getBot(a)
			if s and s.root then
				s.root:ApplyImpulse(b * Ctx.Units.STUDS_PER_METER * s.root.AssemblyMass)
				return true
			end
			return false
		elseif cmd == "placeBot" then
			local s = Sessions.getBot(a)
			if s and s.root then
				s.root.AssemblyLinearVelocity = Vector3.zero
				s.root.CFrame = CFrame.new(b)
				return true
			end
			return false
		elseif cmd == "forceOut" then
			-- report several fighters out within one server tick (same code path as ring-outs)
			local results = {}
			for _, name in a do
				local s = Sessions.findByName(name)
				results[name] = s and MatchService.reportOut(s, b or "ringout") or false
			end
			return results
		elseif cmd == "setUlt" then
			local s = Sessions.findByName(a)
			if s and s.hero and s.hero.ultimate then
				s.ultCharge = math.clamp(b, 0, s.hero.ultimate.chargeMax)
				if s.model then
					s.model:SetAttribute("UltCharge", math.floor(s.ultCharge))
				end
				return s.ultCharge
			end
			return nil
		elseif cmd == "cooldowns" then
			local s = Sessions.findByName(a)
			local out = {}
			if s then
				for id, t in s.cooldowns do
					out[id] = t - Ctx.now()
				end
			end
			return out
		elseif cmd == "snapshotFor" then
			local m = MatchService.current()
			local s = Sessions.findByName(a)
			return m and s and MatchService.snapshot(m, s)
		end
		return nil
	end
	bf.Parent = ServerStorage
end

return TestHooks
