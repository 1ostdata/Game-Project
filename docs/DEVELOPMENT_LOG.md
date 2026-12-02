# Development log

Newest entries first. Engineering (Claude) adds an entry after every task. Decision IDs refer to
[DESIGN_DECISIONS.md](DESIGN_DECISIONS.md). Migrated on 2026-12-01 from the place's `ServerStorage.ProjectDocs.DevLog`;
entries below that date were written there.

---

## 2026-12-01 — Riverbank scene: classic studded bricks instead of terrain (art request)

The creator asked for the riverbank's terrain to be removed and replaced with studs, and chose classic studded
bricks over smooth parts.

- **Terrain removed:** the place now has no terrain at all (`Terrain:CountCells()` = 0). The map-wide terrain
  settings from the earlier passes (`Decoration` off, water and material colours) are left as they were; they have
  no visible effect without terrain.
- **Brick ground:**
  - The banks, the far fields and the pond bed are Plastic parts with the classic Studs top surface. They sit on a
    grid of 2-stud cells near the viewer and 4-stud cells beyond depth 80.
  - Heights snap to 0.4-stud plates, so the far fields rise in small terraces. Neighbouring cells of the same kind
    and height merge into one brick (483 bricks).
  - The near-bank fan and its lip were removed; the near bank is now bricks too, so its shore is stepped.
- **Water:** a translucent 0.4-stud layer (`Water` parts, non-collidable) over a studded bed brick, with the existing
  sheen and ripples on top.
- **Heights:**
  - Banks and shores are at y 140.0, and the pond bed at 138.8, one brick lower. The invisible shore ramps are no
    longer needed and were removed.
  - Flowers sit 0.2 studs above the ground so they rest on the studs.
- **Landmarks** from the saved view: spire 38.0% / 6.0%, bridge crown 20.9% across, far waterline 53.0% down (it was
  53.6%; the 4-stud cells move the shore slightly).
- **Walkability (playtest, actual, real keyboard input):**
  - The ball rests on the bank (143.88 against 143.93) and on the pond bed (142.68 against 142.73).
  - It rolls out of the pond over the far bank (W), up onto the near bank (S), and from the left channel onto the
    far bank (W then D).
- **Files:** `src/ServerStorage/WorldTools/RiverbankBuilder.luau` (Studio copy verified byte-for-byte, 40,400 bytes).
  2,778 instances in `Workspace.World.Riverbank`.
- **Tests:** 71/71 automated tests pass. No gameplay scripts or ModeHub files touched.
- **Known limitations:** the shoreline is stepped, as bricks are, so it follows the painting's curves less closely
  than the smooth version did.
- **Place:** not saved to Roblox by this change; the creator saves it.

---

## 2026-12-01 — Riverbank scene, second pass: match the painting from a saved camera (art request)

The creator supplied a capture of the v1 build and the target painting, and asked for the camera and shoreline
to be matched first, then the large shapes, light and colour, then the small details. The builder was rewritten
around one fixed camera; every placement is computed from screen positions in the painting's frame.

- **Saved view:** a `Camera` named `RiverbankView` inside `Workspace.World.Riverbank`.
  - Position (-777.5, 148, 577), looking toward (-777.5, 143.12, 477.12) (pitched down 2.8°). FOV 50.
  - The painting's frame is aspect 1.32. A wider viewport shows extra scene at the sides.
  - To use it, run `require(game.ServerStorage.WorldTools.RiverbankBuilder).view()` in the command bar. Alternatively,
    set `workspace.CurrentCamera.FieldOfView = 50` and move the camera to that position.
- **Landmarks** (measured on the built geometry from the saved view, as fractions of the frame):

  | Landmark | Target | Built |
  | --- | --- | --- |
  | Spire tip | 38% across, 6% down | 38.0%, 6.0% |
  | Bridge arch crown | 22% across | 20.9% across, 45.5% down |
  | Far waterline | just below halfway | 53.6% down |

  `B.landmarks(folder)` repeats this check.
- **Shoreline:**
  - The far and near shores are lines in screen space, turned into terrain columns.
  - The near bank is cut back through the centre so water fills the lower middle, with a grassy wedge on the left
    and a narrow planted edge on the right.
  - The near bank is a fan of part triangles from the camera's ground point, traced exactly along that line,
    because terrain's 4-stud cells showed as stair steps this close. It is smooth plastic in a warm dark green,
    with a darker lip at the water. The terrain under it is water, or land kept below the parts on the left.
- **Silhouettes:**
  - **Bridge:** an elliptical arch with daylight and water visible through it, and a gently rising parabolic deck.
    It has one ramp, on the left.
  - **Willow:** one bell-shaped canopy of a few hundred overlapping soft lobes, lit on the upper left and dark
    underneath, plus about 100 thin strands that end just above the pond.
  - **Trees and town:**
    - Distant trees are overlapping masses of different heights, with low foliage at the base and no bare trunks.
    - Sunlit shrubs hide the tower's base. The clock, spire and red roofs stay readable.
  - **Boat:** the red rowboat sits in the lower right and its interior is visible.
- **Light and colour:**
  - Lavender sky panel.
  - Sunlit yellow-green far bank, deep shade under the willow, dark foreground.
  - The pond has a gradient sheen (lavender at the far edge, green near the bank) and faint horizontal ripple lines.
  - From the saved view, the sky fills the background and terrain covers all the baseplate.
- **Details:**
  - Rocks, reeds (beside the boat, never across it) and the butterfly.
  - About 470 wildflowers in white, blue, pink, yellow and lilac. Each flower's size scales with its distance
    from the camera, so they read as small dabs instead of large discs.
- **Comparison passes:** captured from the saved view after each pass. The biggest differences fixed in the
  second pass were:
  - The willow read as a striped cylinder; it is now one domed canopy.
  - The flowers were large white discs; they are now small mixed dabs.
  - The near bank showed texture stripes and terrain steps or seams; it is now smooth and seamless.
