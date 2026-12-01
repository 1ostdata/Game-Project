# Development log

Newest entries first. Engineering (Claude) adds an entry after every task. Decision IDs refer to
[DESIGN_DECISIONS.md](DESIGN_DECISIONS.md). Migrated on 2026-12-01 from the place's `ServerStorage.ProjectDocs.DevLog`;
entries below that date were written there.

---

## 2026-12-01 — Repository connected

**What changed**

- Cloned `1ostdata/Game-Project` to `Documents\Game-Project`. The repository held only a starter `README.md`,
  which was left untouched.
- Exported every script from the live place into `src/` in Rojo layout: 68 scripts (ModeHub movement/combat,
  Economy, test tools, client scripts) plus 7 remotes as `.model.json`. No script in the place was modified.
- Verified the export byte-for-byte: for all 68 scripts, the file size and a per-script checksum match the
  sources in Studio (0 differences).
- Added `default.project.json` (maps only the project's own folders; `$ignoreUnknownInstances` on every
  service so world geometry, `ServerStorage.ModeHubAssets` and other unlisted instances are never touched),
  `.gitignore` (lock files, tooling output, secret files), `.gitattributes` (LF line endings for scripts),
  `CLAUDE.md` (engineering workflow), and this log plus `DESIGN_DECISIONS.md` migrated from the place.
- Recorded D-029 (collaboration roles).

**Not included in the repository**

- World geometry (Sandbox, Hub), `ServerStorage.ModeHubAssets` (the BallCup union used by the ball visuals)
  and other non-script instances. They stay in the place.
- `ServerStorage.ProjectDocs` (the old in-place log and register): superseded by these documents and left in
  the place, unchanged.

**Known limitations**

- Rojo is not installed yet. Until it is, the place is where code runs; after Studio edits, re-export to `src/`
  and verify before committing (see `CLAUDE.md`).
