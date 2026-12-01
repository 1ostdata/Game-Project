-- Economy server entry point (Milestone 1: persistence and item instances; Milestone 2: gathering).
-- Independent of the ModeHub movement/combat scripts, which it does not touch.
local Service = require(script.Parent.Service)
Service.start()
require(script.Parent.Gathering).start(Service) -- Milestone 2: open-world gathering spots
