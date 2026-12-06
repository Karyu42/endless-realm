class_name GearHoldRing
extends Control
## Fill ring for hold-to-confirm Sell / Salvage on the selected item (GD).
## Draws nothing at zero progress. Purely visual; GearConfirm owns the rule.

const RADIUS := 14.0
const WIDTH := 4.0
const BACK := Color(0.2, 0.26, 0.26, 0.7)
const FILL := Color(0.98, 0.78, 0.35, 0.95)

var progress: float = 0.0:
	set(value):
		var v: float = clampf(value, 0.0, 1.0)
		if v == progress:
			return
		progress = v
		visible = progress > 0.0
		queue_redraw()


func _init() -> void:
	custom_minimum_size = Vector2(RADIUS * 2.0 + WIDTH, RADIUS * 2.0 + WIDTH)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func _draw() -> void:
	if progress <= 0.0:
		return
	var c := size * 0.5
	draw_arc(c, RADIUS, 0.0, TAU, 48, BACK, WIDTH, true)
	draw_arc(c, RADIUS, -PI * 0.5, -PI * 0.5 + TAU * progress, 48, FILL, WIDTH, true)
