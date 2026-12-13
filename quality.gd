extends Node

# держит 60 кадров: при просадке снижает тени, разрешение 3D и число осколков
var sun: DirectionalLight3D
var world: Node3D
var _time := -3.0
var _frames := 0

func _ready() -> void:
	Engine.max_fps = 60
	get_viewport().scaling_3d_scale = 0.85

func _process(delta: float) -> void:
	_time += delta / maxf(Engine.time_scale, 0.01)
	if _time < 0.0:
		return
	_frames += 1
	if _time < 1.0:
		return
	var fps := _frames / _time
	_time = 0.0
	_frames = 0
	var view := get_viewport()
	if fps < 55.0:
		if sun.shadow_enabled:
			sun.shadow_enabled = false
		elif view.scaling_3d_scale > 0.51:
			view.scaling_3d_scale -= 0.1
		world.max_debris = maxi(world.max_debris - 30, 60)
	elif fps > 58.5:
		if view.scaling_3d_scale < 0.99:
			view.scaling_3d_scale += 0.05
		world.max_debris = mini(world.max_debris + 10, 200)
