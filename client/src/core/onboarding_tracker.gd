class_name OnboardingTracker
extends RefCounted
## Beat triggers and completions for the first-ten-minutes hints
## (docs/design/onboarding.md GE-2). It watches the viewer's WorldSnapshot
## each display frame and drives a HintPresenter. It only reads snapshots: it
## never writes sim state and never blocks the Gate, a door, the vendor, the
## stash or the board (no hard gates).
##
## Snapshot-driven triggers need a snapshot with player state (a LocalSim
## view: solo or the listen host). A decoded remote snapshot has no position,
## projectiles, inventory, XP or cooldown yet, so observe() ignores it until
## the host sends those fields (host work, not done here).
##
## Host or UI signals the snapshot cannot carry are plain methods the owning
## code calls (note_*), so wiring them later needs no change in here.

const TICKS_PER_SECOND := 20
const SPAWN_COMPLETE_TICKS := 80
const SPAWN_MOVE_TILES := 2.0
const MOVE_TILES := 6.0
const VOLLEYS_NEEDED := 3
const NEAR_TILES := 4.0
const GATE_TOUCH_PAD := 0.4
const FOCUS_LOW_FRACTION := 0.2
## A jump this long in one frame is a teleport (respawn, zone change), not
## walking, and adds no movement.
const MAX_STEP_TILES := 3.0
const MAX_CATCH_UP_TICKS := 40
const DEFAULT_PROMPT_RANGE := 2.0

const KIND_UNKNOWN := ""
const KIND_HEARTH := "hearth"
const KIND_WILDS := "wilds"
const KIND_INSTANCE := "instance"

var presenter: HintPresenter = null
var layout: HearthLayout = null
## Join floor rule for the beat-11 portal lines; without it no portal reads as below the floor.
var scaling: SimScaling = null
## Interact prompt range in tiles (content §1.5); 0 uses DEFAULT_PROMPT_RANGE.
var prompt_range_tiles: float = 0.0
## Wilds ring 1 as a distance from `wilds_center` (data/wilds.json).
var band_min_r: float = 0.0
var band_max_r: float = 0.0
var wilds_center: Vector2 = Vector2.ZERO
## Hardcore (Fallen) character. Set by the creation flow (GE-3 / SE-1); the
## snapshot has no field for it. Only changes which beat-9 line a first death
## shows.
var hardcore: bool = false

var _last_tick: int = -1
var _seen: bool = false
var _kind: String = KIND_UNKNOWN
var _alive: bool = true
var _pos: Vector2 = Vector2.ZERO
var _has_pos: bool = false
var _spawned: bool = false
var _since_spawn: int = 0
var _moved_since_spawn: float = 0.0
var _volley_ticks: Dictionary = {}
var _volleys: int = 0
var _cooldown: int = 0
var _cast: bool = false
var _left_hearth: bool = false
var _crossed: bool = false
var _kills: int = 0
var _xp: int = 0
var _level: int = 1
var _picked_up: bool = false
var _bag_ids: Dictionary = {}  # drop_id -> true, bags seen last tick
var _equipped_ids: Dictionary = {}  # slot -> drop_id
var _class_id: String = ""
var _pending_out: bool = false
var _died_outside_hearth: bool = false
var _came_by_death: bool = false
var _fee: int = -1
var _fee_line: String = ""
var _first_portal_done: bool = false
var _entry_waiting: bool = false
var _was_touching_gate: bool = false


## Tracker with the packed layout and Wilds ring 1 loaded.
static func load_default(p: HintPresenter, scaling: SimScaling = null) -> OnboardingTracker:
	var t := OnboardingTracker.new(p, HearthLayout.load_default())
	t.scaling = scaling
	if scaling != null:
		t.prompt_range_tiles = scaling.interact_prompt_range_tiles
	t._load_band()
	return t


func _init(p: HintPresenter = null, hearth: HearthLayout = null) -> void:
	presenter = p
	layout = hearth
	if presenter != null:
		presenter.completion_check = _completion_check


func _load_band() -> void:
	var path := "res://data/wilds.json"
	if not FileAccess.file_exists(path):
		path = DataCatalog.repo_root().path_join("data/wilds.json")
	var d: Dictionary = DataCatalog._read_json(path)
	var biomes: Variant = d.get("biomes", null)
	if not (biomes is Array) or (biomes as Array).is_empty():
		return
	var rings: Variant = ((biomes as Array)[0] as Dictionary).get("rings", null)
	if not (rings is Array):
		return
	for item in rings:
		var ring: Dictionary = item
		if int(ring.get("ring", 0)) == 1:
			band_min_r = float(ring.get("r_min", 0.0))
			band_max_r = float(ring.get("r_max", 0.0))


