extends Node
## Bugpup - the part that actually plays the game and watches it.
##
## Lives only while a Bugpup session is active. It:
##   1. presses random actions from the game's own input map
##   2. checks eight things every physics frame
##   3. replays any finding 3 times to confirm it before reporting it
##
## Everything is local. No network, no cloud, no AI model.
##
## API notes (verified against the Godot 4.6.3 class reference):
##   - `Input.action_press(action, strength)` / `Input.action_release(action)`
##   - `InputMap.get_actions()` returns Array[StringName]
##   - `is_nan(x: float) -> bool` and `is_inf(x: float) -> bool` are
##     GLOBAL functions in @GlobalScope. There is NO Vector3.is_nan().
##     `Vector3.is_finite() -> bool` does exist and covers NaN + INF.
##   - `CharacterBody3D.get_slide_collision(i)` returns a
##     **KinematicCollision3D** (there is no "Collision3D" class).
##     KinematicCollision3D has get_normal(), get_depth(), get_collider().
##   - `PhysicsDirectSpaceState3D.intersect_ray(params)` returns an Array
##   - `PhysicsRayQueryParameters3D.create(from, to)` exists
##   - `PhysicsShapeQueryParameters3D` has NO create(); assign members.
##     `shape_rid` takes a RID from `Shape3D.get_rid()` (from Resource).
##   - `Node.get_viewport()`, `Node3D.get_world_3d()`
##   - `Viewport.get_texture()` -> ViewportTexture, whose `get_image()`
##     comes from Texture2D.
##   - `Performance.get_monitor(Performance.TIME_FPS)`
##   - `Node.get_name()` is a method on Node; `name` is also a property.

## How many frames the driver probe looks at, before and after a
## press.
const DRIVER_PROBE_FRAMES := 6

const REPORT_DIR := "user://bugpup_reports"
const API_PATH := "res://addons/bugpup/bugpup_api.gd"

# --------------------------------------------------------------- tunables

@export var duration_seconds := 60.0
@export var seed_value := 20261116
@export var action_hold_frames := 6
@export var idle_frames := 3
# How long after the bot's last input event a reversal is excused as
# "the bot did it". It has to cover the key it held, the gap before
# the next key, and the body's momentum carrying over afterwards.
@export var bot_input_grace := 20

@export var jitter_flips := 6
@export var jitter_window_frames := 45
@export var jitter_max_avg_step := 0.25
# The distance a body must travel over the jitter window for its
# reversals to count. A still body moves a fraction of a unit in
# float noise; an oscillating one travels a real distance.
@export var jitter_min_path := 0.3
# Jitter is a body SHAKING IN PLACE, not a body moving. Two extra
# checks say so, and the old rule's numbers above stay exactly as
# they were:
#   - the swing must be smaller than the body's own radius, and
#   - the reversals must come several times a second.
# A body that walks and turns around on purpose swings many
# body-lengths wide and reverses once every few seconds.
@export var jitter_min_reversals_per_second := 3.0

@export var out_of_bounds_y := -50.0
@export var out_of_bounds_radius := 120.0
# The margin around the level, as a fraction of the level's own
# size. A body has to get this far past the edge before it counts.
@export var out_of_bounds_margin := 0.25

@export var stuck_depth := 0.25
@export var stuck_normal_cancel := 0.5

@export var lag_spike_ms := 120.0
@export var lag_window := 30
# The median frame time has to be at least this for a spike to mean
# anything. A median of zero means the clock is not measuring the
# frames, and any frame at all would look like a spike.
@export var lag_min_median_ms := 0.05

@export var softlock_seconds := 25.0
@export var freeze_seconds := 6.0
# How far a body must have travelled before it can be called
# frozen. A prop that never moved is scenery.
@export var freeze_min_travel := 0.5

@export var replay_attempts := 3
# How long a replay may keep running, past the last recorded input,
# waiting for the same kind of finding to come back. A finding that
# needs time to develop - a body falling out of the world, for
# instance - cannot reproduce inside the input span alone.
@export var replay_max_seconds := 10.0

# How many recent positions the tunnel check casts a ray from.
@export var tunnel_history_frames := 4

# --------------------------------------------------------------- state

var active := false
var rng := RandomNumberGenerator.new()

var _pressed: Array[StringName] = []
var _hold_left := 0
var _idle_left := 0
var _elapsed := 0.0
var _ticks := 0
var _last_frame_usec := 0
var _last_frame_ms := 0.0
var _frame_ms: Array[float] = []
var _last_progress_usec := 0
var _seen_progress := false

var _body_state := {}
var _quarantined := {}
# The number of physics frames since the CURRENT scene was loaded.
# The input log is written against this, not against _ticks: the
# agent's own counter starts whenever the agent happens to start,
# which can be several frames after the scene, and that gap varies
# from run to run. A replay reloads the scene and re-drives the
# inputs, so the inputs must be stamped with the game's own frame
# count for the replay to put them in the same place.
var _scene_ticks := 0
var _watched_scene: Node = null
# The engine's own physics frame counter at the moment the current
# scene was loaded. The input log is stamped with the ENGINE's frame
# number, not the agent's: the agent may start several frames after
# the scene does, and that gap is not the same every run. The engine's
# counter has no such gap - it counts every physics frame of the game,
# and it keeps counting across a scene reload, so a replay can put
# the inputs back on exactly the frames they happened on.
var _scene_loaded_at_frame := 0
var _last_screenshot := ""
var _last_input_frame := -999
var _input_log: Array = []
var _pending := {}
var _confirmed: Array = []
var _confirmed_keys := {}
var _partial: Array = []
var _partial_keys := {}
var _extents := AABB()
var _extents_scene: Node = null
var _extents_ready := false
var _extents_measured_tick := -100

# --------------------------------------------------------------- logger
#
# The game's OWN errors, read through the engine's Logger hook.
#
# OS.add_logger was added in Godot 4.5. The Logger class has two
# virtual methods, per the class reference:
#
#   _log_error(function, file, line, code, rationale, editor_notify,
#              error_type, script_backtraces)
#   _log_message(message, error)
#
# The hook has to be attached BEFORE the error happens: a script error
# raised before the hook is attached is printed by the engine and
# never reaches it. That is why this is attached when the agent
# starts, not when the report is written.
#
# These are the GAME'S errors. They are not Bugpup findings and they
# never count against the game - they are shown so that whoever reads
# the report can see what the game was printing while it played.

## The errors the game printed, and how many times each was printed.
var _game_errors := {}
## The order the errors first appeared in, so the report lists the
## first ones first rather than in a dictionary's arbitrary order.
var _game_error_order := []
## The hook itself.
var _logger: Logger = null


## A Logger that listens to the engine.
##
## It is a separate class because the engine calls these two methods
## directly, and the agent's own file must not carry a nested class
## that shadows anything.
class BugpupLogger extends Logger:
	var owner_agent: Node = null

	func _log_error(function: String, file: String, line: int, code: String,
			rationale: String, editor_notify: bool, error_type: int,
			script_backtraces: Array) -> void:
		if owner_agent != null and is_instance_valid(owner_agent):
			owner_agent.call("_record_game_error", code, file, line)

	func _log_message(message: String, error: bool) -> void:
		# Only the engine's own error lines, and only the ones that
		# carry a file and a line.
		if not error:
			return
		if owner_agent != null and is_instance_valid(owner_agent):
			owner_agent.call("_record_game_error", message.strip_edges(), "", 0)


## Attach the engine's Logger hook, so the game's errors are seen.
##
## If the engine has no hook - an older Godot - this does nothing and
## the report simply has no errors section. That is not a failure: the
## coverage line is what the report needs, and the errors are extra.
func _attach_logger() -> void:
	if _logger != null:
		return
	if not OS.has_method("add_logger"):
		return
	_logger = BugpupLogger.new()
	(_logger as BugpupLogger).owner_agent = self
	OS.add_logger(_logger)


## Detach the hook, so the agent leaves nothing behind.
func _detach_logger() -> void:
	if _logger == null:
		return
	if OS.has_method("remove_logger"):
		OS.remove_logger(_logger)
	_logger = null


## Record one error the game printed.
##
## The key is the error's TEXT plus the file and the line, so the same
## error in the same place is counted once with a count, and the same
## text in two different places is two entries.
func _record_game_error(message: String, file: String, line: int) -> void:
	if message == "":
		return
	var where := file
	if file != "" and line > 0:
		where = "%s:%d" % [file, line]
	var key := "%s|%s" % [message, where]
	if _game_errors.has(key):
		_game_errors[key]["count"] = int(_game_errors[key]["count"]) + 1
		return
	_game_errors[key] = {
		"message": message,
		"file": file,
		"line": line,
		"where": where,
		"count": 1,
	}
	_game_error_order.append(key)


## The game's own errors, the top few by how often they were printed.
##
## These are NOT Bugpup findings. They are what the game printed while
## it was being played, and they are here so the report says so
## plainly.
func game_errors(limit: int = 5) -> Array:
	var out: Array = []
	var entries: Array = []
	for key in _game_error_order:
		if _game_errors.has(key):
			entries.append(_game_errors[key])
	# The most printed first. The order they first appeared in breaks
	# the ties, so the list is stable from run to run.
	entries.sort_custom(func(a, b):
		if int(a.get("count", 0)) == int(b.get("count", 0)):
			return false
		return int(a.get("count", 0)) > int(b.get("count", 0)))
	for i in range(mini(limit, entries.size())):
		out.append(entries[i])
	return out


## The game's own errors, as the lines a report prints.
func game_error_lines(limit: int = 5) -> Array:
	var out: Array = []
	var errors := game_errors(limit)
	if errors.is_empty():
		return out
	out.append("the game printed these errors (the game's own, NOT Bugpup findings):")
	for e in errors:
		out.append("  - %s (%d time(s)) at %s" % [
			String(e.get("message", "?")), int(e.get("count", 0)),
			String(e.get("where", "?"))])
	return out


