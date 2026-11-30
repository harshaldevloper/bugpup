extends SceneTree
## The Bugpup's LEVEL-EXTENTS test.
##
## The out-of-bounds limit comes from the LEVEL, not from a fixed
## number of units from the origin. A 2D tile game whose world is 160
## pixels across was reported as out of bounds by a limit of 120 units,
## for bodies that were safely inside the level.
##
## This test plants four bodies in a level 400 units across:
##
##   1. INSIDE, in the middle. It must NOT be reported.
##   2. OLD LIMIT, 300 units from the origin. The old rule was "120
##      units from the origin", so it WOULD have been reported. It is
##      safely inside the level, so it must NOT be reported now. That is
##      the control.
##   3. OUTSIDE, 400 units from the origin, past the level. It MUST be
##      reported.
##   4. TWO DIMENSIONS, a 2D body a long way out. 2D is not supported
##      for this detector, so it must NOT be reported.
##
## Run with:
##   godot --headless --path <project> --script res://addons/bugpup/tests/level_extents_test.gd
##
## The last line is the signal: LEVEL_EXTENTS_TEST.

const AGENT_SCRIPT := preload("res://addons/bugpup/agent.gd")

const RUN_SECONDS := 12.0


func _init() -> void:
	print("=== BUGPUP LEVEL_EXTENTS_TEST ===")
	print("godot version: ", Engine.get_version_info()["string"])

	var scene_err := change_scene_to_file("res://addons/bugpup/tests/level_extents_lab.tscn")
	print("scene loaded, err=", scene_err)
	await process_frame
	await process_frame

	var agent: Node = AGENT_SCRIPT.new()
	agent.name = "BugpupAgent"
	root.add_child(agent)
	agent.set("duration_seconds", RUN_SECONDS)
	agent.set("seed_value", 20261116)
	agent.set("replay_attempts", 3)
	agent.call("start")
	print("agent started, seed=", agent.get("seed_value"))

	var elapsed := 0.0
	var tick := 1.0 / float(Engine.physics_ticks_per_second)
	while elapsed < RUN_SECONDS + 1.0:
		await physics_frame
		elapsed += tick

	agent.call("finish")
	var waited := 0
	while not bool(agent.get("_finish_complete")) and waited < 60 * 300:
		await physics_frame
		waited += 1

	var bugs: Array = agent.call("confirmed_bugs")
	print("")
	print("=== CONFIRMED BUGS: ", bugs.size(), " ===")
	for bug in bugs:
		print("  - kind=", bug.get("kind", "?"),
			" body=", bug.get("body", "?"),
			" replays=", bug.get("replays", 0),
			" detail=", bug.get("detail", ""))

	var partial: Array = agent.call("partial_bugs")
	print("")
	print("=== REPRODUCED BUT NOT EVERY TIME: ", partial.size(), " ===")
	for bug in partial:
		print("  - kind=", bug.get("kind", "?"),
			" body=", bug.get("body", "?"),
			" reproduced ", bug.get("replays", 0), " of ",
			agent.get("replay_attempts"), " attempts",
			" detail=", bug.get("detail", ""))

	var pending: Dictionary = agent.get("_pending")
	print("")
	print("=== SEEN BUT NOT CONFIRMED: ", pending.size(), " ===")
	for key in pending.keys():
		var p: Dictionary = pending[key]
		var f: Dictionary = p.get("finding", {})
		print("  - kind=", f.get("kind", "?"),
			" body=", f.get("body", "?"),
			" seen=", p.get("count", 0),
			" detail=", f.get("detail", ""))

	# --- the assertions ---
	var outside_reported := _reported(bugs, "OutsideBody", "out_of_bounds")
	var inside_reported := _reported(bugs, "InsideBody", "out_of_bounds")
	var old_limit_reported := _reported(bugs, "OldLimitBody", "out_of_bounds")
	var two_dee_reported := _reported(bugs, "TwoDeeBody", "out_of_bounds")
	var child_reported := _reported(bugs, "OutsideBodyChild", "out_of_bounds")

	print("")
	print("=== THE ASSERTIONS ===")
	print("  the body outside the level WAS reported:    ", outside_reported)
	print("  the body inside the level was NOT reported:  ", not inside_reported)
	print("  the body at 300 units was NOT reported:     ", not old_limit_reported)
	print("  the 2D body was NOT reported:               ", not two_dee_reported)
	print("  the child body was NOT reported separately:  ", not child_reported)

	var ok := (outside_reported and (not inside_reported) and (not old_limit_reported)
		and (not two_dee_reported) and (not child_reported))

	print("")
	if ok:
		print("LEVEL_EXTENTS_TEST_PASS: the limit comes from the level, and 2D is not supported.")
		quit(0)
	else:
		print("LEVEL_EXTENTS_TEST_FAIL: the level-extents rule is not working.")
		if not outside_reported:
			print("  a body that left the level was NOT reported.")
		if inside_reported:
			print("  a body in the middle of the level was reported.")
		if old_limit_reported:
			print("  a body 300 units out was reported, so the old fixed limit is still in use.")
		if two_dee_reported:
			print("  a 2D body was reported, but 2D is not supported.")
		if child_reported:
			print("  a body inside another body was reported separately.")
		quit(1)


func _reported(bugs: Array, body_name: String, kind: String = "") -> bool:
	for bug in bugs:
		if String(bug.get("body", "")) != body_name:
			continue
		if kind == "" or String(bug.get("kind", "")) == kind:
			return true
	return false


func _replays(bugs: Array, body_name: String) -> int:
	for bug in bugs:
		if String(bug.get("body", "")) == body_name:
			return int(bug.get("replays", 0))
	return -1
