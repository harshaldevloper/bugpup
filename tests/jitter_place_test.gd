extends SceneTree
## The Bugpup's JITTER-IN-PLACE test.
##
## Jitter means shaking ON THE SPOT. A body that walks and turns
## around on purpose is not jittering, however often it reverses.
##
## This test plants two bodies, both moved through the physics engine:
##
##   1. the SHAKING body - a small swing, many reversals a second.
##      It MUST be reported as jitter.
##   2. the WANDERING body - a wide swing, a reversal every few
##      seconds. It reverses often enough for the old rule (which
##      counted reversals over the whole run) to have reported it, so
##      only the new conditions hold it back. It must NOT be
##      reported.
##
## The last line is the signal: JITTER_PLACE_TEST_PASS.

const AGENT_SCRIPT := preload("res://addons/bugpup/agent.gd")

## How long the agent plays. Long enough for the wandering body to
## reverse six times - the point where the old rule would have
## reported it.
const RUN_SECONDS := 14.0


func _init() -> void:
	print("=== BUGPUP JITTER-IN-PLACE TEST ===")
	print("godot version: ", Engine.get_version_info()["string"])

	var scene_err := change_scene_to_file("res://addons/bugpup/tests/jitter_place_lab.tscn")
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
	print("")
	print("=== SEEN BUT NOT CONFIRMED: ", pending.size(), " ===")
	for key in pending.keys():
		var p: Dictionary = pending[key]
		var f: Dictionary = p.get("finding", {})
		print("  - kind=", f.get("kind", "?"),
			" body=", f.get("body", "?"),
			" seen=", p.get("count", 0),
			" detail=", f.get("detail", ""))

	var jitters: Array = []
	for bug in bugs:
		if String(bug.get("kind", "")) == "jitter":
			jitters.append(bug)

	var shaking_reported := _reported(jitters, "ShakingBody")
	var wandering_reported := _reported(jitters, "WanderingBody")

	print("")
	print("=== THE ASSERTIONS ===")
	print("  the shaking body WAS reported as jittering: ", shaking_reported)
	print("  the wandering body was NOT reported as jittering: ", not wandering_reported)

	var ok := shaking_reported and not wandering_reported

	print("")
	if ok:
		print("JITTER_PLACE_TEST_PASS: a body shaking on the spot is jittering; a body that walks and turns around is not.")
		quit(0)
	else:
		print("JITTER_PLACE_TEST_FAIL: the jitter-in-place rule is not working.")
		if not shaking_reported:
			print("  the body shaking on the spot was NOT reported, so the detector no longer works at all.")
		if wandering_reported:
			print("  the body that walks and turns around WAS reported as jittering.")
		quit(1)


func _reported(bugs: Array, body_name: String) -> bool:
	for bug in bugs:
		if String(bug.get("body", "")) == body_name:
			return true
	return false
