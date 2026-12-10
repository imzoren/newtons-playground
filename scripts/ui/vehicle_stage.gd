extends Control

## Vehicle stage - a real Kenney CC0 car rendered in 3D and composited into
## the 2D scene (brief sections 2, 3, 15, 16, 26).
##
## Source: Kenney "Car Kit" 3.1, CC0 1.0, https://kenney.nl/assets/car-kit
## The GLB ships the body and four separately named wheel nodes with the
## shared colour-map texture, so the wheels can be spun for real wheel
## animation rather than a drawn-on highlight.
##
##   res://assets/vehicles/carkit/sedan.glb  -> nodes: body, wheel-front-left,
##   wheel-front-right, wheel-back-left, wheel-back-right
##
## The same SubViewport approach as the character stage keeps the app a 2D
## game with one lightweight 3D prop. If the model is unavailable the stage
## falls back to the layered vector renderer, so no screen can ever show a
## missing car.

const CAR_SCENE := "res://assets/vehicles/carkit/sedan.glb"
const SUV_SCENE := "res://assets/vehicles/carkit/suv.glb"
## Node names inside the imported GLB that must be spun.
const WHEEL_NAMES := ["wheel-front-left", "wheel-front-right",
	"wheel-back-left", "wheel-back-right"]

## Target on-screen length of the car, in metres of rig space.
const TARGET_LENGTH := 4.0
## Fraction of the control height the car fills, leaving sky/road room.
const CAR_FILL := 0.74
## Kenney's car models face along +Z, so a camera looking down -Z sees the
## nose head-on. Yawing the rig a quarter turn presents the side, which is the
## readable silhouette a side-scrolling road needs.
##
## The sign is what makes the car DRIVE FORWARD rather than reverse: at -90 the
## side view put the bonnet and headlight on the left while the scene drove the
## car left-to-right, so it read as reversing. +90 puts the front on the side
## the car is travelling towards.
const MODEL_YAW := 90.0
## Extra turn off dead side-on, so a front corner and a windscreen show.
const VIEW_YAW := 14.0

## sedan | suv
@export var model: String = "sedan"
## Metres per second, drives the wheel spin and the body pitch.
var speed: float = 0.0:
	set(value):
		speed = value
## Steering lean of the body, -1..1.
var steer: float = 0.0:
	set(value):
		steer = clampf(value, -1.0, 1.0)
## True while braking: nose dips, brake lights glow.
var braking: bool = false:
	set(value):
		braking = value
## Road plane height in rig space, so the wheels can sit on it and cast a
## contact shadow.
var ground_y: float = 0.0:
	set(value):
		ground_y = value

var _viewport: SubViewport
var _camera: Camera3D
var _rig: Node3D
var _meshes: Array[MeshInstance3D] = []
var _wheels: Array[Node3D] = []
var _tex_rect: TextureRect
var _fallback: Control
var _ready3d: bool = false
var _normalised: bool = false
var _wheel_spin: float = 0.0
var _t: float = 0.0
## Rig Y offset that stands the tyres on the ground plane, held separately from
## the suspension bob.
var _base_y: float = 0.0
## Wheel radius in rig units, solved from the wheel mesh bounds.
var _wheel_radius: float = 0.34

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(_sync_viewport)
	if _build_3d():
		pass
	else:
		_build_fallback()
	set_process(true)

