# Development log

Newest entries first. Engineering (Claude) adds an entry after every task. Decision IDs refer to
[DESIGN_DECISIONS.md](DESIGN_DECISIONS.md). Migrated on 2026-12-01 from the place's `ServerStorage.ProjectDocs.DevLog`;
entries below that date were written there.

---

## 2026-12-01 — Milestone 2 complete: the Tea Garden (first gathering region)

Approved as proposed with the engineering defaults (D-030): spots on a per-player timer, a bridge from the
Sandbox (no ModeHub change), placeholder theme "The Tea Garden". Branch `claude/milestone-2`.

**What players get**

- A bridge ramps up over the Sandbox rim (east side, z = 0) and down into a 320 x 330 stud walled garden.
- 25 gathering spots in 7 types, at least 3 of each, each reachable only with its intended existing move:

| Spot | Tier / gate | Reached by | Respawn | Rewards (experimental) |
| --- | --- | --- | --- | --- |
| Teacup Token (6) | 0, touch | rolling | 45 s | shards or Marks |
| Floating Saucer (4) | 1, touch | a hop (floats above roll height) | 60 s | more shards/Marks, gear chance |
| Ledge Teapot (3) | 2, touch | wall bounce onto a 9-stud terrace | 90 s | gears, Marks |
| Tower Clock (3) | 3, touch | bounce away from a wall onto a 21-stud tower | 120 s | sand, gears, Marks, 5% Hatter's Kettle |
| Island Crown (3) | 4, touch | grapple swing onto a 45-stud island | 180 s | sand, gears, Marks, 8% Melting Clock, 2% Red Queen's Tower |
| Glass Cocoon (3) | speed | touching it at Fireball speed (53.5 studs/s) via a grapple swing | 120 s | 15-25 Marks, sand chance |
| Buried Burrow (3) | slam | a Slam landing within the slam radius | 120 s | gears, 10% Hatter's Kettle |

- A collected spot disappears for that player only and returns when its timer ends; reward messages pop up
  above the cooldown HUD. Placeholder greybox art (storybook pastels, giant teacups, a mushroom).

**How it works**

- The server decides every pickup from its own view of the ball (position, velocity, the fighter's
  `Slamming` attribute). There is no client request to claim a spot. Checks: swept contact along the ball's
  path this frame, minimum horizontal speed for cocoons, a real Slam landing (fast descent then the server ends
  the slam) for burrows, per-player timer, and at most 40 spots per player per minute.
- A path faster than 150 studs/s between two server frames (teleport, respawn, correction) gets no swept credit.
- Rewards are rolled on the server from data-driven loot tables and granted in one transaction
  (`gather:<spotType>` in the ledger).

**Files**

- New: `ReplicatedStorage/Economy/Defs/LootTables/TeaGarden`, `Defs/NodeTypes/TeaGarden`,
  `Remotes/Gather` (RemoteEvent); `ServerScriptService/Economy/Gathering`, `Loot`;
  `StarterPlayerScripts/Economy/GatherClient`; `ServerStorage/WorldTools/TeaGardenBuilder`.
- Changed: `Economy/Validate` (loot table and spot type checks), `Registries` (LootTables, NodeTypes),
  `Balance` (Gather settings), `Service` (`addSnapshotField`), `DevCommands` (`register`), `Main` (starts
  Gathering), `DevPanel` (gathering line, Reset spot timers), `Tests` (+7 tests).
- World: `Workspace.World.TeaGarden` (74 parts) is built by `TeaGardenBuilder`; geometry lives in the place,
  the builder lives in `src/`. `default.project.json` now also maps `ServerStorage/WorldTools`.

**Configuration**

- `Balance.Gather`: `MaxPerMinute` 40, `SlamLandWindow` 0.5 s, `MaxSweepSpeed` 150 studs/s.
- Spot types (`Defs/NodeTypes`): tier, gate, radius, respawn (validated 1-600 s), loot table.
- Loot tables (`Defs/LootTables`): pools of weighted entries (currency, stack, item or nothing).

**Developer controls**

- Dev panel (`]`): new line "gathering this session" (spots taken, currency/min, resources/min, items) and a
  **Reset spot timers** button.
- Rebuild the region: `require(game.ServerStorage.WorldTools.TeaGardenBuilder).build()` in the Studio command
  bar (Edit mode). It replaces `Workspace.World.TeaGarden` only.

**Tests**: 25 automated tests pass on a playtest server (18 from Milestone 1 + 7 new: shipped loot/spot
validation, broken loot tables rejected, 10,000-roll weight check within 3%, all-or-nothing reward grants, the
four gates, swept-credit limit for teleports, spot timers and the per-minute cap).

**Playtest (scripted inputs on the real movement system)**

- Bridge: rolled from the Sandbox over the rim into the garden at normal speed.
- Tier 0 rolled through and collected. Tier 1 not collected when rolling underneath; collected with a hop.
- Tier 2: a plain jump stops at the terrace face (peak 107.5); a wall bounce lands on the terrace (peak 119.8)
  and collects the teapot.
- Tier 3: a plain wall bounce peaks at 119.7, below the 124.9 needed; bouncing away from the wall peaks at 129.9
  and collects the clock.
- Tier 4: a grapple swing from the bar peaks at 195 and collects the island crown.
- Speed: rolling at the 35.7 studs/s cap does not open a cocoon; after a grapple swing the cocoons passed at
  55.2 and 54.0 opened and the one passed at 52.8 did not.
- Slam: rolling over a burrow does nothing; a Slam landing beside it opens it.
- Teleporting across the token field collects nothing. Collected spots hide for that player and reappear on
  reset. Dev panel stats matched the collected rewards.
- Fixed during testing: shallow ledges (overshot after a wall bounce, now 50-stud terraces), grapple bars
  misplaced for a pendulum swing (islands moved past the swing's top), border too low (ball could leave the
  world off a terrace; now 16 studs), spots not hiding under Workspace streaming (spot models are now Atomic and
  the client looks parts up each frame), and swept credit across a debug teleport (now speed-limited).
- Verification: all 74 scripts in the place match `src/` byte-for-byte; no ModeHub file changed.

**Known limitations**

- Reachability was tested with scripted inputs, not by a human. Landing on the islands after the swing and on
  the towers after an away-bounce needs steering; the script overshot both but collected in flight. Tuning by
  hand is recommended.
- Speed and slam numbers come from base movement parameters; hero-specific overrides are not considered yet.
- Spot timers are in memory: rejoining resets them (respawns are capped at 10 minutes for that reason).
- A server that changes its world after start does not pick up new spots until restart.
- Not tested with two players at once (tool limitation); per-player timers are independent by design.
- All reward numbers, respawn times and the per-minute cap are placeholders awaiting approval.

**Next step**: creative director playtest of the Tea Garden and approval (or changes) of the reward numbers;
then the next milestone (recommended: The Pit, first version).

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
