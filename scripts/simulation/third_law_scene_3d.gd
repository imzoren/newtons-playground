extends Node3D

## ===========================================================================
## GENUINE 3D SCENE FOR THE SESSIONS 6, 7 AND 8 THIRD LAW LABORATORY
## ===========================================================================
##
## The approved source asks for:
##
##   session 6: "an Interactive 3D Simulation with force vectors in real-time"
##              and "Watch the 3D vector arrows scale equally in opposite
##              directions"
##   session 7: "Interactive 3D Simulation Window ... Displays realistic 3D
##              scenes with dynamic, color-coded force vector arrows"
##   session 8: "Interactive 3D Visual Preview ... a real-time 3D rendering of
##              the selected local scenario"
##
## This node is a real scene graph: a Camera3D, a DirectionalLight3D, a
## WorldEnvironment, MeshInstance3D objects built from primitive meshes, 3D
## force arrows and Label3D mass labels. It is rendered by Godot's 3D renderer
## into the SubViewport the laboratory owns - it is not a 2D drawing with
## painted depth cues.
##
## WHAT DRIVES IT
##
## The physics remains the verified analytic two-body model in the laboratory
## (`RigidBody2D` in a metre-scaled world). This scene MIRRORS the measured
## positions and the exact action/reaction force pair into 3D every physics
## tick. That is deliberate: the 3D scene must show the same numbers the graph,
## the read-outs and the free-body cards show. Re-implementing the physics in
## `RigidBody3D` would create a second source of truth that could silently
## disagree with the tested solver - the one thing this laboratory exists to
## prove cannot happen.
##
## WHAT IS SOURCE CONTENT AND WHAT IS NOT
##
## The scenario names, places, masses and force ranges come from the approved
## lesson data. The primitive meshes are app-built representations of those
## named situations (a cart, a banca, a truck, a zipline). The source supplies
## no 3D models, so these are clearly app-authored geometry, not commissioned
## assets. They are illustrative of the named scenario; the physics and the
## labels carry the lesson.

## How many metres of arrow per newton. 1,000 N gives a 4 m arrow.
const M_PER_N := 0.006
## Longest arrow the camera can show without leaving the frame, m.
const MAX_ARROW_M := 4.0
## Shortest visible arrow, m.
const MIN_ARROW_M := 0.06
## The two arrow colours. They are the same colours the 2D laboratory used, so
## a learner moving between screens reads the pair the same way.
const C_ACTION := Color("E8964F")
const C_REACTION := Color("1D4F91")

## The current scenario's art key and medium.
var _art: String = "cart"
var _medium: String = "ground"

## Built nodes.
var _camera: Camera3D
## Damped follow state for the 3D camera: it tracks the MIDPOINT of the two
## bodies and eases its distance out as they separate, so a body slammed into
## a barrier never ends up outside the frame. Presentation only; the solver
## knows nothing about it.
var _cam_follow: float = 9.0
var _cam_dist: float = 11.2
var _sun: DirectionalLight3D
var _environment: WorldEnvironment
var _object_a: Node3D
var _object_b: Node3D
var _arrow_a: Dictionary = {}
var _arrow_b: Dictionary = {}
var _label_a: Label3D
var _label_b: Label3D
var _force_label_a: Label3D
var _force_label_b: Label3D
var _props: Node3D
var _world_group: Node3D
## Shared materials, keyed by colour + shading mode. See `_material`.
var _mats: Dictionary = {}

## Current state, for tests and for rebuilding.
var _x_a: float = 9.0
var _x_b: float = 9.0
var _f_a: float = 0.0
var _f_b: float = 0.0
var _m_a: float = 2.0
var _m_b: float = 4.0
var _name_a: String = "A"
var _name_b: String = "B"
var _built: bool = false

## Where the objects sit vertically for each medium.
func _base_y() -> float:
	match _medium:
		"water":
			return 0.10
		"air":
			return 3.10
		"cable":
			return 4.10
		_:
			return 0.0

func is_3d() -> bool:
	return true

func current_art() -> String:
	return _art

func current_medium() -> String:
	return _medium

