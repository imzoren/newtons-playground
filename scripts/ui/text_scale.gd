class_name TextScale
extends RefCounted

## Centralised text-size scaling.
##
## Screens ask for a *semantic role* (not a pixel size) and the current user
## preference is applied here, so a single setting re-scales the entire
## application without touching any scene script.
##
## The pixel sizes are NOT declared here: `ThemeFactory.FONT_SIZES` is the one
## type scale, and this file is the runtime-SCALING half of it. The table below
## only translates the legacy semantic names this API was introduced with onto
## canonical `ThemeFactory` roles, so exactly one place decides how big any
## given piece of type is.

## The four steps a learner can choose.
##
## The old build had three: small 0.86, medium 1.0, large 1.18. The biggest
## step was not much bigger than the default, so a learner who needed large
## text had nowhere further to go. There are four now, and `extra large`
## reaches 1.32.
const SMALL := 0.88
const NORMAL := 1.0
const LARGE := 1.16
const EXTRA_LARGE := 1.32

## The legacy name for NORMAL. A save file written by the old build stores
## "medium", and it must still open on the new one.
const MEDIUM := 1.0

## The setting keys, in the order the Settings screen offers them.
const STEPS := ["small", "normal", "large", "xlarge"]

## The canonical key for a setting value, so that "medium" and "normal" are
## the same choice and the screen highlights the right one.
static func canonical(which: String) -> String:
	match which:
		"small":
			return "small"
		"large":
			return "large"
		"xlarge", "extra_large", "extra large":
			return "xlarge"
		_:
			return "normal"

## Legacy role name -> canonical `ThemeFactory.FONT_SIZES` role.
## A name that is already canonical ("body", "label", "small", "tiny",
## "score", "xp") needs no entry: `base_px` looks it up directly.
const ROLE_MAP := {
	"display": "game_title",
	"h1": "screen_title",
	"h2": "pill",
	"h3": "bar",
	"h4": "section",
	"title": "section",
	"caption": "small",
}

static var _factor: float = 1.0
static var _setting: String = "normal"
static var _listeners: Array[Callable] = []

## The theme's default font size, captured once so the factor is applied to
## the BASE and not to the base times the factor.
static var _theme_base_size: int = 0

## The per-type base sizes, captured once for the same reason.
static var _theme_type_base: Dictionary = {}

## Every control we scaled, remembered with the size it was built at, so a
## live preference change re-scales controls that are already on screen
## instead of only newly created ones.
static var _tracked: Array[Dictionary] = []

## The same records, keyed by `instance id|theme item`, so looking one up is
## one dictionary read. Every screen now builds its type through this module,
## and a long session creates thousands of labels: a linear scan per label
## would make building a screen cost more the longer the app runs.
static var _tracked_index: Dictionary = {}

static func load_setting() -> void:
	_setting = canonical(str(SaveStore.get_setting("text_size", "normal")))
	apply(_setting, false)

## Remembers a control and the *unscaled* font size it should honour.
## `prop` is the theme item the size was written to: almost always
## `font_size`, but a RichTextLabel reads `normal_font_size` and
## `bold_font_size` instead.
static func track(ctrl: Control, base_size: int, prop: String = "font_size") -> void:
	if not is_instance_valid(ctrl):
		return
	# Store as an instance ID, not an Object reference: a freed Control would
	# otherwise make every later `_tracked` access an invalid-instance error.
	var id: int = ctrl.get_instance_id()
	var key: String = "%d|%s" % [id, prop]
	var known: Variant = _tracked_index.get(key)
	if known is Dictionary:
		(known as Dictionary).base = base_size
		return
	var entry := {"id": id, "base": base_size, "prop": prop}
	_tracked.append(entry)
	_tracked_index[key] = entry

## The theme types that carry their OWN default font size, so the factor has
## to be applied to each of them and not only to the theme's default.
##
## The engine's fallback theme gives `Label`, `Button` and the rest a
## `font_size` of their own, and a control that never sets a size resolves
## against those - not against `default_font_size`. Scaling only the default
## would therefore have left the whole class of unsized controls outside the
## setting.
const THEME_FONT_TYPES := [
	"Label", "Button", "RichTextLabel", "LineEdit", "CheckButton",
	"CheckBox", "OptionButton", "MenuButton", "TooltipLabel", "PopupMenu",
	"ItemList", "TabBar", "Tree", "TextEdit", "LinkButton",
]

