extends RefCounted
class_name ThirdLawScenarios

## The named local scenarios for the sessions 6, 7 and 8 Third Law laboratories.
##
## =========================================================================
## WHERE EVERY FIELD COMES FROM
## =========================================================================
##
## The scenario NAMES are the source's own. They are read out of the
## "Activity/Step 4 SIMULATION" row of each session's table in
## `(NEWTON'S PLAYGROUND)TECHNOLOGICAL_PEDAGOGICAL_INNOVATION(session 1-8).docx`:
##
##   Session 6, row 7: "Choose from 5 local contexts (e.g., Tandag fish
##                      market cart, Cantilan river banca, Tago log hauling,
##                      Lanuza surfing, Barobo crab trap)."
##   Session 7, row 7: "Students select from four real-world scenarios in
##                      Surigao del Sur: Tourist on Boat (Britania), Falling
##                      Frond (Coconut), Mining Truck (Carrascal), and Walking
##                      on Sand (General Luna)."
##   Session 8, row 7: "Click through four regional scenarios on the left
##                      panel (Zipline in Bislig, Habal-Habal in Barobo,
##                      Truck & Passenger in Tagbina, Mooring Boat in Lianga)"
##
## The session-8 MASSES and the session-8 FORCE RANGE are the source's own
## too, from the same row:
##
##   "an impact force magnitude slider ... (ranging from 100 N to 1,000 N)"
##   "with marked mass labels (m_p = 60 kg, m_t = 6000 kg)"
##
## The session 8 Progress Check corroborates the 60 kg figure independently:
## "a tourist and harness of combined mass 60 kg experience a gravitational
## pull (weight) of 588 N downward on a zipline" (588 N = 60 kg x 9.8 m/s^2).
##
## =========================================================================
## WHAT IS NOT FROM THE SOURCE - AND IS FLAGGED AS SUCH
## =========================================================================
##
## `teaching_point` is EMPTY on every scenario. The document names the
## situations but never says what the learner is meant to notice in each one.
## Filling them in would be inventing curriculum, so they are left empty and
## listed for Educ (decision D6 / question Q7 in
## `audit_reports/EDUC_SIMULATION_DECISIONS_REQUIRED_2026-10-21.md`).
##
## The session 6 and session 7 masses and force range are NOT given anywhere
## in the document. The values used here are the application's ALREADY
## VERIFIED Third Law reference pair (2 kg and 4 kg, the same values the
## existing `sim_third` laboratory ships and that `--verify-sim` proves) and
## a 0-1000 N range of the same magnitude class the source names for session 8.
## Both are provisional defaults, not source content, and both are listed for
## Educ confirmation (decisions D6 and D9 / questions Q7 and Q9).

## Which scenario a session OPENS on.
##
## The source lists the situations in a fixed order, and that order is kept.
## Which one is shown FIRST is a separate, smaller question, and for session 8
## the source answers it: the simulation row gives the Tagbina truck and
## passenger as its worked example ("e.g., Tagbina truck and passenger"), the
## free-body cards are named for that case ("FBD of Passenger" and "FBD of
## Truck"), and the source's own Progress Check works the same numbers
## (s8q8 and s8q9: 60 kg, 6000 kg, 500 N). So session 8 opens on Tagbina.
## Sessions 6 and 7 open on their first listed scenario.
static func default_index_for_session(session_no: int) -> int:
	match session_no:
		8:
			return 2
		_:
			return 0

## The scenarios for one session, as an array of preset dictionaries.
##
## Each preset carries:
##   id            a stable machine key
##   name          the scenario's OFFICIAL name from the source
##   place         the OFFICIAL place, when the source gives one
##   art           which drawing the scene drawer uses
##   mass_a_kg     the mass of the object that does the pushing, kg
##   mass_b_kg     the mass of the object that is pushed, kg
##   force_min_n   the low end of the force slider, N
##   force_max_n   the high end of the force slider, N
##   force_n       the force the slider opens on, N
##   label_a       what object A is called on screen
##   label_b       what object B is called on screen
##   teaching_point EMPTY - pending Educ (D6 / Q7)
static func for_session(session_no: int) -> Array:
	match session_no:
		6:
			return _session_six()
		7:
			return _session_seven()
		8:
			return _session_eight()
		_:
			return []

