# Design decisions

Register of decisions for the project. Migrated on 2026-12-01 from the place's
`ServerStorage.ProjectDocs.DecisionRegister`. ChatGPT may restructure this document; keep the IDs stable so
the development log and code comments still point to the right entry.

**Status key**

| Prefix | Status | Meaning |
| --- | --- | --- |
| D- | Established | Decided by the creative director. Do not change without their request. |
| A- | Approved | Proposed by engineering and approved by the creative director. |
| P- | Provisional | Engineering default used so work could continue; cheap to change. |
| O- | Open / pending | Needs a creative-director decision before dependent work starts. |
| S- | Suggestion | Engineering recommendation, not approved. |

All example names, numbers, prices, sizes and odds are **experimental** unless marked approved.

## Established — master brief (2026-12-01)

| ID | Decision |
| --- | --- |
| D-001 | The existing movement system is preserved unless the creative director requests a change. |
| D-002 | Fundamental mobility does not keep increasing through account progression. |
| D-003 | Specialized environmental abilities and equipment may add situational movement capabilities. |
| D-004 | Mechanical skill affects efficiency and access to certain activities. |
| D-005 | Target economic balance is about 80% active and 20% independently passive. |
| D-006 | The Pit is a physical 3D environment with a top-down construction interface. |
| D-007 | Pit items have variable footprints and can interact vertically. |
| D-008 | Physical connections are not universally required; specific items may add pipes or connections. |
| D-009 | Item effects can be local, spatial, global, conditional or transformative. |
| D-010 | Broader effects are generally rarer and weaker per affected item. |
| D-011 | Individual item instances can carry different modifiers. |
| D-012 | Pit space unlocks through collection progression. |
| D-013 | Maximum solo footprint of about 10x10 is an experimental target. |
| D-014 | Item storage occupies physical space in The Pit. |
| D-015 | Equipment is installed and exchanged inside The Pit. |
| D-016 | Co-op profiles have one fully shared Pit with combined capacity (no individual plots). |
| D-017 | Discovery infrastructure can improve specific drop odds, reveal opportunities or unlock item families. |
| D-018 | Industrial, agricultural and commercial specialization emerges from player choices, not fixed classes. |
| D-019 | Auction House uses player-operated merchant businesses plus centralized listing discovery. |
| D-020 | Economic research, valuations and trading tools live in the game; no companion website. |
| D-021 | Monetization may grant functional economic advantages through tradable vouchers and predetermined items. |
| D-022 | Art identity: Wonderland-inspired storybook surrealism (surrealist paintings, classic illustrations). |
| D-023 | Technical: data-driven definitions; balance parameters separate from logic; server authority over inventories, currency, ownership, trading, placement, purchases and multiplayer rewards; persistent unique IDs for valuable item instances; versioned schemas with migrations; duplication prevention; developer tools; automated tests; placeholder assets allowed. |
| D-024 | Work proceeds one milestone at a time; the project stays playable after each milestone. |

## Established — answers (2026-12-01)

