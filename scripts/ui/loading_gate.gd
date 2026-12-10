class_name LoadingGate
extends RefCounted

## Wraps a full-screen branded loading moment around a navigation call.
## Automatically skipped in headless/test runs, and always self-releases
## so a stuck screen can never gate the app.

static var _holder: CanvasLayer = null
## The queued navigation, so force_release() can run it early.
static var _pending_release: Callable
## Per-gate release state.
##
## These used to be STATIC: one `_fired` flag and one `_pending_release` shared
## by every gate ever created, while each `run_and_then` builds its OWN `release`
## closure and its own 3-second watchdog timer. A second gate reset `_fired` and
## overwrote `_pending_release`, so the first gate's still-pending watchdog could
## later fire and steal the second gate's release state - leaving the
## full-screen loading overlay (`mouse_filter = STOP`) permanently on top of the
## app, with `force_release()` no longer able to dismiss it.
##
## Now each run owns its state. The statics only describe the CURRENTLY SHOWING
## overlay, which is the single thing `is_busy()` and `force_release()` need.
static var _active_token: int = 0
static var _active_fired: bool = false

static func is_busy() -> bool:
	return _holder != null and is_instance_valid(_holder)

## Immediately runs any pending navigation that is still waiting on the
## loading moment and tears the overlay down.
##
## Without this, a screen whose owner was freed (for example by a test harness
## between checks) can still fire its queued callback later and navigate the
## app out from under the caller. Safe to call when idle.
static func force_release() -> void:
	if not is_busy():
		_pending_release = Callable()
		return
	var cb: Callable = _pending_release
	_pending_release = Callable()
	_active_fired = true
	if is_instance_valid(_holder):
		_holder.queue_free()
	_holder = null
	if cb.is_valid():
		cb.call()

static func run_and_then(next_call: Callable, min_time: float = 0.85) -> void:
	if DisplayServer.get_name() == "headless":
		if next_call.is_valid():
			next_call.call()
		return
	if is_busy():
		if next_call.is_valid():
			next_call.call()
		return

	var root: Window = Engine.get_main_loop().root
	var mine := CanvasLayer.new()
	mine.layer = 150
	root.add_child(mine)

	var screen: Control = preload("res://scenes/components/loading_screen.tscn").instantiate()
	mine.add_child(screen)

	_holder = mine
	_active_token += 1
	var token: int = _active_token
	_active_fired = false
	_pending_release = Callable()

	var release := func() -> void:
		# Only THIS run's overlay is ever torn down, and only once. A stale
		# watchdog from an earlier run can fire harmlessly.
		if token != _active_token or _active_fired:
			return
		_active_fired = true
		if token == _active_token:
			_pending_release = Callable()
			if is_instance_valid(mine):
				mine.queue_free()
			if _holder == mine:
				_holder = null
		if next_call.is_valid():
			next_call.call()

	_pending_release = release
	screen.play(release, min_time)

	# The screen calls release() when the bus clears the road (or the time box
	# expires). This watchdog is the final safety net.
	var timer: SceneTreeTimer = root.get_tree().create_timer(3.0)
	timer.timeout.connect(release)