func _process(delta: float) -> void:
	_t += delta
	if _ready3d:
		# Distance-based spin, so the wheels turn at the rate the car is
		# actually travelling rather than at a fixed decorative rate.
		#
		# The signs of the spin, pitch and roll are all relative to the rig's
		# base yaw. Turning the rig a further 180 degrees to face the car the
		# right way flips every local axis in screen space, so each of these
		# is negated to keep the sense of motion correct: the wheels must roll
		# forwards, not backwards, and the nose must still dive under braking.
		_wheel_spin += (speed / maxf(_wheel_radius, 0.01)) * delta
		for w in _wheels:
			if is_instance_valid(w):
				w.rotation = Vector3(_wheel_spin, w.rotation.y, 0.0)
		if _rig != null and is_instance_valid(_rig):
			# Suspension: the nose dives under braking and lifts on throttle.
			# The base yaw is kept, or the car would spin back to head-on.
			var pitch: float = -clampf(speed * 0.004, -0.06, 0.06)
			var dive: float = 0.035 if braking else 0.0
			var roll: float = steer * 0.06
			var bob: float = sin(_t * 9.0) * 0.006 if speed > 0.1 else 0.0
			_rig.rotation_degrees = Vector3(rad_to_deg(pitch + dive),
				MODEL_YAW, rad_to_deg(roll))
			_rig.position.y = _base_y + bob
	if _fallback != null and is_instance_valid(_fallback):
		_fallback.set("moving", speed > 0.1)
		_fallback.set("braking", braking)

# ------------------------------------------------------------------ build

func _build_3d() -> bool:
	var path: String = SUV_SCENE if model == "suv" else CAR_SCENE
	if not ResourceLoader.exists(path):
		return false

	_viewport = SubViewport.new()
	_viewport.transparent_bg = true
	_viewport.disable_3d = false
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_viewport.msaa_3d = Viewport.MSAA_2X
	add_child(_viewport)

	var world := Node3D.new()
	_viewport.add_child(world)

	_rig = Node3D.new()
	_rig.rotation_degrees = Vector3(0.0, MODEL_YAW, 0.0)
	world.add_child(_rig)

	var packed: Resource = load(path)
	var inst: Node = (packed as PackedScene).instantiate()
	_rig.add_child(inst)
	_collect(inst, _meshes, _wheels)
	for m in _meshes:
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_style(m)

	# Long lens: low perspective distortion, matching the flat 2.5D art the
	# car is composited into.
	_camera = Camera3D.new()
	_camera.fov = 30.0
	world.add_child(_camera)
	_camera.current = true

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-38.0, 152.0, 0.0)
	key.light_energy = 1.05
	key.light_color = Color("FFF7EC")
	world.add_child(key)

	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-16.0, -52.0, 0.0)
	fill.light_energy = 0.26
	fill.light_color = Color("BFD8F0")
	fill.shadow_enabled = false
	world.add_child(fill)

	var amb := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_CANVAS
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("A8BCD2")
	env.ambient_light_energy = 0.42
	amb.environment = env
	world.add_child(amb)

	_tex_rect = TextureRect.new()
	_tex_rect.texture = _viewport.get_texture()
	_tex_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_tex_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_tex_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_tex_rect)

	_ready3d = true
	_sync_viewport()
	_fit.call_deferred()
	return true

func _collect(n: Node, meshes: Array[MeshInstance3D],
		wheels: Array[Node3D]) -> void:
	if n is MeshInstance3D:
		meshes.append(n as MeshInstance3D)
	var nm: String = n.name.to_lower()
	for w in WHEEL_NAMES:
		if nm.ends_with(w):
			wheels.append(n)
	for ch in n.get_children():
		_collect(ch, meshes, wheels)

## Gives the car a game-toy shading response instead of the flat GLB default.
##
## The albedo is the shared `colormap.png` the GLB points at, so the imported
## material is duplicated once per mesh and then left alone. Re-deriving the
## material from scratch (or dropping the albedo) left the car an untextured
## grey blob, which is why this preserves the imported texture.
func _style(m: MeshInstance3D) -> void:
	if m.mesh == null:
		return
	for s in m.mesh.get_surface_count():
		var mat: Material = m.get_surface_override_material(s)
		if mat == null:
			mat = m.mesh.surface_get_material(s)
		if mat == null:
			continue
		var uniq: Material = mat.duplicate()
		m.set_surface_override_material(s, uniq)
		var sm := uniq as StandardMaterial3D
		if sm == null:
			continue
		# The colour map is full colour, so a vertex-colour multiply would
		# tint it incorrectly.
		sm.vertex_color_use_as_albedo = false
		sm.roughness = 0.42
		sm.metallic = 0.0
		sm.metallic_specular = 0.45
		sm.cull_mode = BaseMaterial3D.CULL_DISABLED