# --------------------------------------------------------------- coverage
#
# What the run ACTUALLY covered. A run that reports nothing is only
# meaningful if you know what it played: a bot that stood in a menu
# for sixty seconds finds nothing because it never looked, and that
# looks exactly like a clean game.
#
# The scenes visited are recorded by PATH, so a scene that is reloaded
# is still one scene.
var _scenes_visited := {}
# The distance the body the bot drove travelled, in units. The first
# second after that body enters the tree is ignored (a body that
# spawns high and falls is not "travelling"), and a teleport does not
# count (the same rule the tunnel check uses).
var _driver_travel := 0.0
var _driver_age := 0
var _driver_last_pos := Vector3.ZERO
var _driver_started := false
# The smallest distance the driven body must travel for the run to
# count as having played the game.
const COVERAGE_MIN_TRAVEL := 10.0

var _replaying := false
var _finished := false
var _finish_complete := false

# The instance id of the body the agent is driving, worked out by
# measurement - see _score_driver_candidates.
var _driver_id := 0
# The PATH of the body the agent is driving, as well as its instance
# id. The instance id is not enough: a replay reloads the scene, so
# the body is a new object with a new id, and a driver remembered by
# id would match nothing during the replay. The path is the same
# before and after a reload, so it is what identifies the driver
# across a replay.
var _driver_path := ""
var _driver_score := {}
# The movement vector of every watched body, and a snapshot of it
# taken at the moment an action was pressed.
var _body_disp := {}
var _press_disp := {}
var _press_frame := -1
# Nodes that have been seen to MOVE, and the position they were
# last seen at.
var _movers := {}
var _mover_extra := {}
# Every watched node, by instance id.
var _watch_map := {}
# Every physics body in the scene, by instance id, whether or not
# it has been quarantined. Used to tell a body from its own
# collision shape.
var _body_ids := {}
# The movement history of every watched body, and the probe that
# works out which body the game is steering with the input.
var _disp_hist := {}
var _driver_probe := {}
# The replay counter is kept here rather than as a local so the
# editor panel can show how far a replay has got. It is only
# written by the replay that owns it - see _replay_inputs_and_watch.
var _replay_ticks := 0


# --------------------------------------------------------------- session

func start() -> void:
	if active:
		return
	active = true
	rng.seed = seed_value
	_elapsed = 0.0
	_ticks = 0
	_frame_ms.clear()
	_body_state.clear()
	_input_log.clear()
	_pending.clear()
	_confirmed.clear()
	_partial.clear()
	_confirmed_keys.clear()
	_partial_keys.clear()
	_extents_scene = null
	_extents_ready = false
	_scenes_visited.clear()
	_driver_travel = 0.0
	_driver_age = 0
	_driver_last_pos = Vector3.ZERO
	_driver_started = false
	_replaying = false
	_seen_progress = false
	_last_progress_usec = Time.get_ticks_usec()
	_last_frame_usec = Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(REPORT_DIR)
	# The hook goes on BEFORE the first frame, so an error the game
	# prints in its very first frame is still seen.
	_attach_logger()
	_game_errors.clear()
	_game_error_order.clear()
	set_physics_process(true)
	_api_call("register", [self])


func stop() -> void:
	active = false
	set_physics_process(false)
	_release_all()
	_detach_logger()
	_api_call("unregister", [self])


func is_active() -> bool:
	return active


## The findings that came back in SOME of the replay attempts but
## not all of them. They are NOT confirmed bugs - they are shown
## separately, with the rate, because for a game that does not
## replay identically a real bug can only come back some of the
## time, and throwing that away loses a real finding.
func partial_bugs() -> Array:
	return _partial.duplicate()


func confirmed_bugs() -> Array:
	return _confirmed.duplicate()


## Call a method on the Bugpup API.
##
## The API is an autoload singleton named "Bugpup", so it is found
## with a tree lookup. It is NEVER loaded with load(): loading a
## script while another script is initialising deadlocks Godot's
## ResourceLoader (verified: it hangs the whole engine).
##
## If the API is not in the tree - for example in a headless test
## where the editor plugin never ran - the agent still works. The
## progress() API is optional: a game that never calls it simply
## never reports a softlock.
func _api_call(method: String, args: Array) -> void:
	# The node may not be in the tree yet (start() can be called
	# right after the node is created). get_tree() returns null
	# then, and asking for it logs an error.
	if not is_inside_tree():
		return
	var tree := get_tree()
	if tree == null:
		return
	var autoload := tree.root.get_node_or_null("Bugpup")
	if autoload == null or not autoload.has_method(method):
		return
	autoload.callv(method, args)


## Called by Bugpup.progress("room_3") in game code.
func on_progress(label: String) -> void:
	_seen_progress = true
	_last_progress_usec = Time.get_ticks_usec()


# --------------------------------------------------------------- input

func _candidate_actions() -> Array[StringName]:
	var out: Array[StringName] = []
	for action in InputMap.get_actions():
		var n := String(action)
		if n.begins_with("ui_"):
			continue
		if _leaves_the_game(n):
			continue
		out.append(action)
	return out


## True when pressing this action would take the player out of the run.
##
## The bot presses random actions from the game's own input map. If it
## presses the one the game uses to leave, the game quits mid-run and
## the whole session is lost - the run looks like it found nothing
## rather than like it was cut short. The action names for this differ
## from game to game: the official Godot demos call it "exit", other
## projects call it "quit", "leave" or "return_to_menu".
##
## This is a list of whole names, not a substring match. "reset_position"
## is a gameplay action (the player falls off and is put back) and must
## still be pressed, while "reset_run" restarts everything and must not.
func _leaves_the_game(action_name: String) -> bool:
	return action_name in [
		# leaves the game
		"exit", "quit", "quit_game", "leave", "close", "back",
		"return_to_menu", "main_menu", "to_menu",
		# restarts or reloads the run
		"reset_run", "restart", "restart_run", "reload_scene",
		"reload_level", "load_scene",
		# stops the run
		"pause", "ui_cancel",
	]


func _press(action: StringName) -> void:
	Input.action_press(action, 1.0)
	_pressed.append(action)
	_last_input_frame = _scene_ticks
	_input_log.append({"frame": Engine.get_physics_frames(), "action": String(action), "pressed": true})
	# Remember how everything was moving at the moment of the press,
	# so the driver can be worked out from what changes next.
	_begin_driver_probe()


func _release_all() -> void:
	for action in _pressed:
		Input.action_release(action)
		_input_log.append({"frame": Engine.get_physics_frames(), "action": String(action), "pressed": false})
	# A release is an input event too. The jitter detector excuses a
	# reversal when the bot is driving the body, and that excuse has
	# to cover the whole span of the bot's activity - not just the
	# three frames after a press. A key held for six frames expires a
	# three-frame excuse on frame four, while the bot is still holding
	# it, so the player's deceleration gets blamed on the game. The
	# excuse now ends when the bot stops touching the controls.
	if not _pressed.is_empty():
		_last_input_frame = _scene_ticks
	_pressed.clear()


func _drive_random_input() -> void:
	if _hold_left > 0:
		_hold_left -= 1
		return
	if _idle_left > 0:
		_idle_left -= 1
		return
	_release_all()
	var actions := _candidate_actions()
	if actions.is_empty():
		return
	_press(actions[rng.randi_range(0, actions.size() - 1)])
	_hold_left = action_hold_frames
	_idle_left = rng.randi_range(0, idle_frames)


# --------------------------------------------------------------- replay

## Replay the recorded inputs and count how often the same kind of
## finding shows up again. Returns the number of reproductions.
func replay_finding(key: String) -> int:
	# Replay the recorded inputs and count how often the same class
	# of problem comes back. Returns the number of reproductions.
	#
	# THE SCENE IS RELOADED between attempts. That is what makes both
	# kinds of bug reproducible:
	#   - a bug caused by the bot's inputs (through a wall, jittering)
	#     comes back when the same inputs are applied again
	#   - a bug caused by the game's own logic (a NaN velocity, a body
	#     falling out of the world) comes back because the game's
	#     _ready() and _physics_process() run again
	var pending: Dictionary = _pending.get(key, {})
	if pending.is_empty():
		return 0
	var inputs: Array = pending.get("inputs", [])
	var finding: Dictionary = pending.get("finding", {})
	var target := String(finding.get("kind", ""))

	var tree := get_tree()
	if tree == null:
		return 0

	var hits := 0
	# The main loop stands down for the WHOLE replay, including the
	# settle frames after the reload. _physics_process updates
	# _body_state, and the replay reads its previous positions and
	# flip counters from that same dictionary - if the main loop runs
	# during a replay it overwrites the replay's state under its feet.
	_replaying = true
	for attempt in replay_attempts:
		# Start from a fresh copy of the scene.
		if tree.current_scene == null:
			# Nothing to reload; the finding cannot be reproduced.
			break
		var reload_err := tree.reload_current_scene()
		if reload_err != OK:
			break
		# The scene is new, so the game's frame count starts again.
		# The main loop stands down during the replay, so this has to
		# be reset here.
		_watched_scene = null
		_scene_ticks = 0
		# Let the new scene build itself. ONE frame is enough: the
		# probe measured the new scene's bodies already in place on the
		# first physics frame after the reload. A longer wait is not
		# just slow - it is WRONG, because a fast body crosses a thin
		# wall within two frames and the replay would miss it entirely.
		await tree.physics_frame
		# Re-apply the recorded inputs and watch for the same problem.
		if await _replay_inputs_and_watch(inputs, target):
			hits += 1
	_replaying = false

	return hits


