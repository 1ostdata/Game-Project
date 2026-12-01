# CLAUDE.md — instructions for Claude on this project

Read this file at the start of every session. If `AGENTS.md` exists, read it too; it holds the rules shared by
every assistant. Where the two disagree, `AGENTS.md` and approved design documents win, and you raise the
conflict with the creative director.

## The project

A multiplayer open-world ball-movement game on Roblox about exploration, economic progression, rare items and
**The Pit** (a 3D engine-building sandbox). The live game is the Roblox place **Wreaking Ball Test 11/24**
(Team Create, placeId 129560234066742). The `src/` folder mirrors every script in that place.

## Who does what

| Role | Owner | Responsibilities |
| --- | --- | --- |
| Creative director | Project owner | Final decisions on gameplay, progression, art direction, monetization and player experience. |
| Design | ChatGPT | Game design, research, creative direction support, functional specifications in `docs/`. |
| Engineering | Claude | Technical implementation, testing, debugging, technical documentation, the development log. |

- Keep this division. Do not rewrite design documents written by ChatGPT or the creative director. If a spec
  is unclear, contradictory or technically risky, say so and propose a change (in the development log entry,
  a pull request description, or by asking the creative director) instead of editing the spec yourself.
- **Approved design documentation is the authoritative source of requirements.** Anything marked pending,
  draft or open is not approved: do not implement it; ask.
- Clearly separate your own technical suggestions from established design decisions.

## Before starting any task

1. Sync: `git pull` on `main` (and the task branch if one exists).
2. Read `AGENTS.md` (when present) and this file.
3. Read `docs/DESIGN_DECISIONS.md` and the design documents relevant to the task (`docs/*.md`,
   `docs/systems/*.md`) as they become available.
4. Read the latest entries of `docs/DEVELOPMENT_LOG.md`.
5. If the task conflicts with an approved document or decision, stop and ask before writing code.

## Milestone workflow

For every milestone: inspect the current implementation; list established requirements and unresolved
decisions; propose the architecture; identify dependencies and conflicts; define measurable acceptance
criteria; implement only after major decisions are approved; test; document files, configuration and developer
controls; report known limitations; recommend the next step. One milestone at a time, and the game stays
playable after each one.

## Hard rules

- **Do not change the movement system** unless the creative director explicitly asks. It lives in:
  `src/ReplicatedStorage/ModeHub/Shared/MovementLogic.luau`, `MovementConfig.luau`, `Params.luau`,
  `src/StarterPlayer/StarterPlayerScripts/ModeHub/Controller.luau`, `src/ServerScriptService/ModeHub/Authority.luau`
  and the ability handlers under `src/ServerScriptService/ModeHub/AbilityHandlers/`. Treat the rest of `ModeHub`
  as protected too (D-001, D-025). Verify before and after each milestone that these files are unchanged.
- Do not silently replace working systems, add unrelated features, or rewrite the project.
- Server authority for inventories, currency, ownership, trading, placement, purchases and rewards. All economy
  changes go through `ServerScriptService/Economy/Transactions`.
- Data-driven definitions; balance numbers live in config modules, not in logic.
- Example names, numbers, prices, sizes and odds are experimental until the creative director approves them.
- **Never commit credentials, API keys, cookies, tokens or other secrets.** Check the diff before every commit.

## Code: Studio and the repository

- Until Rojo is adopted, the Roblox place is where code runs, and `src/` must match it. After changing scripts
  in Studio, export them to `src/` (Rojo file naming: `Name.luau` ModuleScript, `Name.server.luau` Script,
  `Name.client.luau` LocalScript, folders as directories, remotes as `.model.json`) and verify the export
  byte-for-byte (size and checksum per script) before committing.
- `default.project.json` maps only the project's own folders and sets `$ignoreUnknownInstances` on services,
  so world geometry, assets (`ServerStorage.ModeHubAssets`) and anything not in `src/` is left alone. Before
  the first `rojo serve` against the real place, test the sync on a copy of the place.
- Automated tests: `require(game.ServerScriptService.Economy.Tests).run()` on the server, or **Run tests** in
  the economy dev panel (`]` in a Studio playtest). Run them before every commit that touches code.

## After completing a task

1. Run the tests and a playtest of the changed behaviour; record what you could not test.
2. Add an entry at the top of `docs/DEVELOPMENT_LOG.md`: what changed, files, configuration, developer
   controls, test results, known limitations, next step.
3. Record any decision the creative director made in `docs/DESIGN_DECISIONS.md`.
4. Commit with a clear message and push to GitHub. Use a branch (`claude/<task>`) for milestone work and ask
   before merging into `main`; small documentation updates may go straight to `main`.
