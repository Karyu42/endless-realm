class_name ZoneHudFormat
extends RefCounted
## Player-facing Hearth/Wilds zone label, gate prompt, and class-change hint.


## HUD zone line. Unknown snapshots (no zone_id / is_town) get no label,
## even if a zone gate is in view. The Hearth is labeled as a safe town.
## A known Wilds snapshot uses the Wilds label when a zone gate is present.
## A dungeon uses its packed name.
static func zone_label(snap: WorldSnapshot, ui: LobbyUiSettings) -> String:
	if snap == null or ui == null or not ui.is_valid():
		return ""
	if not snap.zone_known:
		return ""
	if snap.is_town or snap.zone_id == LocalSim.ZONE_HEARTH:
		return ui.text("zone_hearth_safe")
	if snap.dungeon_name != "":
		return snap.dungeon_name
	if snap.zone_id == "wilds" or (snap.zone_id == "" and _has_zone_gate(snap)):
		return ui.text("zone_wilds")
	return ""


## Ticks until the viewer's gate is ready. 0 means ready (deadline 0, or
## Snapshot.tick has reached gate_ready_tick).
static func gate_remaining_ticks(snap: WorldSnapshot) -> int:
	if snap == null or snap.gate_ready_tick <= 0:
		return 0
	return maxi(0, snap.gate_ready_tick - snap.tick)


## Prompt for a Hearth/Wilds gate. Empty when the portal is not a zone gate
## or the pack is invalid (no code fallback). An unknown zone uses the
## packed neutral line, not a destination. A live cooldown uses the packed
## remaining-time line.
static func gate_prompt(snap: WorldSnapshot, portal: PortalSnapshot, ui: LobbyUiSettings) -> String:
	if snap == null or portal == null or not portal.is_zone_gate():
		return ""
	if ui == null or not ui.is_valid():
		return ""
	var remain: int = gate_remaining_ticks(snap)
	if remain > 0:
		var line: String = ui.text("gate_cooldown")
		if line == "":
			return ""
		return line % (float(remain) * SimConstants.TICK_DT)
	if not snap.zone_known:
		return ui.text("gate_neutral")
	if snap.is_town or snap.zone_id == LocalSim.ZONE_HEARTH:
		return ui.text("gate_to_wilds")
	return ui.text("gate_to_hearth")


## Shown only in a known town, where class_change_allowed is true for a new class.
static func class_change_hint(snap: WorldSnapshot, ui: LobbyUiSettings) -> String:
	if snap == null or not snap.zone_known or not snap.is_town:
		return ""
	if ui == null or not ui.is_valid():
		return ""
	return ui.text("class_change_hint")


## The Hearth does no damage to players; skip taken-damage numbers and flash.
## Unknown zones do not assume town, so feedback stays on.
static func shows_player_taken_feedback(snap: WorldSnapshot) -> bool:
	if snap == null or not snap.zone_known:
		return true
	return not snap.is_town and snap.zone_id != LocalSim.ZONE_HEARTH


static func _has_zone_gate(snap: WorldSnapshot) -> bool:
	if snap == null:
		return false
	for portal in snap.portals:
		if portal != null and portal.is_zone_gate():
			return true
	return false
