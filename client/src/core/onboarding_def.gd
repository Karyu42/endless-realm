class_name OnboardingDef
extends RefCounted
## Packed onboarding hint copy from data/onboarding.json (onboarding.md GE-1).
## Missing fields are not replaced with code defaults.

const PACKED_PATH := "res://data/onboarding.json"
const KINDS: PackedStringArray = ["ordered", "event", "optional"]
const STATE_UNSEEN := "unseen"
const STATE_SHOWN := "shown"
const STATE_COMPLETE := "complete"
const STATE_SKIPPED := "skipped"


var beats: Array[Dictionary] = []
var _by_id: Dictionary = {}
var _valid: bool = false


static func load_default() -> OnboardingDef:
	var path := PACKED_PATH
	if not FileAccess.file_exists(path):
		path = DataCatalog.repo_root().path_join("data/onboarding.json")
	return from_json(DataCatalog._read_json(path))


static func from_json(d: Dictionary) -> OnboardingDef:
	var def := OnboardingDef.new()
	if d.is_empty():
		push_error("OnboardingDef: missing or empty onboarding pack")
		return def
	var raw: Variant = d.get("beats", null)
	if not (raw is Array) or (raw as Array).is_empty():
		push_error("OnboardingDef: missing beats")
		return def
	var seen: Dictionary = {}
	var rows: Array[Dictionary] = []
	for item in raw:
		if not (item is Dictionary):
			push_error("OnboardingDef: beat is not an object")
			return def
		var row: Dictionary = item
		for field in ["id", "sequence", "kind", "lines"]:
			if not row.has(field):
				push_error("OnboardingDef: beat missing %s" % field)
				return def
		var bid := String(row["id"])
		var kind := String(row["kind"])
		if bid == "" or seen.has(bid) or not KINDS.has(kind):
			push_error("OnboardingDef: invalid or repeated beat %s" % bid)
			return def
		var lines_raw: Variant = row["lines"]
		if not (lines_raw is Array) or (lines_raw as Array).is_empty():
			push_error("OnboardingDef: beat %s has no lines" % bid)
			return def
		var lines: Array[Dictionary] = []
		var line_seen: Dictionary = {}
		for line_item in lines_raw:
			if not (line_item is Dictionary):
				push_error("OnboardingDef: line is not an object")
				return def
			var line: Dictionary = line_item
			if not line.has("id") or not line.has("desktop"):
				push_error("OnboardingDef: line missing id or desktop in %s" % bid)
				return def
			var lid := String(line["id"])
			var desktop := String(line["desktop"])
			if lid == "" or desktop == "" or line_seen.has(lid):
				push_error("OnboardingDef: invalid or repeated line %s in %s" % [lid, bid])
				return def
			line_seen[lid] = true
			var android := desktop
			if line.has("android"):
				android = String(line["android"])
				if android == "":
					push_error("OnboardingDef: empty android string for %s.%s" % [bid, lid])
					return def
			lines.append({
				"id": lid,
				"desktop": desktop,
				"android": android,
				"unskippable": bool(line.get("unskippable", false)),
				"shows_after_skip": bool(line.get("shows_after_skip", false)),
				"holds_beat": bool(line.get("holds_beat", true)),
				"complete_after_ticks": int(line.get("complete_after_ticks", 0)),
			})
		var beat := {
			"id": bid,
			"sequence": int(row["sequence"]),
			"kind": kind,
			"lines": lines,
		}
		seen[bid] = true
		rows.append(beat)
	def.beats = rows
	for beat in rows:
		def._by_id[String(beat["id"])] = beat
	def._valid = true
	return def


func is_valid() -> bool:
	return _valid


func beat(id: String) -> Dictionary:
	return _by_id.get(id, {}) as Dictionary


func line(beat_id: String, line_id: String) -> Dictionary:
	var b: Dictionary = beat(beat_id)
	if b.is_empty():
		return {}
	for item in b["lines"]:
		var row: Dictionary = item
		if String(row["id"]) == line_id:
			return row
	return {}


func text(beat_id: String, line_id: String, android: bool) -> String:
	var row: Dictionary = line(beat_id, line_id)
	if row.is_empty():
		return ""
	return String(row["android"] if android else row["desktop"])


func ordered_beats() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for beat in beats:
		if String(beat["kind"]) == "ordered":
			out.append(beat)
	out.sort_custom(func(a, b): return int(a["sequence"]) < int(b["sequence"]))
	return out
