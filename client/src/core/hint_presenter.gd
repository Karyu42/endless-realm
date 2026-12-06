class_name HintPresenter
extends RefCounted
## Non-blocking onboarding hint presenter (onboarding.md GE-1).
## Copy comes from data/onboarding.json. Beat triggers themselves are GE-2;
## this object only accepts offers, completions, dismiss, "Hide hints" and a
## clock tick. Persistence of the per-character record is SE-2; state here is
## in memory.

const STATE_UNSEEN := OnboardingDef.STATE_UNSEEN
const STATE_SHOWN := OnboardingDef.STATE_SHOWN
const STATE_COMPLETE := OnboardingDef.STATE_COMPLETE
const STATE_SKIPPED := OnboardingDef.STATE_SKIPPED

## Beat 6's armed approach trigger (onboarding §3, GD ruling):
## the character must first be more than this many tiles from the Gate
## center; coming back within this range (inclusive) then offers the
## approach line, even if beats 1-5 are still open. Arrival is already
## inside the range and must not arm or fire.
const GATE_APPROACH_RANGE := 4.0
const GATE_APPROACH_RANGE_SQ := GATE_APPROACH_RANGE * GATE_APPROACH_RANGE
const GATE_BEAT := "gate"
const GATE_APPROACH_LINE := "pre_cross"

signal hint_changed

var def: OnboardingDef = null
## When true, the Android string is used wherever a line has one.
var android: bool = false
## "Hide hints": every remaining skippable beat is skipped and no new
## skippable offer is shown. The class-creation line still appears.
var hide_hints: bool = false
## The visible beat and line, or empty when nothing is up.
var active_beat_id: String = ""
var active_line_id: String = ""
## Set by the caller (OB-GE-2). Called as (beat_id: String, line_id: String)
## and returns true if that line's completion condition has already happened.
## Used when a replaced hint comes back: if it is already done it is marked
## complete with no prompt (onboarding §2, "Already done").
var completion_check: Callable = Callable()
## line_key -> state (unseen|shown|complete|skipped), and beat_id -> state.
var _state: Dictionary = {}
## line_key -> format values ({fee}, {level}); updated in place by later offers.
var _line_vars: Dictionary = {}
## line_key -> ticks the line has been visible (for complete_after_ticks).
var _line_age: Dictionary = {}
## Line keys in the order each line first became `shown`; the oldest line that
## is still `shown` comes back first when the replacing hint ends.
var _shown_order: Array[String] = []
## Armed once this character has been more than GATE_APPROACH_RANGE from the
## Gate. Resets with the presenter (per character / session), like other beat state.
var _gate_approach_armed: bool = false


func _init(pack: OnboardingDef = null) -> void:
	def = pack if pack != null else OnboardingDef.load_default()
	if def != null and def.is_valid():
		for beat in def.beats:
			_state[String(beat["id"])] = STATE_UNSEEN


func is_ready() -> bool:
	return def != null and def.is_valid()


func state_of(beat_id: String) -> String:
	return String(_state.get(beat_id, STATE_UNSEEN))


func line_state(beat_id: String, line_id: String) -> String:
	return String(_state.get(_line_key(beat_id, line_id), STATE_UNSEEN))


func is_terminal(beat_id: String) -> bool:
	var s := state_of(beat_id)
	return s == STATE_COMPLETE or s == STATE_SKIPPED


func has_visible_hint() -> bool:
	return active_beat_id != "" and active_line_id != ""


func visible_text() -> String:
	if not has_visible_hint() or def == null:
		return ""
	var raw := def.text(active_beat_id, active_line_id, android)
	return _apply_vars(raw, _line_vars.get(_line_key(active_beat_id, active_line_id), {}))


func active_line_unskippable() -> bool:
	if def == null or not has_visible_hint():
		return false
	return bool(def.line(active_beat_id, active_line_id).get("unskippable", false))


