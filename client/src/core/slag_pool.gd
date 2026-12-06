class_name SlagPool
extends RefCounted
## One Slagpool (classes-2.md §4.2): a circle on the ground that slows the
## enemies standing in it. One per caster. Active on the `duration_ticks` ticks
## after the cast tick.

var owner_id: int = 0
var x: float = 0.0
var y: float = 0.0
var radius: float = 0.0
## The sim tick of the cast. The pool slows enemies on cast_tick + 1 through
## cast_tick + duration_ticks.
var cast_tick: int = 0
var duration_ticks: int = 0
var slow_mult_normal: float = 1.0
var slow_mult_elite: float = 1.0


func is_active_at(tick: int) -> bool:
	return tick > cast_tick and tick <= cast_tick + duration_ticks


## Distance squared to the pool's center is at most radius squared, inclusive.
func contains(px: float, py: float) -> bool:
	var dx: float = px - x
	var dy: float = py - y
	return dx * dx + dy * dy <= radius * radius + 1e-9
