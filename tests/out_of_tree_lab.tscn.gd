extends Node3D
## The scene for the out-of-tree test.
##
## The agent used to read the transform of a body the game had taken
## out of the tree, which printed an engine error every frame. Those
## errors landed in the game's own log, where they looked like the
## game's fault.
##
## Two bodies, both watched by the agent:
##
##   1. the FALLER - it drops out of the world. The agent must report
##      it as out of bounds, and then the scene frees it. The finding
##      must stand, and the freeing must not produce an error.
##
##   2. the FREED - it is simply freed while the agent is watching it.
##      That must not produce an error either.
##
## The test script counts the error lines in this scene's output: it
## expects none.

var _faller: CharacterBody3D
var _freed: CharacterBody3D
var _frames := 0


func _ready() -> void:
	_faller = _body("Faller", Vector3(0.0, 1.0, 0.0))
	_freed = _body("Freed", Vector3(3.0, 1.0, 0.0))
	print("out-of-tree lab: a body that falls out of the world and one that is freed")


func _body(body_name: String, pos: Vector3) -> CharacterBody3D:
	var body := CharacterBody3D.new()
	body.name = body_name
	var col := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.4
	capsule.height = 1.8
	col.shape = capsule
	body.add_child(col)
	body.position = pos
	add_child(body)
	return body


func _physics_process(_delta: float) -> void:
	_frames += 1
	if _faller != null:
		_faller.velocity.y -= 9.8 * _delta
		_faller.move_and_slide()
	# The body that is freed while the agent is watching it.
	if _frames == 40 and _freed != null:
		print("out-of-tree lab: freeing the watched body")
		_freed.queue_free()
		_freed = null
	# The body that fell out of the world, freed afterwards. The
	# finding the agent already made must stand. It has to have
	# fallen past the limit FIRST: with no floor in this scene the
	# limit is the configured floor at -50, and a body that has been
	# falling for two seconds has not reached it yet.
	if _frames == 300 and _faller != null:
		print("out-of-tree lab: freeing the body that fell")
		_faller.queue_free()
		_faller = null
