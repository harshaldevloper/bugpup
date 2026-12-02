extends Node3D
## The scene for the jitter-in-place test.
##
## Two bodies, both moved THROUGH THE PHYSICS ENGINE (a velocity and
## move_and_slide), so that neither of them is excused as "the script
## moved it":
##
##   1. the SHAKING body - it vibrates on the spot. Its swing is
##      smaller than its own radius and it reverses many times a
##      second. It MUST be reported as jitter.
##
##   2. the WANDERING body - it walks in a straight line and turns
##      around every few seconds. Its swing is many body-lengths wide
##      and it reverses once every few seconds. It must NOT be
##      reported.
##
## The control is deliberate: the wandering body reverses often enough
## that the OLD rule - which counted reversals over the whole run and
## never said how fast they were - would have reported it after its
## sixth reversal. Only the new conditions (the swing, and the rate)
## hold it back. A "fix" that just stopped reporting jitter would
## fail this test, because the shaking body has to be caught.

const RADIUS := 0.4
const HEIGHT := 2.1

## The shaking body: the same numbers the animation lab's control
## uses, so the two labs are comparable.
const SHAKE_PERIOD_FRAMES := 7.5
const SHAKE_AMPLITUDE := 0.05

## The wandering body: a slow walk that turns around every 40 frames
## (1.5 reversals a second - not "several times a second").
const WALK_SPEED := 0.05
const WALK_LEG_FRAMES := 40

var _shaking: CharacterBody3D
var _wandering: CharacterBody3D
var _frames := 0
var _leg := 0
var _walk_dir := 1.0


func _ready() -> void:
	_shaking = _body("ShakingBody", Vector3(-6.0, 0.0, 0.0))
	_wandering = _body("WanderingBody", Vector3(6.0, 0.0, 0.0))
	print("jitter lab: a body shaking on the spot, and a body that walks and turns around")


func _body(body_name: String, pos: Vector3) -> CharacterBody3D:
	var body := CharacterBody3D.new()
	body.name = body_name
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = RADIUS
	capsule.height = HEIGHT
	shape.shape = capsule
	body.add_child(shape)
	body.position = pos
	add_child(body)
	return body


func _physics_process(_delta: float) -> void:
	_frames += 1
	# The shaking body: a small swing, many times a second.
	var phase := float(_frames) / SHAKE_PERIOD_FRAMES
	_shaking.velocity.y = SHAKE_AMPLITUDE * TAU / SHAKE_PERIOD_FRAMES * 60.0 * cos(phase * TAU)
	_shaking.move_and_slide()
	# The wandering body: a wide swing, once every few seconds.
	_leg += 1
	if _leg >= WALK_LEG_FRAMES:
		_leg = 0
		_walk_dir = -_walk_dir
	_wandering.velocity.x = WALK_SPEED * _walk_dir
	_wandering.move_and_slide()
