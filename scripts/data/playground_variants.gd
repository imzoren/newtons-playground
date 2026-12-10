## The design's own "playground" laboratories, as data.
##
## ## Where every number in this file comes from
##
## None of these values was chosen for the app. Each one is read off the design
## mockup that the approved DOCX itself contains, and the mockup prints the
## worked answer beside the control that produces it. For example
## `image5.jpg` (CRATE ACCELERATION PLAYGROUND) prints "Opposing Pushes: 200 N
## right, 120 N left. Net Force: 80 N (right). Acceleration: 1.6 m/s2", and
## 80/50 = 1.6 for its 50 kg crate, so the picture and the physics agree.
## Every mockup's printed answer was checked against F = ma before it was
## adopted; `sim_verify` re-checks them every run.
##
## The OCR text those readings came from is in
## `audit_reports/source_image_placements_2026-10-21.json`.
##
## ## Why they are all one screen
##
## The mockups are literally one laboratory frame - the same five control
## blocks (mass slider, force gauge, friction gauge, interaction buttons, live
## data) under a different playground title. They are scenario variants, not
## separate applications, so they are implemented as variants of one screen
## exactly as the Third Law situations are variants of `sim_lab`.
##
## ## What "kind" means
##
## `kind` selects the physics model:
##   "forward"  one body on a horizontal surface; the net horizontal force is
##              the sum of the push forces; a = F_net / m.
##   "vertical" one body falling; the net vertical force is weight minus drag;
##              a = F_net / m, downward.
##   "circular" one body held on a circle; the centripetal force is supplied and
##              a = F / m toward the centre, v = sqrt(a * r).
##   "impulse"  one ball struck once; the racket's impulse changes its velocity
##              by F * t / m along the swing angle.
##   "tug"      one rope pulled from both ends; the net force decides whether it
##              moves and which way. Balanced teams leave it at rest.
##   "coupled"  two bodies coupled by friction (paper and book, card and coin).
##              They move together while the required acceleration is inside the
##              friction limit, and slip apart when it is not.
##   "coast"    one body already moving, slowing under a chosen surface.
##
## `first` vs `second` decides which laboratory's session opens the variant.

