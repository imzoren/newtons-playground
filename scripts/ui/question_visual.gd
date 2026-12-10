class_name QuestionVisual
extends PhysicsVisual

## The quiz's per-question illustration panel.
##
## =========================================================================
## WHAT THIS IS
## =========================================================================
##
## The Progress Check used to show one bus for every First Law question and one
## cart / wall for the other two laws, whatever the question actually asked. A
## learner could be answering about a coin on a card while looking at a bus.
##
## This panel looks up the CURRENT question id in `data/question_visuals.json`
## and draws that question's own scene. The scene language is `PhysicsVisual`;
## this class adds the lookup and the idle/demonstrate rule the quiz relies on:
## the picture is still until the learner has answered, then its one-shot
## demonstration plays and holds.
##
## The mapping is complete for the 150 official questions and is checked by
## `--verify-visuals`.

var qid: String = ""

func _ready() -> void:
	super._ready()
	resized.connect(queue_redraw)

## Points the panel at a question. The quiz engine calls this on every question
## load, including a revisit, immediately before `reset_demo()`.
func set_question(id: String) -> void:
	qid = id
	set_spec(QuestionVisualData.for_id(id))
