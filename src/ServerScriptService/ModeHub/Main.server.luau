-- ModeHub server entry point (Milestone 2: hero framework, rules, hub, Ringfall).
local Players = game:GetService("Players")

local Server = script.Parent
local Ctx = require(Server.Context)
Ctx.CG.ensure()
Players.CharacterAutoLoads = false
Ctx.init()

local RuleService = require(Server.RuleService)
local AbilityService = require(Server.AbilityService)
local Combat = require(Server.Combat)
local Sessions = require(Server.Sessions)
local MatchService = require(Server.MatchService)
local HubService = require(Server.HubService)
local TestHooks = require(Server.TestHooks)

RuleService.init()
AbilityService.init()
Combat.init()
MatchService.init(Sessions)
Sessions.bindMatch(MatchService)
HubService.init(MatchService, Sessions)
TestHooks.start(Sessions, Combat, MatchService)
Sessions.start()
Ctx.event("ServerReady", { killY = Ctx.killY, gravity = workspace.Gravity, heroes = #Ctx.Registries.Heroes:list(), modes = #Ctx.Registries.Modes:list() })
