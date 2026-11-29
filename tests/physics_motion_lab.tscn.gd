extends Node3D
## The scene for the physics-motion test.
##
## Three bodies, all oscillating the same way:
##
##   1. the SCRIPTED body - a CharacterBody3D whose POSITION is set
##      directly. The physics engine is not moving it, so it cannot be
##      jittering. It must NOT be reported.
##   2. the TWEENED body - a CharacterBody3D moved by a Tween. Same
##      thing: a Tween tells the body where to go, the physics engine
##      is not doing it. It must NOT be reported.
##   3. the PHYSICS body - a CharacterBody3D whose VELOCITY is set and
##      which is moved with move_and_slide(). The physics engine is
##      doing the moving. It MUST still be reported.
##
## The third one is the control. A "fix" that simply stopped reporting
## jitter would pass the first two and fail this one.

const PERIOD_FRAMES := 7.5
const AMPLITUDE := 0.05

var _scripted: CharacterBody3D
var _tweened: CharacterBody3D
var _physics: CharacterBody3D
var _frames := 0


func _ready() -> void:
	_build_scripted()
	_build_tweened()
	_build_physics()
	print("physics-motion lab: three bodies oscillate every ", PERIOD_FRAMES,
		" frames by ", AMPLITUDE, " units")


func _body(name: String, at: Vector3) -> CharacterBody3D:
	var body := CharacterBody3D.new()
	body.name = name
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.4
	capsule.height = 2.1
	shape.shape = capsule
	body.add_child(shape)
	body.position = at
	add_child(body)
	return body


func _build_scripted() -> void:
	_scripted = _body("ScriptedBody", Vector3(-6.0, 0.0, 0.0))


func _build_tweened() -> void:
	_tweened = _body("TweenedBody", Vector3(0.0, 0.0, 0.0))
	var half := PERIOD_FRAMES / 60.0
	var tween := create_tween()
	tween.set_loops()
	tween.tween_property(_tweened, "position:x", AMPLITUDE, half).set_trans(Tween.TRANS_SINE)
	tween.tween_property(_tweened, "position:x", -AMPLITUDE, half).set_trans(Tween.TRANS_SINE)


func _build_physics() -> void:
	_physics = _body("PhysicsBody", Vector3(6.0, 0.0, 0.0))


func _physics_process(_delta: float) -> void:
	_frames += 1
	var phase := float(_frames) / PERIOD_FRAMES
	# 1. The position is set directly. The velocity stays at zero, so
	# the physics engine is not moving this body.
	_scripted.position.x = AMPLITUDE * sin(phase * TAU)
	# 3. The velocity is set and the physics engine does the moving.
	# The derivative of the same sine gives the same path.
	_physics.velocity.x = AMPLITUDE * TAU / PERIOD_FRAMES * 60.0 * cos(phase * TAU)
	_physics.move_and_slide()
