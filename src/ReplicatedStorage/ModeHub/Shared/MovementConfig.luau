-- MovementConfig
-- Every gameplay tuning value is authored here in SI units (m, m/s, m/s^2, s).
-- Conversion to studs happens exactly once, below, into Config.S. Gameplay code reads Config.S.
-- Provenance: "user target" = value given in the project brief; "prototype tuning" = chosen for this build;
-- "video ref" = measured from the Wrecking Ball reference capture (2026-11-24_10-41-47.mp4, frame ids in the
-- label); "video est." = bounded estimate from that capture; "calibration" = set by a named Studio test.
-- No value here has been verified against a version-specific Overwatch source or patch notes.
local Units = require(script.Parent.Units)

local USER = "user target"
local PROTO = "prototype tuning"
local VREF = "video ref"
local VEST = "video est."
local CAL = "calibration"

local Config = {}
Config.Version = "M2.5-engine"

-- Camera input is expressed per raw mouse pixel or per second of full stick travel.
Config.Camera = table.freeze({
	mouseRadiansPerPixel = 0.0045,
	stickYawRadiansPerSecond = 3,
	stickPitchRadiansPerSecond = 2,
	stickDeadzone = 0.15,
	minPitchDegrees = -70,
	maxPitchDegrees = 55,
	baseFovDegrees = 80,
})

-- Ringfall mode defaults. Timers use seconds and knockback bounds use m/s.
Config.RingfallRules = table.freeze({
	teams = "ffa",
	minPlayers = 2,
	maxPlayers = 6,
	livesPerRound = 1,
	roundsToWin = 2,
	maxRounds = 3,
	lobbyCountdown = 3,
	freezeSeconds = 3,
	fightSeconds = 90, -- seconds of live play before a drawn round
	knockoutCreditSeconds = 8, -- last committed opposing push before an environmental KO
	feedSeconds = 5, -- seconds each elimination remains visible
	hazardHeightStuds = 8, -- fallback for arenas without a HeightStuds attribute
	hazardBottomStuds = 2, -- depth below the marker centre
	hazardStunSeconds = 1,
	hazardPushOut = 8, -- m/s
	hazardPushUp = 4, -- m/s
	roundEndSeconds = 4,
	matchEndSeconds = 5,
	elimination = table.freeze({ ringOut = true, hazard = true }),
	hazardDefault = "eliminate",
	simultaneousFinal = "draw",
	disconnect = "eliminate",
	lateJoin = "nextMatch",
	insufficientPlayers = "endMatch",
})
Config.RuleBounds = table.freeze({
	knockbackScale = table.freeze({ 0.25, 3 }),
	gravityScale = table.freeze({ 0.3, 2 }),
	jumpScale = table.freeze({ 0.5, 2 }),
	cooldownScale = table.freeze({ 0.25, 4 }),
	knockbackMax = 30, -- m/s
})

