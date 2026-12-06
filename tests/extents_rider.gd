extends CharacterBody3D
## A body for the extents lab.
##
## `walks` decides what it does: the rider stands still and is
## carried by the platform it stands on; the walker keeps pushing
## itself in one direction, so it walks off the edge of the floor and
## falls out of the world.

@export var walks := false
@export var walk_speed := 3.0


func _physics_process(_delta: float) -> void:
	if walks:
		velocity.x = walk_speed
	else:
		velocity.x = 0.0
	# Downwards, so it rests on the floor and is carried by the
	# platform it stands on.
	velocity.y -= 9.8 * _delta
	move_and_slide()