## The source's own session 6 sentence, used as the first inquiry challenge.
## "Observe & Analyze: Watch the 3D vector arrows scale equally in opposite
## directions, view the real-time action-reaction graph, and examine net force
## calculations to prove that action-reaction pairs act on different objects
## and never cancel each other out."
const OBSERVE_S6_1 := "Watch the two force arrows as the force changes. Do they stay the same length and opposite in direction?"
const OBSERVE_S6_2 := "Look at the action-reaction graph. What do the two lines tell you about the pair of forces?"
const OBSERVE_S6_3 := "Check the net force on each object. Why do the two numbers not cancel each other out?"

## The source's own session 7 wording.
## "use the 'A on B, B on A' test" and the lecture's warning that gravity and
## the normal force "are not a third-law pair because they act on the same
## object".
const OBSERVE_S7_1 := "Use the 'A on B, B on A' test on the pair you clicked. Are the two forces acting on the same object?"
const OBSERVE_S7_2 := "Compare the two objects in the scene. Which one accelerates more, and why?"
const OBSERVE_S7_3 := "Now look at the normal force and the weight on ONE object. Are those a third-law pair?"

## The source's own session 8 wording, from the session 8 lecture.
## "Isolate each object: Draw separate diagrams for Object A and Object B.
## Never put the action and reaction forces on the same single FBD if they act
## on different bodies!"
const OBSERVE_S8_1 := "Read the two free-body diagrams side by side. Each one shows only its own object."
const OBSERVE_S8_2 := "Compare the two accelerations. The smaller mass gets the larger acceleration from the same force."
const OBSERVE_S8_3 := "Find the action-reaction force on each card. They are equal and opposite, but on different objects."

## The session 8 mockup's own analysis note, from `image38.jpg`.
##
## The mockup's ANALYSIS HUB prints, under the two acceleration figures:
##
##   "NOTE: THE DISCREPANCY IS DUE TO MASS DIFFERENCE. NOT..."
##
## The sentence is cut off in the source, so only the legible clause is quoted
## here and shown; the rest is not guessed at. This is the "highlighted
## conceptual note explaining the mass difference" that the session 8
## simulation row asks for.
const SESSION_NOTE_8 := "THE DISCREPANCY IS DUE TO MASS DIFFERENCE."

## The source's own note for a session, or "" when it prints none.
static func session_note(session_no: int) -> String:
	if session_no == 8:
		return SESSION_NOTE_8
	return ""

## The three prompts for a session, taken from the source's own wording.
static func observe_prompts(session_no: int) -> Array:
	match session_no:
		6:
			return [OBSERVE_S6_1, OBSERVE_S6_2, OBSERVE_S6_3]
		7:
			return [OBSERVE_S7_1, OBSERVE_S7_2, OBSERVE_S7_3]
		8:
			return [OBSERVE_S8_1, OBSERVE_S8_2, OBSERVE_S8_3]
		_:
			return []

## --------------------------------------------------------------------------
## SESSION 6 - five local contexts
## --------------------------------------------------------------------------
##
## The source names the contexts and the force control; it gives no masses and
## no force range for this session, so the app's verified Third Law reference
## masses (2 kg / 4 kg) and a 0-1000 N range are used as provisional defaults.
## See the header note.
static func _session_six() -> Array:
	return [
		# image52.jpg prints this scenario's own reading: "For[ce] Magnitude:
		# 120N", "ACTION FORCE: vendor->cart = 120 N (Forward)", "REACTION
		# FORCE: cart->vendor = -120 N (Backward)". So the opening force and the
		# two object names are the source's, not the app's.
		{"id": "s6_tandag_cart", "name": "Tandag fish market cart", "place": "Tandag",
			"art": "cart", "medium": "ground", "mass_a_kg": 2.0, "mass_b_kg": 4.0,
			"force_min_n": 0.0, "force_max_n": 1000.0, "force_n": 120.0,
			"label_a": "Vendor", "label_b": "Cart", "teaching_point": ""},
		{"id": "s6_cantilan_banca", "name": "Cantilan river banca", "place": "Cantilan",
			"art": "banca", "medium": "water", "mass_a_kg": 2.0, "mass_b_kg": 4.0,
			"force_min_n": 0.0, "force_max_n": 1000.0, "force_n": 200.0,
			"label_a": "Pole", "label_b": "Banca", "teaching_point": ""},
		{"id": "s6_tago_log", "name": "Tago log hauling", "place": "Tago",
			"art": "log", "medium": "ground", "mass_a_kg": 2.0, "mass_b_kg": 4.0,
			"force_min_n": 0.0, "force_max_n": 1000.0, "force_n": 200.0,
			"label_a": "Hauler", "label_b": "Log", "teaching_point": ""},
		{"id": "s6_lanuza_surf", "name": "Lanuza surfing", "place": "Lanuza",
			"art": "surf", "medium": "water", "mass_a_kg": 2.0, "mass_b_kg": 4.0,
			"force_min_n": 0.0, "force_max_n": 1000.0, "force_n": 200.0,
			"label_a": "Surfer", "label_b": "Wave", "teaching_point": ""},
		{"id": "s6_barobo_trap", "name": "Barobo crab trap", "place": "Barobo",
			"art": "trap", "medium": "water", "mass_a_kg": 2.0, "mass_b_kg": 4.0,
			"force_min_n": 0.0, "force_max_n": 1000.0, "force_n": 200.0,
			"label_a": "Line", "label_b": "Crab trap", "teaching_point": ""},
	]