## Offer a line. Returns true if it is now visible. already_done marks the
## line (and the beat, when every line is terminal) complete with no prompt,
## per onboarding §2. Offering a line that is already `shown` (visible or
## replaced and waiting) does not show it again: it only updates the format
## values in place, so a second level-up changes {level} on the same line.
func offer(beat_id: String, line_id: String = "", already_done: bool = false, vars: Dictionary = {}) -> bool:
	return _offer(beat_id, line_id, already_done, vars, false)


## Beat 6's armed approach trigger: once the character has been more than
## 4 tiles from the Gate, a later position within 4 tiles (inclusive) offers
## the Gate hint even when beats 1-5 are still open. Returns true if the hint
## is now visible. Later calls do nothing once the line has been shown,
## completed or skipped. already_crossed marks it complete with no prompt.
## The in-order trigger (beat 5 complete or skipped, still in the Hearth)
## stays on offer("gate", "pre_cross") and does not use this path. OB-GE-2
## calls this.
func offer_gate_approach(already_crossed: bool = false) -> bool:
	if line_state(GATE_BEAT, GATE_APPROACH_LINE) != STATE_UNSEEN:
		return false
	return _offer(GATE_BEAT, GATE_APPROACH_LINE, already_crossed, {}, true)


func gate_approach_armed() -> bool:
	return _gate_approach_armed


## Position form of offer_gate_approach. Distance is measured to the Gate
## landmark with a squared compare: d*d > 16.0 (d > 4.0) arms and does not
## fire; once armed, d*d <= 16.0 (d <= 4.0, exactly 4.0 included) fires.
## Arrival starts inside the range and neither arms nor fires. A walk that
## never leaves the circle never arms, so a straight arrival-to-Gate path
## does not show the approach line.
func offer_gate_approach_near(player_pos: Vector2, layout: HearthLayout, already_crossed: bool = false) -> bool:
	if layout == null or not layout.is_valid():
		return false
	var gate: Dictionary = layout.landmark("gate")
	if gate.is_empty():
		return false
	var gate_pos: Vector2 = gate["pos"]
	var dist_sq := player_pos.distance_squared_to(gate_pos)
	if dist_sq > GATE_APPROACH_RANGE_SQ:
		_gate_approach_armed = true
		return false
	if not _gate_approach_armed:
		return false
	return offer_gate_approach(already_crossed)


## Gate lines tied to what the character does at the Gate, not to beat order:
## "refused_touch" (a touch during the cooldown) and "first_crossing". Neither
## waits for beats 1-5, and neither is a gate on the Gate itself. OB-GE-2 calls
## this.
func offer_gate_event(line_id: String) -> bool:
	if line_id != "refused_touch" and line_id != "first_crossing":
		return false
	return _offer(GATE_BEAT, line_id, false, {}, true)


func _offer(beat_id: String, line_id: String, already_done: bool, vars: Dictionary, ignore_order: bool) -> bool:
	if not is_ready():
		return false
	var beat: Dictionary = def.beat(beat_id)
	if beat.is_empty():
		return false
	if line_id == "":
		line_id = String((beat["lines"][0] as Dictionary)["id"])
	var line: Dictionary = def.line(beat_id, line_id)
	if line.is_empty():
		return false
	var key := _line_key(beat_id, line_id)
	var unskippable: bool = bool(line.get("unskippable", false))
	var after_skip: bool = bool(line.get("shows_after_skip", false))
	if _line_is_terminal(beat_id, line_id) and not after_skip:
		return false
	if _line_is_terminal(beat_id, line_id) and after_skip and line_state(beat_id, line_id) == STATE_COMPLETE:
		return false
	if line_state(beat_id, line_id) == STATE_SHOWN:
		# Already up, or replaced and waiting to come back: update in place.
		if not vars.is_empty():
			_line_vars[key] = vars.duplicate()
			if beat_id == active_beat_id and line_id == active_line_id:
				hint_changed.emit()
		if already_done:
			_complete_line(beat_id, line_id)
		return beat_id == active_beat_id and line_id == active_line_id
	if already_done:
		_set_line(beat_id, line_id, STATE_COMPLETE)
		_refresh_beat(beat_id)
		hint_changed.emit()
		return false
	if hide_hints and not unskippable:
		_set_line(beat_id, line_id, STATE_SKIPPED)
		_refresh_beat(beat_id)
		hint_changed.emit()
		return false
	if not ignore_order and String(beat["kind"]) == "ordered" and not _ordered_prereqs_met(beat):
		return false
	# One hint at a time: a later offer replaces the visible line. The
	# displaced line stays `shown`; it comes back when this one ends.
	_present(beat_id, line_id, vars)
	hint_changed.emit()
	return true


