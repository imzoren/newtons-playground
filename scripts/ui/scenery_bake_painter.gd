class_name SceneryBakePainter
extends Control

## One-shot painter used by a lab drawer to bake its STATIC scenery layers
## into textures (see inertia_drawer.gd `_bake_scenery`).
##
## Each mode reproduces exactly the calls the live drawer makes for that
## layer, at travel = 0, into a strip wider than the viewport. The drawer
## then blits the strip with a source offset derived from the same travel
## formulas the live painters use, so the picture is pixel-identical - it
## is only tessellated once instead of every frame. Modes:
##   0 sky (no clouds; clouds stay dynamic in the drawer)
##   1 skyline far layer      2 skyline near layer
##   3 trees                  4 verge + asphalt (road base, no dashes)
##   5 stage vignette (screen-space, travel-independent)

var mode: int = 0
var road_y_px: float = 0.0
## Zoom-1 pixels-per-metre for the tick strip (mode 6); set by the drawer.
var strip_ppm: float = 26.0


func _ready() -> void:
	# The bake viewport renders UPDATE_ONCE; make sure this painter is
	# actually dirtied for that one render instead of relying on the
	# default first-frame draw call.
	queue_redraw()


func _draw() -> void:
	var sz: Vector2 = size
	if sz.x <= 0.0 or sz.y <= 0.0 or road_y_px <= 0.0:
		return
	match mode:
		0:
			LabScenery.draw_sky(self, sz, road_y_px, 0.0, 26.0,
				{"show_clouds": false})
		1:
			var horizon: float = road_y_px - sz.y * 0.055
			LabScenery._skyline_layer(self, sz, horizon, sz.y * 0.075,
				0.055, Color("A9C4CC"), 26.0, 0, 0.0)
		2:
			var horizon: float = road_y_px - sz.y * 0.055
			LabScenery._skyline_layer(self, sz, horizon, sz.y * 0.095,
				0.115, Color("C1D6DC"), 34.0, 3, 0.0)
		3:
			LabScenery.draw_trees(self, sz, road_y_px, 0.0)
		4:
			LabScenery.draw_verge(self, sz, road_y_px, 0.030)
			LabScenery.draw_asphalt(self, sz, road_y_px, sz.y - road_y_px)
		5:
			LabScenery.draw_stage_vignette(self, sz)
		6:
			# Distance-tick strip at zoom 1 over the whole 0..60 m span,
			# road_y local 0 so the band sits at strip rows 6..26. The
			# drawer blits the window the camera is over, scaling the
			# source width by 1/zoom so ticks stay world-anchored.
			LabScenery.draw_distance_ticks(self, sz, 0.0, strip_ppm, 60.0, 0.0)
		7:
			# One cloud sprite, prims identical to the drawer's `_cloud`
			# at scale 1, anchor at canvas (32, 30).
			var col := Color(1, 1, 1, 0.82)
			var a := Vector2(32, 30)
			draw_circle(a, 17.0, col)
			draw_circle(a + Vector2(20, -7), 21.0, col)
			draw_circle(a + Vector2(42, 2), 14.0, col)
			draw_rect(Rect2(a, Vector2(42, 17)), col)