# --- host / UI signals the snapshot does not carry --------------------------

## Character creation shown (GE-3). Completes when a class is committed.
func note_creation_shown() -> void:
	_try("class_pick", "creation")


func note_class_committed() -> void:
	_satisfy("class_pick", "creation", true)


## The Hardcore choice is on screen (GE-3).
func note_hardcore_option_seen() -> void:
	_try("class_pick", "hardcore_mode")


## The host's death fee for this character's death, in whole Glint (GE-4 / SE).
## Shows beat 9 once, for the first Standard death. The host must call this
## only for a Standard death (one outside the Hearth: the Wilds or an official
## dungeon). Do not call it for a practice-vault death. Ignored when the
## character did not just die outside the Hearth, when fee is negative, or
## when beat 9 has already been shown or finished.
func note_death_fee(fee: int) -> void:
	if not _died_outside_hearth or fee < 0:
		return
	_fee = fee
	if _beat_started("first_death"):
		return
	if hardcore:
		presenter.offer("first_death", "fallen")
		return
	if fee > 0:
		_fee_line = "fee_paid"
		presenter.offer("first_death", "fee_paid", false, {"fee": fee})
	else:
		_fee_line = "fee_zero"
		presenter.offer("first_death", "fee_zero")


## The Fallen memorial is on screen (GE-4): completes the Hardcore line.
func note_fallen_memorial_shown() -> void:
	_satisfy("first_death", "fallen", true)


## The player opened or used the portal board. Offers beat 12 directly, even
## if beat 11 is still unseen. When beat 11 is already on screen, beat 12
## replaces the banner (the generic one-at-a-time rule) and beat 11 comes
## back afterwards.
func note_portal_board_opened() -> void:
	_try("portal_multiplier", "prompt")


## The player closed the portal board, or finished opening or listing a portal.
func note_portal_board_closed() -> void:
	_satisfy("portal_multiplier", "prompt", true)


## The M picker was inspected by a player who has a Sigil and is opening a
## portal (the board UI owns that test).
func note_m_picker_inspected() -> void:
	_try("portal_multiplier", "m_picker")


## An interact press. Offers the vendor or stash line when that landmark is in
## interact range in the Hearth. The press itself is never blocked.
func note_interact_pressed() -> void:
	if _kind != KIND_HEARTH or not _has_pos or layout == null or not layout.is_valid():
		return
	for kind in ["vendor", "stash"]:
		var lm: Dictionary = layout.landmark(kind)
		if lm.is_empty():
			continue
		if _pos.distance_to(lm["pos"]) <= _interact_range(lm):
			_try("%s_first" % kind, "prompt")


# --- snapshot observation ---------------------------------------------------

## Feed the viewer's snapshot. Safe to call every frame: a tick already seen
## is ignored. Snapshots with no player state or no known zone are ignored.
func observe(snap: WorldSnapshot) -> void:
	if snap == null or presenter == null or not presenter.is_ready():
		return
	if snap.player_max_hp <= 0 or not snap.zone_known:
		return
	if _seen and snap.tick == _last_tick:
		return
	var dticks := 1
	if _seen:
		# A tick that went backwards is another instance's clock: one tick.
		dticks = clampi(snap.tick - _last_tick, 1, MAX_CATCH_UP_TICKS)
	_last_tick = snap.tick
	var kind := _zone_kind(snap)
	var alive := snap.player_hp > 0
	var pos := Vector2(snap.player_x, snap.player_y)
	if not _seen:
		_baseline(snap, kind, alive, pos)
		_seen = true
		_step_zone(snap, kind, alive, pos, false)
		_tick_triggers(snap, kind, alive, pos)
		presenter.advance(dticks)
		return
	_step_class(snap, kind)
	_step_life(snap, kind, alive)
	_step_movement(kind, alive, pos, dticks)
	_step_volleys(snap, kind)
	_step_ability(snap)
	_step_zone(snap, kind, alive, pos, true)
	_step_progress(snap, kind)
	_step_loot(snap, kind, alive)
	_tick_triggers(snap, kind, alive, pos)
	_alive = alive
	_pos = pos
	_has_pos = true
	_kind = kind
	presenter.advance(dticks)