## Keeps the theme's default sizes in step with the preference.
##
## A control that never sets a size of its own falls back to the theme, so
## without this there would be a class of controls the setting could not
## reach.
##
## The theme that is scaled is the one the engine resolves against: the
## project's own theme when it has one, and the engine's fallback theme
## otherwise. The project's `gui/theme/custom_theme` setting is not an
## engine setting - the engine reads `gui/theme/custom` - so the shipped
## theme is not in the chain and the fallback theme is the one that counts.
static func _apply_theme_default() -> void:
	var theme: Theme = ThemeDB.get_project_theme()
	if theme == null:
		theme = ThemeDB.get_default_theme()
	if theme == null:
		return
	if _theme_base_size <= 0:
		_theme_base_size = int(theme.default_font_size)
		_theme_type_base.clear()
		for type_name in THEME_FONT_TYPES:
			var own: int = theme.get_font_size("font_size", type_name)
			_theme_type_base[type_name] = own if own > 0 else _theme_base_size
	theme.default_font_size = int(round(float(_theme_base_size) * _factor))
	for type_name in THEME_FONT_TYPES:
		var base: int = int(_theme_type_base.get(type_name, _theme_base_size))
		theme.set_font_size("font_size", type_name,
			int(round(float(base) * _factor)))


static func _reapply_to_tracked() -> void:
	# One pass forwards, and the lookup index is rebuilt as the freed controls
	# are dropped. This runs once per preference change, not per frame.
	var alive: Array[Dictionary] = []
	var index: Dictionary = {}
	for entry in _tracked:
		var obj: Object = instance_from_id(int(entry.id))
		if obj != null and obj is Control:
			var c := obj as Control
			if c.is_inside_tree():
				var prop: String = str(entry.get("prop", "font_size"))
				c.add_theme_font_size_override(prop,
					int(round(float(entry.base) * _factor)))
				alive.append(entry)
				index["%d|%s" % [int(entry.id), prop]] = entry
	_tracked = alive
	_tracked_index = index

static func apply(which: String, persist: bool = true) -> void:
	var key := canonical(which)
	_setting = key
	match key:
		"small":
			_factor = SMALL
		"large":
			_factor = LARGE
		"xlarge":
			_factor = EXTRA_LARGE
		_:
			_factor = NORMAL
	if persist:
		SaveStore.set_setting("text_size", key)
	_apply_theme_default()
	_reapply_to_tracked()
	for cb in _listeners:
		if cb.is_valid():
			cb.call(_factor)

static func factor() -> float:
	return _factor

static func setting() -> String:
	return _setting


## The factor for a step, without applying it. For a screen that wants to
## show what a step would look like.
static func factor_for(which: String) -> float:
	match canonical(which):
		"small":
			return SMALL
		"large":
			return LARGE
		"xlarge":
			return EXTRA_LARGE
		_:
			return NORMAL

## The UNSCALED pixel size a role resolves to: an explicit `base` when the
## caller already has one (every `UIKit.label` does), otherwise the canonical
## `ThemeFactory` size for that role.
static func base_px(role: String, base: int = -1) -> int:
	if base > 0:
		return base
	var canonical: String = str(ROLE_MAP.get(role, role))
	return int(ThemeFactory.FONT_SIZES.get(canonical,
		ThemeFactory.FONT_SIZES["body"]))

## Returns the scaled pixel size for a semantic role.
static func px(role: String, base: int = -1) -> int:
	return int(round(float(base_px(role, base)) * _factor))

## Applies a scaled font size directly to a Label and registers it for
## live preference changes.
static func apply_to_label(label: Label, role: String, base: int = -1) -> void:
	if is_instance_valid(label):
		label.add_theme_font_size_override("font_size", px(role, base))
		track(label, base_px(role, base))

## Applies a scaled font size to any Control and registers it for live
## preference changes.
static func apply_to(ctrl: Control, role: String, base: int = -1) -> void:
	if is_instance_valid(ctrl):
		ctrl.add_theme_font_size_override("font_size", px(role, base))
		track(ctrl, base_px(role, base))

## Applies a scaled font size to a named theme item, for the controls that do
## not read `font_size`: a RichTextLabel takes `normal_font_size` and
## `bold_font_size`. The value is tracked like `apply_to`, so the learner's
## choice re-sizes it later without the caller connecting a listener.
static func apply_to_prop(ctrl: Control, prop: String, base: int) -> void:
	if is_instance_valid(ctrl) and base > 0:
		ctrl.add_theme_font_size_override(prop, int(round(float(base) * _factor)))
		track(ctrl, base, prop)

## Sets a pixel size the screen has already fitted to the box it has.
##
## Use this where a loop measures the text and shrinks the type until it fits,
## and that loop already multiplies by `factor()` - the fitted value is a final
## pixel size, not a design size. The size still goes through this module, so
## no screen decides a font size on its own, and the screen re-fits whenever it
## lays out again.
## `ctrl` is any theme owner: a Control, or a Window such as a PopupMenu.
static func apply_fitted(ctrl: Node, px: int, prop: String = "font_size") -> void:
	if ctrl != null and is_instance_valid(ctrl) and px > 0 \
			and ctrl.has_method("add_theme_font_size_override"):
		ctrl.call("add_theme_font_size_override", prop, px)

static func on_change(cb: Callable) -> void:
	if not _listeners.has(cb):
		_listeners.append(cb)

static func clear_listeners() -> void:
	_listeners.clear()
	_tracked.clear()
	_tracked_index.clear()
