class_name ZoneHudFormat
extends RefCounted
## Player-facing Hearth/Wilds zone label, gate prompt, and class-change hint.


## HUD zone line. The Hearth is labeled as a safe town. The Wilds label is
## shown when the snapshot has a zone gate and is not town. A dungeon uses
## its packed name. Returns empty when the zone is not known (solo yard).
static func zone_label(snap: WorldSnapshot, ui: LobbyUiSettings) -> String:
	if snap == null or ui == null or not ui.is_valid():
		return ""
	if snap.is_town or snap.zone_id == LocalSim.ZONE_HEARTH:
		return ui.text("zone_hearth_safe")
	if snap.dungeon_name != "":
		return snap.dungeon_name
	if _has_zone_gate(snap):
		return ui.text("zone_wilds")
	return ""


## Prompt for a Hearth/Wilds gate. Empty when the portal is not a zone gate
## or the pack is invalid (no code fallback).
static func gate_prompt(snap: WorldSnapshot, portal: PortalSnapshot, ui: LobbyUiSettings) -> String:
	if snap == null or portal == null or not portal.is_zone_gate():
		return ""
	if ui == null or not ui.is_valid():
		return ""
	if snap.is_town or snap.zone_id == LocalSim.ZONE_HEARTH:
		return ui.text("gate_to_wilds")
	return ui.text("gate_to_hearth")


## Shown only in town, where class_change_allowed is true for a new class.
static func class_change_hint(snap: WorldSnapshot, ui: LobbyUiSettings) -> String:
	if snap == null or not snap.is_town:
		return ""
	if ui == null or not ui.is_valid():
		return ""
	return ui.text("class_change_hint")


## The Hearth does no damage to players; skip taken-damage numbers and flash.
static func shows_player_taken_feedback(snap: WorldSnapshot) -> bool:
	if snap == null:
		return true
	return not snap.is_town and snap.zone_id != LocalSim.ZONE_HEARTH


static func _has_zone_gate(snap: WorldSnapshot) -> bool:
	if snap == null:
		return false
	for portal in snap.portals:
		if portal != null and portal.is_zone_gate():
			return true
	return false
