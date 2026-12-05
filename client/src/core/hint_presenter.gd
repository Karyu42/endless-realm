class_name HintPresenter
extends RefCounted
## Non-blocking onboarding hint presenter (onboarding.md GE-1).
## Copy comes from data/onboarding.json. Beat triggers themselves are GE-2;
## this object only accepts offers, completions, dismiss and "Hide hints".
## Persistence of the per-character record is SE-2; state here is in memory.

const STATE_UNSEEN := OnboardingDef.STATE_UNSEEN
const STATE_SHOWN := OnboardingDef.STATE_SHOWN
const STATE_COMPLETE := OnboardingDef.STATE_COMPLETE
const STATE_SKIPPED := OnboardingDef.STATE_SKIPPED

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
## Optional format values for lines that carry a placeholder ({fee}, {level}).
var active_vars: Dictionary = {}
## beat_id -> unseen|shown|complete|skipped. Line-level state is line_key.
var _state: Dictionary = {}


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
	return _apply_vars(raw, active_vars)


func active_line_unskippable() -> bool:
	if def == null or not has_visible_hint():
		return false
	return bool(def.line(active_beat_id, active_line_id).get("unskippable", false))


## Offer a line. Returns true if it is now visible. already_done marks the
## line (and the beat, when every line is terminal) complete with no prompt,
## per onboarding §2.
func offer(beat_id: String, line_id: String = "", already_done: bool = false, vars: Dictionary = {}) -> bool:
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
	var unskippable: bool = bool(line.get("unskippable", false))
	var after_skip: bool = bool(line.get("shows_after_skip", false))
	if _line_is_terminal(beat_id, line_id) and not after_skip:
		return false
	if _line_is_terminal(beat_id, line_id) and after_skip and line_state(beat_id, line_id) == STATE_COMPLETE:
		return false
	if already_done:
		_set_line(beat_id, line_id, STATE_COMPLETE)
		_refresh_beat(beat_id)
		if active_beat_id == beat_id and active_line_id == line_id:
			_clear_visible()
		hint_changed.emit()
		return false
	if hide_hints and not unskippable:
		_set_line(beat_id, line_id, STATE_SKIPPED)
		_refresh_beat(beat_id)
		hint_changed.emit()
		return false
	if String(beat["kind"]) == "ordered" and not _ordered_prereqs_met(beat):
		return false
	# One hint at a time: a later offer replaces the visible line. The
	# displaced line stays "shown" and is not auto-completed (GE-2 can re-offer
	# or complete it).
	active_beat_id = beat_id
	active_line_id = line_id
	active_vars = vars.duplicate()
	_set_line(beat_id, line_id, STATE_SHOWN)
	if state_of(beat_id) == STATE_UNSEEN or state_of(beat_id) == STATE_SKIPPED and after_skip:
		_state[beat_id] = STATE_SHOWN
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
	_set_line(beat_id, line_id, STATE_COMPLETE)
	_refresh_beat(beat_id)
	if active_beat_id == beat_id and active_line_id == line_id:
		_clear_visible()
	hint_changed.emit()


func dismiss() -> void:
	if not has_visible_hint():
		return
	if active_line_unskippable():
		return
	_set_line(active_beat_id, active_line_id, STATE_SKIPPED)
	_refresh_beat(active_beat_id)
	_clear_visible()
	hint_changed.emit()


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
		_clear_visible()
	hint_changed.emit()


## No hard gates: this presenter never refuses a Gate, door, vendor, stash or
## board action. Callers in GE-2 must not add one either.
func blocks_world() -> bool:
	return false


func _ordered_prereqs_met(beat: Dictionary) -> bool:
	var seq: int = int(beat["sequence"])
	for other in def.ordered_beats():
		if int(other["sequence"]) >= seq:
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
		var lid := String((item as Dictionary)["id"])
		# After-skip lines do not hold the beat open once the main lines are done.
		if bool((item as Dictionary).get("shows_after_skip", false)):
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


func _clear_visible() -> void:
	active_beat_id = ""
	active_line_id = ""
	active_vars = {}


func _line_key(beat_id: String, line_id: String) -> String:
	return "%s/%s" % [beat_id, line_id]


func _apply_vars(raw: String, vars: Dictionary) -> String:
	var out := raw
	if not vars.has("level"):
		vars = vars.duplicate()
		vars["level"] = 2
	for key in vars.keys():
		out = out.replace("{%s}" % String(key), str(vars[key]))
	return out