func complete(beat_id: String = "", line_id: String = "") -> void:
	if beat_id == "":
		beat_id = active_beat_id
		line_id = active_line_id
	if beat_id == "" or not is_ready():
		return
	if line_id == "":
		var beat: Dictionary = def.beat(beat_id)
		if beat.is_empty():
			return
		line_id = String((beat["lines"][0] as Dictionary)["id"])
	_complete_line(beat_id, line_id)


func dismiss() -> void:
	if not has_visible_hint():
		return
	if active_line_unskippable():
		return
	var bid := active_beat_id
	var lid := active_line_id
	_set_line(bid, lid, STATE_SKIPPED)
	_refresh_beat(bid)
	_end_visible()
	hint_changed.emit()


## Advance the hint clock by sim ticks. A visible line with
## `complete_after_ticks` completes once it has been visible that long.
func advance(ticks: int) -> void:
	if ticks <= 0 or not has_visible_hint() or not is_ready():
		return
	var line: Dictionary = def.line(active_beat_id, active_line_id)
	var limit: int = int(line.get("complete_after_ticks", 0))
	if limit <= 0:
		return
	var key := _line_key(active_beat_id, active_line_id)
	var age: int = int(_line_age.get(key, 0)) + ticks
	_line_age[key] = age
	if age >= limit:
		_complete_line(active_beat_id, active_line_id)


## Persistent "Hide hints": skip every remaining skippable line and beat.
func hide_all_hints() -> void:
	hide_hints = true
	if not is_ready():
		return
	for beat in def.beats:
		var bid := String(beat["id"])
		for item in beat["lines"]:
			var line: Dictionary = item
			var lid := String(line["id"])
			if bool(line.get("unskippable", false)):
				continue
			if _line_is_terminal(bid, lid):
				continue
			_set_line(bid, lid, STATE_SKIPPED)
		_refresh_beat(bid)
	if has_visible_hint() and not active_line_unskippable():
		_end_visible()
	hint_changed.emit()


## No hard gates: this presenter never refuses a Gate, door, vendor, stash or
## board action. Callers in GE-2 must not add one either.
func blocks_world() -> bool:
	return false


func _complete_line(beat_id: String, line_id: String) -> void:
	_set_line(beat_id, line_id, STATE_COMPLETE)
	_refresh_beat(beat_id)
	if active_beat_id == beat_id and active_line_id == line_id:
		_end_visible()
	hint_changed.emit()


func _present(beat_id: String, line_id: String, vars: Dictionary) -> void:
	var key := _line_key(beat_id, line_id)
	active_beat_id = beat_id
	active_line_id = line_id
	if not vars.is_empty() or not _line_vars.has(key):
		_line_vars[key] = vars.duplicate()
	var was_shown: bool = line_state(beat_id, line_id) == STATE_SHOWN
	_set_line(beat_id, line_id, STATE_SHOWN)
	if not was_shown and not _shown_order.has(key):
		_shown_order.append(key)
	var bs := state_of(beat_id)
	if bs == STATE_UNSEEN or bs == STATE_SKIPPED:
		_state[beat_id] = STATE_SHOWN


## The visible hint ended (completed or dismissed): bring back the oldest line
## that is still `shown`. If its completion has already happened it is marked
## complete with no prompt and the next one is tried.
func _end_visible() -> void:
	active_beat_id = ""
	active_line_id = ""
	_reoffer_oldest_shown()