| ID | Decision |
| --- | --- |
| D-025 | (was O-001) The existing PvP layer (Ringfall, booping, heroes, Hub) is set aside for now: no new work on it, and it is left intact rather than removed. |
| D-026 | (was O-002) One currency. |
| D-027 | (was O-004) One place for now; split into several places later. |
| D-028 | (was O-005) Our own session-locked profile store (built in Milestone 1). |
| D-030 | (2026-12-01) Milestone 2 approved as proposed, with the engineering defaults: gathering spots are per-player, each on its own timer (was O-007); players reach the region by a bridge/ramp from the Sandbox with no ModeHub code change (was O-008); placeholder region theme "The Tea Garden" (was O-009). |
| D-031 | (2026-12-01, Milestone 4 / Issue #3) Effect stacking v1 approved: own output = (base + Bountiful) x (1 + Swift %), then local amplifiers summed (cap +100 %), then global amplifiers (cap +25 %); each gathering stat capped at +150 percentage points. Amplifiers amplify producers only, never other amplifiers. Caps and magnitudes remain experimental numbers in `Balance.Effects`. |
| D-032 | (Milestone 4) Experimental item roles approved: Hatter's Kettle produces Teacup Shard yield; Melting Clock amplifies producers directly below it; Mushroom Lamp amplifies adjacent agricultural items; Red Queen's Tower is a weak global amplifier; Looking-Glass Cabinet and Checkerboard Slab have no effects; Founder's Lantern is a non-functional collectible; two dev-grant-only prototypes (Tick-Tock Gearworks, Teacup Press). Numbers are experimental. |
| D-033 | (Milestone 4) Small gathering bonuses round by carrying the fraction to the player's next pickup of the same reward (no extra randomness). |
| D-034 | (Milestone 4) Pit bays: a waiting line now (next free bay assigned automatically); bays created on demand are a later option. |
| D-035 | (2026-12-01, Milestone 5 / Issue #5) Slice 1 approved as proposed: deliverable A first; the Dormouse as an optional guide near the spawn (F to talk, J to hide/reopen the tracker, guidance skippable without losing rewards); the starter commission (gather 8 Teacup Shards → Hatter's Kettle; install it; earn 1 Pit bonus shard → Mushroom Lamp + Hatter's Kettle; make the Lamp boost a Kettle → 20 Marks); signposts, bridge arches and a Pit Hall landmark; a dormant mushroom ring in the Tea Garden as the hook for the slice 3 discovery. Counts, rewards and texts are experimental. |
| D-036 | (2026-12-01, Milestone 5 slice 2 / Issue #7) Approved as proposed: the Curiosity Catalogue (K) with availability derived from loot tables, commissions and shops; discovery recorded on first acquisition (persisted, never inferred); spoiler rule (drop-only items hinted until found, dev-only items hidden). The March Hare's Tea Cart sells unmodified items at fixed prices: Mushroom Lamp 25 Marks + 10 Teacup Shards, Hatter's Kettle 30 + 15, Checkerboard Slab 15 + 10, Looking-Glass Cabinet 40 Marks (experimental). V toggles the influence lines in build mode. |
| D-037 | (2026-12-01, was S-009) Gathering spots with touch or speed gates count only when the ball arrives (its previous position was outside the spot's reach). Resting inside a spot never collects it again; roll out and back in. |
| D-029 | Collaboration: ChatGPT handles game design, research, creative direction support and functional specifications; Claude handles technical implementation, testing and debugging. Approved design documentation is the authoritative source of requirements. Shared repository: `1ostdata/Game-Project`. |

## Approved

| ID | Decision |
| --- | --- |
| A-001 | (was S-001) Milestone 1 = persistence and item-instance foundation first. |
| A-002 | (was S-002) All valuable changes go through one server transaction API that is all-or-nothing and writes a ledger entry. |
| A-003 | (was S-003) Item UIDs are GUIDs minted only on the server; repeated or unknown items found on load are quarantined, never deleted. |

## Provisional (engineering defaults)

| ID | Default |
| --- | --- |
| P-001 | (for O-003) Pit items and equipment are unique instances; raw resources are stackable counts. |
| P-003 | One currency (D-026), defined as data; placeholder name "Marks" (`cur.marks`) is experimental. |
| P-004 | (for O-006) Studio uses an in-memory profile store while Studio API access is off. |
| P-005 | (Milestone 3, for O-012) Starter Pit 6 x 6 cells x 4 layers; cell 8 studs, layer 6 studs; any size validated up to 10 x 10 x 8 (`Balance.Pit`). |
| P-006 | (Milestone 3, for O-011) Support rule `full`: every cell under an item's base must be occupied; ground layer always supported. `any` / `none` are a config switch. An item that holds another up cannot be removed or moved out from under it. |
| P-007 | (Milestone 3, for O-010) Containers: Looking-Glass Cabinet holds 6 unique items and works only while installed. A non-empty container cannot be taken out of the Pit (empty it first). Stored items are never deleted. Carry capacity: unlimited for now. |
| P-008 | (Milestone 3, for O-014) Each player in a server gets one of 4 Pit Hall bays that displays their own Pit; bays are display slots, not plots. Pit data lives in the profile (`data.pit` with `scope = "profile"`, ready for a shared co-op scope later). |
| P-009 | (Milestone 3, for O-013) Installed items are solid for the ball. |
| P-011 | (Milestone 5) The starter commission starts by itself for every profile, existing ones included, with no inferred progress. Step rewards are delivered automatically when the server sees the step done (no return trip to the Dormouse). Talking to the Dormouse only gives directions. |
| P-012 | (Milestone 5) Item availability labels: Kettle and Lamp available (starter commission; Kettle also from existing drops); Clock and Tower available as rare drops; Slab and Cabinet future; Founder's Lantern, Gearworks and Press dev-only. |
| P-010 | (Milestone 3) Build mode pauses the ball's input through the controller's existing input-lock flag (no ModeHub file changed) and draws its camera after the game camera; both are restored on exit. |

## Open — pending decisions

| ID | Question | Status |
| --- | --- | --- |
| O-003 | Which items are unique instances and which are stackable? | **Pending** — deferred by the creative director; P-001 is the working default. |
| O-006 | Enable Studio access to API services so saving can be tested against real DataStores in Studio. | **Pending** — creative director's account setting. |
| O-010 | Carry capacity for unique items, and what happens on overflow (refuse pickup, send to Pit storage, or a mailbox)? | **Pending** — P-007 (unlimited) until decided. |
| O-011 | Pit support rule: full, any or none? | **Pending** — P-006 (full) until decided. |
| O-012 | Is a 6 x 6 x 4 starter Pit right, and how should it grow with collections (D-012)? | **Pending** — P-005 until decided. |
| O-013 | Should installed Pit items be solid for the ball? | **Pending** — P-009 (solid) until decided. |
| O-014 | Pit bays are per-server display slots (4 per server). Should the Pit later move to its own place (D-027 allows splitting)? | **Pending** — P-008 until decided. |
| O-015 | Removing a non-empty container: refuse (current) or spill the contents to carried? | **Pending** — P-007 (refuse) until decided. |

## Suggestions (not approved)

| ID | Suggestion |
| --- | --- |
| S-004 | Milestone 2 = one open-world gathering region (loot tables, collectible nodes, pickups gated by existing movement skill) as the first active income source. |
| S-005 | Before trading ships, add escrow and recovery so a two-profile trade survives a crash between the two saves. |
| S-006 | Add a MessagingService "release your lock" request so a player rejoining a new server after a crash is not blocked for up to LockStaleSeconds. |
| S-008 | (Milestone 5) Step 1 often needs a second sweep because about 30 % of token pickups give Marks. Either lower the count to 6, or add a tracker line such as "tokens come back after a short while; the floating saucers count too". |
| S-009 | **Approved as D-037.** (Milestone 5 slice 2) Idle gathering: a ball resting inside a touch spot's radius collects it again at every respawn (235 gathers in about 162 idle minutes during a paused playtest), which conflicts with D-005. Count a touch or speed spot only when the ball enters its radius, i.e. its previous position was outside. |
| S-007 | Adopt Rojo so `src/` becomes the live source of code; test the first sync on a copy of the place. |
