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
	# The floor is a CONVEX shape, the way a level's collision is
	# baked when it is imported from a mesh. The limit has to be
	# measured from a shape like that too.
	var floor_body := StaticBody3D.new()
	floor_body.name = "Floor"
	var shape := CollisionShape3D.new()
	var convex := ConvexPolygonShape3D.new()
	var h := FLOOR_SIZE * 0.5
	convex.points = PackedVector3Array([
		Vector3(-h, -0.5, -h), Vector3(h, -0.5, -h),
		Vector3(h, -0.5, h), Vector3(-h, -0.5, h),
		Vector3(-h, 0.5, -h), Vector3(h, 0.5, -h),
		Vector3(h, 0.5, h), Vector3(-h, 0.5, h),
	])
	shape.shape = convex
	floor_body.add_child(shape)
	floor_body.position = Vector3(0.0, -0.5, 0.0)
	add_child(floor_body)

	# A second, box-shaped platform, so the plain box path is covered
	# as well.
	var shelf := StaticBody3D.new()
	shelf.name = "Shelf"
	var shelf_shape := CollisionShape3D.new()
	# A CONCAVE shape, the way a level's collision is baked when it
	# is imported from a mesh. The limit has to be measured from a
	# shape like that too.
	var shelf_mesh := BoxMesh.new()
	shelf_mesh.size = Vector3(4.0, 1.0, 4.0)
	shelf_shape.shape = shelf_mesh.create_trimesh_shape()
	shelf.add_child(shelf_shape)
	shelf.position = Vector3(10.0, 0.5, 0.0)
	add_child(shelf)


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
	# A body that is PART of the body above it, the way a Hurtbox is
	# part of a Player. When the outer body leaves the level this one
	# goes with it, and it must not be reported a second time.
	var child := Area3D.new()
	child.name = name + "Child"
	var child_shape := CollisionShape3D.new()
	var child_sphere := SphereShape3D.new()
	child_sphere.radius = 0.5
	child_shape.shape = child_sphere
	child.add_child(child_shape)
	body.add_child(child)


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
