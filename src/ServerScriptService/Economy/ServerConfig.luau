-- ServerConfig: persistence and admin settings for the economy server (EXPERIMENTAL values).
return table.freeze({
	DataStoreName = "PlayerProfiles_v1",
	KeyPrefix = "u_",
	AutosaveSeconds = 60,
	-- A lock not refreshed for this long belongs to a dead server and may be taken over. Must stay well above
	-- AutosaveSeconds, because every autosave refreshes the lock.
	LockStaleSeconds = 180,
	LoadAttempts = 6,
	LoadRetryDelay = 2,
	SaveRetries = 3,
	-- Studio only. "auto": real DataStores when Studio API access is on, otherwise an in-memory store that is
	-- thrown away when the playtest ends. "memory": always use the in-memory store in Studio.
	StudioStore = "auto",
	-- Live-server admins who may use the economy dev panel. Studio playtests are always allowed.
	AdminUserIds = table.freeze({}),
	SyncMinInterval = 0.1, -- seconds between profile snapshots sent to a client
})
