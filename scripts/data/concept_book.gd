class_name ConceptBook
extends RefCounted

## Local "Concept of the Day" content and its deterministic daily rotation.
##
## ## The shipped pool IS the official pool
##
## `data/word_of_day/concepts.json` ships the 57 official concept-of-the-day
## entries extracted from the curriculum document, and `load_all()` reads that
## file. Nothing generates that file.
##
## ## There is no generated fallback, and there must not be one
##
## The older taxonomy generator (`QUANTITIES` x `CONTEXTS`) is still in this file
## as a historical record, but it is NOT a fallback any more and it can never
## write the shipped pool.
##
## It used to be both, and both were wrong:
##
##   - On a broken install (the bundle missing or unparseable) `load_all()`
##     fell back to the generator, so the Concept of the Day showed GENERATED
##     text - invented examples such as "a worker lifting a crate" - on the one
##     screen every learner sees before choosing a law. Generated text on a
##     curriculum screen is not a degradation, it is a false statement.
##   - `write_json()` wrote that same generated pool OVER
##     `data/word_of_day/concepts.json`, so running the old
##     `--build-concepts` tool replaced the official 57 entries with invented
##     ones. The content audit would catch it, but the hazard should not exist
##     at all.
##
## So: a missing or unparseable pool now yields an EMPTY pool, and the Concept
## of the Day screen says the concept is unavailable and moves on. An honest
## gap beats an invented lesson.
##
## ## Determinism
##
## The day index comes from the calendar date, never from a random source, so
## the same date always yields the same concept with no server and no saved
## state. The offset into the pool is a stride COPRIME with the pool size, so
## walking the pool by that stride visits every entry exactly once before
## repeating: it feels arbitrary to the learner but never repeats early.

const JSON_PATH := "res://data/word_of_day/concepts.json"
## Day 0 of the rotation. Fixed and arbitrary, so the mapping is stable.
const EPOCH_Y := 2020

