class_name PendingEcho
extends RefCounted
## A delayed mirrored or point-copy of an already-fired child pattern (dungeon-2.md §3.2).

var source_id: int = 0
var def: PatternDef = null
var fire_tick: int = 0
var mode: String = "mirror_point"
var center: Vector2 = Vector2.ZERO
var spawn_x: float = 0.0
var spawn_y: float = 0.0
var angles: Array[float] = []
var speed: float = 0.0
var range_tiles: float = 0.0
var size: String = "M"
var damage_key: String = ""
var pattern_id: String = ""
var live: bool = true
## Mode of an echo that a client got from a host snapshot: the origins and
## headings are already final (the flip is applied), so nothing is derived.
const MODE_WIRE: String = "wire"
var wire_origins: Array[Vector2] = []
var wire_angles: Array[float] = []


func mirror_origin() -> Vector2:
	return Vector2(center.x * 2.0 - spawn_x, center.y * 2.0 - spawn_y)
