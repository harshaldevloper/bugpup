extends SceneTree
## The Bugpup's LAG-SPIKE test.
##
## A lag spike is one frame that takes far longer than the others.
## The test uses a deliberate 150 millisecond hitch and a control with
## no hitch at all.
##
## It also checks the rule that a median of 0 milliseconds means the
## measurement is broken, not that the game was fast. The third run
## puts the median floor above the real median, which is the same
## branch a 0 millisecond median takes: no spike is reported, because
## there is nothing to compare against.
##
## The last line is the signal: LAG_SPIKE_TEST_PASS.

const AGENT_SCRIPT := preload("res://addons/bugpup/agent.gd")

## The main run: long enough for the hitch and for the replay.
const RUN_SECONDS := 12.0
## The control runs: long enough for the hitch, and no longer.
const SHORT_SECONDS := 8.0


func _init() -> void:
	print("=== BUGPUP LAG-SPIKE TEST ===")
	print("godot version: ", Engine.get_version_info()["string"])

	# --- 1. the deliberate hitch ---
	var with_hitch: Array = await _run("res://addons/bugpup/tests/lag_spike_lab.tscn",
		RUN_SECONDS, 0.05)
	var spike_reported := _has(with_hitch, "lag_spike")
	print("  the 150ms hitch WAS reported as a lag spike: ", spike_reported)

	# --- 2. the control: no hitch ---
	var no_hitch: Array = await _run("res://addons/bugpup/tests/lag_spike_clean_lab.tscn",
		SHORT_SECONDS, 0.05)
	var clean_reported := _has(no_hitch, "lag_spike")
	print("  the clean scene reported a lag spike: ", clean_reported)

	# --- 3. the same hitch, but the median cannot be trusted ---
	var untrusted: Array = await _run("res://addons/bugpup/tests/lag_spike_lab.tscn",
		SHORT_SECONDS, 1000.0)
	var untrusted_reported := _has(untrusted, "lag_spike")
	print("  the hitch with an untrustworthy median was reported: ", untrusted_reported)

	print("")
	print("=== THE ASSERTIONS ===")
	print("  the deliberate hitch is reported: ", spike_reported)
	print("  the clean scene is not reported: ", not clean_reported)
	print("  a median that cannot be trusted reports nothing: ", not untrusted_reported)

	var ok := spike_reported and not clean_reported and not untrusted_reported
	print("")
	if ok:
		print("LAG_SPIKE_TEST_PASS: a 150ms hitch is a lag spike, a clean scene is not, and a median of 0 is not a measurement.")
		quit(0)
	else:
		print("LAG_SPIKE_TEST_FAIL: the lag-spike rule is not working.")
		if not spike_reported:
			print("  the deliberate 150ms hitch was NOT reported.")
		if clean_reported:
			print("  the clean scene WAS reported as a lag spike.")
		if untrusted_reported:
			print("  a spike was reported against a median that cannot be trusted.")
		quit(1)


## Runs the agent in one scene and returns the findings it confirmed.
func _run(scene_path: String, seconds: float, median_floor: float) -> Array:
	var scene_err := change_scene_to_file(scene_path)
	print("")
	print("scene loaded: ", scene_path, " err=", scene_err)
	await process_frame
	await process_frame

	var agent: Node = AGENT_SCRIPT.new()
	agent.name = "BugpupAgent"
	root.add_child(agent)
	agent.set("duration_seconds", seconds)
	agent.set("seed_value", 20261116)
	agent.set("replay_attempts", 3)
	agent.set("lag_min_median_ms", median_floor)
	agent.call("start")
	print("agent started, seed=", agent.get("seed_value"),
		", the median floor is ", median_floor)

	var elapsed := 0.0
	var tick := 1.0 / float(Engine.physics_ticks_per_second)
	while elapsed < seconds + 1.0:
		await physics_frame
		elapsed += tick

	agent.call("finish")
	var waited := 0
	while not bool(agent.get("_finish_complete")) and waited < 60 * 300:
		await physics_frame
		waited += 1

	var bugs: Array = agent.call("confirmed_bugs")
	print("  findings: ", bugs.size())
	for bug in bugs:
		print("    - kind=", bug.get("kind", "?"),
			" body=", bug.get("body", "?"),
			" replays=", bug.get("replays", 0),
			" detail=", bug.get("detail", ""))
	agent.queue_free()
	await process_frame
	return bugs


func _has(bugs: Array, kind: String) -> bool:
	for bug in bugs:
		if String(bug.get("kind", "")) == kind:
			return true
	return false