## Physics quantities. `insight_*` is folded into the definition with the
## context substituted for {ctx}, which is what makes each entry's text
## specific rather than a repeated sentence.
const QUANTITIES := [
	{"id": "inertia", "term_en": "Inertia", "term_tl": "Pagkakagalang",
		"def_en": "Inertia is an object's resistance to any change in its motion.",
		"def_tl": "Ang inertia ay ang paglaban ng isang bagay sa pagbabago ng kanyang galaw.",
		"insight_en": "In {ctx}, that resistance is exactly what {effect}.",
		"insight_tl": "Sa {ctx}, ang paglaban na iyon ay {effect_tl}."},
	{"id": "force", "term_en": "Force", "term_tl": "Pwersa",
		"def_en": "A force is a push or a pull that can change an object's motion.",
		"def_tl": "Ang pwersa ay pagtulak o paghila na maaaring magbago ng galaw.",
		"insight_en": "In {ctx}, a force is involved whenever {effect}.",
		"insight_tl": "Sa {ctx}, may pwersa tuwing {effect_tl}."},
	{"id": "net_force", "term_en": "Net Force", "term_tl": "Resultant na Pwersa",
		"def_en": "Net force is the single combined push or pull from all the forces acting at once.",
		"def_tl": "Ang resultant na pwersa ay ang pinagsamang tulak o hila ng lahat ng puwersa.",
		"insight_en": "In {ctx}, the net force decides whether {effect}.",
		"insight_tl": "Sa {ctx}, ang resultant ang nagpapasiya kung {effect_tl}."},
	{"id": "acceleration", "term_en": "Acceleration", "term_tl": "Pagpapangyari",
		"def_en": "Acceleration is how quickly velocity changes each second.",
		"def_tl": "Ang pagpapangyari ay kung gaano kabilis nagbabago ang bilis bawat segundo.",
		"insight_en": "In {ctx}, the acceleration is what makes {effect}.",
		"insight_tl": "Sa {ctx}, ang pagpapangyari ang nagpapalaki sa {effect_tl}."},
	{"id": "mass", "term_en": "Mass", "term_tl": "Massa",
		"def_en": "Mass is how much matter an object contains, and it resists being accelerated.",
		"def_tl": "Ang masa ay dami ng materya ng isang bagay, at ito ang lumalaban sa pagpapangyari.",
		"insight_en": "In {ctx}, the mass involved is what makes {effect}.",
		"insight_tl": "Sa {ctx}, ang masa ang nagpapalaki sa {effect_tl}."},
	{"id": "weight", "term_en": "Weight", "term_tl": "Timbang",
		"def_en": "Weight is the gravitational force pulling an object toward the ground.",
		"def_tl": "Ang timbang ay ang puwersang pansalang-pataas sa lupa.",
		"insight_en": "In {ctx}, the weight acting is what makes {effect}.",
		"insight_tl": "Sa {ctx}, ang timbang ang nagpapalaki sa {effect_tl}."},
	{"id": "velocity", "term_en": "Velocity", "term_tl": "Bilis at Direksiyon",
		"def_en": "Velocity says how fast something moves and in which direction.",
		"def_tl": "Ang bilis at direksiyon ay nagsasaad kung gaano kabilis at saan gumagalaw.",
		"insight_en": "In {ctx}, the velocity is what makes {effect}.",
		"insight_tl": "Sa {ctx}, ang bilis at direksiyon ang nagpapalaki sa {effect_tl}."},
	{"id": "speed", "term_en": "Speed", "term_tl": "Bilis",
		"def_en": "Speed is how fast something moves, with no direction attached.",
		"def_tl": "Ang bilis ay kung gaano kabilis gumagalaw, walang direksiyon.",
		"insight_en": "In {ctx}, the speed reached is what makes {effect}.",
		"insight_tl": "Sa {ctx}, ang bilis na natatamo ang nagpapalaki sa {effect_tl}."},
	{"id": "momentum", "term_en": "Momentum", "term_tl": "Momentum",
		"def_en": "Momentum is mass multiplied by velocity, so a heavy fast thing is hard to stop.",
		"def_tl": "Ang momentum ay masa times bilis, kaya mahirap itong ihinto.",
		"insight_en": "In {ctx}, the momentum carried is what makes {effect}.",
		"insight_tl": "Sa {ctx}, ang momentum na dala ang nagpapalaki sa {effect_tl}."},
	{"id": "friction", "term_en": "Friction", "term_tl": "Friction",
		"def_en": "Friction is a force that opposes sliding motion between surfaces.",
		"def_tl": "Ang friction ay puwersang tumutol sa pagdulas ng mga ibabaw.",
		"insight_en": "In {ctx}, friction acts so that {effect}.",
		"insight_tl": "Sa {ctx}, ang friction ay {effect_tl}."},
	{"id": "equilibrium", "term_en": "Equilibrium", "term_tl": "Equilibrium",
		"def_en": "An object is in equilibrium when the forces on it balance and it stays still.",
		"def_tl": "Equilibrium ang estado kapag balanse ang mga puwersa at nananatiling nakapirmi.",
		"insight_en": "In {ctx}, equilibrium means {effect}.",
		"insight_tl": "Sa {ctx}, ang equilibrium ay {effect_tl}."},
	{"id": "action_reaction", "term_en": "Action and Reaction", "term_tl": "Aksyon at Reaksyon",
		"def_en": "Every push is matched by an equal push in the opposite direction, on another object.",
		"def_tl": "Bawat tulok ay may katumbas na tulok sa kabaligtaran, sa ibang bagay.",
		"insight_en": "In {ctx}, the pair acts so that {effect}.",
		"insight_tl": "Sa {ctx}, ang pares ay {effect_tl}."},
	{"id": "newton_first", "term_en": "Newton's First Law", "term_tl": "Unang Batas ni Newton",
		"def_en": "An object keeps doing what it is doing unless a net force acts on it.",
		"def_tl": "Magpapatuloy ang isang bagay sa ginagawa nito hangga't walang resultant na puwersa.",
		"insight_en": "In {ctx}, the first law explains why {effect}.",
		"insight_tl": "Sa {ctx}, ang unang batas ay {effect_tl}."},
	{"id": "newton_second", "term_en": "Newton's Second Law", "term_tl": "Ikalawang Batas ni Newton",
		"def_en": "The acceleration of an object depends on force and mass: a = F/m.",
		"def_tl": "Nakadepende ang pagpapangyari sa puwersa at masa: a = F/m.",
		"insight_en": "In {ctx}, the second law means {effect}.",
		"insight_tl": "Sa {ctx}, ang ikalawang batas ay {effect_tl}."},
	{"id": "newton_third", "term_en": "Newton's Third Law", "term_tl": "Ikatlong Batas ni Newton",
		"def_en": "Forces always come in equal and opposite pairs acting on different objects.",
		"def_tl": "Puwersa ay palaging magkapantig at magkasalungat sa magkaibang bagay.",
		"insight_en": "In {ctx}, the third law shows that {effect}.",
		"insight_tl": "Sa {ctx}, ang ikatlong batas ay {effect_tl}."},
	{"id": "distance", "term_en": "Distance", "term_tl": "Distansya",
		"def_en": "Distance is the total length of the path an object travels.",
		"def_tl": "Ang distansya ay ang kabuuang haba ng landas na pinunturan.",
		"insight_en": "In {ctx}, the distance covered is what {effect}.",
		"insight_tl": "Sa {ctx}, ang distansyang nalakbay ay {effect_tl}."},
	{"id": "displacement", "term_en": "Displacement", "term_tl": "Displasyon",
		"def_en": "Displacement is the straight line from start to finish, with direction.",
		"def_tl": "Ang displasyon ay ang tuwid na linya mula simula hanggang dulo, may direksiyon.",
		"insight_en": "In {ctx}, the displacement is what {effect}.",
		"insight_tl": "Sa {ctx}, ang displasyon ay {effect_tl}."},
	{"id": "normal_force", "term_en": "Normal Force", "term_tl": "Normal na Pwersa",
		"def_en": "A surface pushes back on anything resting on it, perpendicular to the surface.",
		"def_tl": "Pinipilit ng ibabaw ang nasa ibabaw nito, na patayo sa ibabaw.",
		"insight_en": "In {ctx}, the normal force ensures {effect}.",
		"insight_tl": "Sa {ctx}, ang normal na pwersa ay {effect_tl}."},
	{"id": "tension", "term_en": "Tension", "term_tl": "Tensyon",
		"def_en": "Tension is the pulling force a taut rope or cable carries.",
		"def_tl": "Ang tensyon ay ang hila sa isang matigas na lubid o cable.",
		"insight_en": "In {ctx}, the tension in the rope is what {effect}.",
		"insight_tl": "Sa {ctx}, ang tensyon ang {effect_tl}."},
	{"id": "air_resistance", "term_en": "Air Resistance", "term_tl": "Resistensya ng Hangin",
		"def_en": "Air resistance is the drag of the air slowing a body moving through it.",
		"def_tl": "Ang resistensya ng hangin ay ang pagbagal ng hangin sa gumagalaw na bagay.",
		"insight_en": "In {ctx}, air resistance means {effect}.",
		"insight_tl": "Sa {ctx}, ang resistensya ng hangin ay {effect_tl}."},
	{"id": "gravity", "term_en": "Gravitational Force", "term_tl": "Puwersang Pansalang-Pataas",
		"def_en": "Every object pulls every other object toward itself.",
		"def_tl": "Bawat bagay ay hinihila ang bawat iba sa sarili nito.",
		"insight_en": "In {ctx}, gravity is what makes {effect}.",
		"insight_tl": "Sa {ctx}, ang pansalang-pataas ang nagpapalaki sa {effect_tl}."},
	{"id": "impulse", "term_en": "Impulse", "term_tl": "Impulso",
		"def_en": "Impulse is force multiplied by the time it acts, which changes momentum.",
		"def_tl": "Ang impulso ay puwersa times oras, at ito ang nagpapalit ng momentum.",
		"insight_en": "In {ctx}, the impulse delivered is what {effect}.",
		"insight_tl": "Sa {ctx}, ang impulso ang {effect_tl}."},
	{"id": "momentum_conservation", "term_en": "Conservation of Momentum", "term_tl": "Pag-iingat ng Momentum",
		"def_en": "In a closed system, total momentum before and after a collision is the same.",
		"def_tl": "Sa saradong sistema, magkapareho ang momentum bago at pagkatapos ng bangungitan.",
		"insight_en": "In {ctx}, momentum is conserved so {effect}.",
		"insight_tl": "Sa {ctx}, nananatili ang momentum kaya {effect_tl}."},
	{"id": "kinetic_energy", "term_en": "Kinetic Energy", "term_tl": "Enerhiyang Kinetiko",
		"def_en": "Kinetic energy is the energy of motion; it grows with mass and with the square of speed.",
		"def_tl": "Ang enerhiyang kinetiko ay enerhiyo ng galaw; lumalaki ito kasama ang square ng bilis.",
		"insight_en": "In {ctx}, the kinetic energy present is what {effect}.",
		"insight_tl": "Sa {ctx}, ang enerhiyang kinetiko ay {effect_tl}."},
	{"id": "work", "term_en": "Work", "term_tl": "Gawa",
		"def_en": "Work is done when a force moves an object through a distance.",
		"def_tl": "May gawa kapag pumilit ang puwersa sa isang bagay sa isang distansya.",
		"insight_en": "In {ctx}, the work done is what {effect}.",
		"insight_tl": "Sa {ctx}, ang gawa ay {effect_tl}."},
	{"id": "power", "term_en": "Power", "term_tl": "Power",
		"def_en": "Power is the rate of doing work, measured in watts.",
		"def_tl": "Ang power ay ang bilis ng paggawa, sinusukat sa watt.",
		"insight_en": "In {ctx}, the power involved is what {effect}.",
		"insight_tl": "Sa {ctx}, ang power ay {effect_tl}."},
	{"id": "pressure", "term_en": "Pressure", "term_tl": "Presyon",
		"def_en": "Pressure is force spread over an area.",
		"def_tl": "Ang presyon ay puwersang nakakalat sa isang lugar.",
		"insight_en": "In {ctx}, the pressure produced is what {effect}.",
		"insight_tl": "Sa {ctx}, ang presyon ay {effect_tl}."},
	{"id": "density", "term_en": "Density", "term_tl": "Densidad",
		"def_en": "Density is mass packed into each unit of volume.",
		"def_tl": "Ang densidad ay masa na siksik sa bawat yunit ng lakas.",
		"insight_en": "In {ctx}, the density is what makes {effect}.",
		"insight_tl": "Sa {ctx}, ang densidad ang {effect_tl}."},
	{"id": "buoyancy", "term_en": "Buoyancy", "term_tl": "Paglulutang",
		"def_en": "Buoyancy is the upward push a fluid gives to an object in it.",
		"def_tl": "Ang paglulutang ay ang tulak na pababa mula sa fluid.",
		"insight_en": "In {ctx}, buoyancy acts so that {effect}.",
		"insight_tl": "Sa {ctx}, ang paglulutang ay {effect_tl}."},
	{"id": "terminal_velocity", "term_en": "Terminal Velocity", "term_tl": "Terminal na Bilis",
		"def_en": "Terminal velocity is the speed at which drag exactly balances gravity.",
		"def_tl": "Ang terminal na bilis ay ang bilis kung kumbal ang drag at pansalang-pataas.",
		"insight_en": "In {ctx}, terminal velocity is reached when {effect}.",
		"insight_tl": "Sa {ctx}, ang terminal na bilis ay {effect_tl}."},
	{"id": "projectile_motion", "term_en": "Projectile Motion", "term_tl": "Galaw ng Bal Projectiles",
		"def_en": "A projectile follows a curved path because its velocity has two parts.",
		"def_tl": "Sumusunod ang projectile sa isang kurba dahil dalawang bahagi ang bilis nito.",
		"insight_en": "In {ctx}, projectile motion appears as {effect}.",
		"insight_tl": "Sa {ctx}, ang galaw ng bal projectiles ay {effect_tl}."},
	{"id": "circular_motion", "term_en": "Circular Motion", "term_tl": "Bilog na Galaw",
		"def_en": "In circular motion the direction changes every moment, so there is always acceleration.",
		"def_tl": "Sa bilog na galaw, palaging nagbabago ang direksiyon kaya may pagpapangyari.",
		"insight_en": "In {ctx}, circular motion means {effect}.",
		"insight_tl": "Sa {ctx}, ang bilog na galaw ay {effect_tl}."},
	{"id": "leverage", "term_en": "Leverage", "term_tl": "Leverage",
		"def_en": "Leverage means a small force far from a pivot produces a large turning effect.",
		"def_tl": "Ang leverage ay maliit na puwersa sa malayo sa axle na malaking epekto.",
		"insight_en": "In {ctx}, leverage means {effect}.",
		"insight_tl": "Sa {ctx}, ang leverage ay {effect_tl}."},
	{"id": "vector", "term_en": "Vector", "term_tl": "Vektor",
		"def_en": "A vector carries both a size and a direction, so it fully describes a motion.",
		"def_tl": "Ang vektor ay may laki at direksiyon, kaya ganap na naglalarawan sa galaw.",
		"insight_en": "In {ctx}, the vector involved shows both size and direction, so {effect}.",
		"insight_tl": "Sa {ctx}, ang vektor ay nagpapakita ng laki at direksiyon kaya {effect_tl}."},
]

