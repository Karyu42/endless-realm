class_name WorldSnapshot
extends RefCounted
## Read-only view of sim state at one tick. Render nodes interpolate between two of these.

var tick: int = 0
var player_id: int = 1
var player_x: float = 0.0
var player_y: float = 0.0
var player_aim: float = 0.0
var player_hp: int = 0
var player_max_hp: int = 0
var player_flash_ticks: int = 0
var applied_seq: int = 0
var player_level: int = 1
var xp_tenths: int = 0
var xp_to_next_tenths: int = 0
var pending_glint: int = 0
var pending_riftstone: int = 0
var inventory: Array[ItemState] = []
var equipped_weapon: ItemState = null
var equipped_armor: ItemState = null
var equipped_charm: ItemState = null
var ground_drops: Array[GroundDrop] = []
var projectiles: Array[SimProjectile] = []
var enemies: Array[EnemySnapshot] = []
var pattern_bullets: Array[PatternBullet] = []
var players: Array[PlayerSnapshot] = []
var player_focus: float = 0.0
var player_focus_max: int = 0
var ability_id: String = ""
var ability_name: String = ""
var ability_cooldown_ticks: int = 0
var ability_cooldown_max: int = 0
var ward_ticks: int = 0
var invuln_ticks: int = 0
var portals: Array[PortalSnapshot] = []
var hazards: Array[HazardState] = []
var beams: Array[BeamState] = []
var walls: Array[WallState] = []
## Echoes that have not fired yet (dungeon-2.md §3.2), for the client marker.
var echoes: Array[PendingEcho] = []
var tethers: Array[TetherState] = []
## Host-set zone id from LocalSim.configure_zone(); empty is the Wilds default.
var zone_id: String = ""
## True only for the Hearth (configure_zone(ZONE_HEARTH) and not a dungeon).
var is_town: bool = false
## False until LocalSim.world_view sets the zone, or a decoded Snapshot
## carries zone_id / is_town (proto fields 6 and 7). A remote snapshot
## without those fields stays unknown: do not infer the Wilds from a gate.
var zone_known: bool = false
## Viewer gate deadline from Snapshot.gate_ready_tick (proto field 8);
## 0 means the gate is ready. Compare with `tick`.
var gate_ready_tick: int = 0
## Snapshot.own_position (proto field 10): the receiving player's sim body
## in this instance, in tiles. Unset when they have no body; a remote
## snapshot also leaves player_x / player_y and player_max_hp empty.
var own_position_known: bool = false
var own_x: float = 0.0
var own_y: float = 0.0
## Viewer's current class id, when the local sim has one. Empty on a
## decoded remote snapshot, which has no class field yet.
var player_class_id: String = ""
var dungeon_id: String = ""
var dungeon_name: String = ""
## vision §6.1 rule 6a: the boss arena is sealed from first damage until it lifts.
var arena_sealed: bool = false
var seal_tick: int = -1
var seal_segments: Array[Dictionary] = []


func player_pixels() -> Vector2:
	return Vector2(player_x * SimConstants.TILE_PX, player_y * SimConstants.TILE_PX)


func player_alive() -> bool:
	return player_hp > 0


func duplicate_snapshot() -> WorldSnapshot:
	var copy := WorldSnapshot.new()
	copy.tick = tick
	copy.player_id = player_id
	copy.player_x = player_x
	copy.player_y = player_y
	copy.player_aim = player_aim
	copy.player_hp = player_hp
	copy.player_max_hp = player_max_hp
	copy.player_flash_ticks = player_flash_ticks
	copy.applied_seq = applied_seq
	copy.player_level = player_level
	copy.xp_tenths = xp_tenths
	copy.xp_to_next_tenths = xp_to_next_tenths
	copy.pending_glint = pending_glint
	copy.pending_riftstone = pending_riftstone
	copy.inventory = inventory.duplicate()
	copy.equipped_weapon = equipped_weapon
	copy.equipped_armor = equipped_armor
	copy.equipped_charm = equipped_charm
	copy.ground_drops = ground_drops.duplicate()
	copy.projectiles = projectiles.duplicate()
	copy.enemies = enemies.duplicate()
	copy.pattern_bullets = pattern_bullets.duplicate()
	var player_copies: Array[PlayerSnapshot] = []
	for ps in players:
		player_copies.append(ps.duplicate_snapshot())
	copy.players = player_copies
	copy.player_focus = player_focus
	copy.player_focus_max = player_focus_max
	copy.ability_id = ability_id
	copy.ability_name = ability_name
	copy.ability_cooldown_ticks = ability_cooldown_ticks
	copy.ability_cooldown_max = ability_cooldown_max
	copy.ward_ticks = ward_ticks
	copy.invuln_ticks = invuln_ticks
	copy.portals = portals.duplicate()
	copy.hazards = hazards.duplicate()
	copy.beams = beams.duplicate()
	copy.walls = walls.duplicate()
	copy.echoes = echoes.duplicate()
	copy.tethers = tethers.duplicate()
	copy.zone_id = zone_id
	copy.is_town = is_town
	copy.zone_known = zone_known
	copy.gate_ready_tick = gate_ready_tick
	copy.own_position_known = own_position_known
	copy.own_x = own_x
	copy.own_y = own_y
	copy.player_class_id = player_class_id
	copy.dungeon_id = dungeon_id
	copy.dungeon_name = dungeon_name
	copy.arena_sealed = arena_sealed
	copy.seal_tick = seal_tick
	copy.seal_segments = seal_segments.duplicate()
	return copy


## Fill fraction for a cooldown display. Remaining ticks may exceed the
## current ability's max after a class change; the value is clamped to 1.
func ability_cooldown_frac() -> float:
	if ability_cooldown_max <= 0:
		return 1.0 if ability_cooldown_ticks > 0 else 0.0
	return minf(1.0, float(ability_cooldown_ticks) / float(ability_cooldown_max))
