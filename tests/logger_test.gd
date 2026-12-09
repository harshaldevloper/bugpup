extends SceneTree
## The logger test.
##
## The agent reads the game's OWN errors through the engine's Logger
## hook (OS.add_logger, added in Godot 4.5). Those errors are NOT
## Bugpup findings - they are what the game printed while it played -
## and the report says so plainly.
##
## Two things are proved:
##
##   1. the ERROR lab - a script that dereferences null every frame -
##      has its errors listed, with the file, the line and the COUNT.
##   2. the CLEAN lab prints nothing at all, because it has no errors.
##
## The second half is the control. An errors section that appeared on
## every run would be noise.

const AGENT_SCRIPT := preload("res://addons/bugpup/agent.gd")

const RUN_SECONDS := 20.0


func _init() -> void:
	print("=== LOGGER TEST ===")
	print("godot version: ", Engine.get_version_info()["string"])

	var errored := await _run_scene("res://addons/bugpup/tests/error_lab.tscn",
		"ERROR LAB (a script error every frame)")
	var clean := await _run_scene("res://addons/bugpup/tests/clean_lab.tscn",
		"CLEAN LAB (no errors)")

	print("")
	print("=========================================================")
	print("SUMMARY")
	print("=========================================================")
	var ok := true

	print("")
	print("ERROR LAB:")
	print("  the distinct errors listed: ", errored["errors"].size())
	for e in errored["errors"]:
		print("    - ", e["message"], " (", e["count"], " time(s)) at ", e["where"])
	if errored["errors"].is_empty():
		print("  FAIL - the error lab listed NO errors. The Logger hook")
		print("         did not carry them.")
		ok = false
	else:
		print("  OK - the error lab listed its errors.")
	# The count has to be right: the lab dereferences null every
	# frame, so the count must be well above one.
	var total := 0
	for e in errored["errors"]:
		total += int(e.get("count", 0))
	if total < 5:
		print("  FAIL - the errors were listed but the total count was only ", total,
			". The lab prints one every frame.")
		ok = false
	else:
		print("  OK - the counts add up to ", total, " errors.")
	# The file and the line have to be there, because that is what
	# makes the report actionable.
	var has_where := false
	for e in errored["errors"]:
		if String(e.get("where", "")) != "":
			has_where = true
	if not has_where:
		print("  FAIL - no error carried a file and a line.")
		ok = false
	else:
		print("  OK - the errors carry a file and a line.")

	print("")
	print("CLEAN LAB:")
	print("  the distinct errors listed: ", clean["errors"].size())
	for e in clean["errors"]:
		print("    - ", e["message"], " (", e["count"], " time(s)) at ", e["where"])
	if not clean["errors"].is_empty():
		print("  FAIL - the clean lab listed errors it should not have.")
		ok = false
	else:
		print("  OK - the clean lab listed nothing.")

	print("")
	if ok:
		print("RESULT: PASS - the error lab's errors are listed with their counts, and the clean lab lists nothing.")
	else:
		print("RESULT: FAIL")
	quit(0 if ok else 1)


## Run the agent on one scene and read back the game's own errors.
func _run_scene(scene_path: String, label: String) -> Dictionary:
	print("")
	print("=========================================================")
	print(label, " - ", scene_path)
	print("=========================================================")

	change_scene_to_file(scene_path)

	var agent: Node = AGENT_SCRIPT.new()
	agent.name = "BugpupAgent"
	root.add_child(agent)
	agent.set("duration_seconds", RUN_SECONDS)
	agent.set("seed_value", 20261116)
	agent.set("lag_spike_ms", 100000.0)
	agent.set("softlock_seconds", 100000.0)
	agent.set("freeze_seconds", 100000.0)
	agent.set("replay_attempts", 1)
	agent.call("start")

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

	var errors: Array = agent.call("game_errors", 5)
	print("")
	print("=== THE REPORT LINES ===")
	for line in agent.call("report_lines"):
		print("  ", line)

	var result := {"errors": errors}

	agent.queue_free()
	await process_frame
	return result
