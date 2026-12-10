extends Node2D

## VelocityArrows — the visual half of Session 3's "Identify What Changed" lab.
##
## ============================================================================
## WHAT IT IS
## ============================================================================
##
## A child of the Second Law lab's stage: two signed velocity arrows drawn on
## the road band — the "before" arrow (the initial speed) and the "after"
## arrow (the speed the solver actually delivered). The numbers beside them
## live in the lab's controls panel ("Before: +2.0 m/s" / "After: +8.0 m/s");
## this node draws the arrows themselves so the direction change and the
## magnitude change are visible, not just read.
##
## ============================================================================
## COORDINATE SPACE
## ============================================================================
##
## This node draws in the same pixel space as the lab's `force_drawer`: metres
## converted once, in `_draw()`, through `LabUnits` and the follow camera's
## `cam_x_m`/`zoom`. The lab pushes those values on every tick, exactly the
## way it pushes the drawer's arrays.

const ARROW_LENGTH_M_PER_M_S := 0.34
const ARROW_WIDTH_M := 0.055
const ARROW_COLOR := Color("4A5F6F")

var _cam_x_m: float = 0.0
var _zoom: float = 1.0
var _road_y_px: float = 0.0
var _before_x_m: float = 0.0
var _before_v_m_s: float = 0.0
var _after_x_m: float = 0.0
var _after_v_m_s: float = 0.0
var _draw_after: bool = false

func set_cam(cam_x_m: float, zoom: float) -> void:
	_cam_x_m = cam_x_m
	_zoom = zoom

func set_road_y_px(y_px: float) -> void:
	_road_y_px = y_px

func set_before(x_m: float, v_m_s: float) -> void:
	_before_x_m = x_m
	_before_v_m_s = v_m_s
	_draw_after = false
	queue_redraw()

func set_after(x_m: float, v_m_s: float) -> void:
	_after_x_m = x_m
	_after_v_m_s = v_m_s
	_draw_after = true
	queue_redraw()

func _draw() -> void:
	_draw_arrow(_sx(_before_x_m), _before_v_m_s * ARROW_LENGTH_M_PER_M_S)
	if _draw_after:
		_draw_arrow(_sx(_after_x_m), _after_v_m_s * ARROW_LENGTH_M_PER_M_S)

func _sx(x_m: float) -> float:
	return (x_m - _cam_x_m) * LabUnits.m_to_px(1.0) * _zoom

func _draw_arrow(x_px: float, len_m: float) -> void:
	var len_px: float = len_m * LabUnits.m_to_px(1.0)
	if absf(len_px) < 0.5:
		return
	var dir: float = signf(len_px)
	var tip := Vector2(x_px, _road_y_px)
	var start := tip - Vector2(len_px, 0.0)
	draw_line(start, tip, ARROW_COLOR, 3.0)
	# Arrowhead: a small triangle at the tip, its base between tip and start.
	var head: float = clampf(absf(len_px) * 0.5, 6.0, 26.0)
	var base := tip + Vector2(dir * head, 0.0)
	var w: float = 9.0
	draw_polygon(PackedVector2Array([
		tip, base + Vector2(0.0, -w), base + Vector2(0.0, w),
	]), PackedColorArray([ARROW_COLOR, ARROW_COLOR, ARROW_COLOR]))
