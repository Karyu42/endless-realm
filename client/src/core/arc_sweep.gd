class_name ArcSweep
extends RefCounted
## The instant sector hit of an `arc_sweep` weapon (classes-2.md §4.1, Cinder
## Scythe), as a pure function so the goldens can pin it.

## Tolerance for the inclusive edges (distance squared, and radians), so a
## golden such as d = 2.6 + 0.35 is a hit whatever the float sum rounds to.
const EDGE_EPS := 1e-9


## True when an enemy centered at (ex, ey) with radius `er` is inside the sector
## centered on `aim` (radians) at (cx, cy): reach `radius`, `arc_deg` in total.
##   d^2 <= (radius + er)^2, inclusive; and
##   the angle between the aim and the direction to the enemy's center is at
##   most arc_deg / 2 + asin(min(1, er / d)), so any part of a big enemy inside
##   the sector counts. At d = 0 it is a hit. Line of sight is the caller's.
static func hits(
	cx: float, cy: float, aim: float, radius: float, arc_deg: float,
	ex: float, ey: float, er: float
) -> bool:
	var dx: float = ex - cx
	var dy: float = ey - cy
	var d2: float = dx * dx + dy * dy
	var reach: float = radius + er
	if d2 > reach * reach + EDGE_EPS:
		return false
	if d2 <= EDGE_EPS * EDGE_EPS:
		return true
	var d: float = sqrt(d2)
	var diff: float = absf(wrapf(atan2(dy, dx) - aim, -PI, PI))
	var limit: float = deg_to_rad(arc_deg * 0.5) + asin(minf(1.0, er / d))
	return diff <= limit + EDGE_EPS
