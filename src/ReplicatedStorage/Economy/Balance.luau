-- Balance: tunable economy parameters, kept apart from logic. Every value here is EXPERIMENTAL until the
-- creative director approves it (see ServerStorage.ProjectDocs.DecisionRegister).
return table.freeze({
	MaxCurrency = 1e12, -- per currency, per profile
	MaxStack = 1e9, -- per stackable item, per profile
	MaxInstances = 2000, -- unique items per profile (Pit storage will limit this physically later)
	MaxOpsPerTransaction = 64,
	LedgerKeep = 50, -- most recent transactions kept inside each profile
	Rarities = table.freeze({ "common", "uncommon", "rare", "epic", "legendary" }),
	RarityColors = table.freeze({
		common = Color3.fromRGB(205, 205, 205),
		uncommon = Color3.fromRGB(120, 205, 130),
		rare = Color3.fromRGB(95, 155, 240),
		epic = Color3.fromRGB(185, 115, 235),
		legendary = Color3.fromRGB(240, 185, 75),
	}),
})