func _baseline(snap: WorldSnapshot, kind: String, alive: bool, pos: Vector2) -> void:
	_kind = kind
	_alive = alive
	_pos = pos
	_has_pos = true
	_cooldown = snap.ability_cooldown_ticks
	_xp = _xp_key(snap)
	_level = snap.player_level
	_bag_ids = _bag_drop_ids(snap)
	_equipped_ids = _equipped_ids_of(snap)
	_class_id = snap.player_class_id
	if _class_id != "":
		_satisfy("class_pick", "creation", true)
	for p in snap.projectiles:
		if p != null and p.owner_id == snap.player_id:
			_volley_ticks[p.spawn_tick] = true
	_pending_out = alive and kind != KIND_HEARTH and _has_pending(snap)
	_spawned = false


func _step_class(snap: WorldSnapshot, kind: String) -> void:
	var cid := snap.player_class_id
	if cid == "" or cid == _class_id:
		return
	var previous := _class_id
	_class_id = cid
	_satisfy("class_pick", "creation", true)
	if previous != "" and kind == KIND_HEARTH:
		presenter.offer("class_pick", "hearth_change")


func _step_life(snap: WorldSnapshot, kind: String, alive: bool) -> void:
	if _alive and not alive:
		# Death wipes pending loot (vision §7.2). Anything that actually
		# survived is still visible on the arrival snapshot.
		_died_outside_hearth = kind != KIND_HEARTH
		_pending_out = false
		_fee = -1
		_fee_line = ""
	elif not _alive and alive:
		# A Standard death is one the host reported with note_death_fee.
		_came_by_death = _fee >= 0
		_died_outside_hearth = false
		if _fee_line != "":
			_satisfy("first_death", _fee_line, true)
		if _entry_waiting and kind == KIND_HEARTH:
			_entry_waiting = false
			_on_hearth_entry(snap, true)


func _step_movement(kind: String, alive: bool, pos: Vector2, dticks: int) -> void:
	if not alive or not _alive:
		return
	if kind == KIND_HEARTH and not _spawned:
		_spawned = true
		_since_spawn = 0
		_moved_since_spawn = 0.0
		return
	if _spawned and kind == KIND_HEARTH and not _left_hearth:
		_since_spawn += dticks
	if _spawned and _has_pos and kind == _kind and not _left_hearth:
		var step := pos.distance_to(_pos)
		if step <= MAX_STEP_TILES:
			_moved_since_spawn += step


func _step_volleys(snap: WorldSnapshot, kind: String) -> void:
	for p in snap.projectiles:
		if p == null or p.owner_id != snap.player_id:
			continue
		if _volley_ticks.has(p.spawn_tick):
			continue
		_volley_ticks[p.spawn_tick] = true
		if kind == KIND_HEARTH:
			_volleys += 1
	if _volley_ticks.size() > 256:
		_volley_ticks.clear()


## An accepted cast starts a cooldown: it rises from 0 (or a lower value).
func _step_ability(snap: WorldSnapshot) -> void:
	if snap.ability_cooldown_ticks > _cooldown and snap.ability_cooldown_ticks > 0:
		_cast = true
	_cooldown = snap.ability_cooldown_ticks


func _step_zone(snap: WorldSnapshot, kind: String, alive: bool, pos: Vector2, changed_ok: bool) -> void:
	if kind != KIND_HEARTH and not _left_hearth and (_spawned or not changed_ok):
		_left_hearth = true
	if not changed_ok or kind == _kind:
		return
	var from := _kind
	_rebase_volleys(snap)
	if from == KIND_HEARTH and kind == KIND_WILDS:
		_crossed = true
		_left_hearth = true
		_satisfy("gate", "pre_cross", true)
		presenter.offer_gate_event("first_crossing")
	if kind == KIND_INSTANCE and from != KIND_INSTANCE:
		_complete_first_portal()
	if kind == KIND_HEARTH and from != KIND_HEARTH:
		_on_hearth_entry(snap, alive)


## Another instance has its own tick numbering: forget seen volleys and treat
## the shots in flight as already counted.
func _rebase_volleys(snap: WorldSnapshot) -> void:
	_volley_ticks.clear()
	for p in snap.projectiles:
		if p != null and p.owner_id == snap.player_id:
			_volley_ticks[p.spawn_tick] = true