## Builds (or rebuilds) the whole scene for a scenario.
func setup(art: String, medium: String) -> void:
	_art = art
	_medium = medium
	for child in get_children():
		child.queue_free()
	_camera = null
	_sun = null
	_environment = null
	_object_a = null
	_object_b = null
	_arrow_a = {}
	_arrow_b = {}
	_label_a = null
	_label_b = null
	_force_label_a = null
	_force_label_b = null
	_props = null
	_world_group = null
	_build_world()
	_build_props()
	_build_objects()
	_built = true

# ------------------------------------------------------------------ world

func _build_world() -> void:
	_environment = WorldEnvironment.new()
	var env := Environment.new()
	# A real sky with a horizon gradient, not a flat background colour. The
	# previous single cyan rectangle put a hard line behind the road and made
	# the 3D preview read as a diorama on a painted card. The procedural sky is
	# one shader with no texture, so the cost is negligible even on the low-end
	# Android target.
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color("2FA8C6")
	sky_mat.sky_horizon_color = Color("D9F3F6")
	sky_mat.ground_bottom_color = Color("5E7F52")
	sky_mat.ground_horizon_color = Color("BFD9C2")
	sky_mat.sun_angle_max = 22.0
	sky_mat.sun_curve = 0.12
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("DCEFF2")
	env.ambient_light_energy = 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	_environment.environment = env
	add_child(_environment)

	_sun = DirectionalLight3D.new()
	_sun.rotation_degrees = Vector3(-42.0, -38.0, 0.0)
	_sun.light_energy = 1.25
	# Real-time shadow maps stay off on the low-end Android target. Grounding
	# comes from the soft blob shadow under each body (see `_add_blob_shadow`),
	# which costs one transparent quad and is stable at any framerate.
	_sun.shadow_enabled = false
	add_child(_sun)

	_camera = Camera3D.new()
	_camera.fov = 50.0
	_camera.near = 0.1
	_camera.far = 120.0
	# A fixed three-quarter view, looking slightly down the road at the midpoint
	# the two bodies share. The source asks for a preview, not a free camera,
	# and a fixed camera keeps the arrows and labels legible at phone size.
	#
	# `look_at_from_position` rather than `look_at`: `setup()` runs while the
	# scene is being assembled and may execute before the node is inside the
	# tree, where `look_at` refuses to compute a global basis.
	_camera.look_at_from_position(Vector3(9.0, 5.0, 11.5),
		Vector3(9.0, 1.1, 0.0), Vector3.UP)
	add_child(_camera)
	# A scenario rebuild queues the old camera for deletion and builds a new
	# one; without making it current the viewport can be left with no camera
	# once the old node exits, and the 3D preview goes blank permanently.
	_camera.current = true

	_world_group = Node3D.new()
	_world_group.name = "World"
	add_child(_world_group)

	# Ground plane. A big box, not a quad, so it catches the directional light
	# and reads as a solid surface from the camera's angle. Green for a road
	# scenario: the old uniform sand made every place look like a desert, and
	# a green verge is what separates a road from the hills behind it.
	var ground_color := Color("71935C")
	if _medium == "water":
		ground_color = Color("2E6E96")
	elif _art == "sand":
		ground_color = Color("B9A47A")
	_box(_world_group, Vector3(44.0, 0.4, 46.0), Vector3(9.0, -0.2, -8.0),
		ground_color)
	# The road/working surface the bodies actually act on.
	if _medium == "ground":
		_box(_world_group, Vector3(44.0, 0.04, 5.0), Vector3(9.0, 0.02, 0.0),
			Color("4A4F5A"))
		# Kerbs either side, and a painted centre line. Three cheap pieces of
		# geometry turn a grey strip into a road the scene is set on.
		for z in [-2.62, 2.62]:
			_box(_world_group, Vector3(44.0, 0.12, 0.26), Vector3(9.0, 0.06, z),
				Color("B9BDB6"))
		for i in 12:
			_box(_world_group, Vector3(1.35, 0.012, 0.10),
				Vector3(0.0 + float(i) * 3.6, 0.046, 0.0), Color("E8E6DC"))
	elif _medium == "water":
		_box(_world_group, Vector3(44.0, 0.02, 6.0), Vector3(9.0, 0.03, 0.0),
			Color("3A7FA8"))
	elif _medium == "cable":
		# A cable in the air, drawn as a thin 3D box across the frame.
		_box(_world_group, Vector3(30.0, 0.05, 0.05), Vector3(9.0, 4.1, 0.0),
			Color("2A2A30"))
	# Roadside trees, for parallax and scale. Same low-poly construction the
	# rest of the scene uses, and placed off the carriageway so they never hide
	# the bodies or the force arrows.
	if _medium == "ground" and _art != "surf":
		for tx in [2.2, 6.4, 12.6, 17.2]:
			_tree(_world_group, tx, -4.6)