- `AGENTS.md` and the design documents in `docs/` are not written yet (ChatGPT's area).

**Next step**

- Creative director: approve Milestone 2 and answer O-007..O-009 (see DESIGN_DECISIONS.md).
- Optional: install Rojo and test a sync on a copy of the place (S-007).

---

## 2026-12-01 — Decisions + Milestone 2 proposal

Creative director answered: PvP layer set aside (D-025), one currency (D-026), one place for now (D-027), own
profile store (D-028); unique-vs-stackable deferred (O-003, P-001 stays the default).

Inspection for Milestone 2: movement rays use an exclude-nothing filter, so any collidable part is valid
terrain for rolling, grapple and wall bounce. All areas share floor Y = 100 (the kill plane derives from it).
Player fighters carry an `OwnerUserId` attribute and a `Root` part, so the economy can observe position and
speed read-only. Spawn locations (hub, sandbox) are hard-coded in `ModeHub/Context`.

Milestone 2 (first gathering region) proposed; awaiting approval and O-007..O-009.

---

## 2026-12-01 — Milestone 1 complete (place version 80)

Persistence and item-instance foundation (A-001..A-003, provisional P-001..P-004). No gameplay changes.

**Files (all new)**

- `ReplicatedStorage.Economy`: `Util`, `Balance` (tunable caps and rarities), `Validate`, `Registries`;
  `Defs/Currencies`, `Defs/Items` (`Resources`, `PitItems`), `Defs/Modifiers` (placeholder content,
  experimental); `Remotes/Sync` (RemoteEvent, server to owner snapshots), `Remotes/Dev` (RemoteFunction,
  developer commands).
- `ServerScriptService.Economy`: `Main` (Script entry), `Service` (players, autosave, shutdown, sync, dev
  remote), `ServerConfig`, `ProfileStore` (session locks), `StoreAdapters` (DataStore and in-memory),
  `Migrations` (schema v1), `Transactions` (atomic operations and ledger), `ModRoll`, `Uid`, `DevCommands`, `Tests`.
- `StarterPlayer.StarterPlayerScripts.Economy`: `EconomyState` (client read-only mirror), `DevPanel` (LocalScript).

**Configuration**

- `ServerConfig`: DataStoreName, KeyPrefix, AutosaveSeconds 60, LockStaleSeconds 180, LoadAttempts 6,
  LoadRetryDelay 2, SaveRetries 3, StudioStore `"auto"`/`"memory"`, AdminUserIds, SyncMinInterval.
- `Balance`: MaxCurrency 1e12, MaxStack 1e9, MaxInstances 2000, MaxOpsPerTransaction 64, LedgerKeep 50,
  Rarities, RarityColors.

**Developer controls**

- Dev panel: press `]` or click **ECON** (Studio playtests; live servers only for `ServerConfig.AdminUserIds`).
  +100 / -250 currency, random resources, random Pit item, per-item remove (X), Save now, Run tests, Wipe my
  profile (click twice).
- Server: `require(game.ServerScriptService.Economy.Tests).run()` returns `{ passed, failed, results, ms }`.
- Other systems: `Service.getProfile(player)`, `Service.transact(reason, function(tx) ... end)`.

**Tests**: 18 automated tests, all passing in Edit mode and on a playtest server (about 15 ms). Mutation check:
disabling the lock-ownership check failed 4 tests; loosening amount validation failed 2.

**Playtest**: profile loads on join; every dev command applied or refused correctly (overdraft, unknown item,
decimal amount, junk arguments, double remove, rate limit); snapshots sync; the ledger records each change;
wipe works; the panel fits. ModeHub fingerprint unchanged (44 scripts, fnv 3ab77350 before and after).

**Known limitations**

- Real DataStore saving is untested in Studio until API access is turned on (O-006); the DataStore adapter
  shares its logic with the tested in-memory path but has not run against Roblox servers.
- A move between two profiles is atomic in memory but saved as two separate writes (S-005).
- After a server crash, a rejoining player can be refused for up to LockStaleSeconds (S-006).
- Duplicate-ID detection covers profiles loaded on the same server only; cross-server detection needs a
  global index (later, with trading).
- Snapshots send the full inventory on every change; fine at current sizes, to be made incremental later.
- Studio prints one "StudioAccessToApisNotAllowed" line from the DataStore probe; harmless.
- Unversioned legacy data would be replaced by migration step 0 (none exists).

**Next step**: Milestone 2, first open-world gathering region (S-004).

---

## 2026-12-01 — Brief

Master brief received: the game becomes a multiplayer open-world ball-movement game built around exploration,
economic progression, rare items and The Pit (3D engine-building sandbox). All brief requirements recorded as
D-001..D-024.

Inspection of the place (version 73):

- Movement, combat and abilities live under `ReplicatedStorage.ModeHub`, `ServerScriptService.ModeHub` and
  `StarterPlayer.StarterPlayerScripts.ModeHub`. Protected by D-001.
- Existing data-driven pattern: `ReplicatedStorage.ModeHub.Shared.Registry` (append-only registries keyed by
  string id, frozen definitions, cross-checked on load). New item and economy definitions reuse it.
- Server authority already exists for movement (`Authority`), abilities (`AbilityService`) and combat
  (`Combat`), with sequence numbers, spawn generations and rate limits in `Sessions`.
- Content: hero Bellwether, Ringfall match mode, Hub, practice Sandbox with dummies.
- Missing: persistence, player profiles, inventory, currency, item instances, trading, The Pit, open-world regions.
- Studio access to API services is disabled, so DataStore calls fail in Studio (O-006).

**Earlier work in this place (before the brief)**

- Dummy boop double-launch fix and boop lead prediction (version 58).
- Info bar synced to the drawn ball; capsule ball look with per-account colour and the player's avatar inside
  (version 63), later refined: tinted cup, rolling shell with an upright avatar, smears/band/rim removed
  (version 73).
- Reported "slam duplicates the player": not reproducible in game code; most likely Studio's Ctrl+A / Ctrl+D
  shortcuts during playtests. Unconfirmed.
