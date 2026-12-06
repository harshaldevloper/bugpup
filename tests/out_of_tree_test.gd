extends SceneTree
## The Bugpup's OUT-OF-TREE test.
##
## A body the game takes out of the tree must not make the agent
## print an engine error every frame, and a finding about a body that
## fell out of the world must still stand after the body is freed.
##
## The error lines are counted by the suite, which reads this test's
## output: there must be none.
##
## The last line is the signal: OUT_OF_TREE_TEST_PASS.

const AGENT_SCRIPT := preload("res://addons/bugpup/agent.gd")
const RUN_SECONDS := 10.0


func _init() -> void:
	print("=== BUGPUP OUT-OF-TREE TEST ===")
	print("godot version: ", Engine.get_version_info()["string"])

	var scene_err := change_scene_to_file("res://addons/bugpup/tests/out_of_tree_lab.tscn")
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

	var faller_reported := _reported(bugs, "Faller")
	print("")
	print("=== THE ASSERTIONS ===")
	print("  the body that fell out of the world WAS reported: ", faller_reported)

	print("")
	if faller_reported:
		print("OUT_OF_TREE_TEST_PASS: a freed body produces no error, and the finding about the fallen body stands.")
		quit(0)
	else:
		print("OUT_OF_TREE_TEST_FAIL: the body that fell out of the world was not reported.")
		quit(1)


func _reported(bugs: Array, body_name: String) -> bool:
	for bug in bugs:
		if String(bug.get("body", "")) == body_name:
			return true
	return false