- **Walkability (playtest, actual):**
  - The ball rests on the near bank at the expected height (143.98 against 144.03).
  - **Real keyboard input:** the ball rolls out of the pond onto the near bank, out over the far bank to the back
    of the scene, and out of the channel under the bridge sideways onto the far bank.
  - **Invisible underwater ramps:** these make that possible, and they sit along the near shore and the far shore.
    Without them, a ball at the near bank needed about 16 m/s to climb out.
  - **Off the south edge:** rolling south over the near bank leads off the creator's floor at its south edge
    (z 583). That edge was already open; it is not part of this scene.
- **Map-wide terrain settings** (unchanged from v1, this scene is the only terrain):
  - `Decoration` is off.
  - Water colour, transparency and reflectance are set.
  - The LeafyGrass, Grass, Ground and Mud colours are set.
- **Files:** `src/ServerStorage/WorldTools/RiverbankBuilder.luau` (Studio copy verified byte-for-byte:
  45,621 bytes). 2,714 instances in `Workspace.World.Riverbank`.
- **Tests:** 71/71 automated tests pass. No gameplay scripts were touched, and ModeHub is unchanged. Place saved
  (version 115).
- **Known limitations:**
  - Placeholder parts, not painted textures.
  - Lighting is the place's normal daylight, so there is no real dusk.
  - The flat bank colour has no brush texture.
- **Next step:** creator review from the saved view. Possible follow-ups: a scene-local colour grade, if a
  lighting change for the whole place is acceptable; textured decals for the banks.

---

## 2026-12-01 — Riverbank scene in the creator's grey area (art request)

The creator asked for a reference painting (a riverbank at dusk) to be built in their grey area: two parts at
x -871..-684, z 388..583 (a floor at y 135 and a 59-stud wall on the south edge). Built as an original 3D
interpretation with placeholder parts and terrain, viewed from the north edge toward the wall.

- **Contents:**
  - grass banks and a winding green river (terrain), with a back channel under a stone arch bridge
  - a church tower with a tall spire, corner pinnacles and a clock, behind eight red-roofed houses
  - a weeping willow (leaf curtains), dark tree masses framing both sides and bright bushes
  - two swans, a red rowboat with reeds, foreground rocks, about 460 wildflowers and a butterfly
  - a 420 x 230 lilac sky panel just in front of the creator's wall
- **Builder:** `ServerStorage.WorldTools.RiverbankBuilder` (`.build()` in Edit mode replaces `Workspace.World.Riverbank`
  and the terrain in the footprint). It has a fixed random seed, and `B.VIEW` holds the camera that frames the scene
  like the painting.
- **Changes outside the scene (worth knowing):**
  - The creator's floor and wall were **unanchored** (they would have fallen when the game ran); the builder anchors them.
  - Terrain settings are map-wide: `Decoration` off (short grass), water colour/reflectance/transparency, and
    Grass/Mud colours. This scene is the only terrain in the place (checked: no terrain anywhere else).
  - Global `Lighting` and the sky were not changed, so it shows in normal daylight. A real dusk would need a
    lighting change for the whole place.
- No gameplay, scripts or ModeHub touched. Place saved (version 107).

---

## 2026-12-01 — Idle gathering fix (S-009 → D-037), on the slice 2 branch

The creative director approved S-009. A touch or speed spot now counts only when the ball **arrives**: its
previous position must be outside the spot's reach (spot radius + ball radius).
- A ball resting inside a spot no longer collects it again at every respawn; rolling out and back in does.
- A teleport onto a spot still gives nothing, as before (the sweep starts at the new position).
- Slam spots are unchanged (they already need a Slam).
- Timers, caps, rewards and odds are unchanged.

**Files**: `ServerScriptService/Economy/Gathering` (`gateOk`, one extra check), `Tests`.

**Tests (actual results)**: **71 automated tests pass**.
- The two gate checks that counted a ball standing still inside reach now roll in from outside.
- New test:
  - standing still inside, moving within, or a fast ball already inside a speed spot: no pickup
  - re-entering: a pickup
  - an idle ball over 600 frames and several respawns collects exactly once
  - a teleport onto a spot gives nothing