## Real situations. `eg_*` is the concrete example for this quantity here.
const CONTEXTS := [
	{"id": "bus_braking", "en": "a city bus braking hard",
		"tl": "isang bus na magaspang na nagpepera",
		"eg_en": "the bus's own mass resists the change in speed",
		"eg_tl": "lumalaban ang sariling masa ng bus sa pagbabago ng bilis"},
	{"id": "passenger_lurch", "en": "a standing passenger lurching forward",
		"tl": "isang nakatayong pasyero na humilig pasulong",
		"eg_en": "the body keeps its forward speed while the bus drops below it",
		"eg_tl": "nananatili ang pasulong na bilis ng katawan habang bumababa na ang bus"},
	{"id": "skateboard_push", "en": "a student pushing off a skateboard",
		"tl": "isang mag-aaral na nagtutulak sa skateboard",
		"eg_en": "the push backwards on the ground is what moves the board forwards",
		"eg_tl": "ang tulak sa lupa na pabalik ang nagpapagalaw ng board na pasulong"},
	{"id": "kicking_ball", "en": "a football being kicked",
		"tl": "isang sapat na kinick",
		"eg_en": "the boot's force acts only over the short time of contact",
		"eg_tl": "ang puwersa ng sapat ay gumagana lamang sa maikling oras ng contact"},
	{"id": "throwing_ball", "en": "a ball thrown across a field",
		"tl": "isang bola na itinapon sa bukid",
		"eg_en": "the thrower's muscles supply the force during the throwing motion",
		"eg_tl": "ang kalamitan ng nagtapon ang nagbibigay ng puwersa habang nagtatapon"},
	{"id": "sliding_box", "en": "a box sliding across a floor",
		"tl": "isang kahon na dumudulas sa sahig",
		"eg_en": "floor friction steadily removes speed from the box",
		"eg_tl": "ang friction ng sahig ay unti-unting nag-aalis ng bilis"},
	{"id": "cart_ramp", "en": "a loaded cart rolling down a ramp",
		"tl": "isang cart na may laman na bumababa sa ramp",
		"eg_en": "the steepness of the ramp sets how large the pulling force is",
		"eg_tl": "ang hugis ng ramp ang nagtatakda sa laki ng hila"},
	{"id": "two_carts", "en": "two carts colliding on a track",
		"tl": "dalawang cart na nagbabangga sa isang track",
		"eg_en": "the exchange stays equal and opposite whatever the masses are",
		"eg_tl": "magkapantig at magkasalungat ang palitan anuman ang mga masa"},
	{"id": "cyclist", "en": "a cyclist climbing a hill",
		"tl": "isang siklista na umaakyat sa bundok",
		"eg_en": "the gradient of the hill adds to the effort of each pedal stroke",
		"eg_tl": "ang higpit ng bundok ay nagdaragdag sa kailangang lakas bawat i pedal"},
	{"id": "falling_object", "en": "a ball dropped from a height",
		"tl": "isang bolang ibinaba mula sa mataas",
		"eg_en": "the drop speeds up by the same amount every second",
		"eg_tl": "lalo nang mabilis ang pagbagsak sa bawat segundo"},
	{"id": "jumping", "en": "a jumper leaving the ground",
		"tl": "isang lumulaktaw na umaalis sa lupa",
		"eg_en": "the legs push down and the ground pushes the jumper up",
		"eg_tl": "pusod ang mga binti sa lupa at pusod ito pabalik"},
	{"id": "swimmer", "en": "a swimmer pushing through water",
		"tl": "isang swimmer na lumalakad sa tubig",
		"eg_en": "water resists the motion far more than air would",
		"eg_tl": "mas malakas ang resistensya ng tubig kaysa hangin"},
	{"id": "boat", "en": "a boat moving across a lake",
		"tl": "isang bangka sa isang lawa",
		"eg_en": "the water carries part of the weight, so less needs supporting",
		"eg_tl": "bahagi ng timbang ang dala ng tubig kaya kailangan lamang suportahan ang natitira"},
	{"id": "lifting_crate", "en": "a worker lifting a crate",
		"tl": "isang manggagawa na nag-aalsa ng kahon",
		"eg_en": "lifting slowly lowers the force needed for the same job",
		"eg_tl": "ang dahan-dahang pag-aalsa ay nagbababa ng kailangang lakas"},
	{"id": "pendulum", "en": "a pendulum swinging back and forth",
		"tl": "isang pendulum na lumalakad pabalik",
		"eg_en": "the motion fades only because of resistance in the pivot",
		"eg_tl": "dahan-dahang humihina ang galaw dahil lang sa resistensya sa axle"},
	{"id": "swing", "en": "a child on a playground swing",
		"tl": "isang bata sa playground swing",
		"eg_en": "the highest point of the arc needs the greatest speed",
		"eg_tl": "ang pinakamataas na bahagi ng landas ang nangangailangan ng pinakamabilis na bilis"},
	{"id": "helicopter", "en": "a helicopter hovering",
		"tl": "isang helicopter na naka-hover",
		"eg_en": "upward lift must exactly cancel the weight pulling it down",
		"eg_tl": "ang paitaas na lift ay kailangang eksaktong kanselahin ang timbang"},
	{"id": "rocket", "en": "a rocket accelerating upward",
		"tl": "isang rocket na umaakyat",
		"eg_en": "thrust has to exceed weight before any rise is seen",
		"eg_tl": "kailangang higit sa timbang ang thrust bago makita ang pag-angat"},
	{"id": "rainfall", "en": "rain falling to the ground",
		"tl": "ulan na bumabagsak sa lupa",
		"eg_en": "each drop settles where air resistance balances its weight",
		"eg_tl": "bawat patak ay tumitigil kung saan kumakain ang resistensya at timbang"},
	{"id": "table_books", "en": "books stacked on a table",
		"tl": "mga aklat na nakapila sa mesa",
		"eg_en": "the lower shelf carries the combined weight of everything above",
		"eg_tl": "ang ibabang shelf ay nagdadala ng kabuuang timbang ng lahat sa itaas"},
	{"id": "ladder", "en": "a ladder leaning on a wall",
		"tl": "isang hagdan na nakasandal sa pader",
		"eg_en": "the angle decides whether the base slides or the top slips",
		"eg_tl": "ang angle ang nagpapasiya kung ang ibaba ay magse-slide o ang itaas ay magse-slip"},
	{"id": "rope_tug", "en": "a tug of war between two teams",
		"tl": "isang tug-of-war sa pagitan ng dalawang team",
		"eg_en": "the winning side is the one whose rope tension stays higher",
		"eg_tl": "ang nanalo ay ang team na mas mataas ang tensyon ng lubid"},
	{"id": "conveyor", "en": "a conveyor belt moving parcels",
		"tl": "isang conveyor na nagagalaw ng mga balyo",
		"eg_en": "the belt's friction is what carries the parcel along with it",
		"eg_tl": "ang friction ng belt ang nagdadala ng balyo kasama nito"},
	{"id": "bicycle_brakes", "en": "bicycle brakes squeezing a wheel",
		"tl": "prenas ng bisikleta na nagsisqueeze sa gulong",
		"eg_en": "a longer squeeze spreads the same force over more time",
		"eg_tl": "ang mas mahabang pag-squeeze ay ikinakalat ang puwersa sa mas mahabang oras"},
	{"id": "boat_anchor", "en": "a boat pulling against its anchor",
		"tl": "isang bangka na humihila sa kanyang anchor",
		"eg_en": "the chain's tension balances the pull of the water on the hull",
		"eg_tl": "ang tensyon ng kadena ang bumabalanse sa hila ng tubig sa katawan"},
	{"id": "stair_climb", "en": "a person climbing a flight of stairs",
		"tl": "isang tao na umaakyat sa hagdan",
		"eg_en": "the work done depends on the height lifted, not on the path",
		"eg_tl": "ang gawa ay nakadepende sa taas na itinataas, hindi sa landas"},
	{"id": "coin_table", "en": "a coin slid across a table",
		"tl": "isang barya na dinudulas sa mesa",
		"eg_en": "it slows at a steady rate set by friction, not by its own choice",
		"eg_tl": "tumitigil ito sa tuluy-tuloy na bilis na itinatakda ng friction"},
	{"id": "spray_can", "en": "spray paint leaving a can",
		"tl": "sprey na umaalis sa lata",
		"eg_en": "the paint and the can recoil away from each other",
		"eg_tl": "magkasalungat ang paggalaw ng kulay at ng lata"},
	{"id": "shuttlecock", "en": "a shuttlecock hit in badminton",
		"tl": "isang shuttlecock na tinama sa badminton",
		"eg_en": "its wide light feathers make it slow down sharply",
		"eg_tl": "ang malalaking mababang balahib ay nagpapatuloy itong bumagal"},
	{"id": "springboard", "en": "a diver on a springboard",
		"tl": "isang swimmer sa springboard",
		"eg_en": "the board stores energy and returns it as upward motion",
		"eg_tl": "iniimbak ng board ang enerhiya at ibinabalik ito bilang galaw na pataas"},
]