## The variants, in the order the design presents them.
const VARIANTS := [
	# =====================================================================
	# FIRST LAW - session 1
	# =====================================================================
	{
		"id": "mass_inertia",
		"title": "Mass and Inertia Lab",
		"lab": "first",
		"art": "cart",
		"kind": "forward",
		"mass_kg": 10.0, "mass_min_kg": 10.0, "mass_max_kg": 80.0,
		"mass_step_kg": 10.0,
		"force_n": 100.0, "force_min_n": 0.0, "force_max_n": 500.0,
		"force_label": "PUSH FORCE",
		"resistance_n": 0.0, "resistance_min_n": 0.0, "resistance_max_n": 0.0,
		"resistance_label": "",
		"formula": "a = F / m",
		"objective": "Push an empty cart and a loaded cart with the same force. "
			+ "The loaded one resists harder: 100 N on 10 kg gives 10 m/s², "
			+ "and 100 N on 80 kg gives 1.25 m/s².",
		"challenges": [
			"Push the empty cart (10 kg) with 100 N. Read the acceleration.",
			"Load it fully (80 kg) and push with the same 100 N. Compare.",
			"Brake and see how long the heavy cart takes to stop.",
		],
		# The mockup's own observation log, quoted from the approved DOCX.
		"log": [
			"Load: Empty. Push Force: 0 N.",
			"Applying 100 N force. Acceleration: 10 m/s². (High accel)",
			"Brake applied. Cart stops in 0.5 s.",
			"Load: Full. Apply 100 N force. Acceleration: 1.25 m/s². (Low accel)",
		],
		"equipment": "Laboratory cart, three 10 kg loads, a pusher and a 40 m marked track.",
		"procedure": [
			"Set the load and the push force on the sliders.",
			"Press START and read the acceleration the cart reaches.",
			"Repeat with the same force and a heavier load, and compare.",
		],
		"why": "The same push has to start more material moving when the load is heavier, so the acceleration falls as the mass rises: a = F / m.",
		"law_link": "Newton's First Law: a body stays at rest until an unbalanced force acts on it. The size of that force sets how fast the change happens.",
		"reflection": "100 N gave 10 m/s² on 10 kg and 1.25 m/s² on 80 kg. Predict the reading for 400 kg before you move the slider.",
		"source": "DOCX mockup image71.png - MASS AND INERTIA LAB",
		# Stage scale: 8 m of road on screen, so a 1.3 m cart is a cart and not a
		# 20-pixel box. See the note on `span_m` below.
		"span_m": 40.0, "vis_m": 4.0,
	},
	{
		"id": "coin_drop",
		"title": "Inertia Coin Drop Lab",
		"lab": "first",
		"art": "coin",
		"kind": "coupled",
		# The coin, alone among the coupled pairs, has nothing under it once the
		# card has gone: it falls. The book keeps its table.
		"falls": true,
		"mass_kg": 0.01, "mass_min_kg": 0.005, "mass_max_kg": 0.05,
		"mass_step_kg": 0.005,
		# The card the coin sits on. Its mass is what turns the learner's force
		# into an acceleration, so it is part of the model, not decoration.
		"pulled_mass_kg": 0.002,
		"force_n": 0.010, "force_min_n": 0.0, "force_max_n": 0.080,
		"force_label": "FLICK FORCE",
		"presets": [
			{"label": "SLOW", "force": 0.010},
			{"label": "QUICK FLICK", "force": 0.060},
		],
		"resistance_n": 0.30, "resistance_min_n": 0.10, "resistance_max_n": 0.60,
		"resistance_label": "CARD FRICTION",
		"formula": "a = F / m",
		"objective": "Flick the card. The coin is left behind and falls "
			+ "straight down, because its own inertia keeps it where it was.",
		"challenges": [
			"Set the coin to 0.01 kg and give the card a QUICK flick.",
			"Try a SLOW pull and watch the coin travel with the card.",
			"Raise the card friction and see what changes.",
		],
		# The mockup's own observation log, quoted from the approved DOCX.
		"log": [
			"Mass: Heavy. Friction: Default. Action: QUICK FLICK. Result: Coin fell straight down. Inertia successful!",
		],
		# The source's own hands-on classroom challenge, printed as three steps
		# on image15.jpg. All three step captions are quoted verbatim from that
		# mockup; the DOCX text carries none of them, so the mockup image is
		# the only place these sentences exist.
		"activity_steps": [
			"Place cardboard on glass, then place the heavy coin on top of the cardboard, directly over the opening.",
			"Flick the cardboard away with a sudden, quick horizontal force.",
			"Due to its high inertia, the heavy coin resists the horizontal motion and falls straight down into the glass.",
		],
		# The mockup's own "THE SCIENCE BEHIND THE CHALLENGE: INERTIA!" panel,
		# quoted verbatim. It is the source's explanation of the activity, and
		# it is the only place the source states WHY the coin is left behind.
		"science_note": "Objects at rest (the coin) tend to stay at rest. The coin's inertia is greater than the friction between it and the cardboard, allowing the cardboard to be removed from beneath it. Gravity then pulls the coin down.",
		"equipment": "A glass, a stiff card and a heavy coin, on a bench marked in 10 cm boxes.",
		"procedure": [
			"Set the coin's mass and the card friction.",
			"Press QUICK FLICK and watch the card, not the coin.",
			"Try SLOW pull instead and watch what the coin does.",
		],
		# No `why` here on purpose: the source PRINTS its own explanation in the
		# "THE SCIENCE BEHIND THE CHALLENGE" panel above, and an app-authored
		# second explanation beside the official one would be the thing this
		# project is careful never to do.
		"law_link": "Newton's First Law: the coin keeps the rest it already has. The card slides out because the friction between card and coin is smaller than the inertia that resists the change.",
		"reflection": "The source's own note says gravity then pulls the coin down. What would change if the bench were tilted?",
		"source": "DOCX mockup image77.png - INERTIA COIN DROP LAB",
		# A card is 30 cm long. Showing forty metres of it made the coin - which
		# is three centimetres across - sub-pixel, so the old stage drew every
		# object at one fixed size whatever it was. This experiment runs on a
		# bench: 60 cm of bench on screen, a 10 cm grid underneath it.
		"span_m": 1.5, "vis_m": 0.6,
	},
	{
		"id": "object_rest",
		"title": "Inertia Simulation Lab: Object at Rest",
		"lab": "first",
		"art": "book",
		"kind": "coupled",
		"mass_kg": 2.0, "mass_min_kg": 0.5, "mass_max_kg": 10.0,
		"mass_step_kg": 0.5,
		# A sheet of paper. See the coin-drop note: the pulled surface's mass is
		# what its own acceleration is computed from.
		"pulled_mass_kg": 0.005,
		"force_n": 2.0, "force_min_n": 0.0, "force_max_n": 15.0,
		"force_label": "PULL FORCE",
		"presets": [
			{"label": "SLOW PULL", "force": 2.0},
			{"label": "RAPID SNAP", "force": 12.0},
		],
		"resistance_n": 0.35, "resistance_min_n": 0.10, "resistance_max_n": 0.70,
		"resistance_label": "PAPER GRIP",
		"formula": "a = F / m",
		"objective": "Pull the paper slowly and the book travels with it; snap "
			+ "it away and the book stays at rest. Inertia is the difference.",
		"challenges": [
			"Press SLOW PULL. Watch the book move with the paper.",
			"Press RAPID SNAP. Watch the book stay behind.",
			"Raise the book's mass and try the rapid snap again.",
		],
		# The mockup's own observation log, quoted from the approved DOCX.
		"log": [
			"LOG: Slow force allows friction to transfer momentum. Book moves.",
			"LOG: Rapid force and large mass create high inertia. Book stays at rest.",
		],
		"equipment": "A sheet of paper and a book, on the marked bench.",
		"procedure": [
			"Set the book's mass and the paper's grip.",
			"Press SLOW PULL and watch the book travel with the paper.",
			"Press RAPID SNAP and watch the book stay where it was.",
		],
		"why": "The friction between paper and book can only give the book so much acceleration. A slow pull stays inside that limit, so the two move together; a fast snap exceeds it, the paper slides out, and the book is left to its own inertia.",
		"law_link": "Newton's First Law, in the second case: with no force able to reach it, the book at rest stays at rest.",
		"reflection": "Which slider decides whether the book comes along - the pull force, the grip, or the book's mass? Change one at a time and find out.",
		"source": "DOCX mockup image64.jpg - INERTIA SIMULATION LAB: OBJECT AT REST",
		"span_m": 2.0, "vis_m": 0.8,
	},
	{
		"id": "inertia_motion",
		"title": "Inertia in Motion Lab",
		"lab": "first",
		"art": "ball",
		"kind": "coast",
		"mass_kg": 0.5, "mass_min_kg": 0.1, "mass_max_kg": 5.0,
		"mass_step_kg": 0.1,
		"force_n": 5.0, "force_min_n": 5.0, "force_max_n": 10.0,
		"force_label": "INITIAL KICK (m/s)",
		"resistance_n": 0.6, "resistance_min_n": 0.0, "resistance_max_n": 1.2,
		"resistance_label": "SURFACE FRICTION",
		"formula": "v stays constant when F_net = 0",
		"objective": "Give the ball a kick, then change the surface. With no net "
			+ "force it coasts forever; with friction it slows down.",
		"challenges": [
			"Kick at 5 m/s on VACUUM and watch the speed read-out.",
			"Change the surface to ICE, then to CONCRETE.",
			"Explain why the ball keeps moving with no push.",
		],
		# The mockup's own observation log, quoted from the approved DOCX.
		"log": [
			"Ice selected. Initial kick 5 m/s. Friction is low. Ball and bike coasting at constant speed.",
			"Increase friction to CONCRETE to observe deceleration.",
		],
		"equipment": "A ball on a surface you can change: vacuum, ice or concrete.",
		"procedure": [
			"Set the initial kick and the surface.",
			"Press START and watch the speed read-out, not just the ball.",
			"Repeat on another surface and compare how long the speed holds.",
		],
		"why": "On vacuum the net force is zero and the speed does not change. Friction is a force, so on concrete the net force is not zero and the speed falls: the ball slows down because something is pushing on it, not because it got tired.",
		"law_link": "Newton's First Law stated positively - motion does not need a force to continue, only a force to change it.",
		"reflection": "The read-out says 'stopping distance = none' on vacuum. Explain that line in your own words.",
		"source": "DOCX mockup image54.png - INERTIA IN MOTION LAB",
		"span_m": 30.0, "vis_m": 5.0,
	},
	{
		"id": "bicycle",
		"title": "How Motion Changes on a Bicycle",
		"lab": "first",
		"art": "bike",
		"kind": "forward",
		"mass_kg": 60.0, "mass_min_kg": 40.0, "mass_max_kg": 100.0,
		"mass_step_kg": 5.0,
		"force_n": 100.0, "force_min_n": 0.0, "force_max_n": 200.0,
		"force_label": "PEDAL FORCE",
		"resistance_n": 50.0, "resistance_min_n": 0.0, "resistance_max_n": 200.0,
		"resistance_label": "FRICTION",
		"formula": "F_net = m × a",
		"objective": "Pedal, brake and change the surface. A change in speed or "
			+ "direction always needs an unbalanced net force.",
		"challenges": [
			"Match the pedal force to the friction and hold a constant speed.",
			"Pedal harder than the friction and watch the speed rise.",
			"Apply the brake and watch the net force turn negative.",
			"Change the direction with an unbalanced force.",
		],
		"equipment": "A bicycle, a brake and a surface you can change.",
		"procedure": [
			"Set the pedal force and the friction.",
			"Press START, match the two, and watch the speed hold.",
			"Apply the brake and watch the net force change sign.",
		],
		"why": "A constant speed means the pushes balance, not that nothing is happening. Any change of speed or direction has to be bought with an unbalanced force.",
		"law_link": "Newton's First Law: speeding up, slowing down or turning are all changes of motion, and each one needs an unbalanced net force.",
		"reflection": "Pedalling 100 N against 100 N of friction gives zero net force. Is the bicycle accelerating? What would you measure to be sure?",
		"source": "DOCX mockup image19.png - HOW MOTION CHANGES ON A BICYCLE",
		"span_m": 40.0, "vis_m": 5.0,
	},
	{
		"id": "tug",
		"title": "Tug-of-War Challenge",
		"lab": "first",
		"art": "tug",
		"kind": "tug",
		"mass_kg": 200.0, "mass_min_kg": 100.0, "mass_max_kg": 400.0,
		"mass_step_kg": 50.0,
		"force_n": 100.0, "force_min_n": 0.0, "force_max_n": 300.0,
		"force_label": "TEAM A PULL",
		"resistance_n": 100.0, "resistance_min_n": 0.0, "resistance_max_n": 300.0,
		"resistance_label": "TEAM B PULL",
		"formula": "F_net = F_A - F_B",
		"objective": "Two teams pull. When their pulls are equal the ribbon does "
			+ "not move; make them unequal and it accelerates.",
		"challenges": [
			"Set both teams to 100 N. Confirm the net force is zero.",
			"Raise Team A's pull and watch the ribbon move.",
			"Split the team: three members at 33.3 N each is 100 N.",
		],
		"equipment": "Two teams on one rope, with a ribbon marking the centre line.",
		"procedure": [
			"Set both pulls to 100 N and press START.",
			"Raise Team A's pull and watch the ribbon move.",
			"Swap which team is stronger and watch which way it goes.",
		],
		"why": "The ribbon moves only when the two pulls differ. Equal pulls leave a net force of zero, so nothing starts moving - and once it is moving, equal pulls keep it moving at exactly the same speed.",
		"law_link": "Forces add as vectors: F_net = F_A - F_B. Both act on the one rope, which is why only their difference survives.",
		"reflection": "Three members pulling 33.3 N each is 100 N, as the source says. Build that on the sliders and confirm the ribbon does not move.",
		"source": "DOCX mockup image78.png - SIMULATION: TUG-OF-WAR CHALLENGE",
		"span_m": 40.0, "vis_m": 40.0,
	},
	{
		"id": "sepak",
		"title": "Sepak Takraw Inertia Lab",
		"lab": "first",
		"art": "ball",
		"stage": "sepak",
		"kind": "forward",
		# A sepak takraw ball: about 0.43 kg in real play, and the kick is what
		# starts it. The inertia question is the same as everywhere else - a body
		# at rest stays at rest until a net force acts - but the sport context
		# (kick, court, sliding) is the source's own.
		"mass_kg": 0.43, "mass_min_kg": 0.2, "mass_max_kg": 0.7, "mass_step_kg": 0.05,
		"force_n": 20.0, "force_min_n": 0.0, "force_max_n": 60.0,
		"force_label": "KICK FORCE",
		"resistance_n": 0.0, "resistance_min_n": 0.0, "resistance_max_n": 5.0,
		"resistance_label": "COURT FRICTION",
		"formula": "a = F / m",
		"objective": "Kick the sepak ball from rest. Inertia resists the change "
			+ "from rest until the kick force acts; once the net force is larger "
			+ "than the opposing force, the ball accelerates.",
		"challenges": [
			"Kick the ball from rest and read the acceleration out of F = ma.",
			"Set the kick force to zero. Confirm the ball stays at rest.",
			"Raise the ball's mass and repeat the kick; compare the acceleration.",
		],
		"log": [
			"Sepak at rest. Kick Force: 0 N. Result: stays at rest.",
			"Kick Force: 20 N. Mass: 0.43 kg. Acceleration: 46.51 m/s².",
		],
		"equipment": "A sepak takraw ball of 0.43 kg, a court and a measured kick.",
		"procedure": [
			"Leave the kick at 0 N and press START: the ball stays at rest.",
			"Set a kick force and read the acceleration out of F = ma.",
			"Raise the ball's mass and repeat the same kick.",
		],
		"why": "A ball at rest has no reason to move by itself, so nothing happens until the kick supplies a net force. Once it does, the acceleration is that force divided by the mass - 20 N on 0.43 kg is 46.51 m/s².",
		"law_link": "Newton's First Law (a body at rest stays at rest without a net force), measured through Newton's Second Law (a = F / m).",
		"reflection": "The observation log prints 46.51 m/s² for a 20 N kick on 0.43 kg. Show where that number comes from before you move a slider.",
		"source": "DOCX mockup image50.png - SEPSEK INERTIA LAB",
		"span_m": 30.0, "vis_m": 2.5,
	},
	{
		"id": "basketball",
		"title": "Basketball Inertia in Motion Lab",
		"lab": "first",
		"art": "ball",
		"stage": "basketball",
		"kind": "coast",
		# The source mockup (image66) is a player sprinting and attempting a
		# sudden stop; the only horizontal force is friction, so the stopping
		# distance is v^2 / (2 a) with a = F / m. The player is the moving mass.
		"mass_kg": 70.0, "mass_min_kg": 60.0, "mass_max_kg": 90.0, "mass_step_kg": 5.0,
		"force_n": 8.0, "force_min_n": 0.0, "force_max_n": 12.0,
		"force_label": "INITIAL SPRINT (m/s)",
		# In the `coast` kind the second control is the deceleration itself
		# (m/s^2), which the source's own lab already used the same way.
		"resistance_n": 4.9, "resistance_min_n": 0.0, "resistance_max_n": 8.0,
		"resistance_label": "SURFACE FRICTION (m/s^2)",
		"formula": "v^2 = 2 a s",
		"objective": "A basketball player sprints and then brakes hard. The floor "
			+ "friction is what brings the moving body to rest; the stopping "
			+ "distance grows with the square of the speed.",
		"challenges": [
			"Set the sprint speed and the friction, then read the stopping distance.",
			"Raise the friction and confirm a shorter stopping distance.",
			"Set the friction to zero and predict what a moving body does.",
		],
		"log": [
			"Sprint: 8 m/s. Surface: CONCRETE. Friction: 4.9 m/s^2. Stops.",
		],
		"equipment": "A 70 kg player on a court whose surface friction you can set.",
		"procedure": [
			"Set the sprint speed and the surface friction.",
			"Press START and read the stopping distance off the ruler.",
			"Raise the friction and confirm the stopping distance falls.",
		],
		"why": "Friction is the only horizontal force here, so it alone sets the deceleration. The stopping distance is v² / 2a: double the speed and the distance quadruples, which is why stopping from a sprint takes so much more room than walking.",
		"law_link": "Newton's First Law: the body would hold its speed if no force acted. The floor does act, so it stops - and how fast it stops is F = ma again.",
		"reflection": "Set friction to 0 m/s² and predict the stopping distance before you press START. What does the read-out say?",
		"source": "DOCX mockup image66.png - INERTIA IN MOTION LAB",
		# The stopping distance at the default settings is v² / 2a = 6.5 m, so
		# the window has to hold the whole stop for the ruler to show it.
		"span_m": 40.0, "vis_m": 5.0,
	},
	# =====================================================================
	# SECOND LAW - session 3
	# =====================================================================
	{
		"id": "crate",
		"title": "Crate Acceleration Playground",
		"lab": "second",
		"art": "crate",
		"kind": "forward",
		"mass_kg": 50.0, "mass_min_kg": 10.0, "mass_max_kg": 100.0,
		"mass_step_kg": 5.0,
		"force_n": 200.0, "force_min_n": 0.0, "force_max_n": 500.0,
		"force_label": "PUSH (RIGHT)",
		"resistance_n": 120.0, "resistance_min_n": 0.0, "resistance_max_n": 500.0,
		"resistance_label": "PUSH (LEFT)",
		"formula": "F_net = m × a",
		"objective": "Two people push a crate in opposite directions. The net "
			+ "force is the difference: 200 N right and 120 N left leave "
			+ "80 N right, and 80 N on 50 kg gives 1.6 m/s².",
		"challenges": [
			"Set 200 N right and 120 N left. Read the acceleration.",
			"Make the two pushes equal. What happens to the crate?",
			"Double the mass and push with the same net force.",
		],
		# The mockup's own observation log, quoted from the approved DOCX.
		"log": [
			"Mass: 50 kg. Opposing Pushes: 200 N right, 120 N left.",
			"Net Force: 80 N (right).",
			"Acceleration: 1.6 m/s² (right).",
		],
		"equipment": "A 50 kg crate and two people pushing from opposite sides.",
		"procedure": [
			"Set 200 N right and 120 N left, then press START.",
			"Read the net force and the acceleration the solver reaches.",
			"Make the two pushes equal and watch what happens.",
		],
		"why": "Both pushes act on the same crate, so only their difference survives: 200 N right minus 120 N left is 80 N right, and 80 N on 50 kg is 1.6 m/s² - the value the mockup prints.",
		"law_link": "Forces on one object add: F_net = m × a. Equal pushes cancel, and the crate then behaves exactly as the First Law says it should.",
		"reflection": "Double the mass and keep the net force. The mockup's acceleration was 1.6 m/s² - what is it now, and why?",
		"source": "DOCX mockup image5.jpg - CRATE ACCELERATION PLAYGROUND",
		"span_m": 40.0, "vis_m": 5.0,
	},
	{
		"id": "car",
		"title": "Car Acceleration Playground",
		"lab": "second",
		"art": "car",
		"kind": "forward",
		"mass_kg": 1000.0, "mass_min_kg": 200.0, "mass_max_kg": 2000.0,
		"mass_step_kg": 100.0,
		# A braking car was already moving. The mockup draws it under way and
		# does not print the speed, so this is the app's documented choice.
		"start_speed_mps": 20.0,
		"force_n": 0.0, "force_min_n": 0.0, "force_max_n": 0.0,
		"force_label": "",
		"resistance_n": 4000.0, "resistance_min_n": 0.0, "resistance_max_n": 8000.0,
		"resistance_label": "BRAKING FORCE",
		"formula": "F_net = m × a",
		"objective": "A 1000 kg car brakes with 4000 N. The net force points "
			+ "backward, so the acceleration is negative: −4 m/s².",
		"challenges": [
			"Brake with 4000 N and read the negative acceleration.",
			"Half the braking force. What happens to the stopping distance?",
			"Load the car with more mass and brake again.",
		],
		# The mockup's own observation log, quoted from the approved DOCX.
		"log": [
			"Mass: 1000 kg. Braking Force: 4000 N.",
			"Net Force: -4000 N (backward).",
			"Acceleration: -4 m/s² (deceleration).",
		],
		"equipment": "A 1000 kg car, already rolling at 20 m/s, with a brake of adjustable force.",
		"procedure": [
			"Press START and let the car roll before you touch the brake.",
			"Set the braking force and read the negative acceleration.",
			"Halve the braking force and measure how far it travels.",
		],
		"why": "The brake force points backwards, so the net force and the acceleration are negative: 4000 N against 1000 kg is -4 m/s². The car keeps travelling forwards while it slows, because velocity and acceleration are different quantities.",
		"law_link": "Newton's Second Law with a negative sign: F_net and a always point the same way, even while the body is still moving the other way.",
		"reflection": "Halve the braking force and measure the stopping distance. It does not halve - explain why.",
		"source": "DOCX mockup image4.jpg - CAR ACCELERATION PLAYGROUND",
		"span_m": 40.0, "vis_m": 8.0,
	},
	{
		"id": "ball",
		"title": "Ball Acceleration Playground",
		"lab": "second",
		"art": "ball",
		"kind": "forward",
		"mass_kg": 0.4, "mass_min_kg": 0.4, "mass_max_kg": 100.0,
		"mass_step_kg": 0.1,
		"force_n": 20.0, "force_min_n": 0.0, "force_max_n": 100.0,
		"force_label": "KICK FORCE",
		"resistance_n": 0.0, "resistance_min_n": 0.0, "resistance_max_n": 20.0,
		"resistance_label": "AIR DRAG",
		"formula": "F_net = m × a",
		"objective": "A small mass takes a big acceleration: a 20 N kick on a "
			+ "0.4 kg ball gives 50 m/s².",
		"challenges": [
			"Kick the 0.4 kg ball with 20 N. Read the acceleration.",
			"Give the same kick to a heavier ball.",
			"Explain why the same force moves the light ball so much faster.",
		],
		# The mockup's own observation log, quoted from the approved DOCX.
		"log": [
			"Mass: 0.4 kg. Applied Force: 20 N.",
			"Net Force: 20 N (forward).",
			"Acceleration: 50 m/s² (speeds up).",
		],
		"equipment": "A ball you can load from 0.4 kg to 100 kg, and a measured kick.",
		"procedure": [
			"Kick the 0.4 kg ball with 20 N and read the acceleration.",
			"Give the same kick to a much heavier ball.",
			"Keep the mass and change the kick instead.",
		],
		"why": "Force and mass both set the acceleration, in opposite directions: a = F / m, so 20 N on 0.4 kg gives 50 m/s² while the same kick on 100 kg gives 0.2 m/s².",
		"law_link": "Newton's Second Law in its usual form, a = F / m.",
		"reflection": "Which changes the acceleration more - doubling the force, or halving the mass? Check both on the sliders.",
		"source": "DOCX mockup image11.jpg - BALL ACCELERATION PLAYGROUND",
		"span_m": 40.0, "vis_m": 2.5,
	},
	{
		"id": "skydive",
		"title": "Skydiving Playground",
		"lab": "second",
		"art": "skydive",
		"kind": "vertical",
		"mass_kg": 70.0, "mass_min_kg": 40.0, "mass_max_kg": 120.0,
		"mass_step_kg": 5.0,
		"force_n": 200.0, "force_min_n": 0.0, "force_max_n": 686.0,
		"force_label": "AIR RESISTANCE",
		"resistance_n": 0.0, "resistance_min_n": 0.0, "resistance_max_n": 0.0,
		"resistance_label": "",
		"formula": "F_net = W - F_air",
		"objective": "Weight pulls down, air resistance pushes up. At 70 kg the "
			+ "weight is 686 N and 200 N of drag leaves 486 N down, so "
			+ "a = 6.9 m/s².",
		"challenges": [
			"Read the weight of a 70 kg skydiver.",
			"Raise the air resistance until the net force is zero.",
			"Explain what the acceleration is at terminal velocity.",
		],
		# The mockup's own observation log, quoted from the approved DOCX.
		"log": [
			"Mass: 70 kg. Gravity: 686 N down. Air Resistance: 200 N up.",
			"Net Force: 486 N (down).",
			"Acceleration: 6.9 m/s² (down).",
		],
		"equipment": "A 70 kg skydiver with an air-resistance control.",
		"procedure": [
			"Read the weight first: 70 kg × 9.8 m/s² = 686 N.",
			"Set air resistance and read the net force and the acceleration.",
			"Raise the drag until the net force reaches zero.",
		],
		"why": "Weight pulls down and drag pushes up on the same body, so only the difference acts. 686 N down and 200 N up leave 486 N, giving 6.9 m/s² - and when the drag grows to equal the weight the acceleration is zero, which is terminal velocity: constant speed, not zero speed.",
		"law_link": "Newton's Second Law for vertical motion: F_net = W - F_air = m × a.",
		"reflection": "Set air resistance to 686 N. What is the acceleration, and is the skydiver stopped?",
		# The vertical stage falls through `FALL_HEIGHT_M`; the track and window
		# are declared anyway so every variant carries the same contract.
		"span_m": 40.0, "vis_m": 12.0,
		"source": "DOCX mockup image8.jpg - SKYDIVING PLAYGROUND",
	},
	{
		"id": "cycling",
		"title": "Cycling Playground",
		"lab": "second",
		"art": "bike",
		"kind": "forward",
		"mass_kg": 60.0, "mass_min_kg": 40.0, "mass_max_kg": 100.0,
		"mass_step_kg": 5.0,
		"force_n": 80.0, "force_min_n": 0.0, "force_max_n": 200.0,
		"force_label": "PEDALLING FORCE",
		"resistance_n": 80.0, "resistance_min_n": 0.0, "resistance_max_n": 200.0,
		"resistance_label": "RESISTANCE",
		"formula": "F_net = m × a",
		"objective": "A cyclist pedalling with 80 N against 80 N of resistance "
			+ "has zero net force, so the acceleration is zero and the speed "
			+ "stays constant.",
		"challenges": [
			"Balance 80 N of pedalling against 80 N of resistance.",
			"Raise the pedalling force and read the acceleration.",
			"Explain why constant speed is not the same as zero force.",
		],
		# The mockup's own observation log, quoted from the approved DOCX.
		"log": [
			"Mass: 60 kg. Pedaling Force: 80 N forward. Resistance: 80 N backward.",
			"Net Force: 0 N (balanced).",
			"Acceleration: 0 m/s² (constant speed).",
		],
		"equipment": "A 60 kg bicycle with pedalling force and resistance set independently.",
		"procedure": [
			"Set 80 N of pedalling against 80 N of resistance and start.",
			"Read the net force and the acceleration together.",
			"Raise the pedalling force and watch the speed climb.",
		],
		"why": "Two forces of equal size in opposite directions leave nothing over: the net force is 0 N, so the acceleration is 0 m/s² and the speed stays where it is.",
		"law_link": "Balanced forces: F_net = 0 gives a = 0, which is the First Law's case of uniform motion in a straight line.",
		"reflection": "Constant speed does not mean no forces. Name the two forces that are balancing each other here.",
		"source": "DOCX mockup image10.jpg - CYCLING PLAYGROUND",
		"span_m": 40.0, "vis_m": 5.0,
	},
	{
		"id": "circular",
		"title": "Circular Motion Playground",
		"lab": "second",
		"art": "circular",
		"kind": "circular",
		"mass_kg": 800.0, "mass_min_kg": 200.0, "mass_max_kg": 2000.0,
		"mass_step_kg": 100.0,
		"force_n": 4000.0, "force_min_n": 0.0, "force_max_n": 8000.0,
		"force_label": "CENTRIPETAL FORCE",
		"resistance_n": 0.0, "resistance_min_n": 0.0, "resistance_max_n": 0.0,
		"resistance_label": "",
		"formula": "a = F / m = v² / r",
		"objective": "A 800 kg car turns a curve with 4000 N of centripetal "
			+ "force. Its speed stays constant but its direction changes, so "
			+ "a = 5.0 m/s² toward the centre.",
		"challenges": [
			"Read the acceleration for 4000 N on 800 kg.",
			"Explain why the speed does not change but the velocity does.",
			"Raise the mass and keep the force: what happens to a?",
		],
		# The mockup's own observation log, quoted from the approved DOCX.
		"log": [
			"Mass: 800 kg. Net Force: 4000 N (toward center).",
			"Acceleration: 5.0 m/s² (toward center, change in direction).",
		],
		"equipment": "An 800 kg car on a curve of 50 m radius, with a measured centripetal force.",
		"procedure": [
			"Set the centripetal force and press START.",
			"Read a = F / m and the speed the solver derives from it.",
			"Raise the mass with the force unchanged and compare.",
		],
		"why": "The force points at the centre, so it changes the direction of travel without changing the speed. The body is accelerating even though the speed never moves - acceleration is the rate of change of velocity, and velocity includes direction.",
		"law_link": "Newton's Second Law, a = F / m, applied across the curve; the same acceleration also equals v² / r.",
		"reflection": "The speed stays constant while the velocity does not. Say precisely what is changing every second.",
		# The plan view carries a fixed 50 m orbit; the track and window are
		# declared anyway so every variant carries the same contract.
		"span_m": 40.0, "vis_m": 12.0,
		"source": "DOCX mockup image12.jpg - CIRCULAR MOTION PLAYGROUND",
	},
	{
		"id": "tennis",
		"title": "Hitting the Tennis Ball",
		# The source prints this mockup inside Session 2's SIMULATION row
		# (unbalanced forces), not Session 3's. Grouping it with the First Law
		# is what makes it reachable from the session that actually assigns it.
		"lab": "first",
		"art": "tennis",
		"kind": "impulse",
		"mass_kg": 0.06, "mass_min_kg": 0.05, "mass_max_kg": 0.10,
		"mass_step_kg": 0.01,
		"force_n": 120.0, "force_min_n": 20.0, "force_max_n": 400.0,
		"force_label": "RACKET SWING FORCE",
		"resistance_n": 30.0, "resistance_min_n": 0.0, "resistance_max_n": 90.0,
		"resistance_label": "SWING ANGLE (degrees)",
		"formula": "Δv = F × t / m",
		"objective": "The racket hits the ball off-centre. The unbalanced force "
			+ "changes the ball's direction, not just its speed.",
		"challenges": [
			"Swing with a 30° angle and watch the path bend.",
			"Set the swing force to zero. Does the path change?",
			"Explain why a change of direction needs an external force.",
		],
		"equipment": "A 60 g tennis ball and a racket whose swing force and angle you set.",
		"procedure": [
			"Set the swing force and a 30° angle, then press START.",
			"Watch the path bend and the velocity change direction.",
			"Set the swing force to 0 N and run it again.",
		],
		"why": "The racket pushes the ball for about four thousandths of a second. That brief contact is still a force, and it changes the ball's velocity by F × t / m along the swing - which is why the path bends instead of only getting faster.",
		"law_link": "An unbalanced force changes velocity: the Second Law applied over a very short contact time, which is what an impulse is.",
		"reflection": "Set the angle to 0°. What happens to the sideways part of the motion, and what does that tell you about where the change came from?",
		"source": "DOCX mockup image63.png - HITTING THE TENNIS BALL",
		# The court view maps the run across `span_m` metres of baseline.
		"span_m": 12.0, "vis_m": 12.0,
	},
]

## The variants a laboratory offers. `lab` is "first" or "second".
static func for_lab(lab: String) -> Array:
	var out: Array = []
	for v in VARIANTS:
		if str((v as Dictionary).get("lab", "")) == lab:
			out.append((v as Dictionary).duplicate(true))
	return out

## The variant with this id, or {}.
static func by_id(id: String) -> Dictionary:
	for v in VARIANTS:
		if str((v as Dictionary).get("id", "")) == id:
			return (v as Dictionary).duplicate(true)
	return {}

## The variant a laboratory opens on.
##
## The FIRST-LAW laboratory opens on the least surprising of its variants; the
## SECOND-LAW laboratory opens on the crate, because the crate carries the
## clearest worked example in the design (two opposing pushes and a net force
## that is visibly the difference).
static func default_index_for_lab(lab: String) -> int:
	match lab:
		"second":
			var list: Array = for_lab(lab)
			for i in list.size():
				if str((list[i] as Dictionary).get("id", "")) == "crate":
					return i
			return 0
		_:
			return 0
