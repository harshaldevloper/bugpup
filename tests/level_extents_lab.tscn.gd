extends Node3D
## The scene for the level-extents test.
##
## The level is a floor 400 by 400 units. Four bodies are put in it:
##
##   1. INSIDE - in the middle. It must NOT be reported.
##   2. OLD LIMIT - 300 units from the origin. The OLD rule was
##      "120 units from the origin", so it WOULD have been reported.
##      The level is 400 units across, so it is safely inside it. It
##      must NOT be reported now. This is the control.
##   3. OUTSIDE - 400 units from the origin, past the level. It MUST
##      be reported.
##   4. TWO DIMENSIONS - a 2D body a long way out. 2D is not
##      supported for this detector, so it must NOT be reported.

const FLOOR_SIZE := 400.0


func _ready() -> void:
	_build_floor()
	_build_body("InsideBody", Vector3(0.0, 2.0, 0.0))
	_build_body("OldLimitBody", Vector3(300.0, 2.0, 0.0))
	_build_body("OutsideBody", Vector3(400.0, 2.0, 0.0))
	_build_2d()
	print("level-extents lab: the floor is ", FLOOR_SIZE, " units across")


func _build_floor() -> void:
	var floor_body := StaticBody3D.new()
	floor_body.name = "Floor"
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(FLOOR_SIZE, 1.0, FLOOR_SIZE)
	shape.shape = box
	floor_body.add_child(shape)
	floor_body.position = Vector3(0.0, -0.5, 0.0)
	add_child(floor_body)


func _build_body(name: String, at: Vector3) -> void:
	var body := CharacterBody3D.new()
	body.name = name
	var shape := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 0.5
	shape.shape = sphere
	body.add_child(shape)
	body.position = at
	add_child(body)


func _build_2d() -> void:
	var body := CharacterBody2D.new()
	body.name = "TwoDeeBody"
	var shape := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = 0.5
	shape.shape = circle
	body.add_child(shape)
	body.position = Vector2(1000.0, 0.0)
	add_child(body)