## Builds every entry of the OLD generated taxonomy. Deterministic and
## order-stable.
##
## ## This is NOT the shipped pool and it must never become it
##
## The shipped pool is the official one, extracted from the curriculum document
## into `data/word_of_day/concepts.json`. This cross product of two
## hand-authored tables is a historical artefact. It is kept here so the history
## of the placeholder bug stays readable, and it is used by NOTHING in the
## shipped app: `load_all()` does not fall back to it, and `write_json()`
## refuses to write it over the official file.
##
## Do not wire it back in. Generated text on the Concept of the Day is invented
## curriculum, and a learner cannot tell it from the real thing.
static func build_all() -> Array:
	var out: Array = []
	for q in QUANTITIES:
		for c in CONTEXTS:
			# ## The definition is the quantity's OWN definition, and nothing else
			#
			# This used to append the quantity's `insight_*` template with `{ctx}`
			# substituted. That template also ends in `{effect}`, which nothing has
			# ever supplied, and the context table holds a whole clause rather than
			# the verb phrase the slot wanted - so there was no substitution that
			# produced a grammatical sentence, and the raw template shipped. It
			# reached a learner: the Home Concept of the Day card read "In a worker
			# lifting a crate, the pair acts so that [effect]."
			#
			# The context's contribution is not lost, it is simply carried by
			# `example_*`, which is already written per situation and already
			# grammatical. Entries stay unique because the pool is keyed on the
			# definition AND the example together, and only the second varies with
			# the context - which is what it is for.
			out.append({
				"id": "%s__%s" % [q["id"], c["id"]],
				"term_en": q["term_en"],
				"term_tl": q["term_tl"],
				"definition_en": str(q["def_en"]),
				"definition_tl": str(q["def_tl"]),
				"example_en": str(c["eg_en"]),
				"example_tl": str(c["eg_tl"]),
				"illustration": str(q["id"]),
				"quantity": str(q["id"]),
				"context": str(c["id"]),
			})
	return out

