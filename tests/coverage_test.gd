extends SceneTree
## The coverage test.
##
## A report that says "no bugs found" is only meaningful if it also
## says WHAT was played. A bot that stood in a menu for sixty seconds
## finds nothing, and that looks exactly like a clean game.
##
## So the agent now reports its coverage: the scenes visited, the body
## the bot drove, and how far that body travelled - and it shouts a
## WARNING when the run did not really play the game.
##
## This test proves both halves:
##
##   1. the MENU lab - a scene with nothing in it - produces the
##      WARNING, because the bot never found a body to drive.
##   2. the CLEAN lab - the same world with the bugs switched off -
##      produces NO warning, because the bot really drove the player
##      and the player really travelled.
##
## The control matters: a warning that appears on EVERY run is just
## noise, and it would be worse than no warning at all.

const AGENT_SCRIPT := preload("res://addons/bugpup/agent.gd")

## How long each run plays.
const RUN_SECONDS := 22.0


func _init() -> void:
	print("=== COVERAGE TEST ===")
	print("godot version: ", Engine.get_version_info()["string"])

	var menu := await _run_scene("res://addons/bugpup/tests/menu_lab.tscn",
		"MENU LAB (nothing to drive)")
	var clean := await _run_scene("res://addons/bugpup/tests/clean_lab.tscn",
		"CLEAN LAB (a real game)")

	print("")
	print("=========================================================")
	print("SUMMARY")
	print("=========================================================")

	var ok := true

	# --- the menu lab ---
	print("")
	print("MENU LAB:")
	print("  the scenes visited: ", menu["scene_count"])
	print("  the body the bot drove: ", menu["driver"])
	print("  its distance travelled: %.2f units" % menu["travel"])
	for w in menu["warnings"]:
		print("  WARNING: ", w)
	if menu["warnings"].is_empty():
		print("  FAIL - the menu lab produced NO warning. A run that never")
		print("         left a menu must say so.")
		ok = false
	else:
		print("  OK - the menu lab warned.")

	# --- the clean lab ---
	print("")
	print("CLEAN LAB:")
	print("  the scenes visited: ", clean["scene_count"])
	print("  the body the bot drove: ", clean["driver"])
	print("  its distance travelled: %.2f units" % clean["travel"])
	for w in clean["warnings"]:
		print("  WARNING: ", w)
	if not clean["warnings"].is_empty():
		print("  FAIL - the clean lab warned. A warning on every run is")
		print("         noise, and it would be worse than no warning.")
		ok = false
	else:
		print("  OK - the clean lab did not warn.")
	if clean["scene_count"] < 1:
		print("  FAIL - the clean lab visited no scene at all.")
		ok = false
	if clean["travel"] < 10.0:
		print("  FAIL - the clean lab's driven body travelled only ",
			clean["travel"], " units, so the run did not really play.")
		ok = false

	print("")
	if ok:
		print("RESULT: PASS - the menu lab warns and the clean lab does not.")
	else:
		print("RESULT: FAIL")
	quit(0 if ok else 1)


## Run the agent on one scene and read back its coverage.
func _run_scene(scene_path: String, label: String) -> Dictionary:
	print("")
	print("=========================================================")
	print(label, " - ", scene_path)
	print("=========================================================")

	var scene_err := change_scene_to_file(scene_path)
	print("scene loaded, err=", scene_err)

	var agent: Node = AGENT_SCRIPT.new()
	agent.name = "BugpupAgent"
	root.add_child(agent)
	agent.set("duration_seconds", RUN_SECONDS)
	agent.set("seed_value", 20261116)
	agent.set("lag_spike_ms", 100000.0)      # ignore lag in this test
	agent.set("softlock_seconds", 100000.0)  # ignore softlock here
	agent.set("freeze_seconds", 100000.0)    # ignore freeze here
	agent.set("replay_attempts", 1)

	agent.call("start")
	print("agent started, seed=", agent.get("seed_value"))

	var elapsed := 0.0
	var tick := 1.0 / float(Engine.physics_ticks_per_second)
	while elapsed < RUN_SECONDS + 1.0:
		await physics_frame
		elapsed += tick

	agent.call("finish")
	var waited := 0
	while not bool(agent.get("_finish_complete")) and waited < 60 * 120:
		await physics_frame
		waited += 1

	var cov: Dictionary = agent.call("coverage")
	print("")
	print("=== THE COVERAGE LINES ===")
	for line in agent.call("coverage_lines"):
		print("  ", line)

	var warnings: Array = cov.get("warnings", [])
	var result := {
		"scenes": cov.get("scenes", []),
		"scene_count": int(cov.get("scene_count", 0)),
		"driver": String(cov.get("driver", "")),
		"travel": float(cov.get("driver_travel", 0.0)),
		"warnings": warnings,
	}

	agent.queue_free()
	await process_frame
	return result