## A low-poly tree: trunk plus two canopy spheres.
func _tree(parent: Node3D, x: float, z: float) -> void:
	_cylinder(parent, 0.10, 0.15, 1.7, Vector3(x, 0.85, z), Color("6B4A2A"))
	_sphere(parent, Vector3(1.5, 1.1, 1.5), Vector3(x, 1.9, z), Color("3F7A47"))
	_sphere(parent, Vector3(1.0, 0.8, 1.0), Vector3(x + 0.55, 2.15, z + 0.2),
		Color("4E8F55"))

# ------------------------------------------------------------------ props

func _build_props() -> void:
	_props = Node3D.new()
	_props.name = "Scenery"
	add_child(_props)
	# Distant hills: low squashed spheres, which read as a 3D horizon line.
	for i in 4:
		var x: float = 1.0 + float(i) * 6.0
		_sphere(_props, Vector3(4.2, 1.5, 2.6), Vector3(x, 0.2, -9.0),
			Color("7A9468").lerp(Color("9FB18C"), float(i) / 4.0))
	match _art:
		"cart":
			_stall(_props, 3.2, Color("7C5A3C"))
			_stall(_props, 15.2, Color("6A4B31"))
		"log":
			_cylinder(_props, 0.22, 0.22, 1.4, Vector3(2.8, 0.7, -2.2),
				Color("6B4A2A"), Vector3(0.0, 0.0, 90.0))
			_cylinder(_props, 0.22, 0.22, 1.4, Vector3(15.4, 0.7, -2.4),
				Color("5E4024"), Vector3(0.0, 0.0, 90.0))
		"surf":
			_box(_props, Vector3(6.0, 0.10, 1.8), Vector3(9.0, 0.16, -1.8),
				Color("4FA3C7"))
		"truck":
			_hill(_props, 4.0)
			_hill(_props, 14.5)
		"sand":
			_palm(_props, 3.0)
			_palm(_props, 15.0)
		"zipline":
			_hill(_props, 3.6)
			_hill(_props, 14.8)
		"habal":
			_hill(_props, 4.2)
			_hill(_props, 14.2)
		"frond":
			_palm(_props, 15.0)
		_:
			pass

func _stall(parent: Node3D, x: float, color: Color) -> void:
	_box(parent, Vector3(1.9, 1.1, 1.0), Vector3(x, 0.55, -1.9), color)
	_box(parent, Vector3(2.3, 0.12, 1.3), Vector3(x, 1.16, -1.9),
		color.lightened(0.22))

func _hill(parent: Node3D, x: float) -> void:
	_sphere(parent, Vector3(3.0, 1.5, 2.0), Vector3(x, 0.4, -6.5),
		Color("8C7A5A"))

func _palm(parent: Node3D, x: float) -> void:
	_cylinder(parent, 0.10, 0.14, 2.4, Vector3(x, 1.2, -2.6), Color("6B4A2A"))
	_sphere(parent, Vector3(1.0, 0.35, 1.0), Vector3(x, 2.45, -2.6),
		Color("3E6B32"))