## Apply the recorded inputs on their original frame offsets and watch
## for the same class of problem. Returns true if it comes back.
##
## EVERY piece of replay state is LOCAL. The earlier version kept it
## in member variables, and two replays running at the same time
## overwrote each other's counters - which is exactly what happened:
## seventeen replays of one key all reported "1/3".
func _replay_inputs_and_watch(inputs: Array, target: String) -> bool:
	_body_state.clear()
	_quarantined.clear()
	_release_all()
	var replay_index := 0
	var replay_ticks := 0
	_replaying = true
	var found := false
	# The recorded inputs are stamped with the ENGINE's physics frame
	# numbers. A scene reload does not restart the engine's counter,
	# so the replay waits until the counter reaches the frame an
	# input was recorded on. The counter is the only clock that means
	# the same thing in both runs.
	var replay_scene_ticks := 0

	# How long to run.
	#
	# The replay used to stop at a FIXED number of frames, measured from
	# the last recorded input. That was wrong for any finding that needs
	# time to develop: a body falling out of the world has to fall all
	# the way past the threshold, and at the game's gravity that takes
	# over two seconds - far longer than the old 60-frame tail. The
	# finding was real, but the replay ended before it could happen
	# again, so it was never confirmed.
	#
	# Now the replay keeps running until the SAME KIND of finding fires,
	# up to replay_max_seconds. It stops the moment the finding comes
	# back, so a quick finding still costs nothing.
	# The recorded inputs are stamped with the ENGINE's frame numbers.
	# The engine's counter keeps counting through a scene reload, so
	# by the time the replay starts, every recorded frame is already
	# in the past. The inputs are therefore applied by their OFFSET
	# from the frame the scene was loaded at.
	#
	# The offset is measured from the scene's load, not from the first
	# input. The agent may start a few frames after the scene does,
	# and the player stands still for those frames while the agent
	# gets going. A replay that applied the first input immediately
	# made the player accelerate at a different moment, and it walked
	# a different path - on the real game, that was the difference
	# between falling off the arena and not.
	var scene_frame := _scene_loaded_at_frame
	var total_frames := 0
	if not inputs.is_empty():
		total_frames = int(inputs[inputs.size() - 1].get("frame", 0))
	# How long the recorded inputs last, in frames.
	var span: int = maxi(total_frames - scene_frame, 0)
	# The tail after the last input, so a bug that happens after the
	# last press is still caught - and never less than enough frames
	# for the slowest detector (jitter needs a full window of frames
	# plus several reversals inside it).
	var limit: int = maxi(span + 60, 120)
	# The hard ceiling: the replay may run this many frames past the
	# last input looking for the finding to come back.
	var deadline: int = span + int(replay_max_seconds * 60.0)

	while replay_ticks < limit or (not found and replay_ticks < deadline):
		replay_ticks += 1
		_replay_ticks = replay_ticks
		# A lag spike is not about a body, so it is looked for here.
		if target == "lag_spike":
			var replay_lag := _check_lag_spike(_last_frame_ms)
			if not replay_lag.is_empty():
				found = true
				break
		# The frame the recorded inputs are driven on: the offset
		# from the frame the scene was loaded at. That is what puts
		# them back in the same place in the game's life - including
		# the delay before the very first input.
		replay_scene_ticks = scene_frame + replay_ticks + 1
		replay_index = _drive_replay_input(inputs, replay_index, replay_scene_ticks)
		if replay_ticks % 10 == 0:
			_discover_movers()
		for body in _watched_bodies():
			if not is_instance_valid(body):
				continue
			var rid: int = body.get_instance_id()
			var rstate: Dictionary = _body_state.get(rid, {})
			var rprev: Vector3 = rstate.get("last_pos", _position_of(body))
			var finding := _check_body(body, 1.0 / 60.0, rprev)
			if finding.is_empty():
				finding = _check_tunnelling(body, rprev, 1.0 / 60.0)
			_push_history(body, _position_of(body))
			# _check_body returns the FIRST finding it finds, and the
			# detectors are ordered. A body falling out of the world
			# tumbles, so its movement direction keeps changing - that
			# reads as jitter - and the out_of-bounds check never ran.
			# The replay is looking for ONE kind, so it has to check
			# for that kind specifically, not accept whatever came
			# first.
			if not finding.is_empty() and String(finding.get("kind", "")) != target:
				var wanted := _check_for_kind(body, 1.0 / 60.0, rprev, target)
				if not wanted.is_empty():
					finding = wanted
			if not finding.is_empty() and String(finding.get("kind", "")) == target:
				found = true
				break
		if found:
			break
		await get_tree().physics_frame

	_release_all()
	return found


## Feed the recorded input events back on the frames they happened.
## Returns the new index into the input list.
func _drive_replay_input(inputs: Array, index: int, ticks: int) -> int:
	var i := index
	while i < inputs.size():
		var ev: Dictionary = inputs[i]
		if int(ev.get("frame", -1)) > ticks:
			break
		i += 1
		var action := StringName(ev.get("action", ""))
		if action == "":
			continue
		if bool(ev.get("pressed", false)):
			Input.action_press(action, 1.0)
		else:
			Input.action_release(action)
		# The bot is driving the game right now, so a direction change
		# in the player is the bot's doing, not a bug. The jitter
		# detector uses this to avoid crying wolf.
		_last_input_frame = ticks
	return i


# --------------------------------------------------------------- bodies

## The lag spike check.
##
## One frame that takes far longer than the others is a lag spike: the
## game hitched. The frame times are the engine's, so this is checked
## during a replay too - a lag spike that could never be reproduced
## could never be confirmed.
##
## A median of zero is not a measurement, it is a broken clock. If the
## median cannot be trusted, there is nothing to compare the spike
## against, and nothing is reported.
func _check_lag_spike(frame_ms: float) -> Dictionary:
	if frame_ms <= lag_spike_ms:
		return {}
	if _frame_ms.size() < 5:
		return {}
	var sorted := _frame_ms.duplicate()
	sorted.sort()
	var median: float = sorted[sorted.size() / 2]
	if median < lag_min_median_ms:
		return {}
	if frame_ms <= median * 4.0:
		return {}
	return {
		"kind": "lag_spike",
		"body": "-",
		"detail": "frame took %.1fms (median %.1fms)" % [frame_ms, median],
	}


func _watched_bodies() -> Array:
	# Watch everything that could be broken.
	#
	# Three sources, in this order:
	#   1. the "player" and "physics_body" groups, if the game uses them
	#   2. any physics body TYPE, whether the game groups it or not
	#   3. any node that has been seen to MOVE
	#
	# Source 2 matters because a lot of games - including this one -
	# use no groups at all. An agent that only watched groups would
	# watch an empty world and would have nothing to report.
	var out: Array = []
	var seen := {}
	var tree := get_tree()
	if tree == null:
		return out

	# --- 1. the groups a game might use ---
	for group in ["player", "physics_body"]:
		for node in tree.get_nodes_in_group(group):
			_add_watched(out, seen, node)

	# --- 2. the physics body types ---
	_body_ids.clear()
	for node in _physics_bodies():
		_body_ids[node.get_instance_id()] = true
		_add_watched(out, seen, node)

	# --- 3. the nodes that have been seen to move ---
	for id in _mover_extra.keys():
		var node = _mover_extra[id]
		if node == null or not is_instance_valid(node):
			continue
		# Skip anything under a body that is already being watched - a
		# camera pivot under the player would double every finding, and
		# a collision shape would report its parent body's fall.
		if _has_watched_ancestor(node, _body_ids):
			continue
		_add_watched(out, seen, node)

	return out


## True if this body is subject to physics at all.
##
## A node that is not a physics body and has no collision shape is
## moved by its own script, setting its position directly. Physics
## cannot break it, so "it stopped moving" is not evidence of a bug -
## an enemy that walks over and then waits is the usual false alarm.
func _has_physics(body: Node) -> bool:
	if body == null or not is_instance_valid(body):
		return false
	if body is PhysicsBody3D or body is PhysicsBody2D:
		return true
	if body is CollisionShape3D or body is CollisionShape2D:
		return true
	# A body with a collision shape as a child is a physics body too.
	for child in body.get_children():
		if child is CollisionShape3D or child is CollisionShape2D:
			return true
	return false


## True if one of this node's ancestors is a physics body.
##
## A Hurtbox under a Player is PART of the Player. When the player
## falls out of the world its Hurtbox, Hitbox and LootArea fall with
## it, and reporting all four is one bug reported four times. The
## ancestor is the one that is reported.
func _has_body_ancestor(node: Node) -> bool:
	var parent := node.get_parent()
	while parent != null:
		if parent is PhysicsBody3D or parent is PhysicsBody2D:
			return true
		parent = parent.get_parent()
	return false


## True if the game has told the agent to leave this body alone.
##
## A game can opt a body out two ways:
##
##   1. put it in the group "bugpup_ignore"
##   2. set a meta on it: node.set_meta("bugpup_ignore", true)
##
## The group is the easy way to do it from the editor. The meta is the
## easy way to do it from code. Both are checked, and the meta also
## accepts the string "true" so a meta set from an editor inspector
## works.
func _is_opted_out(body: Node) -> bool:
	if body == null or not is_instance_valid(body):
		return true
	if body.is_in_group("bugpup_ignore"):
		return true
	if body.has_meta("bugpup_ignore"):
		var value: Variant = body.get_meta("bugpup_ignore")
		if value == true or String(value).to_lower() == "true":
			return true
	return false


func _add_watched(out: Array, seen: Dictionary, node: Node) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node == self:
		return
	# Bugpup is 3D ONLY for now. A 2D game's world is measured in
	# pixels and every limit in this plugin is in 3D units, so a 2D
	# finding is always a guess about a scale the plugin cannot
	# know. 2D bodies are not watched at all.
	if node is Node2D:
		return
	# A body inside another body is part of it, and the outer one is
	# the one that gets reported.
	if _has_body_ancestor(node):
		return
	var id: int = node.get_instance_id()
	if seen.has(id):
		return
	# Skip bodies the agent has quarantined.
	if _quarantined.has(id):
		return
	# Skip bodies the game has opted out.
	if _is_opted_out(node):
		return
	seen[id] = true
	out.append(node)
	_watch_map[id] = node


## Every node in the current scene that is a physics body, whether or
## not the game put it in a group.
func _physics_bodies() -> Array:
	var out: Array = []
	var tree := get_tree()
	if tree == null:
		return out
	var scene := tree.current_scene
	if scene == null:
		return out
	for type_name in ["CharacterBody3D", "CharacterBody2D", "RigidBody3D",
			"RigidBody2D", "AnimatableBody3D", "AnimatableBody2D",
			"Area3D", "Area2D"]:
		for node in scene.find_children("*", type_name, true, false):
			out.append(node)
	return out


## True if any ancestor of this node is already being watched.
func _has_watched_ancestor(node: Node, seen: Dictionary) -> bool:
	var parent := node.get_parent()
	while parent != null:
		if seen.has(parent.get_instance_id()):
			return true
		parent = parent.get_parent()
	return false


