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

## Open — pending decisions

| ID | Question | Status |
| --- | --- | --- |
| O-003 | Which items are unique instances and which are stackable? | **Pending** — deferred by the creative director; P-001 is the working default. |
| O-006 | Enable Studio access to API services so saving can be tested against real DataStores in Studio. | **Pending** — creative director's account setting. |
| O-007 | Gathering nodes: per-player (each player on their own timer) or shared (first come)? | **Pending** — engineering default proposed: per-player. |
| O-008 | How players reach the first region: ramp/bridge from the Sandbox (no ModeHub change) or a new spawn location (small ModeHub change)? | **Pending** — engineering default proposed: ramp/bridge. |
| O-009 | Placeholder theme and name for the first region. | **Pending** — engineering default proposed: "The Tea Garden". |
| — | Milestone 2 (first gathering region) scope. | **Pending approval.** |

## Suggestions (not approved)

| ID | Suggestion |
| --- | --- |
| S-004 | Milestone 2 = one open-world gathering region (loot tables, collectible nodes, pickups gated by existing movement skill) as the first active income source. |
| S-005 | Before trading ships, add escrow and recovery so a two-profile trade survives a crash between the two saves. |
| S-006 | Add a MessagingService "release your lock" request so a player rejoining a new server after a crash is not blocked for up to LockStaleSeconds. |
| S-007 | Adopt Rojo so `src/` becomes the live source of code; test the first sync on a copy of the place. |
