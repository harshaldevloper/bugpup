extends Node3D
## A lab that prints a SCRIPT ERROR every frame.
##
## The error is the game's own: a script that dereferences a null.
## It is here so the Logger hook has something to catch, and so the
## report can be checked against a known number of errors.

var _n := 0


func _physics_process(_delta: float) -> void:
	_n += 1
	# Two DIFFERENT errors, so the report has to show that it lists
	# distinct ones and counts each of them.
	if _n % 2 == 0:
		var bad: Variant = null
		print("touching a null: ", bad.thing)
	else:
		var worse: Variant = null
		print("touching another null: ", worse.other)
