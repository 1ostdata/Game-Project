-- Balance: tunable economy parameters, kept apart from logic. Every value here is EXPERIMENTAL until the
-- creative director approves it (see ServerStorage.ProjectDocs.DecisionRegister).
return table.freeze({
	MaxCurrency = 1e12, -- per currency, per profile
	MaxStack = 1e9, -- per stackable item, per profile
	MaxInstances = 2000, -- unique items per profile (Pit storage will limit this physically later)
	MaxOpsPerTransaction = 64,
	LedgerKeep = 50, -- most recent transactions kept inside each profile
	-- The Pit (Milestone 3). Sizes in cells/layers; a cell is CellStuds wide, a layer LayerStuds tall.
	Pit = table.freeze({
		Size = table.freeze({ x = 6, z = 6, layers = 4 }), -- starter Pit (EXPERIMENTAL)
		MaxSize = table.freeze({ x = 10, z = 10, layers = 8 }), -- upper bound any Pit size must respect
		CellStuds = 8,
		LayerStuds = 6,
		-- "full": every cell under an item's base must be occupied; "any": at least one; "none": no rule
		Support = "full",
		CommandBurst = 10, -- build requests a player may send at once
		CommandPerSecond = 5, -- and sustained per second
		AccessMargin = 6, -- studs outside your bay that still count as being in your Pit
	}),
	-- Pit effects (Milestone 4, D-031). All numbers EXPERIMENTAL. Bonuses are in percentage points (pp) of a
	-- gathering reward: +10 pp Teacup Shard yield = +10 % of the Teacup Shards each gather gives.
	Effects = table.freeze({
		LocalCap = 100, -- % : sum of local amplifiers on one producer
		GlobalCap = 25, -- % : sum of global amplifiers on one producer
		StatCap = 150, -- pp : total bonus for one gathering stat
		MaxRadius = 6, -- cells
		-- tags an effect may filter on
		Tags = table.freeze({ "industrial", "agricultural", "commercial", "storage", "structure" }),
	}),
	Gather = table.freeze({
		MaxPerMinute = 40, -- gathering spots one player may collect in any 60 s window
		SlamLandWindow = 0.5, -- s after a Slam lands during which it can open a slam-gated spot
		-- studs/s; the ball's path between two server frames only counts as a sweep if it is no faster than this
		-- (about 42 m/s, above every real move); a faster jump (teleport, respawn) only counts where it lands
		MaxSweepSpeed = 150,
	}),
	Rarities = table.freeze({ "common", "uncommon", "rare", "epic", "legendary" }),
	RarityColors = table.freeze({
		common = Color3.fromRGB(205, 205, 205),
		uncommon = Color3.fromRGB(120, 205, 130),
		rare = Color3.fromRGB(95, 155, 240),
		epic = Color3.fromRGB(185, 115, 235),
		legendary = Color3.fromRGB(240, 185, 75),
	}),
})