func _reoffer_oldest_shown() -> void:
	var guard: int = _shown_order.size() + 1
	while guard > 0:
		guard -= 1
		var pick := ""
		for key in _shown_order:
			if String(_state.get(key, STATE_UNSEEN)) == STATE_SHOWN:
				pick = key
				break
		if pick == "":
			return
		var parts := pick.split("/")
		var bid := String(parts[0])
		var lid := String(parts[1])
		if completion_check.is_valid() and bool(completion_check.call(bid, lid)):
			_set_line(bid, lid, STATE_COMPLETE)
			_refresh_beat(bid)
			continue
		active_beat_id = bid
		active_line_id = lid
		return


## Ordered prereqs follow onboarding §3, not raw sequence numbers. class_pick
## (beat 2) is creation, before the first spawn: it may be offered with no
## prior beat, and it does not gate beat 1 or beats 3-6. Movement opens once
## beat 1 is terminal. Beats 4-6 wait on the previous clock beat (3, 4, 5).
func _ordered_prereqs_met(beat: Dictionary) -> bool:
	if String(beat["id"]) == "class_pick":
		return true
	var seq: int = int(beat["sequence"])
	for other in def.ordered_beats():
		if int(other["sequence"]) >= seq:
			continue
		if String(other["id"]) == "class_pick":
			continue
		if not is_terminal(String(other["id"])):
			return false
	return true


func _line_is_terminal(beat_id: String, line_id: String) -> bool:
	var s := line_state(beat_id, line_id)
	return s == STATE_COMPLETE or s == STATE_SKIPPED


func _set_line(beat_id: String, line_id: String, state: String) -> void:
	_state[_line_key(beat_id, line_id)] = state


func _refresh_beat(beat_id: String) -> void:
	var beat: Dictionary = def.beat(beat_id)
	if beat.is_empty():
		return
	var any_shown := false
	var all_terminal := true
	var all_skipped := true
	var any_complete := false
	for item in beat["lines"]:
		var row: Dictionary = item
		var lid := String(row["id"])
		# After-skip lines, and lines packed with holds_beat=false (Hardcore
		# copy and the Hearth class-change reminder), do not hold the beat open.
		# A normal new character never needs those class_pick lines to be terminal.
		if bool(row.get("shows_after_skip", false)):
			continue
		if not bool(row.get("holds_beat", true)):
			continue
		var s := line_state(beat_id, lid)
		if s == STATE_UNSEEN:
			all_terminal = false
			all_skipped = false
		elif s == STATE_SHOWN:
			all_terminal = false
			all_skipped = false
			any_shown = true
		elif s == STATE_COMPLETE:
			all_skipped = false
			any_complete = true
		elif s == STATE_SKIPPED:
			pass
		else:
			all_terminal = false
	if all_terminal and all_skipped:
		_state[beat_id] = STATE_SKIPPED
	elif all_terminal and any_complete:
		_state[beat_id] = STATE_COMPLETE
	elif any_shown:
		_state[beat_id] = STATE_SHOWN


func _line_key(beat_id: String, line_id: String) -> String:
	return "%s/%s" % [beat_id, line_id]


## Fill packed placeholders from the offer's vars. {fee} and {level} take
## host-provided integers only (GE-4); the presenter does not compute the
## fee or the new Lp. Non-integer values are ignored so untrusted strings
## cannot enter the banner.
func _apply_vars(raw: String, vars: Dictionary) -> String:
	var out := raw
	var use: Dictionary = vars.duplicate()
	# {level} is the new Lp passed by the offer; 2 is only a fallback.
	if not use.has("level"):
		use["level"] = 2
	for key in use.keys():
		var k := String(key)
		var v: Variant = use[key]
		if k == "fee" or k == "level":
			if typeof(v) != TYPE_INT:
				continue
		out = out.replace("{%s}" % k, str(v))
	return out