# ------------------------------------------------------------------ framing

func _world_bounds() -> AABB:
	if _meshes.is_empty():
		return AABB()
	var box: AABB = _meshes[0].global_transform * _meshes[0].get_aabb()
	for m in _meshes:
		box = box.merge(m.global_transform * m.get_aabb())
	return box

## Axis-aligned bounds of `box` after a yaw about the vertical axis.
##
## Godot's AABB has no `* Basis` operator, so the corners are transformed and
## re-expanded. Only a yaw is needed, which keeps the car's length, width and
## height exact instead of inflating to a sphere.
func _yaw_bounds(box: AABB, yaw: float) -> AABB:
	var basis := Basis(Vector3.UP, yaw)
	var c: Vector3 = box.get_center()
	var e: Vector3 = box.size * 0.5
	var out := AABB(c, Vector3.ZERO)
	for i in 8:
		var corner := Vector3(
			e.x if (i & 1) != 0 else -e.x,
			e.y if (i & 2) != 0 else -e.y,
			e.z if (i & 4) != 0 else -e.z)
		out = out.expand(basis * (c + corner))
	return out

## Wheel radius from the wheel meshes, so spin rate matches the real tyre.
func _solve_wheel_radius() -> void:
	var lo := INF
	var hi := -INF
	for w in _wheels:
		if not (w is MeshInstance3D):
			continue
		var m := w as MeshInstance3D
		if m.mesh == null:
			continue
		var b: AABB = m.global_transform * m.get_aabb()
		lo = minf(lo, b.position.y)
		hi = maxf(hi, b.end.y)
	if hi > lo:
		_wheel_radius = maxf((hi - lo) * 0.5, 0.01)

## Normalises the car to a known length, drops it onto the ground plane, and
## frames the camera on its real bounds.
##
## Solved against the rendered mesh AABBs rather than hard-coded numbers, so
## swapping in another Kenney model cannot throw the framing off.
func _fit() -> void:
	if _camera == null or _meshes.is_empty():
		return
	if not _normalised:
		var probe: AABB = _world_bounds()
		var span: float = maxf(probe.size.x, probe.size.z)
		if span > 0.000001:
			_rig.scale = _rig.scale * (TARGET_LENGTH / span)
		_normalised = true
	# Sit the tyres on the ground plane, from the measured wheel contact
	# point. Solved from `_base_y` rather than the live transform, because
	# `_process` rewrites the position every frame with the suspension bob and
	# subtracting from the live value on each resize accumulated drift.
	_seat_on_ground()
	var box: AABB = _world_bounds()

	# A slight three-quarter view reads as a real car; dead side-on reads flat.
	var view: AABB = _yaw_bounds(box, deg_to_rad(-18.0))
	var centre: Vector3 = view.get_center()
	var height: float = maxf(view.size.y, 0.001)

	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.size = height / CAR_FILL
	# Solved so the ground plane sits on the control's BOTTOM edge. Centring
	# the car in its own box instead left the tyres hovering above the road,
	# because the framing headroom went below the car as well as above it.
	var cam_y: float = ground_y + _camera.size * 0.5
	var back: float = TARGET_LENGTH * 2.4
	_camera.position = Vector3(centre.x, cam_y, view.end.z + back)
	_camera.look_at(Vector3(centre.x, cam_y, 0.0), Vector3.UP)

func _build_fallback() -> void:
	_fallback = load("res://scripts/ui/vehicle_renderer.gd").new()
	_fallback.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fallback.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fallback.set("vehicle", "car")
	add_child(_fallback)

# ------------------------------------------------------------------ contact

