extends GutTest
## Hearth landmarks from docs/design/onboarding.md GE-5: the practice-yard door
## and the Gate, vendor, stash and portal board are all in the Hearth and
## clearly visible from the spawn point. The flow beats (onboarding §3) read
## these positions, so the layout must not fire a proximity beat on spawn.


## The spawn view: the default camera shows at least 25 x 14 tiles around the
## player (1280x720 at zoom 1.6, 16 px tiles). A narrower window is covered by
## asking for far less than that.
const VISIBLE_RADIUS := 10.0
## onboarding §3 beat 11 triggers within 4 tiles of the practice-yard door.
const DOOR_BEAT_RANGE := 4.0
const MIN_SPACING := 3.0
const WALL_MARGIN := 1.0
const GATE_REACH := 1.0


func _layout() -> HearthLayout:
	var layout := HearthLayout.load_default()
	assert_true(layout.is_valid())
	return layout


func test_packed_copy_exists() -> void:
	assert_true(FileAccess.file_exists("res://data/hearth.json"))


func test_every_landmark_kind_appears_once() -> void:
	var layout := _layout()
	assert_eq(layout.landmarks.size(), HearthLayout.KINDS.size())
	for kind in HearthLayout.KINDS:
		assert_false(layout.landmark(kind).is_empty(), kind)


func test_layout_matches_the_hosted_hearth() -> void:
	# The host builds the Hearth room; the layout must describe that same room.
	var layout := _layout()
	assert_eq(layout.size, LobbyHost.HEARTH_SIZE)
	assert_eq(layout.arrival, LobbyHost.HEARTH_ARRIVAL)
	assert_eq(layout.position_of("gate"), LobbyHost.HEARTH_GATE)
	assert_eq(float(layout.landmark("gate")["radius"]), LobbyHost.GATE_RADIUS)


func test_all_landmarks_are_visible_from_the_spawn_point() -> void:
	var layout := _layout()
	for row in layout.landmarks:
		var d: float = layout.arrival.distance_to(row["pos"])
		assert_lte(d, VISIBLE_RADIUS, "%s is %.1f tiles from spawn" % [row["kind"], d])


func test_landmarks_sit_inside_the_room_clear_of_the_walls() -> void:
	var layout := _layout()
	assert_between(layout.arrival.x, WALL_MARGIN, layout.size - WALL_MARGIN)
	assert_between(layout.arrival.y, WALL_MARGIN, layout.size - WALL_MARGIN)
	for row in layout.landmarks:
		var pos: Vector2 = row["pos"]
		var r: float = row["radius"]
		assert_gte(pos.x - r, 0.0, "%s west edge" % row["kind"])
		assert_gte(pos.y - r, 0.0, "%s north edge" % row["kind"])
		assert_lte(pos.x + r, layout.size, "%s east edge" % row["kind"])
		assert_lte(pos.y + r, layout.size, "%s south edge" % row["kind"])


func test_landmarks_do_not_overlap_or_crowd_each_other() -> void:
	var layout := _layout()
	for i in layout.landmarks.size():
		for j in range(i + 1, layout.landmarks.size()):
			var a: Dictionary = layout.landmarks[i]
			var b: Dictionary = layout.landmarks[j]
			var d: float = (a["pos"] as Vector2).distance_to(b["pos"])
			assert_gte(d, MIN_SPACING, "%s and %s" % [a["kind"], b["kind"]])
			assert_gt(d, float(a["radius"]) + float(b["radius"]), "%s and %s overlap" % [a["kind"], b["kind"]])


func test_spawn_is_not_on_top_of_a_landmark_and_the_door_beat_waits() -> void:
	var layout := _layout()
	for row in layout.landmarks:
		var d: float = layout.arrival.distance_to(row["pos"])
		assert_gt(d, float(row["radius"]) + 0.5, "%s is not under the spawn" % row["kind"])
	# Beat 11 must not complete or fire on the first tick in the Hearth.
	var door_d: float = layout.arrival.distance_to(layout.position_of("practice_door"))
	assert_gt(door_d, DOOR_BEAT_RANGE, "the door is farther than the beat range from spawn")
	# The Gate is deliberately close: it is the first thing to walk to.
	assert_lte(layout.arrival.distance_to(layout.position_of("gate")), 3.0)


func test_a_fresh_hearth_arrival_does_not_touch_the_gate() -> void:
	var layout := _layout()
	assert_gt(layout.arrival.distance_to(layout.position_of("gate")), GATE_REACH + 0.3)


func test_missing_fields_are_rejected_without_defaults() -> void:
	var good := JSON.parse_string(FileAccess.get_file_as_string("res://data/hearth.json")) as Dictionary
	assert_true(HearthLayout.from_json(good).is_valid())
	for key in ["size", "arrival", "landmarks"]:
		var bad := good.duplicate(true)
		bad.erase(key)
		assert_false(HearthLayout.from_json(bad).is_valid(), "no %s" % key)
	var short := good.duplicate(true)
	(short["landmarks"] as Array).pop_back()
	assert_false(HearthLayout.from_json(short).is_valid(), "a missing landmark kind")
	var dup := good.duplicate(true)
	(dup["landmarks"] as Array)[4]["kind"] = "vendor"
	assert_false(HearthLayout.from_json(dup).is_valid(), "a repeated landmark kind")
	var nolabel := good.duplicate(true)
	(nolabel["landmarks"] as Array)[0].erase("label")
	assert_false(HearthLayout.from_json(nolabel).is_valid(), "a landmark with no label")
	assert_push_error_count(6)
