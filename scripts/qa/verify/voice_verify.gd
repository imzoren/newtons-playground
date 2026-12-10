extends Node

## Verify the bundled voice.
##
## ## WHAT IS CHECKED
##
## 1. **Every speakable string has a clip.** The corpus is walked and every
##    English unit is looked up in the manifest. A unit with no clip would
##    fall back to the DEVICE's voice, which is the thing the voice upgrade
##    was raised to remove - so a miss here is a FAIL, not a warning.
##
## 2. **The lexicon is the one the build used.** The lexicon and the manifest
##    are both read from disk, and a unit is spoken through `VoiceText` and
##    looked up in the manifest. That is the same round trip the app makes
##    at runtime, so a rule that was changed after the build shows up here as
##    a miss.
##
## 3. **The Tagalog-only strings are known and counted.** They are the ones
##    that go to the platform service, because no open neural voice can
##    pronounce Tagalog. They are reported, so the report can state exactly
##    how much of the narration is the teacher's voice and how much is the
##    device's.
##
## 4. **The male voice chooser.** The platform voice picked for a language
##    is reported, so the choice can be inspected rather than assumed.
##
## ## HOW TO RUN IT
##
##     godot --headless --path . --voice-verify

const CORPUS_PATH := "res://data/voice_corpus.json"


func _ready() -> void:
	if "--voice-verify" not in OS.get_cmdline_args():
		set_process(false)
		return
	call_deferred("_run")


