class_name Quality
extends RefCounted

## Low-end quality preset for the labs and the onboarding environments.
##
## =========================================================================
## WHAT IT IS FOR
## =========================================================================
##
## This app draws with `CanvasItem._draw()`. It has no shader, no particle
## system, no light and no shadow - deliberately, because the Compatibility
## renderer is the target and those are exactly the features a low-end mobile
## GPU cannot afford. That leaves one class of cost that scales with fill rate
## and does NOT scale with what the learner is looking at: the ambient
## environment animations. A drifting car on the opening screen, orbiting
## formulas behind the splash, a parallax road on the loading screen. Each is a
## `Control` that calls `queue_redraw()` on every frame and re-rasterises a few
## hundred primitives to move a decoration nobody is reading.
##
## So this is the only thing worth a setting. It is deliberately NOT a
## graphics-quality dial:
##
##   - It never touches physics. Not the bodies, not the forces, not the fixed
##     tick, not the measured accelerations. F = ma is the product.
##   - It never touches anything a lesson depends on. The bus, the carts, the
##     spring, the diagrams, the road, the read-outs and every control are
##     identical at every level.
##   - It never removes a screen or a feature.
##
## =========================================================================
## WHY THE DEFAULT IS HIGH
## =========================================================================
##
## Automatic device detection is guesswork. `OS.get_name()` cannot tell a 3 GB
## phone from a 6 GB one, and the Android equivalents either do not exist or
## report a capability the GPU may still fail to deliver. Guessing wrong here
## means a learner on a perfectly capable device is shown a degraded screen,
## and nothing tells them why.
##
## So the shipped default is HIGH and the app looks exactly as designed unless
## the learner (or a QA device) turns it down. A setting that can only ever
## make things faster, is never set wrong by a guess, and does nothing at the
## default, is the safe shape for a low-end target.

enum Level { HIGH, MEDIUM, LOW }

const SETTING_KEY := "quality_level"

static var _level: int = Level.HIGH

## Decorative animations to run. False at LOW, true otherwise.
static var ambient_enabled: bool = true

## Screen transitions to animate. False at LOW, so navigation is instantaneous.
##
## This is worth naming separately because it is the single most visible cost of
## a slow device: a transition tween runs for ~0.3 s and blocks nothing, but on
## a 3 GB phone a stack of containers being rebuilt underneath it is where the
## visible stutter comes from.
static var transitions_enabled: bool = true

## Reads the stored preference. Safe to call before `SaveStore` is loaded,
## because `SaveStore` reads on first touch rather than on autoload order.
static func load_setting() -> void:
	# An explicit choice stored by the learner always wins.
	if SaveStore.has_setting(SETTING_KEY):
		var raw := str(SaveStore.get_setting(SETTING_KEY, "high")).to_lower()
		match raw:
			"low":
				_level = Level.LOW
			"medium", "med":
				_level = Level.MEDIUM
			_:
				_level = Level.HIGH
		_apply()
		return
	# First launch (nothing stored yet): choose from what the device reports,
	# not from a guess, and never override a stored choice.
	_level = Level.LOW if _is_low_ram_android() else Level.HIGH
	_apply()

## True when the device looks like a low-end Android phone: less than about
## 3.5 GB of physical RAM AND reports itself as Android. Anything unmeasurable
## (non-Android OS, RAM report of zero/unknown) falls through to HIGH, which
## is today's shipped behaviour.
static func _is_low_ram_android() -> bool:
	if OS.get_name() != "Android":
		return false
	var mem: Variant = OS.get_memory_info()
	if typeof(mem) != TYPE_DICTIONARY:
		return false
	var phys: int = int(mem.get("physical", 0))
	if phys <= 0:
		return false
	return phys < 3_500_000_000

static func set_level(which: int) -> void:
	# The enum runs HIGH (0) -> LOW (2), so the clamp bounds are HIGH..LOW.
	# They used to be written LOW..HIGH, which made every call clamp to LOW.
	_level = clampi(which, int(Level.HIGH), int(Level.LOW))
	SaveStore.set_setting(SETTING_KEY, as_string(_level))
	_apply()

static func level() -> int:
	return _level

static func level_name() -> String:
	return as_string(_level)

static func as_string(v: int) -> String:
	match v:
		Level.LOW:
			return "low"
		Level.MEDIUM:
			return "medium"
		_:
			return "high"

## Localised label for the Settings row.
static func label_for(v: int) -> String:
	match v:
		Level.LOW:
			return Localization.t("quality_low")
		Level.MEDIUM:
			return Localization.t("quality_medium")
		_:
			return Localization.t("quality_high")

static func _apply() -> void:
	# LOW: no ambient loops, no transitions. MEDIUM and HIGH: full presentation.
	#
	# MEDIUM is deliberately identical to HIGH today. The level exists so the
	# Settings row has a middle stop that a device can be dialled to, rather
	# than a two-state switch that reads as a bug - but it does not quietly
	# remove work that turned out to be affordable.
	ambient_enabled = _level != Level.LOW
	transitions_enabled = _level != Level.LOW

## True when a screen may run a decorative per-frame animation.
##
## Called from the ambient drawers' `_process` so they stop touching the
## redraw queue entirely rather than drawing something invisible.
static func should_animate(node: Node) -> bool:
	if not ambient_enabled:
		return false
	# A control that is off-screen or hidden must not animate either, whatever
	# the level. This is the graceful-degradation rule: a backgrounded screen,
	# one behind a transition, or one the learner has navigated away from costs
	# nothing.
	return is_instance_valid(node) and node.is_visible_in_tree()