**Live check (Studio, actual)**: rolled onto token tg.t0.3, collected once (at 1 s). Rested on top of it for
95 s (two respawns' worth): no further pickup. Rolled out and back in: collected again (at 96 s).

**Effect on players**: standing on a token no longer farms it. Normal sweeps are unchanged (every pass enters the
spot from outside). All 90 scripts verified byte-for-byte; ModeHub unchanged. Place saved (version 104).

---

## 2026-12-01 — Milestone 5, slice 2: Curiosity Catalogue, Tea Cart shop and Pit readability (Issue #7)

Assignment: [Issue #7](https://github.com/1ostdata/Game-Project/issues/7) (deliverable B of Issue #5). Proposal posted
on the issue and approved by the creative director (D-036). Branch `claude/milestone-5b`, **stacked on
`claude/milestone-5` (PR #6 → #4 → #2); nothing merged**.

**What players get**

- **The Curiosity Catalogue** (K, or the CATALOGUE button next to ECON):
  - search and filters for category, rarity, availability and owned
  - each entry shows name, rarity, tags, footprint and height, effects in plain language, and modifiers
    (inactive ones marked "inactive" with the reason)
  - **Where to get it**, derived from the real loot tables, commissions and shops; drop chances shown as
    rare/uncommon/common, never exact odds
  - an authored "Possibilities" line
  - **Yours**: counts carried/installed/stored, each copy with its modifiers and current effect, and a
    side-by-side compare of two copies
- **Spoiler rule**:
  - drop-only items you haven't found show as "???" with a hint (search never matches their hidden name)
  - dev-only items (Founder's Lantern, Gearworks, Press) are hidden unless owned, then labelled prototype
- **The March Hare's Tea Cart**, a striped cart beside the route between the bridges. F to browse.
  - Every offer shows exactly what you receive (unmodified item, footprint) and its price.
  - Buy asks for confirmation; you can leave without buying.
  - Prices (experimental): Lamp 25 Marks + 10 Shards, Kettle 30 + 15, Slab 15 + 10, Cabinet 40 Marks.
  - Unaffordable offers are greyed out with "(not enough yet)".
- **Build mode**:
  - **list**: a search box and Carried / Installed / Stored tabs (mouse, or T to switch), each row with its
    variant and UID tail; the highlighted item survives updates and filters. Installed rows select the
    item; Stored rows retrieve it.
  - **influence lines (V)**: gold = what the selected item boosts, blue = what boosts it, red = inactive,
    faint squares = the cells its local effects reach; items above the current layer draw faint
  - **inspector**: lists the same links in text
  - **move/place preview**: lists the links gained or lost next to the total change
- **After the commission**:
  - the tracker becomes an optional "What next?" card with four ideas (the cart, the Heights, the sleeping
    mushrooms, the catalogue), dismissable with J
  - the Dormouse's lines rotate through the same directions
  - step 1's hint adds "Tokens come back after a short while" (S-008 wording only; the count is still 8)

**How it works**

- `Economy.Catalogue` (shared, pure): definitions, derived sources and availability, and the personal state.
  - Discovered: persisted, `progress.flags["disc.<item>"]`, sent in the snapshot as `discovered`.
  - Owned: derived from the snapshot.
  - "Owned now (found before the catalogue existed)" is shown, and labelled, when an item is owned but has no
    discovery record.
- **Discovery** is written by `Transactions` in the same transaction as the first grant or move-in of an
  item, from any source. Nothing is inferred for older profiles. No schema bump: it uses the v3 `progress` maps.
- `ShopService` checks every request:
  - the shop and offer
  - the server-side ball distance to the keeper (talk radius + 6 studs)
  - the price shown vs the current price ("priceChanged")
  - the profile, the balance and item capacity (inside the transaction)
  - a rate limit (0.4 s)

  Payment, the item (`origin = "shop:<shop>:<offer>"`, the offer's fixed modifier list) and the counters
  `shop.<shop>.<offer>` and `spent.<id>` are one transaction. The last 20 requestIds per player are cached,
  so a retry returns the first answer. Purchases never touch gathering counters.
- `PitView` (shared, pure): list filter and tabs, selection keeping, links read from the authoritative
  `PitEffects` breakdown, links gained/lost, and effect regions (the same adjacency/above/below definitions as
  `PitGrid.spatialContext`).
- New definitions:
  - `Defs/Shops/TeaCart`
  - Npc `npc.march_hare` (`shop = ...`)
  - Dormouse `after` lines
  - commission `ideas`
  - item `devOnly` and `catalogue { hint, possibility }`

  All are validated at load (`Validate.shop` refuses dev-only items, modifiers outside the pool, bad prices and
  a keeper mismatch).

**Item availability**: unchanged loot odds. Slab and Cabinet now have a source (the cart); Clock and Tower stay
drop-only; Gearworks, Press and Lantern stay dev-only.

**Files**

- New: `Catalogue`, `PitView`, `ShopService`, `Defs/Shops/TeaCart`, `Remotes/Shop`, `CatalogueClient`,
  `ShopClient`.
- Changed: `Defs/Items/PitItems`, `Defs/Npcs/Npcs`, `Defs/Commissions/Starter` (texts, ideas), `Validate`,
  `Registries`, `Transactions` (discovery), `Service` (snapshot `discovered`), `Main`, `GuideClient`,
  `PitClient`, `WorldTools/StarterAreaBuilder` (cart), `Tests`.

**Authoring**

- **Add a shop offer:** add `{ id, item, mods = {}, price = { [id] = n }, why }` to a shop in `Defs/Shops`.
  The server, the shop panel and the catalogue's "where to get it" all read it. The validator refuses dev-only
  items and modifiers outside the item's pool.
- **Add a hint to a drop-only item:** set `catalogue = { hint = "...", possibility = "..." }` on its
  definition.
- **Mark a prototype:** set `devOnly = true`.

**Developer controls**: Studio-only hooks `CatalogueClientTest`, `ShopClientTest`, and new
`PitClientTest`/`GuideClientTest` commands (tab, search, rows, key, select, links, previewAt, pressF).

**Tests (actual results)**

- **70 automated tests pass**: 61 earlier ones plus 9 new:
  - shop/catalogue definition validation and broken-offer rejection
  - availability derived from the real registries (matches the audit)
  - definition vs discovery vs ownership vs visibility, with nothing inferred
  - discovery in the same transaction (failed transactions record nothing; old saves get none)
  - refused purchases take nothing: garbage, unknown shop/offer, too far, stale or extra price, not enough,
    full inventory
  - a purchase is one transaction: unmodified item, exact price, origin and counters, no gathering credit, a
    retry with the same requestId buys once, a ledger entry
  - purchases and discoveries survive a reload on another server
  - list tabs, search and selection keeping
  - influence links and the move preview equal the evaluation after the real move (the same total; a carried
    Lamp emits nothing)
- **Mutation checks**:
  - removing the retry cache fails the purchase test
  - removing the price check fails the validation test
  - removing the discovery write fails 3 tests

**End-to-end playtest (scripted, fresh in-memory profile, no dev grants until the final visual check; actual
results)**

- Spawn: catalogue opened with 6 entries visible (Clock and Tower as "???", dev items hidden). The Kettle page
  listed its 4 real sources.
- Commission: one sweep gave 8 shards → Kettle. Installed it (Enter on the highlighted list row, then the
  place request). Two more sweeps gave "+1 Pit" → Lamp + Kettle. Lamp at (4,3) next to the Kettle completed
  the commission.
  - Totals at that point: **29 Marks and 22 Shards**.
  - Tracker switched to "What next?".
  - The Dormouse's outro named the cart, the Heights, the mushrooms and K.
- Cart: "F  Browse The March Hare's Tea Cart" from 12 studs. First Buy → "Pay 25 Marks + 10 Teacup Shard for 1
  Mushroom Lamp (no modifiers)? Press Confirm". Confirm → bought. Balance 29 → 4 Marks, 22 → 12 Shards; the
  Lamp has no modifiers. The other offers show as not affordable.
- Placed the bought Lamp:
  - preview "Teacup Shard yield +2.2 pp, Links: + Mushroom Lamp → Hatter's Kettle"
  - after placing, the Kettle's inspector reads "Boosted by ← Mushroom Lamp +20.0%" twice
  - the catalogue Lamp page: "Discovered. You own 2: 0 carried, 2 installed", each copy with its effect
- Visual check of the lines (dev kit, labelled): Melting Clock above four Kettles drew four gold links; the
  tracker sat bottom-right above the ability HUD.
- **Found and fixed in this run**:
  - the shop's Buy buttons were pushed above the text by the list layout
  - link lines were hidden inside the item blocks (now drawn above them)
  - the "Ideas" card overlapped the ability HUD in build mode
- Verification: all 90 scripts match the place byte-for-byte; ModeHub's combined hash is unchanged
  (1415791416, same as slice 1). Place saved (version 103).

**Found, not changed (needs a decision): idle gathering.** The first playtest was left running while the
session was paused for about 162 minutes. The ball rested inside a teacup token's pickup radius and collected
it again at every 45 s respawn: 235 gathers with no input. This is the Milestone 2 touch-gate rule (a ball
standing inside the radius counts), not something this slice changed. It conflicts with D-005 (80 % active).
Proposed fix (S-009): a spot only counts when the ball enters its radius, i.e. the previous frame was outside.
Not changed because it alters an approved gathering rule.

**Not verified / limitations**

- No human playtest. Scripted only; the human new-player checklist from slice 1 still applies.
  Add: open K after the commission, find the cart, buy something, and say what the lines mean.
- Mouse clicks in the scrolling lists (the catalogue list, the build list): Studio input injection can't reach
  them. Keyboard paths and the same click handlers were driven through the test hooks.
- Real DataStore saving (O-006), multiplayer, live bay handoff, death/respawn exit: unchanged, not verified.
- The catalogue is client-side from the owner's snapshot; other players' inventories are never sent.
- Shop prices and catalogue texts are experimental. The catalogue lists Pit items only (no resource pages yet).
- Batch/swap placement and undo are still deferred (ownership risk).

**Decisions**: D-036 recorded. New suggestion S-009 (idle gathering). O-003, O-006, O-010..O-015 unchanged.

**Next step**: creative director review of PR (slice 2) and a human playtest; decision on S-009; then
deliverable C (collections, the sleeping-ring discovery, the benchmark).

---

## 2026-12-01 — Milestone 5, slice 1: first complete player loop (Issue #5, deliverable A)

Assignment: [Issue #5](https://github.com/1ostdata/Game-Project/issues/5). Proposal posted on the issue first and
approved by the creative director (D-035). Branch `claude/milestone-5`, **stacked on `claude/milestone-4` (PR #4,
itself stacked on PR #2); nothing merged**. Deliverable A only; B and C are listed under "Remaining".

**What a new player gets**

- **A guide at the spawn**: the Dormouse, asleep in a giant teacup about 15 studs from where new balls appear.
  "F  Talk to The Dormouse" appears when you are close; talking is optional. Next to it a signpost points to
  the Tea Garden, "Your Pit" and "The Heights ?".
- **Landmarks**:
  - a tall teapot beacon labelled "THE PIT HALL" inside the hall, visible from the spawn over the rim
  - an arch at each bridge ("THE TEA GARDEN", "YOUR PIT · THE PIT HALL")
  - **a mystery**: a ring of glass-capped mushrooms on the Tea Garden lawn ("Something sleeps here. It is
    afraid of the dark."). It does nothing yet; it is the hook for the slice 3 discovery.
- **The Dormouse's Commission** (starts by itself; tracker on the left):
  1. gather 8 Teacup Shards yourself → **Hatter's Kettle**
  2. install a Kettle in your Pit
  3. gather until your Pit adds 1 bonus shard → **Mushroom Lamp + a second Kettle**
  4. arrange the Lamp so it boosts a Kettle → **20 Marks**, then the outro points at the Tea Garden heights and
     the sleeping mushrooms.

  Rewards arrive automatically when a step is done, with a message saying what you received and what comes next.
  Nothing is placed for the player and no solution is shown (step 4's hint is "Lamps like company").
- **Tracker**: step, progress and hint. Your own gathering and your Pit's extra are counted separately ("Gathered
  by you: 3 / 8", "Extra from your Pit: 0 / 1 — only the '+ Pit' part of a pickup counts here"). **J** hides or
  reopens it; **Skip guidance** turns it off; progress and rewards continue either way. While build mode is open
  the tracker moves to the lower right so it does not cover the build panels. During the install step it shows
  your place in the bay waiting line if every bay is busy.
- Build-mode texts no longer point new players at the dev panel or list dev-only producers.

**How it works**

- **Profile schema v3**: migration 2→3 adds `data.progress = { claims, counters, flags }`, empty. No progress is
  inferred from existing items.
- **Transactions**: three new operations, applied all-or-nothing with the rest of a transaction and logged in the
  ledger:
  - `claim(key)`: once-only; refused if the key is already claimed, including twice in one transaction
  - `counter(key, n)`: n must be a positive whole number
  - `flag(key, value)`: bool, finite number or a string of up to 64 characters
- **Commissions** (`ServerScriptService/Economy/Commissions`): state is derived from the profile (the current
  step is the first one not claimed).
  - `Gathering` adds the counter operations inside its own reward transaction (base and Pit bonus counted from
    the separate base/bonus results).
  - `advance()` pays a completed step as **claim + rewards in one transaction**, triggered after any profile
    change (deferred, so it never runs inside another transaction). A failed reward leaves no claim and is
    retried on the next change.
  - Verify kinds: `gathered` (base or pit), `installed`, `effectLink` (from the authoritative revision-cached Pit
    evaluation).
  - Remotes: `Guide` (hide/show/skip/resume, rate-limited, validated) and `GuideEvent` (step messages).
- **Definitions**: `Defs/Commissions/Starter`, `Defs/Npcs/Npcs`, validated at load (`Validate.commission`,
  `Validate.npc`). The client only displays snapshots.
- World: `ServerStorage.WorldTools.StarterAreaBuilder` builds `Workspace.World.StarterArea`. Guide, signs, arches
  and ring are non-colliding decoration; the beacon base is solid like the hall walls. No ModeHub part or script
  is touched.

**Item availability audit (all nine Pit definitions)**

| Item | Status | Source |
| --- | --- | --- |
| Hatter's Kettle | Available | Starter commission (2, guaranteed); Tower Clock 5 %, Buried Burrow 10 % |
| Mushroom Lamp | Available | Starter commission (1, guaranteed) |
| Melting Clock | Available (rare) | Island Crown 8 % |
| Red Queen's Tower | Available (rare) | Island Crown 2 % |
| Checkerboard Slab | Future | none yet (proposed for slice 2, vertical lesson) |
| Looking-Glass Cabinet | Future | none yet |
| Founder's Lantern | Dev-only | dev kit |
| Tick-Tock Gearworks | Prototype / dev-only | dev kit |
| Teacup Press | Prototype / dev-only | dev kit |

No loot table, odds, gate, cooldown, cap or effect number changed.

**Files**

- New: `Commissions`, `Defs/Commissions/Starter`, `Defs/Npcs/Npcs`, `Remotes/Guide`, `Remotes/GuideEvent`,
  `GuideClient`, `WorldTools/StarterAreaBuilder`.
- Changed: `Migrations` (v3), `Transactions` (claim/counter/flag), `Validate`, `Registries`, `Gathering` (one
  line: counters), `Main`, `PitClient` (two texts), `Tests`.

**Configuration**: commission steps, counts, rewards and dialogue in `Defs/Commissions/Starter`; guide name, talk
radius (18 studs) and idle lines in `Defs/Npcs/Npcs`; world positions in `StarterAreaBuilder.DEFAULTS`
(rebuild with `require(game.ServerStorage.WorldTools.StarterAreaBuilder).build()` in Edit mode).

**Developer controls**: Studio-only `GuideClientTest` hook (state, talk, toggle, skip) next to the existing
`PitClientTest`. The tracker and commission appear for every profile, including developers.

**Tests (actual results)**

- **61 automated tests pass**: 53 earlier ones plus 8 new:
  - definitions and validator rejects
  - v2→v3 migration with nothing inferred
  - claim/counter/flag validation and once-only claims
  - the full starter loop paying each step exactly once (base vs bonus attribution, distant vs adjacent Lamp)
  - an already-installed Kettle completing step 2 at once
  - failed reward retried and paid once, plus a hand-built duplicate claim refused
  - progress surviving release and reload on another server with no re-payment
  - guide request validation, with skip keeping progress and rewards
- **Mutation checks**:
  - removing the claim from `advance()` fails 5 tests
  - counting the Pit bonus as the player's own gathering fails the loop test

**End-to-end playtest (fresh in-memory profile, no dev grants; ball moved with the movement team's Studio
`ClientTest` hold/release hook and rolled through tokens by real physics; actual results)**

- Spawn: tracker "Gather Teacup Shards 0 / 8"; "F  Talk to The Dormouse" shown without moving; the dialogue gave
  the intro and step 1 line.
- Step 1: two sweeps of the 6 roll-only teacup tokens (13 s, then a 45 s respawn wait, then about 9 s) gave
  10 shards and 9 Marks. The Hatter's Kettle arrived with "Gather Teacup Shards: done · Received: Hatter's
  Kettle · Next: Install your Kettle…".
- Step 2: in bay 1, build mode, the Kettle placed at cell (3,3) through the normal Pit command → "Install your
  Kettle: done". Pit effects +11.4 pp (the Kettle rolled a modifier).
- Step 3: two more sweeps. Per pickup (base+bonus): 0+0 ×4, 2+0, 1+0 | 1+0, 2+0, 0+0, 2+1. The first bonus shard
  came after 9 own shards (carried fraction, D-033). The Lamp and second Kettle arrived and the tracker switched
  to step 4.
- Step 4:
  - Lamp placed at (0,5), away from the Kettle: total stayed 11.40 pp and the tracker said "not yet".
  - Moved next to the Kettle at (4,3): 13.68 pp, "Commission complete! Received: 20 Marks" plus the outro.
  - Alternative arrangement, the second Kettle on the Lamp's other side at (5,3): 25.68 pp. The effects panel
    matched (+25.7, base 21.4).
- Guidance: J hid the tracker (chip shown), J reopened it, Skip hid it with "Guidance off — press J…", and J
  brought it back. The server flags matched each time.
- Problems found and fixed in this run:
  - the Dormouse stood 18.2 studs from the spawn, just outside its talk radius (moved to 15)
  - the tracker covered the build panel (it now moves to the lower right in build mode)
  - the empty-inventory text pointed at the dev panel
  - the effects panel named dev-only producers
- Verification: all 84 scripts in the place match `src/` byte-for-byte; `git diff` shows no change under any
  ModeHub folder since Milestone 4. Place saved (version 98).

**Not verified / limitations**

- **No human new-player playtest yet** (requested; checklist below). Times above are scripted, not human.
  Travel between areas was not timed (the test hook teleports).
- Returning profile across real sessions: covered by the automated reload test only (Studio uses the in-memory
  store; O-006).
- Full bay during step 2: the waiting-line hint is implemented; not exercised live (needs 5 players).
- Two players at once, live bay handoff, scrolling-list mouse clicks, death/respawn exit: unchanged from
  Milestone 4, still not verified.
- Every profile, including developers' existing test profiles, starts the commission from zero after the
  migration (no inferred progress). A player who already owns Kettles still gets the starter ones.
- **Possible confusion** (engineering observation, not a human finding): about 30 % of token pickups give Marks
  instead of shards, so step 1 usually needs a second sweep and a 45 s wait. A player may not realise the tokens
  come back. Suggestion S-008 below.

**New-player playtest checklist (for the creative director)**: use a fresh account or ask a friend who has
never played.

1. Join and do nothing for 10 s. Do they notice the Dormouse, the signpost or the tracker?
2. Without help, do they find the Tea Garden and the teacup tokens?
3. After the Kettle arrives, do they find the Pit Hall and their bay, and work out B and placing?
4. When gathering again, can they explain what "+1 Pit" means?
5. At step 4, how long until the Lamp boosts a Kettle? Do they use the preview or the P panel?
6. Afterwards, can they explain why moving the Lamp changed the number?
7. Do they notice the sleeping mushrooms or the "Heights ?" sign, and do they want to investigate?
8. Note where they hesitate and anything they say out loud. Time each step.

**Decisions**: D-035 recorded. New engineering defaults P-011 and P-012; suggestion S-008.

**Remaining from Issue #5**

- **B**: catalogue/journal (known, discovered and unknown entries; owned instances; source clues); a
  deterministic repeatable source for basic infrastructure (proposed: a Marks + shards stall for Kettle, Lamp
  and Slab); inventory filtering; influence arrows/volumes in build mode.
- **C**: collection events and a milestone reward; the Lamp wakes the sleeping ring (discovery); optional
  benchmark route; read-only example layouts.

**Next step**: creative director new-player playtest of slice 1; then approval to start B.

---

## 2026-12-01 — Milestone 4, slice 1: Pit effects, build usability and Tea Garden bonus (Issue #3)

Assignment: [Issue #3](https://github.com/1ostdata/Game-Project/issues/3). Architecture proposal posted first and
approved by the creative director (D-031..D-034). Branch `claude/milestone-4`, **stacked on `claude/milestone-3`
(PR #2, still unmerged)**. Not merged anywhere.

**What players get**

- **Items that do things** (experimental numbers): Hatter's Kettle +10 pp Teacup Shard yield; Melting Clock
  +40 % to producers directly beneath it; Mushroom Lamp +20 % to touching agricultural items; Red Queen's Tower
  +10 % to everything (weak, capped). New dev-only prototypes: Tick-Tock Gearworks (+8 pp Clockwork Gear,
  +50 % with 2 industrial neighbours) and Teacup Press (+6 pp Marks). Cabinet and Slab: no effects; Founder's
  Lantern: collectible. Swift and Bountiful work; Curious (and Bountiful on non-producers) shows as inactive.
- **Tea Garden bonus**: your Pit adds extra quantity of the matching rewards, e.g. "+2 Teacup Shard (+1 Pit)".
  Gates, timers, caps and drop odds are unchanged.
- **Build mode**: tool indicator in the top bar, **H** help overlay, exact cells under the preview, support
  squares on the layer below, precise refusal reasons (which item overlaps where, unsupported, outside, stale
  revision), **predicted effect change before you click**, hover tooltips readable from the build camera,
  inspector with produced / boosting / boosted-by effects, **P** effects summary (base vs final per reward,
  items not contributing and why), **Up/Down + Enter** to pick from the carried list.
- **Safety**: placing or moving an item onto any ball is refused ("a ball is in the way"), so building never
  pushes anyone. Build mode closes cleanly whenever you leave the bay, die, respawn or lose your ball.
- **Bays**: with all bays busy, a player waits in line ("you are #N in line") and gets the next freed bay.

**How it works**

- `PitEffects` (shared, pure): stages own -> local (cap +100 %) -> global (cap +25 %) -> per-stat total
  (cap +150 pp); amplifiers never amplify amplifiers; everything iterated in sorted UID order; a multi-cell
  neighbour counts once; radius = 3D Chebyshev distance between closest cells; full breakdown with reasons.
- Server authority: `PitService.effectsFor(profile)` caches the evaluation per layout revision; `Gathering`
  uses it. Bonus = reward quantity x pp / 100 with the fraction carried per reward (D-033); base and bonus are
  one transaction with separate ledger lines; if the transaction fails, the carry is restored.
- Client previews call the same evaluator on a copy of the latest snapshot; nothing is mutated or minted.
- Semantic effect validation at load (known kinds/targets/tags, real reward stats, ranges, no NaN/inf).
- `PitGrid.ballHitsItem` + `PitService` `ballBlocks` check (all fighters and test dummies).
- Bay waiting line: pure `claimBay` / `releaseBay`; `Service.refresh(player)` pushes position updates.

**Files**

- New: `ReplicatedStorage/Economy/PitEffects`.
- Changed: `Balance` (`Effects`), `Defs/Items/PitItems` (effects; 2 prototypes), `Validate` (`effects`),
  `Registries` (effect validation), `PitGrid` (overlap names the other item; `ballHitsItem`), `PitService`
  (ball check, bay queue, effects cache, compare tool, kit), `Service` (`refresh`), `Gathering` (bonus),
  `GatherClient` (bonus in toasts), `PitClient` (build UX), `DevPanel` (Compare button, Pit bonus stat), `Tests`.

**Configuration**: `Balance.Effects` = `LocalCap` 100, `GlobalCap` 25, `StatCap` 150, `MaxRadius` 6, `Tags`.
Item effect magnitudes in `Defs/Items/PitItems`. Compare workload `PitService.WORKLOAD` (100 gathers).

**Developer controls**: dev panel **Compare Pit layouts** (your Pit and 3 fixtures under the same simulated
workload: pp per stat, expected bonus per 100 gathers, per cell; grants nothing); **Grant Pit kit** now includes
4 Hatter's Kettles; the gathering line shows "+N from Pit". `PitService.debugBayCap(n)` for bay tests.

**Fixture results** (same items: 4 Kettles, Clock, Lamp, Tower, Slab; estimates, not balance claims):
A. Spread out +44.0 pp (only the Tower's global applies); B. Clock over a 2x2 of Kettles +63.8 pp (vertical
stacking); C. Lamp in a ring of Kettles +52.8 pp (flat, keeps upper layers free).

**Tests (actual results)**: 53 automated tests pass (36 earlier + 17 new: semantic validation, deterministic
order, multi-cell dedupe, rotation/layers, tag and radius filters, non-recursive amplification and caps,
stored/carried emit nothing, conditions, modifiers incl. inactive notes, preview without mutation, cache by
revision, two profiles never share effects, rounding carry, failed reward transaction, ball blocks placement,
bay waiting line, fixtures). Mutation checks: removing the rounding carry fails the rounding test; removing
the revision cache fails the cache test.

**Playtest (actual results)**

- Placing onto the cell where the ball sat was refused ("a ball is in the way").
- Built 4 Kettles + Clock on top + Lamp: +65.76 pp Teacup Shard yield from the actual rolled modifiers
  (Bountiful +2 and Swift +14 % on two Kettles, Swift +15 % on the Clock); the summary panel matched.
- Tea Garden: 19 token gathers gave 24 base shards + **15 Pit bonus shards** (exact 15.8; 0.8 carried); the
  inventory rose by exactly 39; Marks got no bonus (no Marks producer); the ledger showed separate lines.
- Keyboard: Down, Down, Enter picked the third carried item; H showed help; the top bar showed the tool.
- Placing the Tower: the preview said +7.5 pp; after the click the total went 65.76 -> 73.26 (+7.50).
- Hover tooltip over the Clock showed name, rarity, modifiers, footprint, cell/layer/rotation and its effect.
- Compare tool: 3 fixtures + current layout; transaction count unchanged (nothing granted). Clean exit.
- Verification: all 79 scripts in the place match `src/` byte-for-byte; the 46 ModeHub scripts are unchanged
  (same combined hash as Milestone 3). Place saved (version 92, then again after this export).

**Not verified / limitations**

- Two players at once and the live bay waiting line (needs 5 players; the queue logic is unit-tested).
  Manual checklist: (1) fill all bays, (2) a new player sees "#1 in line" in the Pit Hall, (3) a bay owner
  leaves, (4) the waiting player gets that bay and its sign; (5) each player's bonus comes only from their Pit.
- Clicking items in the scrolling inventory list (Studio input injection limit); keyboard selection works.
- Death/respawn exit path was not triggered live (covered by the same "ball no longer in the bay" check that
  was tested by leaving the bay).
- Real DataStore saving (O-006). The rounding carry is per session (not saved).
- Deferred from the issue: inventory filtering, batch/swap placement, undo, connection lines/volumes,
  directional (facing) targets, bays created on demand.

**Decisions still open**: O-003, O-006, O-010..O-015 (unchanged); effect numbers are experimental.

**Next step**: creative director playtest of the effects and bonus numbers; then the remaining Issue #3 items or
the next milestone.

---

## 2026-12-01 — Milestone 3: The Pit, first playable construction prototype (Issue #1)

Assignment: [Issue #1](https://github.com/1ostdata/Game-Project/issues/1) (ChatGPT's specification). Branch
`claude/milestone-3`; architecture proposal and questions posted on the issue first. Not merged into `main`.

**Start-up checks**: `main` matched the place (version 85) byte-for-byte (74 scripts); `claude/milestone-2` had
no unmerged work; ModeHub untouched.

**What players get**

- **Pit Hall**, west of the Sandbox, reached by a bridge over the rim (mirror of the Tea Garden bridge). It has
  4 checkerboard bays; each player in the server gets one bay showing their own Pit, with their name on a sign.
- **Build mode**: press **B** inside your bay. Top-down camera (WASD pan, wheel zoom), carried Pit items listed
  on the left, an inspector below it, a grid for the current layer, and a green/red placement preview.
  Click an item in the list, then a cell, to place. **R** rotate, **Q/E** layer down/up (items above the current
  layer fade), click an installed item to inspect it (footprint, cell, layer, rotation, modifiers, ID), **M**
  move, **X** remove to inventory, Store/Retrieve on containers, right-click or Backspace cancel, **B** leave.
  Ball input pauses while building; camera and controls come back on exit.
- **Items**: Hatter's Kettle, Melting Clock, Red Queen's Tower, Founder's Lantern (from the Tea Garden), plus new
  data-driven prototypes: Looking-Glass Cabinet (storage, 6 items), Checkerboard Slab (2x2 base), Mushroom Lamp.

**How it works**

- Each unique item has one location field (`instances[uid].loc`): carried, installed `{x, z, y, rot}`, or stored
  in a container. One field means a UID can never be in two places at once.
- `PitGrid` (shared): rotated footprints, 3D occupancy, bounds, support rule, storage capacity, load-time repair,
  spatial context, and world mapping. The server enforces it; the client previews with it.
- `Transactions` gained a `locate` operation. Validation checks the whole layout that would result, so a change
  fits completely or changes nothing. Installed or stored items cannot be traded or deleted until carried. Each
  layout change bumps `data.pit.rev`.
- `PitService`: `PitCommand` RemoteFunction (place, move, unplace, store, retrieve). Each request is
  rate-limited and checked for profile, ownership, layout revision (stale edits refused), your ball being inside
  your bay, and argument shapes, then applied as one transaction. Placeholder parts are rendered from profile data.
- Profile schema **v2**: adds `data.pit = { rev, scope = "profile" }`; existing items stay carried; currencies untouched.
- Synergy interface only: `PitGrid.spatialContext` (face neighbours, above, below, stored count) and an optional,
  shape-validated `effects` field on item definitions. No effects are evaluated.

**Files**

- New: `ReplicatedStorage/Economy/PitGrid`, `Remotes/PitCommand` (RemoteFunction);
  `ServerScriptService/Economy/PitService`; `StarterPlayerScripts/Economy/PitClient`;
  `ServerStorage/WorldTools/PitHallBuilder`.
- Changed: `Balance` (`Pit` settings), `Defs/Items/PitItems` (3 prototypes, storage), `Validate` (storage and
  effects shape), `Migrations` (v2), `ProfileStore` (layout repair on load), `Transactions` (`locate`, installed
  items protected), `Service` (`onProfileChanged`, item locations in snapshots), `Main` (starts PitService),
  `DevPanel` (Pit buttons), `Tests` (+11).
- World: `Workspace.World.PitHall` (176 parts) built by `PitHallBuilder`; saved in the place.

**Configuration** (`Balance.Pit`, all experimental): `Size` 6 x 6 x 4, `MaxSize` 10 x 10 x 8, `CellStuds` 8,
`LayerStuds` 6, `Support` "full", `CommandBurst` 10, `CommandPerSecond` 5, `AccessMargin` 6 studs. Cabinet
`storage.slots` 6.

**Developer controls**

- Dev panel (`]`): **Grant Pit kit** (one of every Pit item), **Reset my Pit** (every installed/stored item back
  to the inventory; nothing deleted), **Inspect Pit** (per-layer occupancy grid and layout list; also printed
  to the Output).
- Rebuild the hall: `require(game.ServerStorage.WorldTools.PitHallBuilder).build()` (Edit mode).
- Studio-only test hook: `PitClient.PitClientTest` BindableFunction (enter, exit, state, request, validate).

**Tests (actual results)**

- 36 automated tests pass on a playtest server: the 25 from earlier milestones plus 11 new (v1 to v2 migration,
  footprint rotation, bounds/overlap/rotation, support rule incl. configurable modes, UID and modifiers preserved
  through place/rotate/move/remove, installed items not tradable or deletable, storage capacity and container
  rules, save/load round trip, load-time repair without deletion, remote command rejections including stale,
  malformed, unauthorized, out-of-bay, rate-limited, duplicate install and non-empty container, spatial context).
- Mutation check: with Pit layout validation disabled, 6 tests fail; restored, 36 pass.
- Playtest (real build mode, real keyboard; mouse via Studio input injection):
  - Build mode refused from outside the bay; entered inside it.
  - While building, holding W and Space moved the ball 0.00 studs; the camera looked straight down at the bay.
  - Placed slab, clock on the slab, kettle, rotated tower, cabinet, lamp. A half-supported lamp was refused.
    Rotated and moved the clock; stored the lamp in the cabinet. Removing the full cabinet was refused. Server
    rendered the parts.
  - Removed the clock to inventory: same UID, modifiers unchanged.
  - Mouse: clicking an installed item selected it; M then hovering showed a green preview on exactly the
    hovered cells; clicking moved it (server confirmed the new cell). Hovering a spot sticking out of the Pit
    showed red and refused locally without a request.
  - R, Q and E changed rotation and layer.
  - Exiting with B restored ball input (it rolled 38 studs with W), the follow camera, and the locked mouse;
    no preview or grid parts were left behind.
  - A build request from the hall aisle was refused ("you need to be inside your Pit bay"); the same request
    inside the bay succeeded.
  - Tea Garden gathering still collected a token after using build mode.
- Verification: all 78 scripts in the place match `src/` byte-for-byte; the 46 ModeHub scripts are unchanged.

**Fixed during testing**: Esc opened Roblox's own menu and swallowed the next keys (cancel is now right-click or
Backspace); removing a non-empty container gave a confusing layout error (now "empty the container first");
the build panels overlapped the ModeHub telemetry box (moved below it).

**Known limitations / not verified**

- Clicking items in the build mode's scrolling inventory list could not be tested: Studio's input injection does
  not reach buttons inside a ScrollingFrame (other buttons work). Needs a human click test. Placement from the
  list was tested through the same server path.
- Real DataStore saving is still untested (Studio API access off, O-006); save/load was tested on the in-memory
  store, including the v1 to v2 migration.
- Not tested with two players at once (tool limitation). Bays and Pits are per player by design; with more than
  4 players in a server, the 5th gets no bay (warning logged).
- The ball can be inside a cell where an item is placed (items are solid); it is pushed out by physics.
- Item labels are only visible within 70 studs (the build camera is often farther).
- Provisional rules await decisions O-010..O-015.

**Decisions needed** (DESIGN_DECISIONS.md): O-010 carry capacity and overflow, O-011 support rule, O-012
starter size and growth, O-013 solid items, O-014 bays vs a separate Pit place, O-015 non-empty containers.

**Still outstanding from Milestone 2**: Tea Garden human playtest and reward tuning, real DataStore test,
two-player test.

**Next step** (per the issue): review of the construction prototype, then the deterministic item synergy and
effect engine integrated with active gathering.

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