## Look for nodes that MOVE. Some actors are plain Node3D - the
## enemies in a lot of games are - and they are exactly the things
## that fall through floors and go through walls.
##
## Only a node that has actually moved is added, so this does not
## flood the report with static scenery.
func _discover_movers() -> void:
	var tree := get_tree()
	if tree == null:
		return
	var scene := tree.current_scene
	if scene == null:
		return
	for type_name in ["Node3D", "Node2D"]:
		for node in scene.find_children("*", type_name, true, false):
			if node == self:
				continue
			# Visual and light nodes are not actors.
			if node is MeshInstance3D or node is MeshInstance2D:
				continue
			if node is Camera3D or node is Camera2D:
				continue
			if node is Light3D or node is Light2D:
				continue
			if node is StaticBody3D or node is StaticBody2D:
				continue
			var id: int = node.get_instance_id()
			var pos := _position_of(node)
			if not _movers.has(id):
				_movers[id] = pos
				continue
			var prev: Vector3 = _movers[id]
			if prev.distance_to(pos) > 0.001:
				_movers[id] = pos
				_mover_extra[id] = node


## Work out WHICH body the game steers with the input the agent is
## pressing.
##
## The measurement: compare the AVERAGE movement over the frames just
## BEFORE a press with the average over the frames just AFTER it.
##
## Why the average and not a single frame: some bodies move on every
## frame regardless of the input - a shaking box reverses direction
## constantly - so a single-frame comparison cannot tell them apart
## from the body the player is steering. Over six frames a shaking box
## averages out to nearly nothing, while the player's average movement
## flips direction the moment a different direction is pressed.
##
## The agent keeps a running score and remembers the winner.
func _score_driver_candidates() -> void:
	# Finish the probes that are due.
	for id in _driver_probe.keys():
		var probe: Dictionary = _driver_probe[id]
		if _ticks - int(probe.get("frame", -999)) < DRIVER_PROBE_FRAMES:
			continue
		_driver_probe.erase(id)
		var node = _watch_map.get(id, null)
		if node == null or not is_instance_valid(node):
			continue
		var hist: Array = _disp_hist.get(id, [])
		if hist.size() < DRIVER_PROBE_FRAMES * 2:
			continue
		var before: Vector3 = probe.get("before", Vector3.ZERO)
		var after: Vector3 = _mean_movement(hist, hist.size() - DRIVER_PROBE_FRAMES)
		var change := (after - before).length()
		if change <= 0.0:
			continue
		_driver_score[id] = _driver_score.get(id, 0.0) + change
		var best := 0
		var best_score := -1.0
		for key in _driver_score.keys():
			if _driver_score[key] > best_score:
				best_score = _driver_score[key]
				best = key
		_driver_id = best
		# Remember the path too, so the driver can still be recognised
		# after the scene is reloaded and the instance ids all change.
		var best_node = _watch_map.get(best, null)
		if best_node != null and is_instance_valid(best_node) and best_node.is_inside_tree():
			_driver_path = String(best_node.get_path())


## The average movement over the last `count` entries of a history.
func _mean_movement(hist: Array, count: int) -> Vector3:
	if count <= 0 or hist.is_empty():
		return Vector3.ZERO
	var total := Vector3.ZERO
	var n := 0
	for i in range(hist.size() - count, hist.size()):
		total += hist[i]
		n += 1
	if n == 0:
		return Vector3.ZERO
	return total / float(n)


## Start a probe for every watched body: remember its average movement
## so far, and look at it again in a few frames.
func _begin_driver_probe() -> void:
	for id in _disp_hist.keys():
		var hist: Array = _disp_hist[id]
		if hist.size() < DRIVER_PROBE_FRAMES:
			continue
		_driver_probe[id] = {
			"frame": _ticks,
			"before": _mean_movement(hist, DRIVER_PROBE_FRAMES),
		}


## True if this body is the one the agent is driving.
func _is_bot_driven(body: Node) -> bool:
	if body == null or not is_instance_valid(body):
		return false
	if body.get_instance_id() == _driver_id:
		return true
	# The same body, after the scene was reloaded and the instance id
	# changed. The path is what survives a reload.
	if _driver_path != "" and body.is_inside_tree() and String(body.get_path()) == _driver_path:
		return true
	return false


func _velocity_of(body: Node) -> Vector3:
	if body is CharacterBody3D:
		return (body as CharacterBody3D).velocity
	if body is RigidBody3D:
		return (body as RigidBody3D).linear_velocity
	if body is CharacterBody2D:
		var v2 := (body as CharacterBody2D).velocity
		return Vector3(v2.x, v2.y, 0.0)
	if body is RigidBody2D:
		var v2b := (body as RigidBody2D).linear_velocity
		return Vector3(v2b.x, v2b.y, 0.0)
	return Vector3.ZERO


func _position_of(body: Node) -> Vector3:
	# A body the game has taken out of the tree is not anywhere any
	# more. Reading its global transform used to print an engine error
	# every single frame, and those errors landed in the game's own
	# log, where they looked like the game's fault.
	if not body.is_inside_tree():
		return Vector3.ZERO
	if body is Node3D:
		return (body as Node3D).global_position
	if body is Node2D:
		var p2 := (body as Node2D).global_position
		return Vector3(p2.x, p2.y, 0.0)
	return Vector3.ZERO


func _body_label(body: Node) -> String:
	if body == null:
		return "?"
	if body.has_method("get_name"):
		return String(body.get_name())
	return str(body)

## Park a body whose numbers are broken so it cannot poison the
## rest of the simulation, and stop watching it.
func _quarantine(body: Node, pos: Vector3, vel: Vector3) -> void:
	var id: int = body.get_instance_id()
	if _quarantined.has(id):
		return
	_quarantined[id] = true
	if body is RigidBody3D:
		var rb := body as RigidBody3D
		if rb.linear_velocity.is_finite():
			rb.linear_velocity = Vector3.ZERO
		rb.freeze = true
	elif body is CharacterBody3D:
		var cb := body as CharacterBody3D
		if cb.velocity.is_finite():
			cb.velocity = Vector3.ZERO
	elif body is RigidBody2D:
		var rb2 := body as RigidBody2D
		if rb2.linear_velocity.is_finite():
			rb2.linear_velocity = Vector2.ZERO
		rb2.freeze = true
	elif body is CharacterBody2D:
		var cb2 := body as CharacterBody2D
		if cb2.velocity.is_finite():
			cb2.velocity = Vector2.ZERO



## The frame counter the jitter detector compares against. During a
## replay the replay's own counter is the right one, because that is
## the clock the recorded inputs were on.
func ticks_now() -> int:
	if _replaying:
		return _replay_ticks
	return _ticks


## The size of a body, used to tell "passed through" from "touched".
func _body_radius(body: Node) -> float:
	if body is CollisionShape3D:
		var shape = (body as CollisionShape3D).shape
		if shape is SphereShape3D:
			return (shape as SphereShape3D).radius
		if shape is BoxShape3D:
			var s: Vector3 = (shape as BoxShape3D).size
			return maxf(s.x, maxf(s.y, s.z)) * 0.5
		# A capsule and a cylinder are the two shapes most player
		# characters use, and they used to fall through to the 0.05
		# default below. That made the body look 0.4 units wide when it
		# was 0.8, and the "went through" threshold with it - so the
		# detector reported a body that merely grazed a surface.
		if shape is CapsuleShape3D:
			return (shape as CapsuleShape3D).radius
		if shape is CylinderShape3D:
			return (shape as CylinderShape3D).radius
	if body is CollisionObject3D:
		var col := body as CollisionObject3D
		for child in col.get_children():
			if child is CollisionShape3D:
				var r := _body_radius(child)
				if r > 0.0:
					return r
	return 0.05
# --------------------------------------------------------------- per frame

func _physics_process(delta: float) -> void:
	if not active:
		return

	var now := Time.get_ticks_usec()
	var frame_ms := float(now - _last_frame_usec) / 1000.0
	_last_frame_usec = now
	_last_frame_ms = frame_ms

	# The frame time belongs to the ENGINE, not to the inputs, so it
	# is kept during a replay as well.
	_frame_ms.append(frame_ms)
	if _frame_ms.size() > lag_window:
		_frame_ms.remove_at(0)

	if _replaying:
		# A replay is in progress: it drives the recorded inputs
		# itself and watches for the finding. The normal loop must
		# not also press inputs or report anything.
		return
	_elapsed += delta
	_ticks += 1
	# Count the game's frames since the scene was loaded, and note
	# the engine's own frame number so the input log can be stamped
	# with it.
	var tree := get_tree()
	var scene: Node = tree.current_scene if tree != null else null
	if scene != _watched_scene:
		# A new scene. The game's frame count starts again.
		_watched_scene = scene
		_scene_ticks = 0
		# The engine's frame number at the moment the agent first sees
		# the scene. The agent may start a few frames after the scene
		# does, and the player stands still for those frames while
		# the agent gets going - so a replay has to reproduce that
		# delay, or the player accelerates at a different moment and
		# walks a different path.
		_scene_loaded_at_frame = Engine.get_physics_frames()
	_scene_ticks += 1

	_drive_random_input()

	# Record where the run has been, and how far the body the bot
	# drives has actually gone.
	_record_scene(scene)
	_track_driver_travel(delta)

	# Look for actors that move, and work out which body the game is
	# steering with the agent's inputs.
	if _ticks % 10 == 0:
		_discover_movers()

	# --- 8. lag spike ---
	var lag_finding := _check_lag_spike(frame_ms)
	if not lag_finding.is_empty():
		_capture_screenshot("lag_spike")
		_report(lag_finding)
		_frame_ms.clear()

	for body in _watched_bodies():
		if not is_instance_valid(body):
			continue
		# A body the game has removed from the tree is not watched.
		if not body.is_inside_tree():
			continue
		# Capture where the body was BEFORE any check updates its
		# stored position, so the tunnel check measures real movement.
		var bid: int = body.get_instance_id()
		var bstate: Dictionary = _body_state.get(bid, {})
		var prev_pos: Vector3 = bstate.get("last_pos", _position_of(body))
		var finding := _check_body(body, delta, prev_pos)
		if finding.is_empty():
			finding = _check_tunnelling(body, prev_pos, delta)
		if not finding.is_empty():
			_capture_screenshot(String(finding.get("kind", "bug")))
			_report(finding)
		# Store the current position for the next frame.
		bstate["last_pos"] = _position_of(body)
		bstate["seen"] = true
		_body_state[bid] = bstate
		# Remember where the body has been, so the tunnel check can cast
		# a ray from each of its recent positions.
		_push_history(body, _position_of(body))
		# Remember how this body moved this frame, so the driver can be
		# worked out from what changes when an action is pressed.
		_body_disp[bid] = _position_of(body) - prev_pos
		var hist: Array = _disp_hist.get(bid, [])
		hist.append(_body_disp[bid])
		while hist.size() > DRIVER_PROBE_FRAMES * 2:
			hist.remove_at(0)
		_disp_hist[bid] = hist

	# Work out which body the game is steering with the agent's input.
	_score_driver_candidates()

	if _elapsed >= duration_seconds:
		finish()


