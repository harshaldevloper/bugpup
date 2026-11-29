extends SceneTree
## The Bugpup's WALL-SWEEP test.
##
## The through-wall detector sweeps the body's OWN shape along the
## step it just took. The old detector cast a RAY from every remembered
## position to the current one, so a body that travelled around the end
## of a wall had a line from three frames ago cutting straight through
## it - and it was reported as going through the wall.
##
## This test plants two bodies:
##
##   1. the TUNNELER, thrown at a thin wall fast enough to pass through
##      it. It MUST be reported.
##   2. the GO-AROUND body, which travels around the end of the wall.
##      Its own volume never touches the wall. It must NOT be reported.
##      That is the control.
##
## Run with:
##   godot --headless --path <project> --script res://addons/bugpup/tests/wall_sweep_test.gd
##
## The last line is the signal: WALL_SWEEP_TEST.

const AGENT_SCRIPT := preload("res://addons/bugpup/agent.gd")

const RUN_SECONDS := 12.0


func _init() -> void:
	print("=== BUGPUP WALL_SWEEP_TEST ===")
	print("godot version: ", Engine.get_version_info()["string"])

	var scene_err := change_scene_to_file("res://addons/bugpup/tests/wall_sweep_lab.tscn")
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
	var tunnel_reported := _reported(bugs, "Tunneler", "through_wall")
	var around_reported := _reported(bugs, "AroundBody", "through_wall")

	print("")
	print("=== THE ASSERTIONS ===")
	print("  the body that went through the wall WAS reported: ", tunnel_reported)
	print("  the body that went AROUND it was NOT reported:   ", not around_reported)

	var ok := tunnel_reported and (not around_reported)

	print("")
	if ok:
		print("WALL_SWEEP_TEST_PASS: a body that really goes through a wall is reported, and one that goes around it is not.")
		quit(0)
	else:
		print("WALL_SWEEP_TEST_FAIL: the wall-sweep rule is not working.")
		if not tunnel_reported:
			print("  a body that passed through a wall was NOT reported.")
		if around_reported:
			print("  a body that went AROUND the end of the wall was reported.")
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
