class_name InstanceRowFormat
extends RefCounted
## Player-facing row for one InstanceInfo from an InstanceList.


static func format(info: Dictionary, ui: LobbyUiSettings) -> String:
	var parts: PackedStringArray = []
	var display: String = String(info.get("display_name", "")).strip_edges()
	if display != "":
		parts.append(display)
	parts.append(ui.text("instance_base_level") % int(info.get("base_level", 0)))
	# Public counts from #100. Hide the count when either field is absent;
	# do not invent a 0 for a missing admitted_count or capacity.
	if info.has("capacity") and info.has("admitted_count"):
		parts.append(ui.text("instance_admitted") % [
			int(info["admitted_count"]),
			int(info["capacity"]),
		])
	if bool(info.get("closed", false)):
		parts.append(ui.text("instance_closed"))
	return "  ".join(parts)