# --------------------------------------------------------------- coverage

## Record the scene the run is in, by path.
##
## A scene that is reloaded is still one scene, so the paths are the
## keys and a reload does not add a second entry.
func _record_scene(scene: Node) -> void:
	if scene == null or not is_instance_valid(scene):
		return
	var path := String(scene.get_path())
	if _scenes_visited.has(path):
		return
	_scenes_visited[path] = {
		"name": String(scene.name),
		"type": scene.get_class(),
	}


## How far the body the bot drives has travelled.
##
## The rules are the ones the pre-flight uses, and they matter:
##
##   - the FIRST SECOND after the body enters the tree is ignored. A
##     body that spawns high and falls is not "travelling"; it is
##     arriving. Without this, a respawning game scores a fall as a
##     journey.
##   - a TELEPORT does not count. A body that moved much further in
##     one frame than its own velocity accounts for was put there, not
##     walked there - the same rule the tunnel check uses, for the
##     same reason.
##
## The travel is measured in the PHYSICS frame. Reading a RigidBody's
## velocity from the idle frame deadlocks the physics server.
func _track_driver_travel(delta: float) -> void:
	var body = _driver_body()
	if body == null:
		return
	var pos := _position_of(body)
	if not _driver_started:
		_driver_started = true
		_driver_last_pos = pos
		_driver_age = 0
		return
	_driver_age += 1
	var step: float = (pos - _driver_last_pos).length()
	var expected := 0.0
	if body is CharacterBody3D or body is CharacterBody2D \
			or body is RigidBody3D or body is RigidBody2D:
		expected = _velocity_of(body).length() * maxf(delta, 0.0001)
	var teleported := step > 0.35 and step > expected * 3.0 + 0.5
	# The first second after the body enters the tree is ignored.
	if not teleported and _driver_age > 60:
		_driver_travel += step
	_driver_last_pos = pos


## The body the bot is driving, right now.
##
## The instance id is what the driver scoring remembers, and the path
## is what survives a scene reload. The path is checked first, because
## after a reload the instance ids are all new and the id no longer
## matches anything.
func _driver_body() -> Node:
	var tree := get_tree()
	if tree == null:
		return null
	var scene: Node = tree.current_scene
	if scene != null and _driver_path != "":
		var by_path := scene.get_node_or_null(NodePath(_driver_path))
		if by_path != null and is_instance_valid(by_path):
			return by_path
	var by_id = _watch_map.get(_driver_id, null)
	if by_id != null and is_instance_valid(by_id) and by_id.is_inside_tree():
		return by_id
	return null


## The coverage of this run, as a dictionary.
##
## This is what a report carries, so that "no bugs found" can be read
## as "no bugs found HERE" rather than as "nothing was looked at".
func coverage() -> Dictionary:
	var scenes := []
	for path in _scenes_visited.keys():
		var info: Dictionary = _scenes_visited[path]
		scenes.append({
			"path": path,
			"name": info.get("name", "?"),
			"type": info.get("type", "?"),
		})
	var driver_name := ""
	var driver_path := ""
	var body = _driver_body()
	if body != null:
		driver_name = _body_label(body)
		driver_path = String(body.get_path())
	var warnings: Array = []
	# The bot never left a menu: it never found a body to drive, so it
	# never played the game at all.
	if driver_name == "":
		warnings.append("the bot never found a body to drive - it never left a menu")
	elif _driver_travel < COVERAGE_MIN_TRAVEL:
		warnings.append("the body the bot drove (%s) travelled only %.2f units - under the %.0f units that count as playing the game" % [
			driver_name, _driver_travel, COVERAGE_MIN_TRAVEL])
	if scenes.is_empty():
		warnings.append("no scene was visited at all")
	return {
		"scenes": scenes,
		"scene_count": scenes.size(),
		"driver": driver_name,
		"driver_path": driver_path,
		"driver_travel": _driver_travel,
		"min_travel": COVERAGE_MIN_TRAVEL,
		"warnings": warnings,
	}


## The coverage of this run, as the lines a report prints.
func coverage_lines() -> Array:
	var cov := coverage()
	var out: Array = []
	out.append("scenes visited: %d" % int(cov.get("scene_count", 0)))
	for s in cov.get("scenes", []):
		out.append("  - %s (%s)" % [String(s.get("path", "?")), String(s.get("type", "?"))])
	out.append("the body the bot drove: %s" % (String(cov.get("driver", "?")) if String(cov.get("driver", "")) != "" else "none"))
	out.append("its distance travelled after the first second: %.2f units" % float(cov.get("driver_travel", 0.0)))
	for w in cov.get("warnings", []):
		out.append("WARNING: %s" % String(w))
	return out


# --------------------------------------------------------------- detectors

func _check_body(body: Node, delta: float, prev_pos: Vector3) -> Dictionary:
	if body == null or not is_instance_valid(body):
		return {}
	var id: int = body.get_instance_id()
	var pos := _position_of(body)
	var vel := _velocity_of(body)
	var state: Dictionary = _body_state.get(id, {})
	var label := _body_label(body)
	# Store the current position BEFORE any early return below. An early
	# return (out of bounds, NaN) used to skip this, which left a stale
	# position behind and made the tunnel check measure the wrong move.
	state["last_pos"] = pos
	state["seen"] = true
	_body_state[id] = state

	# --- 5. NaN / broken numbers ---
	var nan_finding := _check_nan(body)
	if not nan_finding.is_empty():
		return nan_finding

	# --- 3. jittering ---
	var jitter_finding := _check_jitter(body, delta, prev_pos)
	if not jitter_finding.is_empty():
		return jitter_finding

	# --- 2. fell out of the map ---
	var oob_finding := _check_out_of_bounds(body)
	if not oob_finding.is_empty():
		return oob_finding

	# --- 6. stuck inside geometry ---
	var stuck_finding := _check_stuck(body)
	if not stuck_finding.is_empty():
		return stuck_finding

	# --- 4. softlock ---
	var softlock_finding := _check_softlock(body)
	if not softlock_finding.is_empty():
		return softlock_finding

	# --- 7. freeze ---
	var freeze_finding := _check_freeze(body, delta, prev_pos)
	if not freeze_finding.is_empty():
		return freeze_finding

	_body_state[id] = state
	return {}


## The jitter detector on its own.
##
## Jitter = the body keeps reversing direction while barely moving.
## A reversal is a negative dot product between consecutive movement
## vectors, which is a real direction change (the old sign test used
## "x > 0 OR z > 0", which flips whenever either axis goes negative).
func _check_jitter(body: Node, delta: float, prev_pos: Vector3) -> Dictionary:
	if body == null or not is_instance_valid(body):
		return {}
	# A body whose movement comes from an ANIMATION is not jittering.
	# An elevator that goes up and down on an AnimationPlayer reverses
	# direction on purpose, and the physics server fighting the animated
	# transform adds sub-centimetre noise on top - the official Godot
	# character demos produced exactly that, and the detector reported
	# it as "6 direction reversals in 45 frames" with an average step
	# of 0.0067.
	#
	# The same goes for a body moved by its own SCRIPT or by a TWEEN.
	# Physics cannot jitter a body it is not moving, so a body the
	# engine is not moving is not jittering - it is doing what it
	# was told to do.
	var id: int = body.get_instance_id()
	var state: Dictionary = _body_state.get(id, {})
	# A body the physics engine was moving a moment ago still counts.
	# A body that turns around has a velocity of zero for a frame, and
	# that one frame must not stop the detector from seeing the turn.
	if _moved_by_physics(body):
		state["physics_driven"] = true
		_body_state[id] = state
	if not _moved_by_physics(body) and not bool(state.get("physics_driven", false)):
		return {}
	var delta_vec: Vector3 = _position_of(body) - prev_pos
	var step_len: float = delta_vec.length()
	var flips: int = state.get("flips", 0)
	var window: Array = state.get("window", [])
	var prev_move: Vector3 = state.get("prev_move", Vector3.ZERO)
	# A reversal only counts as jitter if the bot was NOT driving THIS
	# body. When the agent presses a direction, the body the game
	# steers with that direction is EXPECTED to turn. A crate that
	# shakes on its own is a real bug, so the excuse only applies to
	# the body the bot is actually steering - and which body that is
	# is worked out by measurement, not by guessing.
	# How long the excuse lasts. It has to cover the bot's whole
	# activity: the key it held, the gap before the next key, and the
	# player's momentum carrying over afterwards. A fixed three-frame
	# window expired while the bot was still holding the key, so the
	# player's deceleration was blamed on the game - a false alarm
	# that appeared on some engine versions and not others.
	var input_recent := (ticks_now() - _last_input_frame) <= bot_input_grace
	var bot_drove := _is_bot_driven(body) and input_recent
	if step_len > 0.0005 and prev_move.length() > 0.0005:
		if delta_vec.dot(prev_move) < 0.0 and not bot_drove:
			flips += 1
			# WHEN it reversed. The rate of reversal is what tells a
			# shaking body from a walking one, and the old counter
			# above only ever adds up.
			var flip_times: Array = state.get("flip_times", [])
			flip_times.append(ticks_now())
			state["flip_times"] = flip_times
	if step_len > 0.0005:
		state["prev_move"] = delta_vec
	var entry := Vector2(step_len, 0.0)
	window.append(entry)
	if window.size() > jitter_window_frames:
		window.remove_at(0)
	# Where the body WAS over the same window. The window above keeps
	# how far it moved; this keeps where it went, so the swing can be
	# measured. It runs alongside the window above, which is not
	# changed.
	var path: Array = state.get("path", [])
	path.append(_position_of(body))
	if path.size() > jitter_window_frames:
		path.remove_at(0)
	state["path"] = path
	# The reversal times that are still inside the window.
	var cutoff := ticks_now() - jitter_window_frames
	var flip_times: Array = state.get("flip_times", [])
	var kept: Array = []
	for ft: int in flip_times:
		if ft >= cutoff:
			kept.append(ft)
	state["flip_times"] = kept
	if flips >= jitter_flips:
		var moved := 0.0
		for w: Vector2 in window:
			moved += w.x
		var avg := moved / maxf(1.0, float(window.size()))
		# Jitter means the body OSCILLATES: it travels a real distance
		# while going nowhere. A body that is not moving has a
		# displacement of float noise, and that noise changes direction
		# at random - which looks exactly like jitter if the only test
		# is "did the direction change". The path length over the
		# window is what tells the two apart.
		# The swing: how wide the body went over the window. A shaking
		# body stays inside its own size.
		var swing := 0.0
		var the_path: Array = state.get("path", [])
		if the_path.size() >= 2:
			var lowest: Vector3 = the_path[0]
			var highest: Vector3 = the_path[0]
			for p: Vector3 in the_path:
				lowest = lowest.min(p)
				highest = highest.max(p)
			swing = (highest - lowest).length()
		# The rate: how often the body actually reverses. A body that
		# walks and turns around on purpose reverses now and then; a
		# body that is shaking on the spot reverses many times a
		# second.
		var recent := 0
		for ft: int in state.get("flip_times", []):
			recent += 1
		var rate := float(recent) * float(Engine.physics_ticks_per_second) \
				/ float(maxi(1, jitter_window_frames))
		var radius := _body_radius(body)
		if avg < jitter_max_avg_step and moved >= jitter_min_path \
				and swing < radius and rate >= jitter_min_reversals_per_second:
			_body_state[id] = state
			return {
				"kind": "jitter",
				"body": _body_label(body),
				"detail": "%d direction reversals in %d frames, avg step %.4f, a swing of %.3f against a body radius of %.3f, %.1f reversals a second" % [
					flips, window.size(), avg, swing, radius, rate],
			}
	state["flips"] = flips
	state["window"] = window
	_body_state[id] = state
	return {}