## --------------------------------------------------------------------------
## SESSION 7 - four Surigao del Sur scenarios
## --------------------------------------------------------------------------
static func _session_seven() -> Array:
	return [
		{"id": "s7_britania_boat", "name": "Tourist on Boat", "place": "Britania",
			"art": "banca", "medium": "water", "mass_a_kg": 2.0, "mass_b_kg": 4.0,
			"force_min_n": 0.0, "force_max_n": 1000.0, "force_n": 200.0,
			"label_a": "Tourist", "label_b": "Boat", "teaching_point": ""},
		{"id": "s7_coconut_frond", "name": "Falling Frond", "place": "Coconut",
			"art": "frond", "medium": "air", "mass_a_kg": 2.0, "mass_b_kg": 4.0,
			"force_min_n": 0.0, "force_max_n": 1000.0, "force_n": 200.0,
			"label_a": "Frond", "label_b": "Air", "teaching_point": ""},
		{"id": "s7_carrascal_truck", "name": "Mining Truck", "place": "Carrascal",
			"art": "truck", "medium": "ground", "mass_a_kg": 2.0, "mass_b_kg": 4.0,
			"b_sign": -1.0,
			"force_min_n": 0.0, "force_max_n": 1000.0, "force_n": 200.0,
			"label_a": "Tyre", "label_b": "Road", "teaching_point": ""},
		{"id": "s7_luna_sand", "name": "Walking on Sand", "place": "General Luna",
			"art": "sand", "medium": "ground", "mass_a_kg": 2.0, "mass_b_kg": 4.0,
			"b_sign": -1.0,
			"force_min_n": 0.0, "force_max_n": 1000.0, "force_n": 200.0,
			"label_a": "Foot", "label_b": "Sand", "teaching_point": ""},
	]

## --------------------------------------------------------------------------
## SESSION 8 - four regional scenarios
## --------------------------------------------------------------------------
##
## The masses (m_p = 60 kg, m_t = 6000 kg) and the force range (100 N to
## 1,000 N) are the SOURCE'S OWN, from the session 8 simulation row.
static func _session_eight() -> Array:
	return [
		{"id": "s8_bislig_zipline", "name": "Zipline in Bislig", "place": "Bislig",
			"art": "zipline", "medium": "cable", "mass_a_kg": 60.0, "mass_b_kg": 6000.0,
			"force_min_n": 100.0, "force_max_n": 1000.0, "force_n": 500.0,
			"label_a": "Tourist + harness", "label_b": "Anchor", "teaching_point": ""},
		{"id": "s8_barobo_habal", "name": "Habal-Habal in Barobo", "place": "Barobo",
			"art": "habal", "medium": "ground", "mass_a_kg": 60.0, "mass_b_kg": 6000.0,
			"force_min_n": 100.0, "force_max_n": 1000.0, "force_n": 500.0,
			"label_a": "Rider + bike", "label_b": "Trail", "teaching_point": ""},
		{"id": "s8_tagbina_truck", "name": "Truck & Passenger in Tagbina", "place": "Tagbina",
			"art": "truck", "medium": "ground", "mass_a_kg": 60.0, "mass_b_kg": 6000.0,
			"force_min_n": 100.0, "force_max_n": 1000.0, "force_n": 500.0,
			"label_a": "Passenger", "label_b": "Truck", "teaching_point": ""},
		{"id": "s8_lianga_boat", "name": "Mooring Boat in Lianga", "place": "Lianga",
			"art": "banca", "medium": "water", "mass_a_kg": 60.0, "mass_b_kg": 6000.0,
			"force_min_n": 100.0, "force_max_n": 1000.0, "force_n": 500.0,
			"label_a": "Mooring line", "label_b": "Boat", "teaching_point": ""},
	]
