class_name SimDisc
extends SimProjectile
## A returning disc (classes-2.md §3.1, Spindle Quoit). Unlike a linear shot it
## is stateful: the sim moves it each tick (out, then back toward its thrower's
## live position), so the closed-form position helpers read the stored position.
## `lifetime_ticks` is the hard life cap, and `consumed` marks a catch or a removal.

const LEG_OUT := 0
const LEG_BACK := 1

var leg: int = LEG_OUT
var x: float = 0.0
var y: float = 0.0
var prev_x: float = 0.0
var prev_y: float = 0.0
## Sim tick whose step last wrote x and y. prev_x and prev_y are the position
## one tick earlier, so a renderer can interpolate between them.
var pos_tick: int = 0
var travelled: float = 0.0
var out_range: float = 0.0
var catch_radius: float = 0.0
var damage: int = 0
## Enemy ids already hit on each leg (each enemy at most once per leg).
var hit_out: Dictionary = {}
var hit_back: Dictionary = {}


func is_alive_at(tick: int) -> bool:
	if consumed:
		return false
	var elapsed: int = tick - spawn_tick
	return elapsed >= 0 and elapsed < lifetime_ticks


func distance_at_time(_time_ticks: float) -> float:
	# Range does not apply to a disc: the renderer keeps it until its life ends.
	return 0.0


func write_position_at_time(time_ticks: float, out: SimVec2) -> void:
	var f: float = clampf(time_ticks - float(pos_tick - 1), 0.0, 1.0)
	out.x = prev_x + (x - prev_x) * f
	out.y = prev_y + (y - prev_y) * f


func pixel_position_at_time(time_ticks: float) -> Vector2:
	var p := position_at_time(time_ticks)
	return Vector2(p.x * SimConstants.TILE_PX, p.y * SimConstants.TILE_PX)
