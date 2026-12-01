-- Gathering spot types for the Tea Garden (Milestone 2). EXPERIMENTAL respawn times and sizes.
-- gate: "touch"  roll into it (the spot's height decides which move reaches it)
--       "speed"  touch it at or above a horizontal speed (minSpeedParam names a movement parameter, in studs/s)
--       "slam"   land a Slam within the slam radius of it
-- tier: difficulty label used for reward tuning and UI (0 = roll, 1 = hop, 2 = wall bounce, 3 = advanced, 4 = grapple).
-- radius: pickup radius in studs (added to the ball's radius). respawn: seconds, per player (D-030).
-- Spots in the world are parts/models with attributes NodeType (one of these ids) and NodeId (unique).
return {
	{ id = "node.teacup_token", name = "Teacup Token", tier = 0, gate = "touch", radius = 2.5, respawn = 45, loot = "loot.tg_ground" },
	{ id = "node.floating_saucer", name = "Floating Saucer", tier = 1, gate = "touch", radius = 1.5, respawn = 60, loot = "loot.tg_hop" },
	{ id = "node.ledge_teapot", name = "Ledge Teapot", tier = 2, gate = "touch", radius = 2.5, respawn = 90, loot = "loot.tg_ledge" },
	{ id = "node.tower_clock", name = "Tower Clock", tier = 3, gate = "touch", radius = 2.5, respawn = 120, loot = "loot.tg_tower" },
	{ id = "node.island_crown", name = "Island Crown", tier = 4, gate = "touch", radius = 2.5, respawn = 180, loot = "loot.tg_island" },
	{ id = "node.glass_cocoon", name = "Glass Cocoon", tier = 4, gate = "speed", radius = 3, minSpeedParam = "FireballSpeedThreshold", respawn = 120, loot = "loot.tg_cocoon" },
	{ id = "node.buried_burrow", name = "Buried Burrow", tier = 3, gate = "slam", radius = 3, respawn = 120, loot = "loot.tg_burrow" },
}