## REFUSES to write the pool. The official pool is extracted from the
## curriculum document, not generated, so there is nothing legitimate for this
## to write.
##
## It used to overwrite `data/word_of_day/concepts.json` with the generated
## taxonomy, which meant a single `--build-concepts` run replaced 57 official
## entries with invented ones. The function is kept so that the old tool fails
## LOUDLY instead of quietly doing the wrong thing.
static func write_json(path: String = JSON_PATH) -> bool:
	push_warning("ConceptBook.write_json() refuses to write the official "
		+ "concept pool: it is extracted from the curriculum document, not "
		+ "generated. Refused path: %s" % path)
	return false

## Loads the shipped pool.
##
## ## Why the pool is cached
##
## `concepts.json` holds the official pool and is re-parsed on EVERY call unless
## cached. `concept_for_date()` calls `load_all()`, so before the cache every
## visit to the Concept of the Day paid a disk read plus a full JSON parse, and
## every repeat visit paid it again. The parsed result was thrown away
## immediately afterwards.
##
## The pool is immutable for the lifetime of the process: it is a bundled,
## read-only data file with no writer at all. So it is held in a static and
## parsed at most once.
##
## ## A missing pool is an empty pool, not a generated one
##
## A broken install used to fall back to `build_all()` and show invented
## concepts. It now returns an empty pool, and the Concept of the Day screen
## says the concept is unavailable and moves on to Select Laws.
static var _pool: Array = []
## Whether the pool has been read. A separate flag because an EMPTY pool is a
## legitimate result (a broken install), and without it every call would go
## back to the disk to fail again.
static var _loaded: bool = false

