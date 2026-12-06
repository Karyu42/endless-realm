class_name TelegraphMark
extends Node2D
## One telegraph on the floor. It owns no state of its own beyond the shape list
## the layer hands it each sync; the shapes are plain data in pixels.
##
## Shape dictionaries:
##   {"t": "poly",   "pts": PackedVector2Array, "fill": Color, "edge": Color, "w": float}
##   {"t": "line",   "a": Vector2, "b": Vector2, "color": Color, "w": float}
##   {"t": "circle", "c": Vector2, "r": float, "color": Color, "w": float}   (w <= 0 fills)

var kind: String = ""
var key: String = ""
var shapes: Array[Dictionary] = []


func set_shapes(next: Array[Dictionary]) -> void:
	shapes = next
	queue_redraw()


func _draw() -> void:
	for s in shapes:
		match String(s.get("t", "")):
			"poly":
				var pts: PackedVector2Array = s["pts"]
				if pts.size() >= 3:
					var fill: Color = s.get("fill", Color(0, 0, 0, 0))
					if fill.a > 0.0:
						draw_colored_polygon(pts, fill)
					var edge: Color = s.get("edge", Color(0, 0, 0, 0))
					if edge.a > 0.0:
						var loop := pts.duplicate()
						loop.append(pts[0])
						draw_polyline(loop, edge, float(s.get("w", 1.0)), true)
			"line":
				draw_line(s["a"], s["b"], s["color"], float(s.get("w", 1.0)), true)
			"circle":
				var w: float = float(s.get("w", 0.0))
				if w <= 0.0:
					draw_circle(s["c"], float(s["r"]), s["color"])
				else:
					draw_arc(s["c"], float(s["r"]), 0.0, TAU, 32, s["color"], w, true)