func _truck(parent: Node3D, x: float) -> void:
	# A cab, a bed and four wheels - enough volumes to read as a truck in 3D.
	_box(parent, Vector3(2.4, 1.5, 1.9), Vector3(x - 1.4, 1.05, 0.0),
		Color("2C5F8A"))
	_box(parent, Vector3(3.4, 0.9, 1.9), Vector3(x + 1.3, 0.75, 0.0),
		Color("3B77A6"))
	_box(parent, Vector3(2.0, 0.5, 1.7), Vector3(x + 1.6, 1.45, 0.0),
		Color("8C7A5A"))
	for dx in [-1.9, 0.2, 1.7]:
		for dz in [-0.95, 0.95]:
			_cylinder(parent, 0.42, 0.42, 0.28,
				Vector3(x + dx, 0.42, dz), Color("22252B"),
				Vector3(90.0, 0.0, 0.0))

func _boat(parent: Node3D, x: float) -> void:
	_box(parent, Vector3(3.8, 0.55, 1.2), Vector3(x, 0.38, 0.0),
		Color("8A5B34"))
	_box(parent, Vector3(2.4, 0.28, 0.9), Vector3(x, 0.10, 0.0),
		Color("6F4527"))

func _cart(parent: Node3D, x: float) -> void:
	_box(parent, Vector3(1.5, 0.75, 1.0), Vector3(x, 0.62, 0.0),
		Color("9C6A3C"))
	for dz in [-0.55, 0.55]:
		_cylinder(parent, 0.30, 0.30, 0.16, Vector3(x, 0.30, dz),
			Color("2B2B2F"), Vector3(90.0, 0.0, 0.0))

## A soft contact shadow, drawn as one flattened transparent sphere.
##
## Real shadow maps are deliberately off on this target. This is the cheap
## substitute: it moves with the body, it is stable at any framerate, and it
## stops a vehicle from looking pasted onto the road. It is skipped for the
## water and cable media, where there is no ground contact to shadow.
func _add_blob_shadow(parent: Node3D, radius: float) -> void:
	if _medium != "ground":
		return
	var mi := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = 0.5
	mesh.height = 1.0
	mesh.radial_segments = 16
	mesh.rings = 6
	mi.mesh = mesh
	mi.scale = Vector3(radius * 2.2, 0.012, radius * 1.4)
	mi.position = Vector3(0.0, 0.055, 0.0)
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.04, 0.05, 0.07, 0.30)
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	parent.add_child(mi)

## Contact-shadow radius for the scenario's body B.
func _shadow_radius() -> float:
	match _art:
		"truck":
			return 2.6
		"cart", "habal":
			return 1.2
		"banca", "log":
			return 1.8
		"trap", "surf":
			return 1.1
		_:
			return 0.9

# ------------------------------------------------------------------ objects