func _complete_first_portal() -> void:
	_first_portal_done = true
	for line in ["practice_door", "official_portal", "join_floor"]:
		_satisfy("first_portal", line, true)


## Beat 10: the first return to the Hearth. A return while dead waits for the
## respawn.
func _on_hearth_entry(snap: WorldSnapshot, alive: bool) -> void:
	if not alive:
		_entry_waiting = true
		return
	if not _beat_started("first_return"):
		if _came_by_death:
			# Any Standard death respawn, fee > 0 or fee = 0.
			presenter.offer("first_return", "after_fee")
		elif _pending_out or _has_pending(snap):
			presenter.offer("first_return", "banked")
	_pending_out = false
	_came_by_death = false
	_fee = -1


func _step_progress(snap: WorldSnapshot, kind: String) -> void:
	var key := _xp_key(snap)
	if key > _xp and kind != KIND_HEARTH:
		_kills += 1
		_satisfy("first_band", "band", true)
		_try("first_band", "first_kill")
	_xp = key
	if snap.player_level > _level:
		presenter.offer("first_band", "level_up", false, {"level": snap.player_level})
	_level = snap.player_level


func _step_loot(snap: WorldSnapshot, kind: String, alive: bool) -> void:
	var equipped := _equipped_ids_of(snap)
	var pickup := _took_from_personal_bag(snap)
	var equip_pending := false
	for slot in equipped:
		if equipped[slot] != "" and _equipped_ids.get(slot, "") != equipped[slot] and _equipped_item_pending(snap, String(slot)):
			equip_pending = true
	if pickup:
		_picked_up = true
		_satisfy("first_loot", "drop", true)
	if equip_pending:
		_try("first_loot", "equip")
	_bag_ids = _bag_drop_ids(snap)
	_equipped_ids = equipped
	# Death already wiped pending (vision §7.2). A dead snapshot can still
	# carry it until the host clears it; do not re-arm _pending_out then.
	if alive and kind != KIND_HEARTH and _has_pending(snap):
		_pending_out = true


# --- per-tick offers --------------------------------------------------------

func _tick_triggers(snap: WorldSnapshot, kind: String, alive: bool, pos: Vector2) -> void:
	if not alive:
		return
	if kind == KIND_HEARTH:
		_hearth_beats(snap, pos)
	_gate_touch(snap, kind, pos)
	# The band line waits while the first-crossing line is up (its 5 s clock).
	if kind == KIND_WILDS and _in_band(pos) and not _crossing_line_up():
		_try("first_band", "band")
	if not snap.ground_drops.is_empty():
		_try("first_loot", "drop")
	if kind != KIND_HEARTH and snap.player_focus_max > 0 \
			and snap.player_focus < FOCUS_LOW_FRACTION * float(snap.player_focus_max):
		if kind == KIND_WILDS or kind == KIND_INSTANCE:
			_try("focus_low", "prompt")
	# Beat 12 follows beat 11 once 11 is complete or skipped/dismissed.
	if _first_portal_finished():
		_first_portal_done = true
	if _first_portal_done:
		_try("portal_multiplier", "prompt")
	if kind == KIND_HEARTH:
		_portal_beats(snap, pos)


func _crossing_line_up() -> bool:
	return presenter.active_beat_id == HintPresenter.GATE_BEAT and presenter.active_line_id == "first_crossing"


func _hearth_beats(snap: WorldSnapshot, pos: Vector2) -> void:
	if _spawned:
		_try("hearth_spawn", "prompt")
		_satisfy("hearth_spawn", "prompt", _since_spawn >= SPAWN_COMPLETE_TICKS or _moved_since_spawn >= SPAWN_MOVE_TILES)
		if not _left_hearth:
			_try("movement", "prompt")
			_satisfy("movement", "prompt", _moved_since_spawn >= MOVE_TILES)
			_try("aim_fire", "prompt")
			_satisfy("aim_fire", "prompt", _volleys >= VOLLEYS_NEEDED)
			_try("ability", "prompt")
			_satisfy("ability", "prompt", _cast)
			_try("gate", "pre_cross")
	if layout != null:
		presenter.offer_gate_approach_near(pos, layout, _crossed)


