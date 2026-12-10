class_name QuizScene
extends Control

## The quiz's physics panel: one 2D scene per law, all built from the same parts
## as the labs.
##
## =========================================================================
## WHY THE QUIZ HAS ITS OWN SCENE PER LAW
##
## It used to be one bus for all three laws, so the Second and Third Law quizzes
## were answered next to a picture of a bus - a learner was asked about a wall
## while looking at a bus. The First Law panel (`bus_diagram.gd`) is the approved
## benchmark and is left exactly as it is; the other two are new and are built
## from `LabScenery`, `LabProps` and `passenger_art.gd`, which are the same
## pieces the three labs use.
##
## =========================================================================
## WHAT IT DOES, AND WHEN
##
##   BEFORE an answer   a clean, STATIC scene. No looping animation of any kind:
##                      playing the physics before the learner has committed would
##                      hand them the answer, and the First Law panel already
##                      established that rule by refusing to animate until asked.
##   AFTER an answer    `play_demo(correct)` runs the demonstration ONCE and then
##                      holds it. A correct answer gets the full sequence that
##                      explains why; a wrong one gets a shorter, targeted beat
##                      that shows the concept the right answer rests on. Never a
##                      random animation, and never a different scene for a wrong
##                      answer than for a right one - only a shorter one.
##
## Every scene implements:
##   `reset_demo()`      back to the idle pose
##   `play_demo(correct)` run the demonstration once, then hold

const BusScript := preload("res://scripts/ui/bus_diagram.gd")
const CartScript := preload("res://scripts/ui/quiz_scene_cart.gd")
const WallScript := preload("res://scripts/ui/quiz_scene_wall.gd")

## Builds the panel for a law. Returns a Control exposing `reset_demo()` and
## `play_demo(correct)`.
static func for_law(law_id: String) -> Control:
	match law_id:
		"second":
			return CartScript.new()
		"third":
			return WallScript.new()
		_:
			# First Law: the existing bus panel, unchanged.
			return BusScript.new()