func _build_objects() -> void:
	_object_a = Node3D.new()
	_object_a.name = "ObjectA"
	add_child(_object_a)
	_object_b = Node3D.new()
	_object_b.name = "ObjectB"
	add_child(_object_b)

	# Object A: the object that acts. A standing figure rather than a column,
	# so the passenger in the Session 8 preview is recognisably a person next
	# to a truck instead of a floating orange block. Three boxes and a sphere.
	_box(_object_a, Vector3(0.16, 0.66, 0.22), Vector3(-0.12, 0.33, 0.0),
		Color("3E4A5C"))
	_box(_object_a, Vector3(0.16, 0.66, 0.22), Vector3(0.12, 0.33, 0.0),
		Color("3E4A5C"))
	_box(_object_a, Vector3(0.50, 0.72, 0.34), Vector3(0.0, 0.98, 0.0),
		Color("D98B4A"))
	_sphere(_object_a, Vector3(0.32, 0.32, 0.32), Vector3(0.0, 1.50, 0.0),
		Color("E8B07A"))
	_add_blob_shadow(_object_a, 0.52)

	# Object B: the scenario-specific body the source names.
	match _art:
		"truck":
			_truck(_object_b, 0.0)
		"cart":
			_cart(_object_b, 0.0)
		"banca":
			_boat(_object_b, 0.0)
		"log":
			_cylinder(_object_b, 0.42, 0.42, 2.6, Vector3(0.0, 0.42, 0.0),
				Color("6B4A2A"), Vector3(0.0, 0.0, 90.0))
		"trap":
			_box(_object_b, Vector3(1.4, 1.0, 1.0), Vector3(0.0, 0.5, 0.0),
				Color("7A8C54"))
		"surf":
			_box(_object_b, Vector3(2.0, 0.12, 0.7), Vector3(0.0, 0.30, 0.0),
				Color("E3D36A"))
		"frond":
			_cylinder(_object_b, 0.14, 0.20, 1.8, Vector3(0.0, 0.9, 0.0),
				Color("4E7A38"))
		"zipline":
			_box(_object_b, Vector3(0.60, 1.30, 0.50), Vector3(0.0, 0.65, 0.0),
				Color("C94F4F"))
		"habal":
			_box(_object_b, Vector3(1.6, 0.65, 0.65), Vector3(0.0, 0.45, 0.0),
				Color("345C7A"))
			_cylinder(_object_b, 0.30, 0.30, 0.18, Vector3(-0.55, 0.30, 0.0),
				Color("22252B"), Vector3(0.0, 0.0, 0.0))
			_cylinder(_object_b, 0.30, 0.30, 0.18, Vector3(0.55, 0.30, 0.0),
				Color("22252B"), Vector3(0.0, 0.0, 0.0))
		_:
			_box(_object_b, Vector3(1.6, 1.1, 1.0), Vector3(0.0, 0.55, 0.0),
				Color("3B77A6"))
	_add_blob_shadow(_object_b, _shadow_radius())

	# Object heights differ, so every arrow and label is placed from the
	# object's own bounding height rather than from one shared constant.
	# The two objects start touching, so the labels are offset in opposite
	# directions and at different heights. Centred on each body, they printed
	# on top of one another in the first 3D capture.
	# The two bodies start touching, and a truck label ("TRUCK  m = 6000 kg") is
	# wide. At a 0.9 m offset the name plates of a passenger and a truck
	# overlapped each other and the force labels in the 800x480 Session 8
	# capture. Push them apart along x and keep the vertical stagger.
	# Vertical stagger instead of a wide horizontal offset: the masses are
	# already far apart along the road, so pushing the plates sideways only
	# walked them off the edge of a narrow 3D viewport. The passenger plate
	# sits higher, the truck plate lower, and both stay near their body.
	_label_a = _make_label(_object_a, 3.40, C_ACTION)
	_label_a.position.x = -0.9
	_label_b = _make_label(_object_b, _body_height() + 1.90, C_REACTION)
	_label_b.position.x = 0.9
	_arrow_a = _make_arrow(C_ACTION)
	_arrow_b = _make_arrow(C_REACTION)
	_force_label_a = _make_label(_object_a, 2.05, C_ACTION)
	_force_label_b = _make_label(_object_b, _body_height() + 0.55, C_REACTION)
	_force_label_a.font_size = 36
	_force_label_a.pixel_size = 0.0105
	_force_label_a.outline_size = 8
	_force_label_a.text = ""
	_force_label_b.font_size = 36
	_force_label_b.pixel_size = 0.0105
	_force_label_b.outline_size = 8
	_force_label_b.text = ""

func _body_height() -> float:
	match _art:
		"truck":
			return 2.0
		"cart":
			return 1.1
		"log":
			return 1.0
		_:
			return 1.33

## Approximate half-width of Object B, so a force arrow starts at the body's
## edge instead of inside it. A 4 m bangka used to swallow a 1.2 m arrow.
func _body_half_width() -> float:
	match _art:
		"truck":
			return 1.35
		"cart":
			return 1.05
		"banca", "log":
			return 2.05
		"trap":
			return 0.75
		"surf":
			return 1.05
		"zipline":
			return 0.35
		"habal":
			return 0.90
		_:
			return 0.90

func _make_label(parent: Node3D, y: float, color: Color) -> Label3D:
	var l := Label3D.new()
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.fixed_size = false
	# 30 px at 0.008 m/px keeps the plate legible at 800 px wide without the
	# mass line running off the edge of the viewport, which 42 px did.
	l.font_size = 44
	l.pixel_size = 0.0125
	l.outline_size = 10
	l.modulate = color
	# A dark outline, not white. On the pale water and sky the white halo left
	# the light name plates almost invisible in the Session 7 capture.
	l.outline_modulate = Color(0.04, 0.09, 0.16, 0.96)
	l.position = Vector3(0.0, y, 0.0)
	parent.add_child(l)
	return l

