extends SceneTree
## The Bugpup's PHYSICS-MOTION test.
##
## Jitter is only worth reporting for a body the PHYSICS ENGINE is
## moving. A body moved by its own script, or by a Tween, was told to
## move - physics cannot make it jitter.
##
## This test plants three bodies that oscillate exactly the same way:
##
##   1. the SCRIPTED body, whose position is set directly. The velocity
##      stays at zero, so the physics engine is not moving it. It must
##      NOT be reported as jitter.
##   2. the TWEENED body, moved by a Tween. Same thing. It must NOT be
##      reported.
##   3. the PHYSICS body, moved by setting a velocity and calling
##      move_and_slide(). The physics engine is doing the moving. It MUST
##      still be reported - that is the control.
##
## Run with:
##   godot --headless --path <project> --script res://addons/bugpup/tests/physics_motion_test.gd
##
## The last line is the signal: PHYSICS_MOTION_TEST.

const AGENT_SCRIPT := preload("res://addons/bugpup/agent.gd")

const RUN_SECONDS := 14.0


func _init() -> void:
	print("=== BUGPUP PHYSICS_MOTION_TEST ===")
	print("godot version: ", Engine.get_version_info()["string"])

	var scene_err := change_scene_to_file("res://addons/bugpup/tests/physics_motion_lab.tscn")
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
	var jitters: Array = []
	for bug in bugs:
		if String(bug.get("kind", "")) == "jitter":
			jitters.append(bug)

	var scripted_reported := _reported(jitters, "ScriptedBody")
	var tweened_reported := _reported(jitters, "TweenedBody")
	var physics_reported := _reported(jitters, "PhysicsBody")

	print("")
	print("=== THE ASSERTIONS ===")
	print("  the scripted body was NOT reported as jittering: ", not scripted_reported)
	print("  the tweened body was NOT reported as jittering: ", not tweened_reported)
	print("  the physics body WAS reported as jittering:    ", physics_reported)

	var ok := (not scripted_reported) and (not tweened_reported) and physics_reported

	print("")
	if ok:
		print("PHYSICS_MOTION_TEST_PASS: only a body the physics engine moves is reported as jittering.")
		quit(0)
	else:
		print("PHYSICS_MOTION_TEST_FAIL: the physics-motion rule is not working.")
		if scripted_reported:
			print("  a body moved by its own script was reported as jittering.")
		if tweened_reported:
			print("  a body moved by a Tween was reported as jittering.")
		if not physics_reported:
			print("  a body moved by the physics engine was NOT reported, so the detector no longer works at all.")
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
