extends SceneTree
## The Bugpup's PARTIAL-REPRODUCTION test.
##
## A finding that comes back SOME of the time is not a confirmed
## bug, and it is not nothing either. For a game that does not replay
## identically after a scene reload, a real bug can only ever come back
## on some attempts - and the old report threw that away.
##
## This test plants two bugs in one scene:
##
##   1. the ALWAYS FALLER, which falls out of the world every time. It
##      MUST be a confirmed bug, 3 times out of 3.
##   2. the SOMETIMES TUNNELER, which only tunnels on odd runs. The
##      scene counts its own runs in a static variable, which survives a
##      scene reload. It MUST appear in the lower-confidence section,
##      with the rate - and it must NOT be in the confirmed section.
##
## They are different kinds of bug on purpose: a replay looks for one
## kind, so two bugs of the same kind would find each other.
##
## Run with:
##   godot --headless --path <project> --script res://addons/bugpup/tests/partial_test.gd
##
## The last line is the signal: PARTIAL_TEST.

const AGENT_SCRIPT := preload("res://addons/bugpup/agent.gd")

const RUN_SECONDS := 12.0


func _init() -> void:
	print("=== BUGPUP PARTIAL_TEST ===")
	print("godot version: ", Engine.get_version_info()["string"])

	var scene_err := change_scene_to_file("res://addons/bugpup/tests/partial_lab.tscn")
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
	var always_confirmed := _reported(bugs, "AlwaysBroken")
	var always_replays := _replays(bugs, "AlwaysBroken")
	# The assertion is about the out_of_bounds finding, which is the
	# one that only comes back sometimes.
	var sometimes_partial := _reported(partial, "SometimesFaller", "out_of_bounds")
	var sometimes_replays := _replays(partial, "SometimesFaller", "out_of_bounds")
	var sometimes_confirmed := _reported(bugs, "SometimesFaller", "out_of_bounds")

	print("")
	print("=== THE ASSERTIONS ===")
	print("  the always-failing body WAS confirmed:                ", always_confirmed)
	print("  ... and it was confirmed 3 times out of 3:             ", always_replays == 3)
	print("  the sometimes-falling body IS in the partial section: ", sometimes_partial)
	print("  ... and it says how many times:                       ", sometimes_replays)
	print("  the sometimes-falling body is NOT confirmed:         ", not sometimes_confirmed)

	var ok := always_confirmed and always_replays == 3 and sometimes_partial and (not sometimes_confirmed)

	print("")
	if ok:
		print("PARTIAL_TEST_PASS: a finding that comes back sometimes is reported with its rate, and only a finding that comes back every time is confirmed.")
		quit(0)
	else:
		print("PARTIAL_TEST_FAIL: the partial-reproduction section is not working.")
		if not always_confirmed:
			print("  the bug that always came back was NOT confirmed.")
		if not sometimes_partial:
			print("  the bug that came back sometimes was NOT reported at all.")
		if sometimes_confirmed:
			print("  the bug that came back sometimes was reported as CONFIRMED.")
		quit(1)


func _reported(bugs: Array, body_name: String, kind: String = "") -> bool:
	for bug in bugs:
		if String(bug.get("body", "")) != body_name:
			continue
		if kind == "" or String(bug.get("kind", "")) == kind:
			return true
	return false


func _replays(bugs: Array, body_name: String, kind: String = "") -> int:
	for bug in bugs:
		if String(bug.get("body", "")) != body_name:
			continue
		if kind == "" or String(bug.get("kind", "")) == kind:
			return int(bug.get("replays", 0))
	return -1