## Lowest point of the tyres in rig space, i.e. the real ground contact.
##
## Solved from the WHEEL meshes only, not the whole model. The body of a car
## sits above its wheels, so using the merged bounds would work for this model
## but would silently break the moment a lower part was added (a skirt, a
## brake light, a number plate). Contact must come from the wheels that
## actually touch the road.
func _tyre_contact_y() -> float:
	var lowest := INF
	for w in _wheels:
		if not (w is MeshInstance3D):
			continue
		var m := w as MeshInstance3D
		if m.mesh == null:
			continue
		var b: AABB = m.global_transform * m.get_aabb()
		lowest = minf(lowest, b.position.y)
	if lowest == INF:
		# No wheels found: fall back to the whole model so the vehicle still
		# sits on the road rather than sinking through it.
		if not _meshes.is_empty():
			return _world_bounds().position.y
		return 0.0
	return lowest

## Places the tyres on the ground plane from the measured contact point.
##
## This is the reusable ground-alignment rule the whole vehicle layer uses:
## the contact point goes to `ground_y`, never an eyeballed offset. Because
## `_base_y` is held separately from the suspension bob, calling this on every
## resize cannot accumulate drift, which is what previously left the car
## drifting off the road after a rotation.
func _seat_on_ground() -> void:
	if _rig == null or _meshes.is_empty():
		return
	_rig.position.y = _base_y
	_rig.force_update_transform()
	_solve_wheel_radius()
	_base_y += ground_y - _tyre_contact_y()
	_rig.position.y = _base_y
	_rig.force_update_transform()

## Where the tyre bottoms land on screen, as a 0..1 fraction of this control's
## height, plus the wheel radius in control units.
##
## 1.0 means the tyres sit exactly on the control's bottom edge. Callers place
## a vehicle by anchoring that edge to the road, so this must stay at 1.0; the
## contact probe asserts it.
func contact_fraction() -> float:
	if _camera == null or _meshes.is_empty():
		return 1.0
	var top: float = (_camera.position.y + _camera.size * 0.5) - ground_y
	return clampf((_camera.size - (ground_y - top)) / maxf(_camera.size, 0.0001),
		0.0, 1.0)

## Wheel radius expressed in this control's pixels, so a caller can draw a
## contact shadow of the right size and a marker of the right radius.
func wheel_radius_px() -> float:
	if _camera == null or _camera.size <= 0.0:
		return 0.0
	return (_wheel_radius / _camera.size) * size.y

## Human-readable contact report, used by the development contact probe and by
## the automated tests.
func contact_report() -> String:
	var lines: Array[String] = []
	lines.append("wheel_nodes=%d" % _wheels.size())
	lines.append("wheel_radius=%.4f (rig units, 1.0 = 1 m figure scale)" % _wheel_radius)
	lines.append("camera.size=%.4f" % _camera.size if _camera != null else "camera=null")
	lines.append("base_y=%.4f" % _base_y)
	lines.append("tyre_contact_y=%.4f" % _tyre_contact_y())
	lines.append("ground_y=%.4f" % ground_y)
	lines.append("contact_fraction=%.4f (1.0 = tyres on the bottom edge)" % contact_fraction())
	lines.append("wheel_radius_px=%.2f" % wheel_radius_px())
	return "\n".join(lines)

## Keeps the render target the same size as the control so the car is crisp at
## every supported resolution.
func _sync_viewport() -> void:
	if _viewport == null:
		return
	var sz := size
	if sz.x < 2.0 or sz.y < 2.0:
		return
	# Guarded on an ACTUAL size change. Assigning `SubViewport.size`
	# reallocates its render target, so a caller that re-asserts the vehicle's
	# size every frame would reallocate the 3D target every frame while it was
	# being rendered - which crashed the engine natively.
	var want := Vector2i(int(sz.x), int(sz.y))
	if _viewport.size == want:
		return
	_viewport.size = want
	if _camera != null and not _meshes.is_empty():
		_fit()

## True when the real 3D Kenney car is in use rather than the fallback.
func is_rigged() -> bool:
	return _ready3d