## True when the PHYSICS ENGINE is the thing moving this body.
##
## Physics cannot jitter a body it is not moving, and it cannot
## freeze one either. A body moved by its own script, by a tween
## or by an animation was TOLD to move, so a reversal or a stop
## is the game working, not a bug. The official Godot demos do
## both: a Goober patrols back and forth on purpose, and the
## coins in the 3D starter kit bob.
##
## The rules, in order:
##   - an AnimationPlayer moving the body's own transform: not
##     physics
##   - a node with no collision shape at all: not physics, it is
##     moved by its script
##   - a RigidBody: physics, unless it is frozen in place
##   - a CharacterBody: physics only while it has a velocity,
##     because a script that sets the position directly leaves
##     the velocity at zero
##   - anything else, an Area for instance: not physics. An Area
##     has no physics of its own, so if it moves, a script moved
##     it.
func _moved_by_physics(body: Node) -> bool:
	if body == null or not is_instance_valid(body):
		return false
	if _is_animated(body):
		return false
	if not _has_physics(body):
		return false
	if body is RigidBody3D:
		var rb := body as RigidBody3D
		return not rb.freeze
	if body is RigidBody2D:
		return true
	if body is CharacterBody3D or body is CharacterBody2D:
		return _velocity_of(body).length() > 0.0001
	return false


## The bounding box of the LEVEL - the world's own collision
## geometry. This is what the out-of-bounds limit is measured
## against, because a fixed number like "120 units from the
## origin" is a guess about one game's scale.
func _level_extents() -> AABB:
	var tree := get_tree()
	if tree == null:
		return AABB()
	var scene := tree.current_scene
	if scene == null:
		return AABB()
	# The level is measured again every now and then, and every
	# measurement is MERGED into the running box. A platform that
	# goes up is part of the level at its highest point, and the box
	# has to know that. The box is never thrown away: it is the level
	# as the whole run has shown it to be.
	if _extents_ready and _ticks - _extents_measured_tick < 10:
		return _extents
	_extents_measured_tick = _ticks
	_extents_scene = scene
	var box := AABB()
	var first := true
	for node in _all_nodes(scene):
		var a := AABB()
		var have := false
		if node is CollisionShape3D:
			var cs := node as CollisionShape3D
			# The level is everything the game built to HOLD THINGS
			# UP: static geometry, and the moving platforms - an
			# AnimatableBody3D - that every platformer has. A
			# CHARACTER or a RIGID body must not be able to enlarge
			# the level it is measured against, or a body that has
			# already left the world would make the level big enough
			# to contain it.
			if cs.shape != null and (cs.get_parent() is StaticBody3D \
					or cs.get_parent() is AnimatableBody3D):
				a = _shape_aabb(cs.shape, cs.global_transform)
				have = true
		elif node is GridMap:
			# A GridMap builds its collision out of cells, so there
			# are no CollisionShape3D nodes to measure. The cell's
			# own mesh is what the player actually collides with.
			var grid := node as GridMap
			var lib: MeshLibrary = grid.mesh_library
			if lib == null:
				continue
			for cell in grid.get_used_cells():
				var mesh: Mesh = lib.get_item_mesh(grid.get_cell_item(cell))
				if mesh == null:
					continue
				var basis: Basis = grid.global_transform.basis * grid.get_cell_item_basis(cell)
				var origin: Vector3 = basis * (Vector3(cell) * grid.cell_size)
				var ca := _transformed_aabb(mesh.get_aabb(), Transform3D(basis, origin))
				if not have:
					a = ca
					have = true
				else:
					a = a.merge(ca)
		if not have or a.size == Vector3.ZERO:
			continue
		if first:
			box = a
			first = false
		else:
			box = box.merge(a)
	# The box is merged into the running one, so a platform that has
	# risen is part of the level at its highest point, and a scene
	# that has changed does not throw the old level away.
	if not first:
		if _extents_ready:
			_extents = _extents.merge(box)
		else:
			_extents = box
	_extents_ready = true
	return _extents


## Every node under a scene, INCLUDING the children of instanced
## scenes. A level built from an instanced map is still the level, and
## find_children() does not reach all of it - a game whose map is an
## instanced scene came back with no level geometry at all, so the
## out-of-bounds limit silently fell back to a fixed number.
func _all_nodes(root: Node) -> Array:
	var out: Array = []
	var stack: Array = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node == null:
			continue
		out.append(node)
		for child in node.get_children():
			stack.append(child)
	return out


## The box a shape occupies in the world, given its transform.
func _shape_aabb(shape: Shape3D, xform: Transform3D) -> AABB:
	if shape == null:
		return AABB()
	var box := AABB()
	if shape is BoxShape3D:
		var s: Vector3 = (shape as BoxShape3D).size
		box = AABB(-s * 0.5, s)
	elif shape is SphereShape3D:
		var r: float = (shape as SphereShape3D).radius
		box = AABB(Vector3(-r, -r, -r), Vector3(r, r, r) * 2.0)
	elif shape is CapsuleShape3D:
		var cap := shape as CapsuleShape3D
		box = AABB(Vector3(-cap.radius, -cap.height * 0.5, -cap.radius),
			Vector3(cap.radius, cap.height, cap.radius) * 2.0)
	elif shape is CylinderShape3D:
		var cyl := shape as CylinderShape3D
		box = AABB(Vector3(-cyl.radius, -cyl.height * 0.5, -cyl.radius),
			Vector3(cyl.radius, cyl.height, cyl.radius) * 2.0)
	elif shape is ConcavePolygonShape3D:
		# Collision baked from a mesh as a TRIMESH is a
		# ConcavePolygonShape3D, and that is how most imported levels
		# are built. Its points are not exposed directly, but the
		# debug mesh is made from exactly those points.
		var concave := shape as ConcavePolygonShape3D
		var points_mesh := concave.get_debug_mesh()
		if points_mesh == null:
			return AABB()
		box = points_mesh.get_aabb()
	elif shape is ConvexPolygonShape3D:
		# Collision baked from a mesh is a ConvexPolygonShape3D, and
		# that is how most imported levels are built. Measuring only
		# boxes and spheres meant a baked level measured as NOTHING,
		# and the out-of-bounds limit quietly fell back to a fixed
		# number.
		var convex := shape as ConvexPolygonShape3D
		var points := convex.get_points()
		if points.is_empty():
			return AABB()
		box = AABB(points[0], Vector3.ZERO)
		for point in points:
			box = box.expand(point)
	else:
		return AABB()
	return _transformed_aabb(box, xform)


## An AABB moved by a transform. Godot's AABB has no transformed()
## method, so the eight corners are moved and the box is rebuilt
## around them.
func _transformed_aabb(box: AABB, xform: Transform3D) -> AABB:
	if box.size == Vector3.ZERO:
		return AABB(xform * box.position, Vector3.ZERO)
	var out := AABB(xform * box.position, Vector3.ZERO)
	for i in range(8):
		out = out.expand(xform * box.get_endpoint(i))
	return out


## The collision shape of a body, as a shape the physics engine can
## sweep.
func _body_shape(body: Node) -> Shape3D:
	if body is CollisionShape3D:
		return (body as CollisionShape3D).shape as Shape3D
	if body is CollisionObject3D:
		for child in (body as CollisionObject3D).get_children():
			if child is CollisionShape3D:
				return (child as CollisionShape3D).shape as Shape3D
	return null


## True when an AnimationPlayer is moving THIS body.
##
## A body whose movement comes from an animation is not jittering. An
## elevator that goes up and down on an AnimationPlayer reverses
## direction on purpose, and the physics server fighting the animated
## transform adds sub-centimetre noise on top of that. The official
## Godot character demos do exactly this, and the jitter detector
## reported their elevators as "6 direction reversals in 45 frames"
## with an average step of 0.0067.
##
## It has to be the BODY's own transform that is animated. An
## AnimationPlayer that only moves a child mesh says nothing about how
## the body itself moves, so that body is still watched.
func _is_animated(body: Node) -> bool:
	if body == null or not is_instance_valid(body):
		return false
	for child in body.get_children():
		if not (child is AnimationPlayer):
			continue
		var player := child as AnimationPlayer
		if not player.is_playing():
			continue
		var anim := player.get_animation(player.current_animation)
		if anim == null:
			continue
		for track in anim.get_track_count():
			var path: NodePath = anim.track_get_path(track)
			if path.get_subname_count() < 1:
				continue
			var prop := String(path.get_subname(0))
			if not (prop in ["position", "global_position", "rotation",
					"global_rotation", "rotation_degrees", "global_rotation_degrees",
					"scale", "global_scale", "transform", "global_transform",
					"basis", "global_basis", "quaternion", "global_quaternion"]):
				continue
			# The track path is relative to the AnimationPlayer's parent
			# by default, so ".:position" means the AnimationPlayer's own
			# parent - the body - is what moves.
			# A path of "." means the AnimationPlayer's own parent,
			# which is the root node the track path is relative to.
			var names := path.get_concatenated_names()
			var target: Node = null
			if names == "" or names == ".":
				target = player.get_parent()
			else:
				target = player.get_node_or_null(NodePath(names))
			if target == body:
				return true
	return false