static func load_all() -> Array:
	if _loaded:
		return _pool
	_loaded = true
	if FileAccess.file_exists(JSON_PATH):
		var parsed: Variant = JSON.parse_string(
			FileAccess.get_file_as_string(JSON_PATH))
		if parsed is Array and not (parsed as Array).is_empty():
			_pool = parsed as Array
			return _pool
	# A missing or unparseable bundle produces an EMPTY pool. It used to fall
	# back to the generated taxonomy, which put invented concepts on the one
	# screen every learner sees before choosing a law. The screen handles an
	# empty pool: it says the concept is unavailable and moves on.
	push_warning("ConceptBook: the official concept pool could not be read "
		+ "from %s. Showing no concept rather than an invented one." % JSON_PATH)
	_pool = []
	return _pool

## Drops the cached pool. Only for tests that rewrite the file; production
## never needs it.
static func clear_cache() -> void:
	_pool = []
	_loaded = false

## Whole days since the fixed epoch, from a Y/M/D triple. Pure arithmetic.
static func day_index(y: int, m: int, d: int) -> int:
	var days: int = 0
	if y >= EPOCH_Y:
		for yy in range(EPOCH_Y, y):
			days += 366 if _is_leap(yy) else 365
		for mm in range(1, m):
			days += _days_in(mm, y)
		days += d - 1
	else:
		days = -(((EPOCH_Y - y) * 365) + d - 1)
	return days

