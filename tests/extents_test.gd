extends SceneTree
## The Bugpup's EXTENTS test.
##
## The level is everything the game built to hold things up: static
## geometry AND the moving platforms, measured over the whole run.
##
##   1. a RIDER standing on a moving platform at its highest point
##      must NOT be reported as out of bounds,
##   2. a WALKER that walks off the edge and falls out of the world
##      MUST still be reported.
##
## The second one is the control: a rule that simply made the limit
## bigger would pass the first and fail the second.
##
## The last line is the signal: EXTENTS_TEST_PASS.

const AGENT_SCRIPT := preload("res://addons/bugpup/agent.gd")
const RUN_SECONDS := 14.0


func _init() -> void:
	print("=== BUGPUP EXTENTS TEST ===")
	print("godot version: ", Engine.get_version_info()["string"])

	var scene_err := change_scene_to_file("res://addons/bugpup/tests/extents_lab.tscn")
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

	var pending: Dictionary = agent.get("_pending")
	print("=== SEEN BUT NOT CONFIRMED: ", pending.size(), " ===")
	for key in pending.keys():
		var p: Dictionary = pending[key]
		var f: Dictionary = p.get("finding", {})
		print("  - kind=", f.get("kind", "?"),
			" body=", f.get("body", "?"),
			" seen=", p.get("count", 0),
			" detail=", f.get("detail", ""))

	var rider_reported := _reported(bugs, "Rider")
	var walker_reported := _reported(bugs, "Walker")

	print("")
	print("=== THE ASSERTIONS ===")
	print("  the rider on the moving platform was NOT reported: ", not rider_reported)
	print("  the walker that fell off the edge WAS reported:    ", walker_reported)

	var ok := (not rider_reported) and walker_reported
	print("")
	if ok:
		print("EXTENTS_TEST_PASS: a body on a moving platform is inside the level, and one that walks off the edge is not.")
		quit(0)
	else:
		print("EXTENTS_TEST_FAIL: the level-extents rule is not working.")
		if rider_reported:
			print("  the body standing on a moving platform was reported as out of bounds.")
		if not walker_reported:
			print("  the body that walked off the edge was NOT reported.")
		quit(1)


func _reported(bugs: Array, body_name: String) -> bool:
	for bug in bugs:
		if String(bug.get("body", "")) == body_name:
			return true
	return false
