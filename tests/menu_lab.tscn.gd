extends Control
## A MENU-ONLY scene, for the coverage test.
##
## There is no player, no physics body and nothing to drive. The bot
## presses the game's actions and nothing moves, because there is
## nothing here to move. A run like this finds no bugs - which is
## exactly why a report has to say that the bot never left the menu.

func _ready() -> void:
	# The lab defines its own input actions, like the bug lab does, so
	# the agent has real buttons to press and the run is realistic.
	_add_action("move_left", KEY_A)
	_add_action("move_right", KEY_D)
	_add_action("move_forward", KEY_W)
	_add_action("move_back", KEY_S)

	var label := Label.new()
	label.text = "MAIN MENU"
	label.position = Vector2(40.0, 40.0)
	add_child(label)


func _add_action(action: StringName, key: Key) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.45)
	var event := InputEventKey.new()
	event.physical_keycode = key
	for existing in InputMap.action_get_events(action):
		if existing.as_text() == event.as_text():
			return
	InputMap.action_add_event(action, event)
