class_name WardenLogSink
extends RefCounted
## Host-only Warden playtest log, off until the host enables it.
## Writes one stdout line per event: the event name plus slot and class
## ids only. Nothing is written to a file or the network, and the sink is
## never sent to clients.

var enabled: bool = false
## Tests replace this to capture lines. The default writes to stdout.
var output: Callable = Callable()


func emit(event: String, slot: int = -1, class_id: String = "") -> void:
	if not enabled:
		return
	var ev := _event_name(event)
	if ev == "":
		return
	var parts: PackedStringArray = PackedStringArray([ev])
	if slot >= 0:
		parts.append("slot=s%d" % slot)
	var cls := _class_id(class_id)
	if cls != "":
		parts.append("class=%s" % cls)
	var line := " ".join(parts)
	if output.is_valid():
		output.call(line)
	else:
		print(line)


func _event_name(event: String) -> String:
	var ev := event.strip_edges().to_upper()
	# Only the event token. Anything after a space or '=' is dropped so a
	# caller cannot add extra fields to the line.
	var cut := ev.find(" ")
	if cut >= 0:
		ev = ev.substr(0, cut)
	cut = ev.find("=")
	if cut >= 0:
		ev = ev.substr(0, cut)
	if ev.begins_with("WARDEN_"):
		ev = ev.substr(7)
	var out := ""
	for i in ev.length():
		var ch := ev[i]
		if (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9") or ch == "_":
			out += ch
	if out == "":
		return ""
	return "WARDEN_" + out


func _class_id(class_id: String) -> String:
	var raw := class_id.strip_edges().to_lower()
	var out := ""
	for i in raw.length():
		var ch := raw[i]
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") or ch == "_":
			out += ch
	return out
