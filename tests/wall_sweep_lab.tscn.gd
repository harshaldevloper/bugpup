extends Node3D
## The scene for the wall-sweep test.
##
## A thin wall, and two bodies:
##
##   1. the TUNNELER - a rigid body thrown at the wall fast enough to
##      pass through it. It MUST be reported.
##   2. the GO-AROUND body - a body that travels around the END of
##      the wall. The straight line from where it started to where it
##      is now cuts straight through the wall, so the OLD detector
##      reported it as going through. The body's own volume never
##      touches the wall, so it must NOT be reported. This is the
##      control.
##
## The go-around body moves in small steps, so it is never mistaken
## for a teleport.

const WALL_THICKNESS := 0.2
const WALL_HALF := 2.0

var _around: CharacterBody3D
var _frames := 0


func _ready() -> void:
	_build_wall()
	_build_tunneler()
	_build_around()
	print("wall-sweep lab: a wall ", WALL_THICKNESS, " units thick")


func _build_wall() -> void:
	var wall := StaticBody3D.new()
	wall.name = "Wall"
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(WALL_THICKNESS, 4.0, WALL_HALF * 2.0)
	shape.shape = box
	wall.add_child(shape)
	wall.position = Vector3(0.0, 0.0, 0.0)
	add_child(wall)


func _build_tunneler() -> void:
	var body := RigidBody3D.new()
	body.name = "Tunneler"
	var shape := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 0.2
	shape.shape = sphere
	body.add_child(shape)
	body.position = Vector3(-5.0, 0.0, 0.0)
	body.gravity_scale = 0.0
	body.linear_velocity = Vector3(200.0, 0.0, 0.0)
	add_child(body)


func _build_around() -> void:
	_around = CharacterBody3D.new()
	_around.name = "AroundBody"
	var shape := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 0.2
	shape.shape = sphere
	_around.add_child(shape)
	_around.position = Vector3(-5.0, 0.0, 0.0)
	add_child(_around)


func _physics_process(_delta: float) -> void:
	_frames += 1
	if _around == null:
		return
	# A path that goes around the END of the wall: out to z = 3.5,
	# across, and back. The straight line from the start to the end
	# goes through the middle of the wall.
	var step := 0.2
	var total := 18.0
	var t := minf(float(_frames) * step, total)
	var p := Vector3.ZERO
	if t < 5.0:
		p = Vector3(-5.0 + t, 0.0, 0.0)
	elif t < 8.0:
		p = Vector3(0.0, 0.0, (t - 5.0) / 3.0 * 3.5)
	elif t < 13.0:
		p = Vector3((t - 8.0) - 5.0 + 5.0, 0.0, 3.5)
	else:
		p = Vector3(0.0 + (t - 13.0), 0.0, 3.5 * (1.0 - (t - 13.0) / 5.0))
	_around.position = p