# ------------------------------------------------------------------ arrows

func _make_arrow(color: Color) -> Dictionary:
	var root := Node3D.new()
	root.name = "ForceArrow"
	add_child(root)
	var mat := _material(color, true)
	var shaft := MeshInstance3D.new()
	var shaft_mesh := BoxMesh.new()
	shaft_mesh.size = Vector3(1.0, 0.09, 0.09)
	shaft.mesh = shaft_mesh
	shaft.material_override = mat
	root.add_child(shaft)
	var head := MeshInstance3D.new()
	var head_mesh := CylinderMesh.new()
	head_mesh.top_radius = 0.0
	head_mesh.bottom_radius = 0.18
	head_mesh.height = 0.42
	head_mesh.radial_segments = 12
	head.mesh = head_mesh
	head.material_override = mat
	# The cylinder's axis is +Y; -90 degrees about Z maps it to +X.
	head.rotation_degrees = Vector3(0.0, 0.0, -90.0)
	root.add_child(head)
	return {"root": root, "shaft": shaft, "head": head, "length": 0.0,
		"dir": 1.0}

## The arrow length the scene uses for a force, in metres. Exposed so a test
## can assert the scaling law rather than a hard-coded pixel value.
static func length_for_force(force_n: float) -> float:
	# `clampf` does not sanitise NaN, and a NaN length would be written into
	# the arrow's scale and position every tick.
	if not is_finite(force_n):
		return 0.0
	var mag: float = absf(force_n)
	if mag <= 0.0:
		return 0.0
	return clampf(mag * M_PER_N, MIN_ARROW_M, MAX_ARROW_M)

func _update_arrow(arrow: Dictionary, force_n: float, x: float, y: float) -> void:
	if arrow.is_empty():
		return
	var root: Node3D = arrow["root"] as Node3D
	var shaft: MeshInstance3D = arrow["shaft"] as MeshInstance3D
	var head: MeshInstance3D = arrow["head"] as MeshInstance3D
	var length: float = length_for_force(force_n)
	arrow["length"] = length
	if length <= 0.0:
		root.visible = false
		return
	root.visible = true
	var dir: float = 1.0 if force_n >= 0.0 else -1.0
	arrow["dir"] = dir
	root.position = Vector3(x, y, 0.0)
	root.rotation_degrees = Vector3(0.0, 0.0 if dir > 0.0 else 180.0, 0.0)
	var shaft_len: float = maxf(0.05, length - 0.30)
	shaft.scale = Vector3(shaft_len, 1.0, 1.0)
	shaft.position = Vector3(shaft_len * 0.5, 0.0, 0.0)
	head.position = Vector3(length - 0.18, 0.0, 0.0)

## The visible length of an arrow, m. 0 when hidden.
func arrow_length(which: int) -> float:
	var a: Dictionary = _arrow_a if which == 0 else _arrow_b
	return float(a.get("length", 0.0)) if not a.is_empty() else 0.0

## The arrow's direction: +1 right, -1 left, 0 hidden.
func arrow_dir(which: int) -> float:
	var a: Dictionary = _arrow_a if which == 0 else _arrow_b
	return float(a.get("dir", 0.0)) if not a.is_empty() else 0.0

func arrow_visible(which: int) -> bool:
	var a: Dictionary = _arrow_a if which == 0 else _arrow_b
	if a.is_empty():
		return false
	var root: Node3D = a["root"] as Node3D
	return root != null and root.visible

# ------------------------------------------------------------------ state

