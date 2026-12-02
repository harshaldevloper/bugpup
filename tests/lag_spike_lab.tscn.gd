extends Node3D
## The scene for the lag-spike test.
##
## The agent measures how long each of its own frames takes. When one
## frame takes far longer than the others, that is a lag spike: the
## game hitched.
##
## This lab produces a DELIBERATE hitch: on one frame it spins on the
## main thread for 150 milliseconds, exactly as a bad frame would.
## The clean scene is the same lab with the hitch turned off - that is
## the control.

## Whether to hitch at all. The clean scene sets this to false.
@export var hitch := true
## The frame the hitch happens on.
@export var hitch_frame := 120
## How long the hitch lasts, in milliseconds.
@export var hitch_ms := 150

var _frames := 0
var _did_hitch := false
var _body: CharacterBody3D


func _ready() -> void:
	# A body to look at, and a floor, so the scene is a scene.
	var floor_body := StaticBody3D.new()
	floor_body.name = "Floor"
	var floor_shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(20.0, 1.0, 20.0)
	floor_shape.shape = box
	floor_body.add_child(floor_shape)
	floor_body.position = Vector3(0.0, -0.5, 0.0)
	add_child(floor_body)

	_body = CharacterBody3D.new()
	_body.name = "IdleBody"
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.4
	capsule.height = 2.0
	shape.shape = capsule
	_body.add_child(shape)
	_body.position = Vector3(0.0, 1.0, 0.0)
	add_child(_body)
	print("lag lab: the hitch is ", hitch, " at frame ", hitch_frame, " for ", hitch_ms, "ms")


func _physics_process(_delta: float) -> void:
	_frames += 1
	if not hitch or _did_hitch or _frames != hitch_frame:
		return
	_did_hitch = true
	# Spin on the main thread until the time is up. This is what a
	# frame that takes far too long looks like from the outside.
	var started := Time.get_ticks_usec()
	while Time.get_ticks_usec() - started < hitch_ms * 1000:
		pass
	print("lag lab: the hitch happened at frame ", _frames)