static func _days_in(month: int, y: int) -> int:
	match month:
		1, 3, 5, 7, 8, 10, 12: return 31
		4, 6, 9, 11: return 30
		2: return 29 if _is_leap(y) else 28
	return 30

static func _is_leap(y: int) -> bool:
	return (y % 4 == 0 and y % 100 != 0) or (y % 400 == 0)

## Which entry a given day shows.
##
## `stride` is coprime with the pool size, so walking the pool by that stride
## visits every entry exactly once before wrapping: no repeats until the whole
## pool is used, and the same date always maps to the same entry.
static func entry_for_day(day: int, pool_size: int, cycle: int = 0) -> int:
	if pool_size <= 0:
		return 0
	return posmod(day * _coprime_stride(pool_size) + cycle * 977, pool_size)

## Largest stride below pool_size that shares no factor with it.
static func _coprime_stride(n: int) -> int:
	var s: int = maxi(2, n / 3)
	while s < n:
		if _gcd(s, n) == 1:
			return s
		s += 1
	return 1

static func _gcd(a: int, b: int) -> int:
	return a if b == 0 else _gcd(b, a % b)

## The concept for a calendar date, from the shipped pool.
static func concept_for_date(y: int, m: int, d: int) -> Dictionary:
	var pool := load_all()
	var n: int = pool.size()
	if n == 0:
		return {}
	var day: int = day_index(y, m, d)
	# Each full pass through the pool starts a new, differently-offset cycle.
	var cycle: int = int(floor(float(day) / float(n)))
	return _resolved(pool[entry_for_day(day, n, cycle)])

## The concept for the learner's ONGOING session: an official pool entry whose
## `session` matches, rotated within that session by the same day-based stride the
## calendar rotation uses, so each day names a term related to the session being
## studied. Falls back to the calendar-date entry when no session context resolves
## or the session has no official concept of its own.
static func concept_for_session(session_no: int, day_index: int = -1, cycle: int = 0) -> Dictionary:
	var pool := load_all()
	if pool.is_empty() or session_no <= 0:
		var t := Time.get_date_dict_from_system()
		return concept_for_date(int(t["year"]), int(t["month"]), int(t["day"]))
	var mine: Array = []
	for e in pool:
		if int(e.get("session", 0)) == int(session_no):
			mine.append(e)
	if mine.is_empty():
		var t := Time.get_date_dict_from_system()
		return concept_for_date(int(t["year"]), int(t["month"]), int(t["day"]))
	var size: int = mine.size()
	var now: Dictionary = Time.get_date_dict_from_system()
	var day: int = day_index if day_index >= 0 else day_index(int(now["year"]), int(now["month"]), int(now["day"]))
	var cyc: int = cycle if cycle >= 0 else int(floor(float(day) / float(size)))
	return _resolved(mine[entry_for_day(day, size, cyc)])

