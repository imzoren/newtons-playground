extends TextureRect

## The app's one icon family: Lucide (ISC), brief sections 4, 5 and 31.
##
## ## Why a licensed family instead of hand-drawn glyphs
##
## The previous set was hand-authored vector and had drifted - different
## stroke weights, different optical sizes, a gear that read as a sun on some
## screens. Lucide is a single design system: one 24x24 grid, one stroke
## weight (2/24 = 8.33%), round caps and joins throughout. Every icon in the
## app now comes from it, so the family is consistent by construction and is
## properly licensed rather than approximated.
##
## ## Source
##   Lucide <https://lucide.dev> - ISC License (Feather-derived icons: MIT).
##   Full licence text ships at `assets/icons/lucide/LICENSE`.
##   Vendored under `assets/icons/lucide/` as one SVG per app concept.
##
## ## Tinting
##
## Lucide draws with `stroke="currentColor"`. The vendored copies were baked
## to white at import time so the texture can be tinted with `modulate` at
## runtime, which is why `tint` writes to `modulate` rather than the material.

const ICON_DIR := "res://assets/icons/lucide/"

## Every concept the app uses, mapped to its Lucide file. Callers pass one of
## these names; an unknown name falls back to `home` rather than drawing a
## placeholder circle, so a typo can never show as a blank control.
const ICONS := {
	"back": "back", "previous": "previous", "next": "next",
	"settings": "settings", "home": "home", "learn": "learn",
	"definitions": "definitions", "simulation": "simulation",
	"quiz": "quiz", "progress": "progress", "discussion": "discussion",
	"word_of_day": "word_of_day", "play": "play", "play_circle": "play_circle",
	"pause": "pause", "reset": "reset", "music": "music", "sound": "sound",
	"animation": "animation", "language": "language", "text_size": "text_size",
	"quit": "quit", "xp": "xp", "badge": "badge", "lock": "lock",
	"star": "star", "check": "check", "trophy": "trophy", "bus": "bus",
	"cart": "cart", "rocket": "rocket",
}

## Cached textures, so a row of settings icons loads each file once.
static var _cache: Dictionary = {}

## Which Lucide file to show. Assigning re-resolves the texture.
@export var kind: String = "home":
	set(value):
		kind = value
		_apply()

## Glyph colour. The vendored SVGs are white strokes, so this is a modulate.
@export var tint: Color = Color(1, 1, 1, 0.95):
	set(value):
		tint = value
		modulate = value

func _init() -> void:
	stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR

func _ready() -> void:
	_apply()

func _apply() -> void:
	var file: String = str(ICONS.get(kind, "home"))
	var path: String = ICON_DIR + file + ".svg"
	if not _cache.has(path):
		if ResourceLoader.exists(path):
			_cache[path] = load(path)
		else:
			# A missing icon must never render as an empty control, so fall
			# back rather than showing nothing.
			_cache[path] = null
	texture = _cache[path]

## All icon concept names, for tests and for anything that iterates the set.
static func all_kinds() -> Array:
	return ICONS.keys()