## A touch on the Gate during its cooldown shows the refused line even when
## the approach hint was skipped or beats 3-5 are still open.
func _gate_touch(snap: WorldSnapshot, kind: String, pos: Vector2) -> void:
	var touching := snap.gate_ready_tick > snap.tick and _touching_gate(snap, kind, pos)
	if touching and not _was_touching_gate and not presenter.hide_hints:
		presenter.offer_gate_event("refused_touch")
	elif not touching and presenter.active_beat_id == HintPresenter.GATE_BEAT \
			and presenter.active_line_id == "refused_touch":
		presenter.dismiss()
	_was_touching_gate = touching


func _touching_gate(snap: WorldSnapshot, kind: String, pos: Vector2) -> bool:
	for portal in snap.portals:
		if portal != null and portal.is_zone_gate():
			return pos.distance_to(Vector2(portal.x, portal.y)) <= portal.radius + GATE_TOUCH_PAD
	if kind == KIND_HEARTH and layout != null and layout.is_valid():
		var gate: Dictionary = layout.landmark("gate")
		if not gate.is_empty():
			return pos.distance_to(gate["pos"]) <= float(gate["radius"]) + GATE_TOUCH_PAD
	return false


## Beat 11: only the Hearth shows the entrance lines (the practice door
## landmark, or an entrance portal within NEAR_TILES that the viewer can use).
func _portal_beats(snap: WorldSnapshot, pos: Vector2) -> void:
	if not _first_portal_done:
		_near_entrance(snap, pos)
	## Beat 12 follows beat 11 when both would fire together: do not offer 12
	## while a beat-11 line is the visible banner.
	if _near_board(pos) and presenter.active_beat_id != "first_portal":
		_try("portal_multiplier", "prompt")


func _near_entrance(snap: WorldSnapshot, pos: Vector2) -> void:
	for portal in snap.portals:
		if portal == null or portal.kind != PortalSnapshot.KIND_ENTER:
			continue
		if pos.distance_to(Vector2(portal.x, portal.y)) > NEAR_TILES:
			continue
		if not portal.appears_open():
			continue
		if portal.persistent:
			_try("first_portal", "practice_door")
		elif _below_floor(snap, portal):
			_try("first_portal", "join_floor")
		else:
			_try("first_portal", "official_portal")
	if layout != null and layout.is_valid():
		var door: Dictionary = layout.landmark("practice_door")
		if not door.is_empty() and pos.distance_to(door["pos"]) <= NEAR_TILES:
			_try("first_portal", "practice_door")


## Join floor (vision §6.1 rule 2), from the packed scaling rule.
func _below_floor(snap: WorldSnapshot, portal: PortalSnapshot) -> bool:
	if scaling == null or portal.content_level <= 0:
		return false
	return scaling.below_join_floor(snap.player_level, portal.content_level)


## True once any beat-11 line has been completed or dismissed. The beat is
## not always marked skipped itself (other unseen lines still hold it open).
func _first_portal_finished() -> bool:
	if presenter.is_terminal("first_portal"):
		return true
	for line_id in ["practice_door", "official_portal", "join_floor"]:
		var s := presenter.line_state("first_portal", line_id)
		if s == HintPresenter.STATE_COMPLETE or s == HintPresenter.STATE_SKIPPED:
			return true
	return false


func _near_board(pos: Vector2) -> bool:
	if layout == null or not layout.is_valid():
		return false
	var board: Dictionary = layout.landmark("portal_board")
	return not board.is_empty() and pos.distance_to(board["pos"]) <= _interact_range(board)


func _in_band(pos: Vector2) -> bool:
	if band_max_r <= 0.0:
		return false
	var r := pos.distance_to(wilds_center)
	return r >= band_min_r and r <= band_max_r


# --- helpers ----------------------------------------------------------------

func _interact_range(landmark: Dictionary) -> float:
	var base := prompt_range_tiles if prompt_range_tiles > 0.0 else DEFAULT_PROMPT_RANGE
	return float(landmark["radius"]) + base


func _zone_kind(snap: WorldSnapshot) -> String:
	if not snap.zone_known:
		return KIND_UNKNOWN
	if snap.is_town or snap.zone_id == LocalSim.ZONE_HEARTH:
		return KIND_HEARTH
	if snap.dungeon_id != "":
		return KIND_INSTANCE
	if snap.zone_id == "wilds":
		return KIND_WILDS
	if snap.zone_id == "":
		for portal in snap.portals:
			if portal != null and portal.is_zone_gate():
				return KIND_WILDS
	return KIND_INSTANCE