## =========================================================================
## ## WHY ENTRIES ARE RESOLVED BEFORE THEY ARE SHOWN
## =========================================================================
##
## The pool is GENERATED from templates, and one of those templates was never
## finished. Each quantity carries an explanation ending in a literal `{effect}`
## placeholder, meant to be filled with a verb phrase from its context:
##
##   "In {ctx}, the pair acts so that {effect}."
##
## but the context table supplies a whole CLAUSE instead
## (`"lifting slowly lowers the force needed for the same job"`), so there was
## never a substitution that produced a grammatical sentence. Nothing filled it,
## so the raw template shipped.
##
## It reached the screen. A screenshot of the Home Concept of the Day card read:
##
##   "In a worker lifting a crate, the pair acts so that [effect]."
##
## which is a placeholder in front of a learner, on the screen a first-time
## visitor sees before they have chosen a law.
##
## So resolution happens HERE, at the single point every consumer reads through,
## rather than in each screen:
##
##   - the `{effect}` sentence is DROPPED, along with the sentence fragment it
##     hangs off, leaving the quantity's real definition intact
##   - the context's clause is promoted into `example_*`, which is real prose and
##     already specific to the situation
##
## The definition is therefore the hand-authored one from `QUANTITIES`, and the
## example is the hand-authored one from `CONTEXTS`. Nothing is invented and no
## placeholder can survive, whichever screen asks.
static func _resolved(entry: Dictionary) -> Dictionary:
	var out: Dictionary = entry.duplicate()
	# Both languages get the same treatment, and both matter: the Tagalog
	# definition carries `{effect_tl}` and would otherwise ship just as visibly.
	for key in ["definition_en", "definition_tl"]:
		out[key] = _drop_placeholder_sentence(str(out.get(key, "")))
	for key in ["insight_en", "insight_tl"]:
		if str(out.get(key, "")).contains("{"):
			out[key] = ""
	# The context clause is already hand-authored per entry and is what the
	# dropped sentence was reaching for, so it is promoted to a proper sentence.
	for key in ["example_en", "example_tl"]:
		out[key] = _sentence(str(out.get(key, "")))
	return out

## Removes every sentence that carries an unsubstituted `{placeholder}`, then
## tidies the punctuation left behind.
##
## Sentence-based rather than a regex for `{[^}]*}` alone, because dropping only
## the placeholder would leave "the pair acts so that." - a fragment that reads as
## a rendering fault just as loudly as the placeholder did.
static func _drop_placeholder_sentence(text: String) -> String:
	if not text.contains("{"):
		return _tidy(text)
	var kept: Array[String] = []
	# Naive sentence split on ". " is correct here: these are short authored
	# sentences, and the placeholder never contains a full stop.
	for raw in text.split(". "):
		var piece: String = raw
		if not piece.ends_with("."):
			piece += "."
		if not piece.contains("{"):
			kept.append(piece)
	return _tidy(" ".join(kept))

## Capitalises a clause and gives it a full stop, so an example reads as a
## sentence on the card rather than as a fragment.
static func _sentence(text: String) -> String:
	var out: String = _tidy(text)
	if out.is_empty():
		return out
	if out.substr(0, 1) == out.substr(0, 1).to_lower():
		out = out.substr(0, 1).to_upper() + out.substr(1)
	return out if out.ends_with(".") else out + "."

## Collapses the whitespace and stray punctuation a sentence split leaves behind.
static func _tidy(text: String) -> String:
	var out: String = text.strip_edges()
	while out.ends_with(".") or out.ends_with(","):
		out = out.substr(0, out.length() - 1).strip_edges()
	return out

## The concept N days past today, from the same official calendar-stride
## rotation the rest of the game uses. `0` is today's concept.
static func concept_after(n: int) -> Dictionary:
	var t := Time.get_date_dict_from_system()
	var base := Time.get_unix_time_from_datetime_dict(
		{"year": int(t["year"]), "month": int(t["month"]), "day": int(t["day"]),
		"hour": 12, "minute": 0, "second": 0})
	var target := base + int(n) * 86400
	var dd := Time.get_datetime_dict_from_unix_time(target)
	return concept_for_date(int(dd["year"]), int(dd["month"]), int(dd["day"]))

## Today's concept, from the system clock.
static func today() -> Dictionary:
	var t := Time.get_date_dict_from_system()
	return concept_for_date(int(t["year"]), int(t["month"]), int(t["day"]))