## Called by the laboratory on every physics tick. The x values are measured
## from the real bodies, in metres; the forces are the exact pair the solver
## was handed.
func set_state(x_a: float, x_b: float, force_a_n: float, force_b_n: float,
		mass_a_kg: float, mass_b_kg: float, label_a: String, label_b: String,
		mass_a_name: String = "", mass_b_name: String = "") -> void:
	_x_a = x_a
	_x_b = x_b
	_f_a = force_a_n
	_f_b = force_b_n
	_m_a = mass_a_kg
	_m_b = mass_b_kg
	_name_a = label_a
	_name_b = label_b
	if not _built:
		return
	var base_y: float = _base_y()
	if is_instance_valid(_object_a):
		_object_a.position = Vector3(x_a, base_y, 0.0)
	if is_instance_valid(_object_b):
		_object_b.position = Vector3(x_b, base_y, 0.0)

	# Presentation-side follow: the midpoint is the subject, the separation
	# sets the distance. Damped so a barrier impact does not jolt the view;
	# the bodies themselves still obey the solver exactly.
	if is_instance_valid(_camera):
		var mid: float = (x_a + x_b) * 0.5
		var sep: float = absf(x_b - x_a)
		_cam_follow = lerpf(_cam_follow, mid, 0.22)
		_cam_dist = lerpf(_cam_dist, clampf(8.8 + sep * 0.50, 8.8, 14.5), 0.15)
		var h: float = 4.6 + sep * 0.10
		# A vertical FOV is CROPPED horizontally as the stage gets narrower.
		# On a 960x540 window the stage is close to square, so the fixed 50°
		# vertical view cut both bodies out of frame entirely - the 3D preview
		# showed empty ground. Widening the vertical FOV as the aspect falls
		# keeps roughly the same horizontal coverage at every supported size,
		# without moving the camera or changing the physics.
		var vp: Viewport = get_viewport()
		if vp != null and vp.size.y > 0.0:
			var aspect: float = float(vp.size.x) / float(vp.size.y)
			# Cap was 82°, which still cropped the truck's bed at 800x480,
			# where the stage is at its narrowest. 92° keeps a margin at every
			# supported size without turning the scene into a fisheye.
			_camera.fov = clampf(50.0 * (1.62 / maxf(aspect, 0.35)), 50.0, 88.0)
		_camera.look_at_from_position(Vector3(_cam_follow, h, _cam_dist),
			Vector3(_cam_follow, 1.2, 0.0), Vector3.UP)
	if is_instance_valid(_label_a):
		_set_text(_label_a, "%s\n%s" % [label_a, _mass_text(mass_a_kg, mass_a_name)])
	if is_instance_valid(_label_b):
		_set_text(_label_b, "%s\n%s" % [label_b, _mass_text(mass_b_kg, mass_b_name)])
	if is_instance_valid(_force_label_a):
		# Object A is the body on the LEFT and B the body on the RIGHT. The
		# laboratory pushes A into B, so A feels the force B exerts on it
		# (F(B on A), negative) and B feels F(A on B), positive. The 2D
		# analysis panel prints exactly those two quantities; the 3D caption
		# must name the force acting on the body it sits beside, or the learner
		# reads a caption that contradicts the panel.
		_set_text(_force_label_a,
			"F(B on A) %+.0f N" % force_a_n if absf(force_a_n) > 0.5 else "")
	if is_instance_valid(_force_label_b):
		_set_text(_force_label_b,
			"F(A on B) %+.0f N" % force_b_n if absf(force_b_n) > 0.5 else "")
	_update_arrow(_arrow_a, force_a_n, x_a + signf(force_a_n) * 0.42,
		base_y + 2.05)
	_update_arrow(_arrow_b, force_b_n, x_b + signf(force_b_n) * _body_half_width(),
		base_y + _body_height() + 0.55)
	# These labels are children of their object, so their x stays local and they
	# follow the object without a second, doubling translation. The force plate
	# sits at the arrow's midpoint, clear of the name plate above it.
	if is_instance_valid(_force_label_a):
		var la: float = length_for_force(force_a_n)
		_force_label_a.position = Vector3(
			signf(force_a_n) * (0.42 + la + 0.12), 2.05, 0.0)
	if is_instance_valid(_force_label_b):
		var lb: float = length_for_force(force_b_n)
		_force_label_b.position = Vector3(
			signf(force_b_n) * (_body_half_width() + lb + 0.12),
			_body_height() + 0.55, 0.0)

## Assigns a caption only when it actually changed.
##
## `set_state` runs on every physics tick. The mass captions are constant for a
## whole run (the masses do not change mid-experiment) and the force captions
## only change when the force does, so re-writing them 60 times a second is 60
## pointless caption updates per second on the 3D path.
func _set_text(l: Label3D, value: String) -> void:
	if l.text != value:
		l.text = value

