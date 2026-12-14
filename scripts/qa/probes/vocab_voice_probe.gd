extends Node

## Vocabulary voice probe: for every terms.json entry, ask AudioManager for
## the speech plan of term and definition in both languages, and of the
## worked example from ContentDB. Record route (bundled / platform /
## neural / mixed / none) and whether the spoken text is empty. Writes a
## JSON inventory to audit_reports/_vocabulary_voice/probe_inventory.json.
##   godot --headless --path . --vocab-voice-probe

const OUT := "res://audit_reports/_vocabulary_voice/probe_inventory.json"


func _ready() -> void:
	if "--vocab-voice-probe" not in OS.get_cmdline_args():
		set_process(false)
		return
	call_deferred("_run")


func _route_of(plan: Array) -> String:
	if plan.is_empty():
		return "none"
	var routes: Dictionary = {}
	for e in plan:
		var d: Dictionary = e
		routes[str(d.get("route", ""))] = true
	if routes.size() == 1:
		return routes.keys()[0]
	return "mixed:" + ",".join(routes.keys())


func _add(rows: Array, counts: Dictionary, entry_id: String, field: String,
		text: String, lang: String) -> void:
	var body := text.strip_edges()
	if body.is_empty():
		rows.append({"id": entry_id, "field": field, "lang": lang,
			"route": "empty-text", "text": ""})
		counts["empty-text"] = int(counts.get("empty-text", 0)) + 1
		return
	var plan: Array = AudioManager.speech_plan(body, lang)
	var route := _route_of(plan)
	var clip := ""
	if plan.size() == 1:
		clip = VoiceCorpus.clip_for(str((plan[0] as Dictionary).get("text", "")), lang)
	rows.append({"id": entry_id, "field": field, "lang": lang, "route": route,
		"clip": clip, "text": body})
	counts[route] = int(counts.get(route, 0)) + 1


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(
		"res://audit_reports/_vocabulary_voice"))
	var rows: Array = []
	var counts: Dictionary = {}
	var was := AudioManager.voxcpm_enabled()
	AudioManager.set_voxcpm_enabled(false)
	var parsed: Variant = JSON.parse_string(
		FileAccess.get_file_as_string("res://data/terms.json"))
	var terms: Array = (parsed as Dictionary).get("terms", [])
	for t in terms:
		var d: Dictionary = t
		var tid := str(d.get("id", ""))
		_add(rows, counts, tid, "term_en", str(d.get("term_en", "")), "en")
		_add(rows, counts, tid, "term_tl", str(d.get("term_tl", "")), "tl")
		_add(rows, counts, tid, "definition_en", str(d.get("definition_en", "")), "en")
		_add(rows, counts, tid, "definition_tl", str(d.get("definition_tl", "")), "tl")
		_add(rows, counts, tid, "example_en",
			ContentDB.term_example(tid, Localization.LANG_EN), "en")
		_add(rows, counts, tid, "example_tl",
			ContentDB.term_example(tid, Localization.LANG_TL), "tl")
	AudioManager.set_voxcpm_enabled(was)
	var out := {"total_rows": rows.size(), "route_counts": counts, "rows": rows}
	var f := FileAccess.open(ProjectSettings.globalize_path(OUT), FileAccess.WRITE)
	f.store_string(JSON.stringify(out, "  ", false))
	f.close()
	print("VOCAB_PROBE rows=%d counts=%s" % [rows.size(), counts])
	get_tree().quit(0)
