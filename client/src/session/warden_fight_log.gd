class_name WardenFightLog
extends RefCounted
## Off-by-default Tallow Warden fight log (playtest-warden.md §2).
## Lines are deterministic `WARDEN_* key=value` records. Players are
## identified only as s0, s1, … plus class; no character, account, or
## entity ids are written.

const BOSS_DMG_WINDOW_TICKS := 20
const AIMED_PATTERNS := ["warden_drip", "warden_spiral", "warden_lunge_fan", "warden_pools"]

var _enabled: bool = false
var _sink: Callable = Callable()
var _fight_open: bool = false
var _seal_tick: int = -1
var _enrage_after: int = 0
var _enrage_after_override: int = -1
var _enrage_emitted: bool = false
var _ring_serial: int = 0
var _slot_of: Dictionary = {}
var _class_of: Dictionary = {}
var _next_slot: int = 0
var _window_dealt: Dictionary = {}
var _window_flushed_tick: int = -1
var _hit_pattern: String = ""
var _hit_damage_key: String = ""
var _hit_ring_serial: int = -1


func set_enabled(enabled: bool, sink: Callable = Callable()) -> void:
	_enabled = enabled and sink.is_valid()
	_sink = sink if _enabled else Callable()
	if not _enabled:
		reset_fight()


func enabled() -> bool:
	return _enabled


func bookkeeping_snapshot() -> Dictionary:
	return {
		"fight_open": _fight_open,
		"seal_tick": _seal_tick,
		"enrage_after": _enrage_after,
		"enrage_emitted": _enrage_emitted,
		"ring_serial": _ring_serial,
		"slot_of": _slot_of.duplicate(),
		"class_of": _class_of.duplicate(),
		"next_slot": _next_slot,
		"window_dealt": _window_dealt.duplicate(),
		"window_flushed_tick": _window_flushed_tick,
		"hit_pattern": _hit_pattern,
		"hit_damage_key": _hit_damage_key,
		"hit_ring_serial": _hit_ring_serial,
	}


func fight_open() -> bool:
	return _fight_open


func set_enrage_after_override(ticks: int) -> void:
	_enrage_after_override = ticks
	if ticks >= 0:
		_enrage_after = ticks


func reset_fight() -> void:
	_fight_open = false
	_seal_tick = -1
	_enrage_after = 0
	_enrage_emitted = false
	_ring_serial = 0
	_slot_of.clear()
	_class_of.clear()
	_next_slot = 0
	_window_dealt.clear()
	_window_flushed_tick = -1
	clear_hit()


func assign_slots(player_ids: Array[int], class_ids: PackedStringArray) -> void:
	_slot_of.clear()
	_class_of.clear()
	_next_slot = 0
	var n: int = mini(player_ids.size(), class_ids.size())
	for i in range(n):
		_slot_of[player_ids[i]] = _next_slot
		_class_of[player_ids[i]] = class_ids[i]
		_next_slot += 1


func ensure_slot(player_id: int, class_id: String) -> String:
	if not _slot_of.has(player_id):
		_slot_of[player_id] = _next_slot
		_class_of[player_id] = class_id
		_next_slot += 1
	return slot_of(player_id)


func slot_of(player_id: int) -> String:
	if not _slot_of.has(player_id):
		return ""
	return "s%d" % int(_slot_of[player_id])


func class_of(player_id: int) -> String:
	return String(_class_of.get(player_id, ""))


func slots_field() -> String:
	var parts: PackedStringArray = PackedStringArray()
	var n: int = _next_slot
	var by_slot: Dictionary = {}
	for pid in _slot_of:
		by_slot[int(_slot_of[pid])] = pid
	for i in range(n):
		if not by_slot.has(i):
			continue
		var pid: int = int(by_slot[i])
		parts.append("s%d:%s" % [i, String(_class_of.get(pid, ""))])
	return ",".join(parts)


func is_aimed_pattern(pattern_id: String) -> bool:
	return pattern_id in AIMED_PATTERNS


func begin_hit(pattern: String, damage_key: String, ring_serial: int = -1) -> void:
	if not _enabled or not _fight_open:
		return
	_hit_pattern = pattern
	_hit_damage_key = damage_key
	_hit_ring_serial = ring_serial


func clear_hit() -> void:
	_hit_pattern = ""
	_hit_damage_key = ""
	_hit_ring_serial = -1


func has_hit_context() -> bool:
	return _hit_pattern != ""


func start_fight(tick: int, content_level: int, m100: int, n_peak: int, max_hp: int, enrage_after: int) -> void:
	if not _enabled:
		return
	_fight_open = true
	_seal_tick = tick
	_enrage_emitted = false
	_ring_serial = 0
	_window_dealt.clear()
	_window_flushed_tick = -1
	_enrage_after = _enrage_after_override if _enrage_after_override >= 0 else enrage_after
	_emit("WARDEN_FIGHT_START", [
		"tick", str(tick),
		"E", str(content_level),
		"M100", str(m100),
		"n_peak", str(n_peak),
		"max_hp", str(max_hp),
		"slots", slots_field(),
	])


func emit_phase(tick: int, phase: String, boss_hp: int, max_hp: int, living: int) -> void:
	if not _enabled or not _fight_open:
		return
	_emit("WARDEN_PHASE", [
		"tick", str(tick),
		"phase", phase,
		"boss_hp", str(boss_hp),
		"max_hp", str(max_hp),
		"living", str(living),
	])