## The NaN / broken-numbers detector on its own.
func _check_nan(body: Node) -> Dictionary:
	if body == null or not is_instance_valid(body):
		return {}
	var pos := _position_of(body)
	var vel := _velocity_of(body)
	if pos.is_finite() and vel.is_finite():
		return {}
	# Quarantine the body. A NaN velocity poisons the whole solver,
	# so one broken body would blind the entire session and flood
	# the log. Park it, stop watching it, and keep going.
	_quarantine(body, pos, vel)
	return {
		"kind": "nan_numbers",
		"body": _body_label(body),
		"detail": "position=%s velocity=%s" % [str(pos), str(vel)],
	}


## The out-of-bounds detector on its own.
##
## A body that has left the world is parked: left falling it makes the
## engine log thousands of errors and drowns the real findings.
func _check_out_of_bounds(body: Node) -> Dictionary:
	if body == null or not is_instance_valid(body):
		return {}
	# 2D IS NOT SUPPORTED for this detector. A 2D game's world is
	# measured in pixels, so a limit in 3D units is a guess. (2D
	# bodies are not watched at all, but the rule is stated here
	# too, because the detector can be called on its own.)
	if not (body is Node3D):
		return {}
	var pos := _position_of(body)
	var vel := _velocity_of(body)
	var label := _body_label(body)
	var ext := _level_extents()
	if ext.size == Vector3.ZERO:
		# There is no level geometry to measure, so the level's own
		# size cannot be used. The configured floor limit is the only
		# rule left, and it is at least in the right units for a 3D
		# game.
		if pos.y < out_of_bounds_y:
			_quarantine(body, pos, vel)
			return {
				"kind": "out_of_bounds",
				"body": label,
				"detail": "y=%.2f is below the floor limit %.2f" % [pos.y, out_of_bounds_y],
			}
		return {}
	# The limit comes from the LEVEL: the bounding box of the
	# world's own collision geometry, grown by a margin. A fixed
	# number like "120 units from the origin" is a guess about one
	# game's scale - in a game whose world is 160 units across it
	# fires on bodies that are safely inside the level.
	var margin := maxf(ext.size.length() * out_of_bounds_margin, 10.0)
	var grown := ext.grow(margin)
	if grown.has_point(pos):
		return {}
	# Which way did it leave, how far past, and how bad is it?
	# Falling below the floor is the serious one: the body is gone.
	# A lateral exit is a lower severity - the level may simply be
	# bigger than the geometry the agent can see.
	var d := pos - ext.get_center()
	var side := "outside"
	var past := 0.0
	var severity := "low"
	if absf(d.y) >= absf(d.x) and absf(d.y) >= absf(d.z):
		if d.y < 0.0:
			side = "below"
			past = ext.position.y - pos.y
			severity = "high"
		else:
			side = "above"
			past = pos.y - ext.end.y
			severity = "medium"
	elif absf(d.x) >= absf(d.z):
		if d.x < 0.0:
			side = "to the left"
			past = ext.position.x - pos.x
		else:
			side = "to the right"
			past = pos.x - ext.end.x
	else:
		if d.z < 0.0:
			side = "behind"
			past = ext.position.z - pos.z
		else:
			side = "in front"
			past = pos.z - ext.end.z
	if d.y < 0.0 and pos.y < ext.position.y:
		# It fell out of the world. Stop watching it, or every
		# later frame reports the same fall again.
		_quarantine(body, pos, vel)
	return {
		"kind": "out_of_bounds",
		"body": label,
		"severity": severity,
		"detail": "%s is %s the level by %.2f units (%s severity; the level spans %s, the limit is %s)" % [
			str(pos.round()), side, past, severity,
			str(ext.size.round()), str(grown.size.round())],
	}


## The stuck detector on its own.
##
## A body wedged inside a collider gets colliding normals from
## several sides that cancel out.
func _check_stuck(body: Node) -> Dictionary:
	if body == null or not is_instance_valid(body):
		return {}
	if body is CharacterBody3D:
		var cb := body as CharacterBody3D
		var count := cb.get_slide_collision_count()
		if count > 0:
			var deepest := 0.0
			var normal_sum := Vector3.ZERO
			for i in count:
				var col: KinematicCollision3D = cb.get_slide_collision(i)
				deepest = maxf(deepest, col.get_depth())
				normal_sum += col.get_normal()
			if deepest > stuck_depth and normal_sum.length() < stuck_normal_cancel:
				return {
					"kind": "stuck",
					"body": _body_label(body),
					"detail": "wedged %.3f into a collider, normals cancel" % deepest,
				}
	return {}


## The softlock detector on its own.
func _check_softlock(body: Node) -> Dictionary:
	if body == null or not is_instance_valid(body):
		return {}
	if not _seen_progress:
		return {}
	var since := float(Time.get_ticks_usec() - _last_progress_usec) / 1000000.0
	if since > softlock_seconds:
		return {
			"kind": "softlock",
			"body": _body_label(body),
			"detail": "no Bugpup.progress() call for %.1fs" % since,
		}
	return {}


## The freeze detector on its own.
##
## A freeze means something that WAS moving stopped, when it should
## have kept going. Three rules keep that honest:
##
##   1. the body has to have PHYSICS. A plain Node3D with a script
##      that sets its own position is not subject to physics at
##      all, so "it stopped moving" says nothing about a bug. An
##      enemy that walks to you and then stands there to fight is
##      the classic false alarm here.
##   2. the body has to be the one the BOT is driving. The agent
##      works out which body its input moves by measurement. A
##      freeze is a statement about that body: the controls went
##      to the player and the player stopped responding.
##   3. the body has to have travelled a real distance first. A
##      prop that never moved is scenery, not a freeze.
func _check_freeze(body: Node, delta: float, prev_pos: Vector3) -> Dictionary:
	if body == null or not is_instance_valid(body):
		return {}
	var id: int = body.get_instance_id()
	var state: Dictionary = _body_state.get(id, {})
	var delta_vec: Vector3 = _position_of(body) - prev_pos
	var step_len: float = delta_vec.length()
	var stalled: float = state.get("stalled", 0.0)
	if step_len < 0.00001 and state.has("last_pos"):
		stalled += delta
	else:
		stalled = 0.0
	state["stalled"] = stalled
	var travelled: float = state.get("travelled", 0.0)
	travelled += step_len
	state["travelled"] = travelled
	# Remember whether the PHYSICS ENGINE was the thing moving this
	# body. A body that has now stopped still counts as
	# physics-driven if the engine was moving it before it stopped -
	# that is exactly the case the freeze detector is for. A body
	# that was only ever moved by its own script, a tween or an
	# animation was never frozen; it was told to stop.
	if _moved_by_physics(body):
		state["physics_driven"] = true
	_body_state[id] = state
	if stalled > freeze_seconds and travelled >= freeze_min_travel:
		if not _has_physics(body):
			return {}
		if not bool(state.get("physics_driven", false)):
			return {}
		if not _is_bot_driven(body):
			return {}
		return {
			"kind": "freeze",
			"body": _body_label(body),
			"detail": "no movement for %.1fs" % stalled,
		}
	return {}


## Check ONE kind of problem on one body, regardless of the order the
## detectors normally run in.
##
## The replay is looking for a specific kind - the kind that was seen
## in the original run. The main check returns the FIRST finding it
## finds, and the order matters: a body falling out of the world
## tumbles, so the jitter detector fires first and the out-of-bounds
## check never runs. The fall was real and the replay saw it, but it
## reported it as jitter, so it was never confirmed as the finding it
## actually was.
##
## This runs the wanted detector on its own.
func _check_for_kind(body: Node, delta: float, prev_pos: Vector3, kind: String) -> Dictionary:
	match kind:
		"out_of_bounds":
			return _check_out_of_bounds(body)
		"jitter":
			return _check_jitter(body, delta, prev_pos)
		"nan_numbers":
			return _check_nan(body)
		"freeze":
			return _check_freeze(body, delta, prev_pos)
		"stuck":
			return _check_stuck(body)
		"through_wall":
			return _check_tunnelling(body, prev_pos, delta)
	return {}