func _run() -> void:
	print("\n=== VOICE VERIFICATION ===")
	var failures: int = 0

	# -- 0. what the corpus costs to open, measured FIRST --------------------
	# The manifest is read and indexed ONCE, lazily, the first time anything
	# is spoken. It is never read again. This is the whole startup cost of
	# the voice, and it is paid on the first tap of a speaker, not at boot.
	# It has to be measured here, before anything else opens it.
	var open_started := Time.get_ticks_usec()
	var clip_total := VoiceCorpus.clip_count()
	var open_ms := (Time.get_ticks_usec() - open_started) / 1000.0
	print("  corpus opened in           %.1f ms (%d clips)" % [open_ms, clip_total])
	if open_ms > 250.0:
		print("FAIL  opening the corpus took %.1f ms, which is too long to do "
			% open_ms + "on the first tap")
		failures += 1

	# -- 1. the corpus -----------------------------------------------------
	if not FileAccess.file_exists(CORPUS_PATH):
		print("FAIL  no corpus at %s" % CORPUS_PATH)
		get_tree().quit(1)
		return
	var parsed: Variant = JSON.parse_string(
		FileAccess.get_file_as_string(CORPUS_PATH))
	var units: Array = (parsed as Dictionary).get("units", [])

	# -- 2. every English unit has a clip ----------------------------------
	var bundled: int = 0
	var missed: Array[String] = []
	var tagalog_only: int = 0
	var tagalog_words: int = 0
	for unit in units:
		var lang := str(unit.get("lang", "en"))
		var text := str(unit.get("text", ""))
		var spoken := VoiceText.speakable(text, lang)
		if spoken.is_empty():
			continue
		if lang == "tl":
			# The Tagalog units that the English voice cannot say. They are
			# COUNTED, not failed: they go to the platform service by
			# design.
			if VoiceCorpus.clip_for(spoken, lang) == "" \
					and VoiceCorpus.clip_for(spoken, "en") == "":
				tagalog_only += 1
				tagalog_words += spoken.split(" ").size()
			continue
		if VoiceCorpus.clip_for(spoken, lang) == "":
			missed.append(spoken)
		else:
			bundled += 1
	print("  clips in the manifest      %d" % VoiceCorpus.clip_count())
	print("  English units with a clip  %d" % bundled)
	print("  English units WITHOUT one  %d" % missed.size())
	print("  Tagalog-only units         %d (%d words) -> the platform voice"
		% [tagalog_only, tagalog_words])
	if missed.size() > 0:
		failures += 1
		for text in missed.slice(0, 10):
			print("    MISSING: %s" % text.substr(0, 90))

	# -- 3. the manifest is well formed -------------------------------------
	var summary := VoiceCorpus.summary()
	if summary.is_empty():
		print("FAIL  no manifest")
		failures += 1
	else:
		print("  manifest voice             %s" % str(summary.get("voice", "?")))
		print("  manifest licence          %s" % str(summary.get("voice_license", "?")))
		print("  manifest audio             %.1f minutes"
			% (float(summary.get("total_seconds", 0.0)) / 60.0))
		print("  manifest size              %.1f MB"
			% (float(summary.get("total_bytes", 0)) / 1000000.0))

	# -- 4. the platform voice ----------------------------------------------
	print("  platform voice (en)        %s"
		% (AudioManager.platform_voice("en") if AudioManager.has_method("platform_voice") else "(not exposed)"))
	print("  platform voice (tl)        %s"
		% (AudioManager.platform_voice("tl") if AudioManager.has_method("platform_voice") else "(not exposed)"))

	# -- 5. the lexicon round trip ------------------------------------------
	# A phrase the lexicon is known to rewrite, spoken and looked up, is
	# the same round trip the app makes when a learner taps a speaker.
	var probe := "The net force is F_net = m × a."
	var spoken_probe := VoiceText.speakable(probe, "en")
	print("  lexicon round trip         %s" % spoken_probe)
	if not spoken_probe.contains("equals") or not spoken_probe.contains("times"):
		print("FAIL  the lexicon did not rewrite the formula")
		failures += 1

	# -- 5b. THE FILIPINO SPOKEN FORM ----------------------------------------
	# The Tagalog narration used to be shaped by the ENGLISH lexicon: "N"
	# became "newtons", "=" became "equals", "kg" became "kilograms". A
	# Filipino voice then had to say English words in the middle of a Filipino
	# sentence. These checks pin down the Filipino table.
	var mixed := "Ang isang passenger ay patuloy na umuusad kapag ang isang " \
		+ "bus ay biglang huminto dahil sa inertia."
	if not VoiceText.looks_tagalog(mixed):
		print("FAIL  a Filipino sentence was not recognised as Filipino")
		failures += 1
	if VoiceText.looks_tagalog("Identify inertia as the tendency for an object " \
			+ "to stay at rest or in uniform motion."):
		print("FAIL  an English sentence was treated as Filipino")
		failures += 1

	var tl_glossary := VoiceText.speakable(
		"Ang isang unbalanced force ay kumilos sa isang table.", "tl")
	print("  Tagalog spoken form         %s" % tl_glossary)
	if not tl_glossary.contains("di-balanseng puwersa") \
			or not tl_glossary.contains("mesa") \
			or tl_glossary.to_lower().contains("force"):
		print("FAIL  the Filipino glossary did not rewrite the English terms")
		failures += 1

	var tl_units := VoiceText.speakable("Ang puwersa ay 5 N at 2 kg.", "tl")
	if not tl_units.contains("niyuton") or not tl_units.contains("kilogramo") \
			or tl_units.contains("newtons") or tl_units.contains("kilograms"):
		print("FAIL  Tagalog units were read with English words: %s" % tl_units)
		failures += 1

	var tl_math := VoiceText.speakable("F = ma", "tl")
	if not tl_math.contains("katumbas ng") or tl_math.contains("equals"):
		print("FAIL  a formula was not spoken in Filipino: %s" % tl_math)
		failures += 1

	# An English sentence that leaked into the Tagalog column must be left
	# ALONE. Running the Filipino glossary over it would produce nonsense.
	var leaked := "Concept of inertia: identify inertia as the tendency for an " \
		+ "object to stay at rest or in uniform motion."
	var spoken_leak := VoiceText.speakable(leaked, "tl")
	if spoken_leak.contains("bagay") or not spoken_leak.contains("object"):
		print("FAIL  an English leftover was mangled by the Filipino glossary")
		failures += 1

	# The splitter that gives the platform voice its pauses.
	var pieces := VoiceText.chunks(
		"Unang pangungusap. Ikalawang pangungusap? Pangatlo!", "tl")
	if pieces.size() != 3:
		print("FAIL  a three-sentence passage became %d chunks" % pieces.size())
		failures += 1
	var decimal := VoiceText.chunks(
		"Ang bigat ay 9.8 metro kada segundong kuwadrado.", "tl")
	if decimal.size() != 1:
		print("FAIL  a decimal point was read as the end of a sentence")
		failures += 1

	# How much of the Tagalog column is still English, and how much of it the
	# Filipino table rewrites. Both numbers belong in the report.
	var tl_units_total: int = 0
	var tl_units_filipino: int = 0
	var english_leaks: int = 0
	var leaks_with_clip: int = 0
	var shared_terms: int = 0
	var leftovers: Array[String] = []
	for unit in units:
		if str(unit.get("lang", "")) != "tl":
			continue
		tl_units_total += 1
		var body := str(unit.get("text", ""))
		if VoiceText.looks_tagalog(VoiceText.split(body, "tl")):
			tl_units_filipino += 1
		elif body.split(" ", false).size() >= 4:
			# A whole English SENTENCE in the Tagalog column is a real
			# content gap. A single shared term ("Inertia", "Momentum") is
			# not: it is the same word in both languages, and it is
			# correctly read by the bundled English clip.
			english_leaks += 1
			# The app's English fallback still reads these with the bundled
			# teacher voice, because the same sentence exists in the English
			# column. That is the difference between "still in English" and
			# "read by a Filipino voice in English".
			if VoiceCorpus.clip_for(body, "tl") != "":
				leaks_with_clip += 1
			if leftovers.size() < 5:
				leftovers.append(body.substr(0, 80))
		else:
			shared_terms += 1
	print("  Tagalog units              %d" % tl_units_total)
	print("  ...Filipino sentences      %d" % tl_units_filipino)
	print("  ...shared terms/loanwords  %d" % shared_terms)
	print("  ...ENGLISH SENTENCES       %d  (content gap, not a voice bug)"
		% english_leaks)
	print("  ...of those, bundled clip   %d  (the rest are read by the device)"
		% leaks_with_clip)
	for line in leftovers:
		print("    ENGLISH LEFTOVER: %s" % line)
	if tl_units_filipino <= english_leaks:
		print("FAIL  the Tagalog column is mostly English")
		failures += 1

	# -- 6. how long a clip takes to start playing --------------------------
	# The stream is loaded on first use and kept. The second use of the same
	# clip is free.
	var probe_clip := ""
	var manifest: Variant = JSON.parse_string(
		FileAccess.get_file_as_string("res://data/voice_manifest.json"))
	if typeof(manifest) == TYPE_DICTIONARY:
		for key in (manifest as Dictionary).get("clips", {}).keys():
			probe_clip = str(((manifest as Dictionary)["clips"][key] as Dictionary)
				.get("text", ""))
			break
	var first := Time.get_ticks_usec()
	var stream := VoiceCorpus.stream_for(probe_clip, "en")
	var first_ms := (Time.get_ticks_usec() - first) / 1000.0
	var again := Time.get_ticks_usec()
	VoiceCorpus.stream_for(probe_clip, "en")
	var again_ms := (Time.get_ticks_usec() - again) / 1000.0
	print("  first clip load             %.1f ms   (again: %.2f ms)"
		% [first_ms, again_ms])
	if stream == null:
		print("FAIL  a clip in the corpus did not load")
		failures += 1
	if again_ms > 1.0:
		print("FAIL  the second load of a clip took %.2f ms; it is meant to be "
			% again_ms + "free")
		failures += 1

	print("----------------------------------------")
	if failures == 0:
		print("VOICE VERIFICATION PASSED")
	else:
		print("VOICE VERIFICATION FAILED (%d)" % failures)
	get_tree().quit(0 if failures == 0 else 1)