func _xp_key(snap: WorldSnapshot) -> int:
	## XP only rises with a credited kill; a level-up resets the in-level
	## counter, so compare the running total of level and in-level XP.
	return snap.player_level * 1000000 + snap.xp_tenths


func _bag_drop_ids(snap: WorldSnapshot) -> Dictionary:
	var out := {}
	for drop in snap.ground_drops:
		if drop == null or drop.item == null:
			continue
		var id := drop.item.drop_id
		if id != "":
			out[id] = true
	return out


func _carried_drop_ids(snap: WorldSnapshot) -> Dictionary:
	var out := {}
	for it in snap.inventory:
		if it != null and it.drop_id != "":
			out[it.drop_id] = true
	for it in [snap.equipped_weapon, snap.equipped_armor, snap.equipped_charm]:
		if it != null and it.drop_id != "":
			out[it.drop_id] = true
	return out


## True when an item left this character's personal loot bag (a world drop)
## and is now in inventory or equipped. An inventory gain from unequip, a
## vendor buy, a stash withdrawal or a trade does not count.
func _took_from_personal_bag(snap: WorldSnapshot) -> bool:
	var bags := _bag_drop_ids(snap)
	var carried := _carried_drop_ids(snap)
	for id in _bag_ids:
		if carried.has(id) and not bags.has(id):
			return true
	return false


func _equipped_ids_of(snap: WorldSnapshot) -> Dictionary:
	var out := {}
	for slot in [ItemState.SLOT_WEAPON, ItemState.SLOT_ARMOR, ItemState.SLOT_CHARM]:
		var it := _equipped_item(snap, slot)
		out[slot] = it.drop_id if it != null else ""
	return out


func _equipped_item(snap: WorldSnapshot, slot: String) -> ItemState:
	match slot:
		ItemState.SLOT_WEAPON:
			return snap.equipped_weapon
		ItemState.SLOT_ARMOR:
			return snap.equipped_armor
	return snap.equipped_charm


func _equipped_item_pending(snap: WorldSnapshot, slot: String) -> bool:
	var it := _equipped_item(snap, slot)
	return it != null and it.pending


func _has_pending(snap: WorldSnapshot) -> bool:
	if snap.pending_glint > 0 or snap.pending_riftstone > 0:
		return true
	for it in snap.inventory:
		if it != null and it.pending:
			return true
	for it in [snap.equipped_weapon, snap.equipped_armor, snap.equipped_charm]:
		if it != null and it.pending:
			return true
	return false


func _beat_started(beat_id: String) -> bool:
	return presenter.state_of(beat_id) != HintPresenter.STATE_UNSEEN


## Offer a line that is still unseen. Ordered beats stay unseen until the
## presenter's order rule allows them, so this is safe to call every tick.
func _try(beat_id: String, line_id: String) -> void:
	if presenter.line_state(beat_id, line_id) == HintPresenter.STATE_UNSEEN:
		presenter.offer(beat_id, line_id)


## The completion condition holds: finish a shown line, or mark an unseen one
## done with no prompt.
func _satisfy(beat_id: String, line_id: String, cond: bool) -> void:
	if not cond:
		return
	match presenter.line_state(beat_id, line_id):
		HintPresenter.STATE_UNSEEN:
			presenter.offer(beat_id, line_id, true)
		HintPresenter.STATE_SHOWN:
			presenter.complete(beat_id, line_id)


## Has this line's completion already happened? Used when a replaced line
## would come back.
func _completion_check(beat_id: String, line_id: String) -> bool:
	match "%s/%s" % [beat_id, line_id]:
		"hearth_spawn/prompt":
			return _left_hearth or _moved_since_spawn >= SPAWN_MOVE_TILES \
				or (_spawned and _since_spawn >= SPAWN_COMPLETE_TICKS)
		"movement/prompt":
			return _left_hearth or _moved_since_spawn >= MOVE_TILES
		"aim_fire/prompt":
			return _left_hearth or _volleys >= VOLLEYS_NEEDED
		"ability/prompt":
			return _left_hearth or _cast
		"gate/pre_cross":
			return _crossed
		"first_band/band":
			return _kills > 0
		"first_loot/drop":
			return _picked_up
		"first_portal/practice_door", "first_portal/official_portal", "first_portal/join_floor":
			return _first_portal_done
		_:
			return false