## --- 1. going through walls ---
## Cast a ray from the body's PREVIOUS positions to its current one.
## If it hits a solid body and the body ended up well past that
## surface, it tunnelled.
##
## The ray is cast from a short HISTORY of positions, not just the
## previous frame. A fast body can cross a thin wall inside a single
## frame, so a check that only compares against the last position
## loses the event whenever the watcher misses the exact crossing
## frame. Checking every remembered position makes the detector
## tolerant of that - and it reports the wall the body actually
## crossed first, which is the one worth reporting.
func _check_tunnelling(body: Node, prev_pos: Vector3, delta: float) -> Dictionary:
	if not (body is Node3D):
		return {}
	var id: int = body.get_instance_id()
	var state: Dictionary = _body_state.get(id, {})
	if not state.has("seen"):
		return {}
	var now: Vector3 = (body as Node3D).global_position
	var world := (body as Node3D).get_world_3d()
	if world == null:
		return {}
	var space := world.direct_space_state
	if space == null:
		return {}
	var body_radius := _body_radius(body)

	# A body that MOVED a long way in one frame, when its own velocity
	# says it should not have, was TELEPORTED. Games respawn a player by
	# setting its position directly - the official Godot platformer demo
	# puts the player back at spawn when it falls below the world. The
	# ray from the old position to the new one crosses whatever is
	# between them, which looks exactly like going through a wall, and
	# it confirmed 3 times out of 3 because the respawn is
	# deterministic. A body that teleported did not go through
	# anything, so it is not a tunnelling candidate.
	#
	# The test only applies to a body with a physics velocity. A plain
	# Node3D moved by its own script has no velocity to compare
	# against, so for that the rule cannot be applied and the check
	# goes ahead as before.
	var jump := 0.0
	if body is CharacterBody3D or body is RigidBody3D \
			or body is CharacterBody2D or body is RigidBody2D:
		var expected := _velocity_of(body).length() * maxf(delta, 0.0001)
		jump = (now - prev_pos).length()
		if jump > 0.35 and jump > expected * 3.0 + 0.5:
			# It jumped. Do not cast a ray across the jump, and do not
			# let the remembered positions from before it span it
			# either - the history is emptied here, and the current
			# position is the only one added after this.
			state["history"] = []
			_body_state[id] = state
			return {}

	# The sweep tests the step the body has just taken - from where
	# it was to where it is now. The remembered positions are NOT
	# used: a line from an older position to now cuts corners the
	# body went around, and that is what produced the false alarms.
	var starts: Array = [prev_pos]

	for start_pos in starts:
		var from: Vector3 = start_pos
		var motion := now - from
		# A body that did not move, or that moved an absurd distance, is
		# not a tunnelling candidate.
		if motion.length() < 0.35 or motion.length() > 25.0:
			continue
		# A SHAPE SWEEP, not a ray - and of THIS STEP's motion only.
		#
		# The ray was a line from the body's centre to its new centre,
		# cast from EVERY remembered position to the current one. A
		# line from three frames ago to now cuts the corner of a wall
		# that the body went AROUND, and the body was reported as
		# having gone through it. The official Godot platformer demo
		# produced exactly that.
		#
		# The sweep moves the body's REAL shape along the step it
		# actually took, so it only reports a surface the body's own
		# volume passed through.
		var shape := _body_shape(body)
		if shape == null:
			continue
		var params := PhysicsShapeQueryParameters3D.new()
		params.shape = shape
		params.transform = Transform3D(Basis.IDENTITY, from)
		params.motion = now - from
		params.collision_mask = 0xFFFFFFFF
		params.collide_with_bodies = true
		params.collide_with_areas = false
		# The sweep starts inside the moving body's own collider, so
		# that body must be excluded.
		if body is CollisionObject3D:
			params.exclude = [(body as CollisionObject3D).get_rid()]
		# Godot's physics space has no cast_shape. The shape sweep is
		# cast_motion, and it CANNOT be used here: a body that has
		# just tunnelled is already INSIDE the wall when the sweep
		# starts, and cast_motion reports no collision for a sweep
		# that begins inside a shape. It was measured - the planted
		# tunnelling bug stopped being reported when cast_motion was
		# used.
		#
		# So the RAY is used, but over THIS STEP ONLY. The old code
		# cast a ray from every remembered position to the current one,
		# and a line from three frames ago to now cuts the corner of a
		# wall that the body went AROUND. A ray over the step the body
		# actually took cannot do that.
		var ray_params := PhysicsRayQueryParameters3D.create(from, now)
		ray_params.collision_mask = 0xFFFFFFFF
		ray_params.collide_with_bodies = true
		ray_params.collide_with_areas = false
		# The ray starts inside the moving body's own collider, so that
		# body must be excluded.
		if body is CollisionObject3D:
			ray_params.exclude = [(body as CollisionObject3D).get_rid()]
		ray_params.hit_from_inside = true
		var hit: Dictionary = space.intersect_ray(ray_params)
		if hit.is_empty():
			continue
		var hit_pos: Vector3 = hit["position"]
		# The hit normal points BACK at the approaching body on the near
		# face of a wall, so a body that has gone THROUGH is on the
		# NEGATIVE side of it. That is the sign to measure.
		var past := -(now - hit_pos).dot(hit["normal"])
		# It only counts as tunnelling if the body ended up on the FAR
		# side of the surface, by more than its own size. Otherwise it
		# merely touched the wall - or went around it.
		if past > body_radius + 0.02:
			var collider_name := "?"
			if hit.has("collider") and hit["collider"] != null:
				collider_name = _body_label(hit["collider"])
			return {
				"kind": "through_wall",
				"body": _body_label(body),
				"detail": "passed %.2f through '%s' at %s (its size is %.2f)" % [
					past, collider_name, str(hit_pos.round()), body_radius],
			}
	return {}


## Remember where a body has been, so the tunnel check can cast a ray
## from each of its recent positions.
func _push_history(body: Node, pos: Vector3) -> void:
	var id: int = body.get_instance_id()
	var state: Dictionary = _body_state.get(id, {})
	var history: Array = state.get("history", [])
	history.append(pos)
	# A handful of positions is enough: the fastest useful case is a body
	# crossing a wall in one frame, and a few frames of history covers
	# the watcher missing the exact crossing frame.
	while history.size() > tunnel_history_frames:
		history.remove_at(0)
	state["history"] = history
	_body_state[id] = state


# --------------------------------------------------------------- findings

func _report(finding: Dictionary) -> void:
	if finding.is_empty():
		return
	var key := "%s|%s" % [finding.get("kind", "?"), finding.get("body", "?")]
	if _confirmed_keys.has(key):
		return
	var pending: Dictionary = _pending.get(key, {})
	# Keep the FIRST sighting: it is the earliest occurrence and so
	# the most useful one to report. Later sightings only bump the
	# count.
	if not pending.has("finding"):
		pending["finding"] = finding
	pending["count"] = pending.get("count", 0) + 1
	if not pending.has("inputs"):
		pending["inputs"] = _input_log.duplicate()
	_pending[key] = pending


## Confirm every pending finding by replaying it, then write the report.
func confirm_pending() -> Array:
	var results: Array = []
	# The keys are copied out first: a replay can report a NEW finding,
	# and that would change _pending while it is being iterated.
	for key in _pending.keys():
		var pending: Dictionary = _pending[key]
		var hits := await replay_finding(key)
		var finding: Dictionary = pending.get("finding", {})
		var entry := {
			"kind": finding.get("kind", "?"),
			"body": finding.get("body", "?"),
			"detail": finding.get("detail", ""),
			"replays": hits,
			"severity": finding.get("severity", ""),
			"seen": pending.get("count", 1),
			"screenshot": pending.get("screenshot", ""),
		}
		if hits >= replay_attempts:
			if _confirmed_keys.has(key):
				continue
			_confirmed.append(entry)
			_confirmed_keys[key] = true
			results.append(entry)
			_write_report(entry, pending)
		elif hits > 0:
			# It came back SOME of the time. That is not nothing: for a
			# game that does not replay identically after a scene
			# reload, a real bug can only ever come back some of the
			# time. It is reported in its own lower-confidence section,
			# with the rate - NOT as a confirmed bug.
			if _partial_keys.has(key):
				continue
			_partial.append(entry)
			_partial_keys[key] = true
	return results


## Everything a report says about the run, as lines.
##
## The coverage comes first, then the game's own errors. Both are
## there so that "no bugs found" can be read for what it is: a
## statement about what was played, not about the whole game.
func report_lines() -> Array:
	var out: Array = []
	out.append("=== WHAT THIS RUN COVERED ===")
	for line in coverage_lines():
		out.append(String(line))
	var errors := game_error_lines(5)
	if not errors.is_empty():
		out.append("")
		for line in errors:
			out.append(String(line))
	return out


## Write the summary report for the run.
##
## Every run writes one, even a run that found nothing. That is the
## whole point: "no bugs found" has to come with the coverage that
## says what was played, or it cannot be told apart from a run that
## never left a menu.
func _write_coverage_report() -> void:
	DirAccess.make_dir_recursive_absolute(REPORT_DIR)
	var stamp := str(Time.get_unix_time_from_system()).replace(".", "_")
	var path := "%s/coverage_%s.json" % [REPORT_DIR, stamp]
	var payload := {
		"coverage": coverage(),
		# The game's OWN errors, clearly separate from Bugpup's
		# findings. They are what the game printed while it played.
		"game_errors": game_errors(5),
		"confirmed": _confirmed.size(),
		"partial": _partial.size(),
		"seed": seed_value,
	}
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(payload, "  "))
		file.close()


func _write_report(entry: Dictionary, pending: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(REPORT_DIR)
	var stamp := str(Time.get_unix_time_from_system()).replace(".", "_")
	var path := "%s/%s_%s.json" % [REPORT_DIR, entry.get("kind", "bug"), stamp]
	var payload := {
		"bug": entry,
		"inputs": pending.get("inputs", []),
		"seed": seed_value,
		# WHAT THE RUN COVERED. A report that says "no bugs" is only
		# meaningful next to what was actually played, because a bot
		# that stood in a menu for sixty seconds finds nothing too.
		"coverage": coverage(),
		# The game's OWN errors, clearly separate from Bugpup's
		# findings. They are what the game printed while it played.
		"game_errors": game_errors(5),
	}
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(payload, "  "))
		file.close()


# --------------------------------------------------------------- screenshot

func _capture_screenshot(tag: String) -> void:
	var viewport := get_viewport()
	if viewport == null:
		return
	var texture := viewport.get_texture()
	if texture == null:
		return
	# In --headless mode there is no real renderer, so the texture has
	# no image. Skip it instead of letting the engine log an error for
	# every frame.
	if DisplayServer.get_name() == "headless":
		return
	var image: Image = texture.get_image()
	if image == null or image.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(REPORT_DIR)
	var stamp := str(Time.get_unix_time_from_system()).replace(".", "_")
	var path := "%s/shot_%s_%s.png" % [REPORT_DIR, tag, stamp]
	var err := image.save_png(path)
	if err == OK:
		_last_screenshot = path


# --------------------------------------------------------------- finish

func finish() -> void:
	# finish() is called from _physics_process, which keeps running
	# while this coroutine is suspended at an await. Without the
	# _finished guard, every frame after the duration elapsed would
	# start ANOTHER confirm_pending(), and the two would run at the
	# same time and overwrite each other's counters.
	#
	# If a finish is already running, WAIT for it rather than
	# returning at once. A caller that returns early reads the
	# results before the replays have finished.
	if _finished:
		while not _finish_complete and is_inside_tree():
			await get_tree().process_frame
		return
	_finished = true
	await confirm_pending()
	_write_coverage_report()
	stop()
	_finish_complete = true
