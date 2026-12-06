extends Node3D
## The scene for the extents test.
##
## The LEVEL is everything the game built to hold things up. A moving
## platform is built to hold things up, so it is part of the level -
## and the level is measured over the whole run, so a platform that
## rises is part of the level at its highest point.
##
## Two bodies:
##
##   1. the RIDER - it stands on a moving platform that rises 14
##      units. It is standing on something the game built to hold
##      things up, so it must NOT be reported as out of bounds. With
##      the old rule the level was the floor only, the limit was ten
##      units above it, and the rider was reported.
##
##   2. the WALKER - it walks off the edge of the floor and falls out
##      of the world. It MUST still be reported.
##
## The control is the second one. A rule that simply made everything
## bigger would pass the first case and fail the second.

const PLATFORM_HIGH := 14.0
const FLOOR_SIZE := Vector3(12.0, 1.0, 12.0)

var _platform: AnimatableBody3D
var _rider: CharacterBody3D
var _walker: CharacterBody3D
var _frames := 0


func _ready() -> void:
	_add_floor(Vector3(0.0, -0.5, 0.0), FLOOR_SIZE)
	_platform = _platform_body(Vector3(0.0, 0.0, -3.0))
	_rider = _rider_body("Rider", Vector3(0.0, 1.2, -3.0), false)
	_walker = _rider_body("Walker", Vector3(0.0, 1.2, 3.0), true)
	print("extents lab: a rider on a rising platform, and a walker that walks off the edge")


func _add_floor(pos: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.name = "Floor"
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	col.shape = box
	body.add_child(col)
	body.position = pos
	add_child(body)


func _platform_body(pos: Vector3) -> AnimatableBody3D:
	var body := AnimatableBody3D.new()
	body.name = "MovingPlatform"
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4.0, 0.5, 4.0)
	col.shape = box
	body.add_child(col)
	body.position = pos
	# The platform has to carry the rider, which means the physics
	# engine has to know where it is.
	body.sync_to_physics = true
	add_child(body)
	return body


func _rider_body(body_name: String, pos: Vector3, walks: bool) -> CharacterBody3D:
	var body := CharacterBody3D.new()
	body.name = body_name
	body.set_script(load("res://addons/bugpup/tests/extents_rider.gd"))
	body.set("walks", walks)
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
	# The platform rises to its high point over the first two seconds
	# and then stays there, so the rider is at the highest point for
	# the rest of the run.
	var phase: float = minf(float(_frames) / 120.0, 1.0)
	_platform.position.y = PLATFORM_HIGH * phase