-- { key, value (SI), kind, provenance, label }
-- Units by kind: dist = m, speed = m/s, accel = m/s^2, time = s, rate = 1/s, ratio = x, angle = deg.
-- Every dist/speed/accel is converted to studs exactly once (Config.S). MovementLogic.Config is this table.
local BRIEF = "brief target"
local DEFS = {
	--------------------------------------------------------------------------------------------------
	-- MOVEMENT ENGINE (M2.5). Grapple reach/length/timing, surface filter, Fireball state, drag,
	-- steering, form cutoff, wall jumps, super bounce and movement audio. Edit here first.
	-- Related existing entries further down: GrappleRange (cast range), MinGrappleLength (ordinary
	-- winding floor), ClosePivotClearance (close-cast clearance), GrappleReboundMin (rebound floor),
	-- GrappleMaxTime, GrappleCooldown, SlamCooldown, WallBounce*, Slam*.
	--------------------------------------------------------------------------------------------------
	-- Grapple surface filter (Logic.classifyGrappleSurface; client preview and server acceptance)
	{ "GrappleTopMinNormalY", 0.7, "ratio", PROTO, "Hit normal Y at/above this is a top face (floor, platform top, grass, stair tread) and rejects. Lower = rejects steeper slopes too" },
	{ "GrappleUndersideMaxNormalY", -0.3, "ratio", PROTO, "Hit normal Y at/below this is an underside (ceiling, beam bottom) and accepts" },
	{ "GrappleLipBand", 0.35, "dist", PROTO, "A top-face hit this close to an exposed edge counts as the lip and accepts. Higher = more forgiving lip aim" },
	{ "GrappleLipMinDrop", 0.6, "dist", PROTO, "The edge must drop at least this far to count as an exposed lip (stair nosings drop less and reject)" },
	-- Grapple timing / Fireball state (Logic.fireballStep)
	{ "PostReleaseFireball", 1.5, "time", BRIEF, "Fireball kept after an already-lit tether releases (incl. timeout). Higher = longer offensive window" },
	{ "FireballReversalAngleDeg", 135, "angle", PROTO, "Input this far from world-space travel counts as a hard reversal. Lower = easier to cancel by accident" },
	{ "FireballReversalWindow", 0.06, "time", PROTO, "Reversal must persist this long (no wall contact) to cancel Fireball. Higher = broad curves are safer" },
	-- Drag (Logic.stepRoll)
	{ "AirDrag", 1.5, "accel", PROTO, "Airborne horizontal decel with no input (ground coast is RollCoastDecel 9.5). Higher = shorter air carry" },
	-- Form cutoff (Controller.applyFormStep / KitForm)
	{ "FormCutoffKeepY", 0, "speed", PROTO, "Upward speed allowed to survive a Roll -> Crab swap (0 removes the roll boost; falling continues)" },
	-- Wall jumps (Logic.wallBounceVelocity / wallContact)
	{ "WallJumpMaxNormalY", 0.6, "ratio", PROTO, "Contacts with |normal.Y| up to this count as walls for wall jumps (~37 deg from vertical). Higher = more slopes qualify" },
	{ "WallJumpUpShare", 0.5, "ratio", PROTO, "Share of into-surface speed x normal.Y added upward on a back-leaning (sloped) wall. Higher = sloped walls launch higher" },
	{ "WallJumpUpMax", 18, "speed", PROTO, "Upper bound on any wall-jump launch speed. Higher = taller chains" },
	{ "CornerNormalAgreement", 0.8, "ratio", PROTO, "Two contact normals that disagree more than this in one window are one corner, resolved as one launch" },
	-- Super bounce / high jump (Logic.superBounce)
	{ "SuperBounceMinSlopeDeg", 12, "angle", PROTO, "Contact surface must be tilted at least this much (ramp crest, stair seam, small object edge)" },
	{ "SuperBounceMaxSlopeDeg", 65, "angle", PROTO, "Steeper contacts are walls, not bounce surfaces" },
	{ "SuperBounceMinSpeed", 3, "speed", PROTO, "Into-surface speed (pre-contact velocity along the contact normal) needed before any bonus; resting or slow contact gives a normal jump" },
	{ "SuperBounceShare", 0.6, "ratio", PROTO, "Share of approach speed (beyond the minimum) converted to extra upward speed. Higher = higher launches" },
	{ "SuperBounceMaxUp", 16, "speed", PROTO, "Upper bound on super-bounce upward speed" },
	{ "SuperBounceContactMemory", 0.15, "time", PROTO, "A slope contact stays usable this long for a buffered jump" },
	-- Bunny hop carry (Logic.stepRoll airborne)
	{ "AirHoldCap", 18, "speed", VREF, "Airborne cruise ceiling. With forward input, speed above it relaxes to it with RollHoldTau (dRLNKjxe6Xk 1:51.7: jump at 23.04 reads 18.25 0.1 s later); without input it bleeds at RollOverspeedDecay. Higher = faster sustained bhops" },
	{ "AirForwardDecay", 0.6, "accel", VREF, "Airborne bleed at or below AirHoldCap while steering (W held). dRLNKjxe6Xk bhop 0:21-0:30 apex speeds 18.0 -> 12.4 over 8.8 s (~0.63 incl. landings). Higher = hops lose speed faster" },
	-- Toronto Kick (Logic.torontoKick): back up, grapple a high point, jump as the rope catches
	{ "TorontoKickWindow", 0.25, "time", PROTO, "A jump within this long of the rope catching the backward roll performs the kick. Higher = more forgiving timing" },
	{ "TorontoKickShare", 1.0, "ratio", PROTO, "Share of the caught backing speed redirected upward (energy-bounded with the jump). 1.0 with a full 10 m/s back-up rises ~3.9 m, clearing the slam gate. Higher = taller kicks" },
	{ "TorontoKickMinCatch", 3, "speed", PROTO, "Smallest caught backing speed that counts as a kick (below it: ordinary jump)" },
	{ "TorontoKickMinElevationDeg", 20, "angle", PROTO, "Anchor must sit at least this far above the horizon from the collider centre (a 'high point')" },
	{ "TorontoKickMaxUp", 12, "speed", PROTO, "Upper bound on kick upward speed (server clamps to this too)" },
	-- Speed tint (Presentation)
	{ "OrangeTintSpeed", 15, "speed", USER, "Horizontal speed (m/s) above which the ball shell turns orange (any state, any ball). Presentation only" },
	{ "OrangeTintFade", 0.1, "time", PROTO, "Seconds for the shell to blend to / from orange as speed crosses OrangeTintSpeed" },
	--------------------------------------------------------------------------------------------------
	-- BELLWETHER FEEL (reference-tuned). Micro-adjust here. Client prediction and server validation
	-- both read these values; hero movementOverrides are empty for Bellwether, so this is the only source.
	--------------------------------------------------------------------------------------------------
	-- Ground roll (MovementLogic.stepRoll)
	{ "RollAccel", 29, "accel", VREF, "Ground accel toward the 10 m/s cap (f256-276: 0->10 in 0.345 s). Higher = reaches cruise sooner" },
	{ "RollBrake", 48, "accel", VREF, "Decel while input opposes travel (f455-467, f701-709). Higher = quicker stops and reversals" },
	{ "RollCoastDecel", 9.5, "accel", VREF, "Constant decel with no input, any speed (f715-729, f1356-1375). Higher = shorter glide" },
	{ "RollForwardDecay", 0.6, "accel", USER, "Ground bleed (m/s^2) of earned speed above the 10 m/s cruise while holding forward (input within RollHoldAngleDeg). Was 0: W held any speed up to RollHoldCap forever. 0.6 matches AirForwardDecay (bhop reference), so ground and air carry agree: 15 -> 10 takes ~8 s, 18 -> 10 ~13 s. Lower = longer carry, 0 = old behaviour" },
	{ "RollGrip", 120, "accel", CAL, "Lateral accel limit for re-aiming velocity; turn rate = RollGrip/speed. Applies at and below RollGripFastFrom. Higher = tighter turns, less drift" },
	{ "RollGripFast", 45, "accel", VREF, "Free-roll grip above RollGripFastFrom (Fireball carry after release). Capture 2026-11-24_21-41-26 16.50-17.65 s: travel keeps pace with a camera peaking ~140 deg/s at 18 m/s (needs >= 45; <= 24 lags visibly and fits worse). Higher = tighter fast turns" },
	{ "RollGripFastFrom", 10, "speed", USER, "Horizontal speed above which free-roll steering eases from RollGrip to RollGripFast. Grappled drive always uses RollGrip" },
	{ "RollGripFastBlend", 2, "speed", PROTO, "Speed band above RollGripFastFrom over which grip eases to RollGripFast, so steering has no step at 10 m/s. 0 = hard switch" },
	{ "RollBrakeAngleDeg", 100, "angle", VEST, "Input further than this from travel brakes instead of turning. Higher = more turning, less braking" },
	{ "RollHoldAngleDeg", 45, "angle", VEST, "Input within this of travel keeps overspeed (W through camera turns). Higher = sharper turns keep speed" },
	{ "RollHoldCap", 18, "speed", VREF, "Highest speed kept indefinitely with forward input (f340-361, five 18.00 holds). Higher = faster sustained roll" },
	{ "RollHoldTau", 0.045, "time", VREF, "Time constant of the decay from above RollHoldCap (f324-340). Higher = post-grapple burst lasts longer" },
	-- Mooring Line (MovementLogic.stepGrappled, Controller claw)
	{ "GrappleClawSpeed", 200, "speed", VEST, "Claw flight before the tether pulls (attach 3-6 frames after RMB, f285-291). Higher = earlier pull" },
	{ "GrappleDriveAccel", 19.2, "accel", VREF, "Grounded drive while attached below Ringing speed (f1714-1754 linear). Higher = faster wind-up" },
	{ "GrappleFireballAccel", 4, "accel", USER, "Grounded drive while attached from 15 m/s up to GrappleCap (was 38: 15 -> 20 in 0.13 s, 0 -> 20 in 0.9 s). At 4: 15 -> 20 in ~1.25 s, 0 -> 20 in ~2 s on the floor. Higher = reaches 20 sooner" },
	{ "GrappleCap", 20, "speed", VREF, "Peak speed while attached (20.00-20.13 in five grapples). Higher = faster swings and releases" },
	{ "GrappleCoastDecel", 1.5, "accel", VEST, "Decel while attached on the ground with no input (f1764-1769 ~1 m/s2). Higher = swings bleed speed" },
	-- Toll Drop wind-up (Controller + KitSlam)
	{ "SlamLiftTime", 0.38, "time", PROTO, "Slam ascent duration" },
	{ "SlamLiftSpeed", 9, "speed", PROTO, "Upward speed during the wind-up hover (signed, +up). Higher = bigger hop before the drop" },
	--------------------------------------------------------------------------------------------------
	-- COMBAT / TETHER / WALL TECH. One table for client prediction, server validation, launch maths,
	-- rope and wall physics, and feedback. Values without a footage measurement are Roblox tuning choices.
	-- Units: every "speed" here is a velocity (m/s) - names containing Force/Impulse are velocity changes,
	-- never Newtons; the server converts with impulse = AssemblyMass * dv (studs/s) once per accepted hit.
	--------------------------------------------------------------------------------------------------
	-- Fireball (Ringing) state: horizontal speed with hysteresis
	{ "FireballSpeedThreshold", 15, "speed", USER, "Fireball (Ringing) entry speed, horizontal. Also the zero point of the knockback curve. Higher = harder to ignite" },
	{ "RequireFreshGrappleForFireballReignition", true, "flag", USER, "Boolean. When Fireball goes dark in the air the ball cannot relight until a supported landing; with this on, a NEW server-accepted grapple attachment (not the same held rope, a rejected cast or a duplicate ack) also re-arms ignition in the air. Off = only landing re-arms" },
	{ "FireballLatchAttachGrace", 0.25, "time", PROTO, "Seconds an attachment must have been attached before an airborne Fireball loss to count as the SAME rope (not fresh). Covers the server seeing the loss later than the client so both agree on re-arming" },
	{ "FireballExitSpeed", 13, "speed", PROTO, "Fireball stays lit while horizontal speed >= this (hysteresis). Higher = drops out sooner" },
	-- Boop contact (client sweep; Logic.sweepContact)
	{ "BoopHitboxRadius", 0.25, "dist", PROTO, "Contact reach added to attacker radius + target radius. Higher = more glancing forgiveness" },
	{ "SweepLookaheadFactor", 0.5, "ratio", PROTO, "Fraction of this step's velocity*dt swept ahead of the ball (world-blocked). Higher = earlier contact" },
	{ "BoopLookaheadMax", 0.3, "dist", PROTO, "Hard cap on the lookahead distance. Higher = earlier contact at very high speed" },
	-- Boop launch (Logic.boopLaunch): dir = unit((1-w)*forward + w*away); dvH = dir * curve(speed); vy_out >= lift
	{ "BaseKnockbackForce", 11.5, "speed", PROTO, "Horizontal velocity CHANGE (m/s, added) at FireballSpeedThreshold. Higher = every boop throws farther" },
	{ "BoopSpeedScale", 0, "ratio", USER, "Extra horizontal m/s per attacker m/s above the threshold. 0 = boop strength comes only from the Fireball state, never from how fast you are rolling" },
	{ "BoopKnockbackMax", 18, "speed", PROTO, "Cap on the horizontal velocity change. Higher = top-speed boops throw farther" },
	{ "DummyPlaceRange", 80, "dist", USER, "Sandbox G bind: the movable dummy can be placed on floor up to this far from you (aimed point; falls back to a spot in front of you)" },
	{ "DummyPlaceAhead", 8, "dist", USER, "Sandbox G bind fallback: place the dummy this far in front of you when you are not aiming at floor" },
	{ "DummyKnockbackScale", 1.5, "ratio", USER, "Test dummies only: multiplies the horizontal boop launch speed so dummies fly farther (players are unaffected). 1 = same as a player" },
	{ "BoopStackFloor", 0.3, "ratio", PROTO, "Multi-boop: the launch tops the victim's speed along the launch direction up to K instead of adding K again; at least this fraction of K is always added. Higher = chained boops throw farther" },
	{ "BoopRadialWeight", 0, "ratio", USER, "w in the blend: 0 = along attacker travel, 1 = straight away from attacker centre. Higher = glancing hits deflect wider" },
	{ "UpwardLiftImpulse", 4, "speed", PROTO, "Victim leaves with at least this upward speed (targets vy_out; falling victims are popped, faster risers keep theirs). Higher = higher arcs" },
	{ "AttackerMomentumRetention", 0.9, "ratio", PROTO, "Attacker keeps this fraction of pre-contact speed, applied once per contact step (never adds speed). Higher = more carry" },
	{ "PerTargetBoopCooldown", 0.25, "time", PROTO, "Minimum time between accepted boops on the same target by the same attacker. Separation (RearmDistanceMargin) is still required, so this only stops same-pass jitter. Lower = faster double-boop" },
	{ "RearmDistanceMargin", 1.0, "dist", USER, "Separation beyond contact reach that re-arms a pair after a hit: the green ring. The target must leave it before it can be booped again. Lower = tighter double-boop" },
	{ "RearmHoldTime", 0.08, "time", PROTO, "The target must stay outside the ring this long (continuously) to re-arm, so a one-frame position glitch can never allow a double boop" },
	{ "BoopDefaultLag", 0.1, "time", PROTO, "Server: assumed replication lag of a player's ball until it is learned from its boop reports (aligns separation checks)" },
	{ "DoubleBoopWindow", 1.75, "time", PROTO, "After a confirmed boop the attacker may boop again (any target, rearm rules still apply) for this long even if Fireball dropped from the boop/S-check speed loss, while above BoopChainMinSpeed. 0 = Fireball always required" },
	{ "BoopChainMax", 2, "count", PROTO, "Chained boops allowed after the Fireball boop before Fireball must be re-lit (2 = Fireball boop + 2 = triple boop). Re-igniting Fireball resets it. Higher = longer chains" },
	{ "BoopChainMinSpeed", 7.5, "speed", PROTO, "Horizontal speed needed for a chained boop inside DoubleBoopWindow. Higher = chains need more speed" },
	{ "BoopFireballGrace", 0.15, "time", PROTO, "Server: Fireball counts as lit at contact if it was lit within this of the contact time (input such as S reaches the server before the replicated position). Not gameplay generosity" },
	{ "BoopVisualPredictTime", 3.0, "time", PROTO, "Attacker view only: the struck ball's shell is drawn on the predicted launch path from the hit frame (replicated physics shows it ~0.2-0.4 s late), then dead-reckoned and eased back onto the replicated ball over this long. 0 = off" },
	{ "BoopVisualLeadMax", 0.4, "time", PROTO, "Cap on the measured replication lag used to lead the struck ball's shell. Higher = covers worse connections, more overshoot risk" },
	{ "BoopExtrapolateMax", 0.2, "time", PROTO, "Server lag compensation: a report ahead of replicated history is matched against the attacker's last accepted sample carried forward along its accepted velocity for at most this long, so the confirm does not wait for position replication" },
	-- Booped-victim wall response (Logic.knockWall; victim's owner: client for players, server for bots/dummies)
	{ "BoopedWallSlideRetention", 0.95, "ratio", USER, "Dimensionless fraction of the along-wall (tangent) speed a booped victim keeps when it first hits a wall; applied once per new face, never per frame. Higher = longer slides" },
	{ "BoopedWallBounce", 0.6, "ratio", USER, "Dimensionless share of a booped victim's into-wall speed returned straight back out when it first touches a wall (once per new face). 0 = no bounce. Higher = springier walls" },
	{ "BoopedWallSlideWindow", 1.2, "time", PROTO, "Seconds after a launch during which the victim's wall contacts use the booped wall response (the active knockback for this purpose)" },
	{ "BoopedWallContactWindow", 0.15, "time", PROTO, "Seconds a wall face stays in the victim's contact set after its probe last saw it (corner detection: two faces inside this window)" },
	{ "CornerEscapeImpulse", 4, "speed", USER, "Mass-independent velocity change (m/s, converted once to studs/s) added once along the clear corner bisector when a booped victim is wedged in an inside corner. Re-arms only after leaving all faces" },
	{ "CornerWedgeSpeed", 1.5, "speed", PROTO, "Resolved horizontal speed (m/s) below which a victim touching two faces counts as wedged" },
	{ "VictimAirControlDampingDuration", 0.35, "time", PROTO, "Victim input steering, braking and glide friction are suspended this long after a launch. Higher = cleaner, less escapable arcs" },
	-- Server validation (kept separate from gameplay generosity)
	{ "BoopValidationTolerance", 0.75, "dist", PROTO, "Server geometry slack added to contact reach when matching a report to accepted history" },
	{ "BoopValidationLatencyComp", 0.25, "time", PROTO, "Extra slack = target's own travel over this many seconds (max 3 m): covers the attacker seeing a moving target late" },
	{ "BoopValidationWindow", 1, "time", PROTO, "How far back the server searches accepted history for the reported contact" },
	{ "BoopReportHold", 0.3, "time", PROTO, "A report may wait this long for replicated history to reach the contact before it is rejected" },
	{ "BoopReportMaxAge", 0.3, "time", PROTO, "Matched contact must lie within this of the report's arrival (rules out earlier passes over the same spot)" },
	-- Mooring Line short tether (Logic.grappleStep / stepGrappled)
	{ "ClosePivotClearance", 0.15, "dist", PROTO, "Close-cast clearance: a sub-floor cast may reel to collider radius plus this" },
	{ "PivotJumpShare", 0.75, "ratio", PROTO, "Fraction of horizontal speed available for upward conversion on a close tether jump" },
	{ "ReboundInputWindow", 0.15, "time", PROTO, "Time to reverse after a wall approach" },
	{ "MinGrappleLength", 6, "dist", BRIEF, "Ordinary winding floor: an ordinary cast takes up slack to this length. A closer cast starts at its true distance and is never pushed out" },
	{ "GrappleShortTetherDamping", 20, "rate", PROTO, "1/s rate at which rope stretch is removed (exact constraint otherwise). Higher = stiffer, lower = softer catch" },
	-- Wall bounce (Logic.wallBounceVelocity): vh_out = reflect(vh_in) * retention, away part >= NormalImpulse, vy_out >= Upward
	{ "WallBounceUpwardVelocity", 12.5, "speed", PROTO, "Outgoing upward speed (target). 12.5 m/s lifts the collider bottom ~4.5 m: enough for Toll Drop. Higher = higher bounce" },
	{ "WallBounceNormalImpulse", 0.5, "speed", PROTO, "Minimum outgoing speed away from the wall (m/s velocity floor). Higher = pushes farther off the wall" },
	{ "WallBounceSpeedRetention", 0.9, "ratio", PROTO, "Fraction of incoming horizontal speed kept, reflected off the wall. Higher = faster chains" },
	{ "WallBounceInputBuffer", 0.15, "time", PROTO, "Space may come this long before or after the wall impact. Higher = more forgiving timing" },
	{ "WallBounceCooldown", 0.35, "time", PROTO, "Minimum time between wall bounces. Same wall again only after ground or grapple. Lower = faster chains" },
	{ "WallBounceMinApproach", 3, "speed", PROTO, "Into-wall speed needed for the Space-at-impact bounce (S->Space works from rest). Higher = needs a real hit" },
	--------------------------------------------------------------------------------------------------
	-- Locomotion (walker) form
	{ "WalkSpeed", 5.5, "speed", USER, "Locomotion speed" },
	{ "WalkAccel", 40, "accel", PROTO, "Locomotion ground acceleration" },
	{ "WalkBrake", 50, "accel", PROTO, "Locomotion ground braking" },
	{ "WalkOverspeedDecay", 12, "accel", PROTO, "Locomotion overspeed decay" },
	{ "WalkAirAccel", 9, "accel", PROTO, "Locomotion air acceleration" },
	-- Roll form
	{ "RollCap", 10, "speed", USER, "Normal roll cap (unassisted)" },
	{ "RollFriction", 2, "accel", PROTO, "Glide friction for test dummies and server test participants" },
	{ "RollOverspeedDecay", 3, "accel", PROTO, "Airborne overspeed decay above RollCap" },
	{ "RollAirAccel", 13, "accel", PROTO, "Free roll air steering acceleration (was a Bellwether override)" },
	{ "RollAirBrake", 18, "accel", PROTO, "Free roll air braking (was a Bellwether override; walker keeps AirBrake)" },
	{ "AirAccel", 6, "accel", PROTO, "Air acceleration (roll)" },
	{ "AirBrake", 9, "accel", PROTO, "Air braking" },
	-- Grapple
	{ "GrappleRange", 70, "dist", USER, "Maximum cast range (claw reach), centre to hit point (was 35)" },
	{ "GrappleDriveSpeed", 18, "speed", "clip tuning", "Airborne grapple drive target before tangential boost" },
	{ "GrappleBoost", 8, "accel", PROTO, "Grapple tangential boost (taut, airborne only)" },
	{ "GrappleCapDecay", 6, "accel", PROTO, "Decay above grapple cap" },
	{ "GrappleCooldown", 1, "time", PROTO, "Grapple cooldown after release" },
	{ "GrappleMaxTime", 5, "time", BRIEF, "Max attachment, from successful attachment (claw flight excluded); stamped once per cast" },
	{ "GrappleAttachMin", 1.2, "dist", PROTO, "Minimum cast distance for a nearby surface" },
	{ "FireballWallGrace", 0.45, "time", PROTO, "Fireball retention after losing speed against a wall" },
	{ "WallBounceAwayUp", 16, "speed", PROTO, "Vertical speed for a timed away-input wall bounce" },
	{ "GrappleReboundMin", 10, "dist", BRIEF, "Rebound working length: tether floor after an instant wall rebound, until release" },
	{ "ReboundAccel", 23, "accel", VREF, "Horizontal speed regained per second after a grapple rebound (dRLNKjxe6Xk 1:14.6-1:14.9: 10.97 -> 12.92 -> 15.2 -> 17.77 at 0.1 s steps). Higher = snappier recovery" },
	{ "ReboundRetention", 0.5, "ratio", VREF, "Share of approach speed the wall bounces back when the player is NOT pushing into it at the hit (capture 2026-11-25_02-30-52: 12.75 -> 6.06, 13.47 -> 6.36; dRLNKjxe6Xk 1:12.3: 20 -> 9-11). Higher = livelier bounce" },
	{ "ReboundMinSpeed", 4, "speed", PROTO, "Approach speed needed for a tethered wall hit to bounce (below it the ball just stops). Higher = only fast hits bounce" },
	{ "ReboundCoastDecel", 13, "accel", VREF, "Grappled slow-down after a wall bounce until the player presses a direction (capture 2026-11-25_02-30-52: 6.66 -> 0.89 in 0.4 s, 6.06 -> 0.09 in 0.45 s). Higher = bounce dies sooner" },
	{ "RollMomentumBand", 1.01, "ratio", PROTO, "Base-roll momentum steering applies at speeds up to RollCap x this; faster rolls (Fireball, post-grapple carry) use heading steering (RollGrip/RollGripFast)" },
	{ "WallBounceMaxAway", 0.5, "speed", PROTO, "Maximum perpendicular wall-bounce speed" },
	{ "SlamSteerSpeed", 9, "speed", PROTO, "Descent steering target" },
	{ "SlamSteerAccel", 46, "accel", PROTO, "Descent steering response" },
	{ "GrappleReboundAwayDot", 0.3, "ratio", PROTO, "Input must point this far away from the wall to steer off it" },
	-- Wall bounce (S then Space off a wall)
	{ "WallProbeExtra", 0.25, "dist", PROTO, "Wall contact probe reach beyond the collider" },
	{ "WallContactGrace", 0.35, "time", PROTO, "Wall contact stays valid this long after leaving it" },
	{ "WallBounceGrace", 0.35, "time", PROTO, "S->Space: Space must follow the away input within this window" },
	{ "WallBounceAwayDot", 0.5, "ratio", PROTO, "Away input threshold relative to the wall normal" },
	{ "WallBounceMaxDist", 1.5, "dist", PROTO, "Server: max gap to the wall at take-off" },
	-- Gravity / jump
	{ "FighterGravity", 17.5, "accel", PROTO, "Fighter gravity" },
	{ "JumpSpeed", 6, "speed", PROTO, "Jump launch speed" },
	{ "JumpBuffer", 0.12, "time", PROTO, "Jump input buffer" },
	{ "CoyoteTime", 0.12, "time", PROTO, "Coyote time" },
	{ "TerminalFall", 60, "speed", PROTO, "Terminal fall speed" },
	-- Slam
	{ "SlamMinClearance", 3.5, "dist", USER, "Minimum slam clearance" },
	{ "SlamRecoverSurgeUp", 9, "speed", PROTO, "Ledge-recovery slam upward speed during the surge (signed, +up)" },
	{ "SlamDescentSpeed", -19, "speed", PROTO, "Slam descent velocity (signed, -down)" },
	{ "SlamHorizontalKeep", 0.6, "ratio", PROTO, "Horizontal speed kept at slam start" },
	{ "SlamProbeMax", 60, "dist", PROTO, "Slam ground probe range (beyond = no ground)" },
	{ "SlamLandProbe", 0.6, "dist", PROTO, "Slam landing contact tolerance" },
	{ "SlamRadius", 4, "dist", PROTO, "Slam impact radius" },
	{ "SlamLaunchUp", 8, "speed", PROTO, "Slam victim launch (up)" },
	{ "SlamLaunchOut", 5, "speed", PROTO, "Slam victim launch (outward)" },
	{ "SlamCooldown", 2, "time", PROTO, "Slam cooldown" },
	{ "SlamDescentTimeout", 3, "time", PROTO, "Slam descent timeout (void abort)" },
	{ "SlamRecoverSurgeSpeed", 9, "speed", PROTO, "Ledge-recovery slam forward carry during anticipation" },
	{ "SlamRecoverSurgeTime", 0.3, "time", PROTO, "Ledge-recovery slam anticipation/surge duration" },
	{ "SlamRecoverDescentForward", 5, "speed", PROTO, "Ledge-recovery slam forward carry while descending" },
	{ "SlamRecoverReach", 6, "dist", PROTO, "Ledge-recovery slam max horizontal travel" },
	{ "SlamRecoverMaxDescentTime", 1.25, "time", PROTO, "Ledge-recovery slam descent considered by the sweep" },
	-- Colliders and forms
	{ "RollDiameter", 2.2, "dist", PROTO, "Roll collider diameter (sphere)" },
	{ "WalkDiameter", 1.6, "dist", PROTO, "Walker collider diameter (sphere)" },
	{ "FighterMass", 250, "mass", PROTO, "Fighter assembly mass (both forms)" },
	{ "GroundProbeExtra", 0.15, "dist", PROTO, "Ground probe reach below collider" },
	{ "MaxWalkSlopeDeg", 50, "angle", PROTO, "Max groundable slope" },
	{ "FitEpsilon", 0.02, "dist", PROTO, "Form-swap clearance margin" },
	{ "FormCooldown", 0.75, "time", PROTO, "Form swap cooldown" },
	-- Boop
	{ "BoopDamage", 15, "count", PROTO, "Boop damage" },
	{ "SlamDamage", 25, "count", PROTO, "Slam damage" },
	-- Arena
	{ "KillDepth", 25, "dist", PROTO, "Ring-out depth below arena floor" },
	{ "RespawnDelay", 1, "time", PROTO, "Respawn delay" },
	-- Server validation envelope
	{ "ValWindow", 0.25, "time", PROTO, "Validation window" },
	{ "ValTolerance", 0.25, "ratio", PROTO, "Validation proportional tolerance" },
	{ "ValSlackSpeed", 2, "speed", PROTO, "Validation speed slack" },
	{ "ValTeleportSlack", 2, "dist", PROTO, "Validation displacement slack" },
	{ "ValHardCapH", 30, "speed", PROTO, "Hard horizontal speed cap" },
	{ "ValHardCapUp", 25, "speed", PROTO, "Hard upward speed cap" },
	{ "ValClaimTolerance", 2, "dist", PROTO, "Claimed-position tolerance vs history" },
	{ "ValClaimLead", 0.35, "time", PROTO, "Max time a claim may lead accepted history" },
	{ "ValConfirmTime", 0.12, "time", PROTO, "Violation confirmation time" },
	{ "ValOwnershipDelay", 0.2, "time", PROTO, "Ownership return delay after correction" },
	{ "BoopHistorySeconds", 1.4, "time", PROTO, "Accepted combat samples retained for delayed reports" },
	{ "JumpGroundLockout", 0.15, "time", PROTO, "Minimum time after takeoff before ground probes can count a landing" },
	{ "WallImpactMemory", 0.3, "time", PROTO, "Interval for merging adjacent samples of one wall impact" },
	{ "WallNormalAgreement", 0.9, "ratio", PROTO, "Normal dot product for consecutive contacts with the same wall" },
	{ "GrappleRangeSlack", 0.5, "dist", PROTO, "Server ray extension and range slack at a submitted anchor" },
	{ "GrappleSurfaceSlack", 0.6, "dist", PROTO, "Maximum displacement between a reported anchor and its ray hit" },
	{ "BoopTargetTravelCap", 3, "dist", PROTO, "Maximum target travel used for latency compensation" },
	{ "BoopClaimLead", 0.1, "time", PROTO, "Velocity-scaled time allowance for a reported contact point" },
	{ "BoopDirectionDot", 0.5, "ratio", PROTO, "Minimum accepted dot product between horizontal travel and the report" },
	-- Network
	{ "MoveSendRate", 10, "rate", PROTO, "Move intent send rate (Hz)" },
	{ "MoveKeepAlive", 0.5, "time", PROTO, "Move intent keep-alive" },
	{ "CmdRate", 40, "rate", PROTO, "Command token refill (per s)" },
	{ "CmdBurst", 20, "count", PROTO, "Command burst" },
}

local CONVERT = { dist = true, speed = true, accel = true }
local UNIT_SI = { dist = "m", speed = "m/s", accel = "m/s2", time = "s", rate = "1/s", ratio = "x", angle = "deg", count = "", mass = "RMU", flag = "bool" }
local UNIT_ST = { dist = "studs", speed = "studs/s", accel = "studs/s2", time = "s", rate = "1/s", ratio = "x", angle = "deg", count = "", mass = "RMU", flag = "bool" }

local M, S, Kind, Provenance, Label, Order = {}, {}, {}, {}, {}, {}
for _, d in ipairs(DEFS) do
	local key, value, kind, prov, label = d[1], d[2], d[3], d[4], d[5]
	assert(M[key] == nil, "duplicate config key " .. key)
	M[key] = value
	S[key] = if CONVERT[kind] then Units.toStuds(value) else value
	Kind[key] = kind
	Provenance[key] = prov
	Label[key] = label
	table.insert(Order, key)
end

Config.M = table.freeze(M) -- reference units (SI)
Config.S = table.freeze(S) -- Studio units (converted once)
Config.Kind = table.freeze(Kind)
Config.Provenance = table.freeze(Provenance)
Config.Label = table.freeze(Label)
Config.Order = table.freeze(Order)

function Config.tuningTable(): string
	local lines = {}
	for _, key in Order do
		local k = Kind[key]
		if type(M[key]) == "boolean" then
			table.insert(lines, string.format("%-20s %9s %-5s | %9s %-8s | %s", key, tostring(M[key]), UNIT_SI[k], tostring(S[key]), UNIT_ST[k], Provenance[key]))
		else
			table.insert(lines, string.format("%-20s %9.3f %-5s | %9.3f %-8s | %s", key, M[key], UNIT_SI[k], S[key], UNIT_ST[k], Provenance[key]))
		end
	end
	return table.concat(lines, "\n")
end

return table.freeze(Config)
