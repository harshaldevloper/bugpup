extends Node3D
## The scene for the partial-reproduction test.
##
## Two bugs, in the same scene, of DIFFERENT kinds:
##
##   1. the ALWAYS BROKEN body - its velocity becomes NaN every single
##      time. It must be CONFIRMED, 3 times out of 3. That is the
##      control.
##
##   2. the SOMETIMES FALLING body - it leaves the level only on ODD
##      runs. The scene counts its own runs in a STATIC variable,
##      which survives a scene reload, so the bug comes back on some
##      attempts and not on others. It must be reported in the
##      lower-confidence section, with the rate.
##
## They are different kinds of bug on purpose. A replay looks for ONE
## kind, so if both were out_of_bounds they would find each other.
##
## Both are made by this scene's own script, so they do not depend on
## the physics engine's timing - a body thrown at a wall at 240 units
## a second tunnels on some frames and is stopped by the wall on
## others, and the test was flaky because of it.

static var run_count := 0

var _always: CharacterBody3D
var _sometimes: CharacterBody3D
var _frames := 0


func _ready() -> void:
	run_count += 1
	_build_floor()
	_build_always()
	_build_sometimes()
	print("partial lab: this is run number ", run_count)


func _build_floor() -> void:
	var floor_body := StaticBody3D.new()
	floor_body.name = "Floor"
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(40.0, 1.0, 40.0)
	shape.shape = box
	floor_body.add_child(shape)
	floor_body.position = Vector3(0.0, -0.5, 0.0)
	add_child(floor_body)


func _build_always() -> void:
	_always = CharacterBody3D.new()
	_always.name = "AlwaysBroken"
	var shape := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 0.5
	shape.shape = sphere
	_always.add_child(shape)
	_always.position = Vector3(-10.0, 2.0, 0.0)
	add_child(_always)


func _build_sometimes() -> void:
	_sometimes = CharacterBody3D.new()
	_sometimes.name = "SometimesFaller"
	var shape := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 0.5
	shape.shape = sphere
	_sometimes.add_child(shape)
	_sometimes.position = Vector3(0.0, 2.0, 0.0)
	add_child(_sometimes)


func _physics_process(_delta: float) -> void:
	_frames += 1
	# 1. The velocity is broken every time.
	if _always != null:
		_always.velocity = Vector3(NAN, 0.0, 0.0)
	# 2. The body leaves the level only on ODD runs.
	if _sometimes != null and run_count % 2 == 1:
		_sometimes.position.y = -60.0 - float(_frames) * 0.01