func _mass_text(mass_kg: float, symbol: String) -> String:
	var value: String = String.num(mass_kg, 0) if absf(mass_kg - roundf(mass_kg)) < 0.001 \
		else String.num(mass_kg, 2)
	if symbol.is_empty():
		return "%s kg" % value
	return "%s = %s kg" % [symbol, value]

## The mass label currently shown above an object. Exposed for verification.
func mass_label_text(which: int) -> String:
	var l: Label3D = _label_a if which == 0 else _label_b
	return l.text if is_instance_valid(l) else ""

## The force caption shown beside an object. Exposed so a test can assert that
## the caption names the force ON that body, not the force it exerts on the
## other one. Getting that backwards is a physics error the eye can miss.
func force_label_text(which: int) -> String:
	var l: Label3D = _force_label_a if which == 0 else _force_label_b
	return l.text if is_instance_valid(l) else ""

func object_position(which: int) -> Vector3:
	var n: Node3D = _object_a if which == 0 else _object_b
	return n.position if is_instance_valid(n) else Vector3.ZERO

## The screen position of an object, for the laboratory's click targets.
func project_object(which: int) -> Vector2:
	if not is_instance_valid(_camera):
		return Vector2.ZERO
	var p: Vector3 = object_position(which) + Vector3(0.0, 0.9, 0.0)
	return _camera.unproject_position(p)

# ------------------------------------------------------------------ tests

func has_camera() -> bool:
	return is_instance_valid(_camera)

func has_light() -> bool:
	return is_instance_valid(_sun)

func mesh_count() -> int:
	return _count_meshes(self)

func _count_meshes(n: Node) -> int:
	var total: int = 0
	if n is MeshInstance3D:
		total += 1
	for c in n.get_children():
		total += _count_meshes(c)
	return total

func label_count() -> int:
	return _count_labels(self)

func _count_labels(n: Node) -> int:
	var total: int = 0
	if n is Label3D:
		total += 1
	for c in n.get_children():
		total += _count_labels(c)
	return total

# ------------------------------------------------------------------ primitives

func _material(color: Color, unshaded: bool = false) -> StandardMaterial3D:
	# One material per colour, not one per mesh.
	#
	# The scene builds ~40 meshes per scenario and used to give every single one
	# its own StandardMaterial3D. That is 40 material resources, 40 shader
	# parameter sets, and 40 draw-state changes for a scene that only ever uses
	# a handful of distinct colours. Sharing them is free visually - none of
	# them is ever mutated after creation - and it is the same picture.
	var key := "%s|%s" % [color.to_html(), "u" if unshaded else "s"]
	if _mats.has(key):
		return _mats[key] as StandardMaterial3D
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.85
	if unshaded:
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mats[key] = m
	return m

func _box(parent: Node3D, size: Vector3, pos: Vector3, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = _material(color)
	parent.add_child(mi)
	return mi

func _sphere(parent: Node3D, size: Vector3, pos: Vector3, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = 0.5
	mesh.height = 1.0
	# Low-poly on purpose. Godot's default sphere is 64 x 32 = 4096 triangles,
	# and every one of these spheres is a squashed blob used as a hill, a tree
	# crown or a cart rider's head - objects that are 20-80 px tall on a phone.
	# 20 x 10 (about 400 triangles) is indistinguishable at that size and cuts
	# roughly 90 % of the geometry out of the scene.
	mesh.radial_segments = 20
	mesh.rings = 10
	mi.mesh = mesh
	mi.scale = size
	mi.position = pos
	mi.material_override = _material(color)
	parent.add_child(mi)
	return mi

func _cylinder(parent: Node3D, top_r: float, bottom_r: float, height: float,
		pos: Vector3, color: Color, rot_degrees: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = top_r
	mesh.bottom_radius = bottom_r
	mesh.height = height
	mesh.radial_segments = 16
	mi.mesh = mesh
	mi.position = pos
	mi.rotation_degrees = rot_degrees
	mi.material_override = _material(color)
	parent.add_child(mi)
	return mi
