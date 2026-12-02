-- Economy server entry point (Milestone 1: persistence and item instances; Milestone 2: gathering; Milestone 3: The Pit;
-- Milestone 5: guided commissions).
-- Independent of the ModeHub movement/combat scripts, which it does not touch.
local Service = require(script.Parent.Service)
Service.start()
require(script.Parent.Gathering).start(Service) -- Milestone 2: open-world gathering spots
local PitService = require(script.Parent.PitService)
PitService.start(Service) -- Milestone 3: The Pit
require(script.Parent.Commissions).start(Service, PitService) -- Milestone 5: starter commission and guidance
require(script.Parent.ShopService).start(Service) -- Milestone 5 slice 2: the Tea Cart (fixed-offer shops)
