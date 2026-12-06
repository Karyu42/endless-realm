class_name OnboardLog
extends RefCounted
## Off-by-default onboarding log (onboarding.md §4, claim SE-3). Lines are
## deterministic `ONBOARD_* key=value` records for the host's stdout only:
## they are never put on the wire, and no client message can turn them on.
## A player appears only as `slot=s<N>` (a per-session counter, in order of
## first appearance) plus the class id. No player id, name, token, lobby id
## or address is ever written, and every free-form field is whitelisted.

const BEAT_EVENTS: PackedStringArray = ["shown", "complete", "skip", "already_done"]
const MILESTONE_KINDS: PackedStringArray = [
	"kill", "level", "loot_pickup", "equip", "gate_cross", "bank", "death", "dungeon_enter"]
const END_REASONS: PackedStringArray = ["quit", "still_in", "session_cap"]
const MODES: PackedStringArray = ["standard", "hardcore"]
const MAX_TOKEN_LEN: int = 32

var _enabled: bool = false
var _sink: Callable = Callable()
var _slot_of: Dictionary = {}  # internal player key -> slot number
var _next_slot: int = 0
var _token_re: RegEx = RegEx.new()


func _init() -> void:
	_token_re.compile("^[a-z0-9_]+$")


func set_enabled(enabled: bool, sink: Callable = Callable()) -> void:
	_enabled = enabled and sink.is_valid()
	_sink = sink if _enabled else Callable()
	if not _enabled:
		reset()


func enabled() -> bool:
	return _enabled


## Forget every slot (a host stop).
func reset() -> void:
	_slot_of.clear()
	_next_slot = 0


## `s<N>` for this player, assigned on first use. The key is internal only and
## is never written.
func slot_of(player_key: int) -> String:
	if not _slot_of.has(player_key):
		_slot_of[player_key] = _next_slot
		_next_slot += 1
	return "s%d" % int(_slot_of[player_key])


func start(tick: int, player_key: int, class_id: String, mode: String, character_is_new: bool) -> void:
	if not _enabled:
		return
	var m: String = mode.to_lower()
	if not MODES.has(m):
		return
	_emit("ONBOARD_START tick=%d slot=%s character_is_new=%d class=%s mode=%s" % [
		tick, slot_of(player_key), 1 if character_is_new else 0, _token(class_id), m])


func beat(tick: int, player_key: int, beat_id: String, event: String) -> void:
	if not _enabled or not BEAT_EVENTS.has(event):
		return
	_emit("ONBOARD_BEAT tick=%d slot=%s beat=%s event=%s" % [
		tick, slot_of(player_key), _token(beat_id), event])


func milestone(tick: int, player_key: int, kind: String, detail: String = "") -> void:
	if not _enabled or not MILESTONE_KINDS.has(kind):
		return
	_emit("ONBOARD_MILESTONE tick=%d slot=%s kind=%s detail=%s" % [
		tick, slot_of(player_key), kind, _token(detail, "none")])


## `fee` is the amount the host actually took from the banked wallet.
func death(tick: int, player_key: int, fee: int, banked_before: int, lp: int) -> void:
	if not _enabled:
		return
	_emit("ONBOARD_DEATH tick=%d slot=%s fee=%d banked_before=%d lp=%d" % [
		tick, slot_of(player_key), fee, banked_before, lp])


func end(tick: int, player_key: int, reason: String) -> void:
	if not _enabled or not END_REASONS.has(reason):
		return
	_emit("ONBOARD_END tick=%d slot=%s reason=%s" % [tick, slot_of(player_key), reason])


## A lowercase identifier made of [a-z0-9_] up to MAX_TOKEN_LEN, else `fallback`.
## Keeps free text (a name, an address, a token) out of a line.
func _token(value: String, fallback: String = "unknown") -> String:
	if value == "" or value.length() > MAX_TOKEN_LEN or _token_re.search(value) == null:
		return fallback
	return value


func _emit(line: String) -> void:
	if _sink.is_valid():
		_sink.call(line)