func add_boss_dmg(player_id: int, dealt: int) -> void:
	if not _enabled or not _fight_open or dealt <= 0 or not _slot_of.has(player_id):
		return
	_window_dealt[player_id] = int(_window_dealt.get(player_id, 0)) + dealt


func maybe_flush_boss_dmg(tick: int, phase: String) -> void:
	if not _enabled or not _fight_open or _seal_tick < 0:
		return
	if (tick - _seal_tick) % BOSS_DMG_WINDOW_TICKS != BOSS_DMG_WINDOW_TICKS - 1:
		return
	_flush_boss_dmg(tick, phase)


func flush_boss_dmg(tick: int, phase: String) -> void:
	_flush_boss_dmg(tick, phase)


func emit_hit(tick: int, phase: String, player_id: int, class_id: String, dmg: int, hp_after: int, dist_boss: float) -> void:
	if not _enabled or not _fight_open or _hit_pattern == "":
		return
	var slot: String = ensure_slot(player_id, class_id)
	var fields: Array = [
		"tick", str(tick),
		"phase", phase,
		"slot", slot,
		"pattern", _hit_pattern,
		"damage_key", _hit_damage_key,
		"dmg", str(dmg),
		"hp_after", str(hp_after),
		"dist_boss", _fmt_dist(dist_boss),
	]
	if _hit_pattern == "warden_gapring" and _hit_ring_serial >= 0:
		fields.append("ring_serial")
		fields.append(str(_hit_ring_serial))
	_emit("WARDEN_HIT", fields)
	if hp_after <= 0:
		_emit("WARDEN_DEATH", [
			"tick", str(tick),
			"phase", phase,
			"slot", slot,
			"class", class_of(player_id) if class_of(player_id) != "" else class_id,
			"pattern", _hit_pattern,
			"damage_key", _hit_damage_key,
			"dist_boss", _fmt_dist(dist_boss),
		])


func emit_pool(tick: int, player_id: int, class_id: String, event: String, first_hit_tick: int = -1) -> void:
	if not _enabled or not _fight_open:
		return
	var fields: Array = [
		"tick", str(tick),
		"slot", ensure_slot(player_id, class_id),
		"event", event,
	]
	if event == "expired":
		fields.append("first_hit_tick")
		fields.append(str(first_hit_tick) if first_hit_tick >= 0 else "none")
	_emit("WARDEN_POOL", fields)


func next_gap_ring(tick: int, gap_start: int) -> int:
	if not _enabled or not _fight_open:
		return -1
	_ring_serial += 1
	_emit("WARDEN_GAPRING", [
		"tick", str(tick),
		"ring_serial", str(_ring_serial),
		"gap_start", str(gap_start),
	])
	return _ring_serial


func current_ring_serial() -> int:
	return _ring_serial


func emit_target(tick: int, pattern: String, player_id: int, class_id: String, living: int) -> void:
	if not _enabled or not _fight_open or not is_aimed_pattern(pattern):
		return
	if player_id == 0:
		return
	_emit("WARDEN_TARGET", [
		"tick", str(tick),
		"pattern", pattern,
		"slot", ensure_slot(player_id, class_id),
		"living", str(living),
	])


func emit_add(tick: int, event: String, add_index: int, max_hp: int) -> void:
	if not _enabled or not _fight_open:
		return
	_emit("WARDEN_ADD", [
		"tick", str(tick),
		"event", event,
		"add_index", str(add_index),
		"max_hp", str(max_hp),
	])


func maybe_enrage(tick: int) -> void:
	if not _enabled or not _fight_open or _enrage_emitted:
		return
	if _enrage_after <= 0 or _seal_tick < 0:
		return
	if tick - _seal_tick < _enrage_after:
		return
	_enrage_emitted = true
	_emit("WARDEN_ENRAGE", ["tick", str(tick)])


func end_fight(tick: int, outcome: String, phase: String) -> void:
	if not _enabled or not _fight_open:
		return
	_flush_boss_dmg(tick, phase)
	_emit("WARDEN_FIGHT_END", [
		"tick", str(tick),
		"outcome", outcome,
		"seal_tick", str(_seal_tick),
	])
	_fight_open = false
	_window_dealt.clear()


func _flush_boss_dmg(tick: int, phase: String) -> void:
	if not _enabled or _window_flushed_tick == tick:
		return
	if _window_dealt.is_empty():
		_window_flushed_tick = tick
		return
	var order: Array[int] = []
	for pid in _window_dealt:
		order.append(int(pid))
	order.sort_custom(func(a: int, b: int) -> bool:
		return int(_slot_of.get(a, 9999)) < int(_slot_of.get(b, 9999))
	)
	for pid in order:
		var dealt: int = int(_window_dealt[pid])
		if dealt <= 0:
			continue
		_emit("WARDEN_BOSS_DMG", [
			"tick", str(tick),
			"phase", phase,
			"slot", slot_of(pid),
			"dealt", str(dealt),
		])
	_window_dealt.clear()
	_window_flushed_tick = tick


func _fmt_dist(dist: float) -> String:
	return String.num(dist, 3)


func _emit(event: String, fields: Array) -> void:
	if not _enabled or not _sink.is_valid():
		return
	var parts: PackedStringArray = PackedStringArray()
	parts.append(event)
	var i: int = 0
	while i + 1 < fields.size():
		parts.append("%s=%s" % [str(fields[i]), str(fields[i + 1])])
		i += 2
	_sink.call(" ".join(parts))
