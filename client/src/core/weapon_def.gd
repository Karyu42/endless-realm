class_name WeaponDef
extends RefCounted
## One entry from data/weapons.json (classes-2.md §9). Both weapon types are
## parsed here; the sim runs `returning_disc` (C2-G2) and `arc_sweep` is C2-G3.

const TYPE_RETURNING_DISC := "returning_disc"
const TYPE_ARC_SWEEP := "arc_sweep"

var id: String = ""
var display_name: String = ""
var class_id: String = ""
var type: String = ""
var base_damage: int = 0
## returning_disc
var speed: float = 0.0
var out_range: float = 0.0
var size: String = "M"
var max_hits_per_leg: int = 1
var return_catch_radius: float = 0.0
var max_life_ticks: int = 0
## arc_sweep
var radius: float = 0.0
var arc_deg: float = 0.0
var line_of_sight: bool = false
var swing_visual_ticks: int = 0


static func from_json(d: Dictionary) -> WeaponDef:
	var w := WeaponDef.new()
	w.id = String(d.get("id", ""))
	w.display_name = String(d.get("name", w.id))
	w.class_id = String(d.get("class_id", ""))
	w.type = String(d.get("type", ""))
	w.base_damage = int(d.get("base_damage", 0))
	w.speed = float(d.get("speed", 0.0))
	w.out_range = float(d.get("out_range", 0.0))
	w.size = String(d.get("size", "M"))
	w.max_hits_per_leg = int(d.get("max_hits_per_leg", 1))
	w.return_catch_radius = float(d.get("return_catch_radius", 0.0))
	w.max_life_ticks = int(d.get("max_life_ticks", 0))
	w.radius = float(d.get("radius", 0.0))
	w.arc_deg = float(d.get("arc_deg", 0.0))
	w.line_of_sight = bool(d.get("line_of_sight", false))
	w.swing_visual_ticks = int(d.get("swing_visual_ticks", 0))
	return w


## Fields the sim needs for this type; empty when the row is usable.
func problems() -> PackedStringArray:
	var out := PackedStringArray()
	if id == "":
		out.append("weapon without id")
	if base_damage <= 0:
		out.append("%s: base_damage must be above 0" % id)
	match type:
		TYPE_RETURNING_DISC:
			if speed <= 0.0 or out_range <= 0.0 or return_catch_radius <= 0.0 or max_life_ticks <= 0:
				out.append("%s: returning_disc needs speed, out_range, return_catch_radius and max_life_ticks" % id)
			if max_hits_per_leg != 1:
				out.append("%s: only max_hits_per_leg 1 is supported" % id)
		TYPE_ARC_SWEEP:
			if radius <= 0.0 or arc_deg <= 0.0:
				out.append("%s: arc_sweep needs radius and arc_deg" % id)
		_:
			out.append("%s: unknown weapon type \"%s\"" % [id, type])
	return out
