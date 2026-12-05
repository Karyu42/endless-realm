class_name HearthLayout
extends RefCounted
## Client-owned Hearth layout from data/hearth.json: the spawn point and the
## landmarks the first-ten-minutes flow points at (onboarding.md GE-5).
## Missing fields are not replaced with code defaults.

const PACKED_PATH := "res://data/hearth.json"
const KINDS: PackedStringArray = ["gate", "vendor", "stash", "portal_board", "practice_door"]

var size: float = 0.0
var arrival: Vector2 = Vector2.ZERO
var landmarks: Array[Dictionary] = []
var _valid: bool = false


static func load_default() -> HearthLayout:
	var path := PACKED_PATH
	if not FileAccess.file_exists(path):
		path = DataCatalog.repo_root().path_join("data/hearth.json")
	return from_json(DataCatalog._read_json(path))


static func from_json(d: Dictionary) -> HearthLayout:
	var layout := HearthLayout.new()
	if d.is_empty():
		push_error("HearthLayout: missing or empty hearth pack")
		return layout
	if not d.has("size") or not (d["size"] is float or d["size"] is int) or float(d["size"]) <= 0.0:
		push_error("HearthLayout: missing or invalid size")
		return layout
	var arr: Variant = d.get("arrival", null)
	if not (arr is Dictionary) or not (arr as Dictionary).has("x") or not (arr as Dictionary).has("y"):
		push_error("HearthLayout: missing arrival")
		return layout
	var raw: Variant = d.get("landmarks", null)
	if not (raw is Array):
		push_error("HearthLayout: missing landmarks")
		return layout
	var seen: Dictionary = {}
	var rows: Array[Dictionary] = []
	for item in raw:
		if not (item is Dictionary):
			push_error("HearthLayout: landmark is not an object")
			return layout
		var row: Dictionary = item
		for field in ["id", "kind", "x", "y", "radius", "label"]:
			if not row.has(field):
				push_error("HearthLayout: landmark missing %s" % field)
				return layout
		var kind := String(row["kind"])
		if not KINDS.has(kind) or seen.has(kind):
			push_error("HearthLayout: unknown or repeated landmark kind %s" % kind)
			return layout
		if float(row["radius"]) <= 0.0 or String(row["label"]) == "":
			push_error("HearthLayout: invalid landmark %s" % kind)
			return layout
		seen[kind] = true
		rows.append({
			"id": String(row["id"]),
			"kind": kind,
			"pos": Vector2(float(row["x"]), float(row["y"])),
			"radius": float(row["radius"]),
			"label": String(row["label"]),
		})
	for kind in KINDS:
		if not seen.has(kind):
			push_error("HearthLayout: missing landmark kind %s" % kind)
			return layout
	layout.size = float(d["size"])
	layout.arrival = Vector2(float((arr as Dictionary)["x"]), float((arr as Dictionary)["y"]))
	layout.landmarks = rows
	layout._valid = true
	return layout


func is_valid() -> bool:
	return _valid


func landmark(kind: String) -> Dictionary:
	for row in landmarks:
		if row["kind"] == kind:
			return row
	return {}


func position_of(kind: String) -> Vector2:
	var row := landmark(kind)
	if row.is_empty():
		return Vector2.ZERO
	return row["pos"]
