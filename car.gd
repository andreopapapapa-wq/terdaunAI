extends CharacterBody3D

var world: Node3D
var color := Color(0.15, 0.4, 0.85)
var camera: Camera3D
var drive := Vector2.ZERO   # x = руль, y = газ (вперёд отрицательный)
var active := false
var speed := 0.0
var _wheels := []
var _ram := 0.0

func _ready() -> void:
	collision_layer = 8
	collision_mask = 1 | 4 | 8
	motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.6, 1.1, 3.0)
	cs.shape = box
	cs.position.y = 0.95
	add_child(cs)
	_box(Vector3(0, 0.62, 0), Vector3(1.7, 0.45, 3.2), color, "metal")
	_box(Vector3(0, 1.08, 0.3), Vector3(1.55, 0.5, 1.6), Color(0.6, 0.8, 0.95, 0.4), "glass")
	_box(Vector3(0, 1.38, 0.3), Vector3(1.6, 0.12, 1.65), color, "metal")
	_box(Vector3(0, 0.45, -1.65), Vector3(1.75, 0.2, 0.12), Color(0.2, 0.2, 0.22), "metal")
	_box(Vector3(0, 0.45, 1.65), Vector3(1.75, 0.2, 0.12), Color(0.2, 0.2, 0.22), "metal")
	for x in [-0.55, 0.55]:
		_box(Vector3(x, 0.68, -1.62), Vector3(0.3, 0.16, 0.04), Color(1.0, 0.95, 0.6), "screen")
		_box(Vector3(x, 0.68, 1.62), Vector3(0.3, 0.16, 0.04), Color(0.9, 0.1, 0.1), "screen")
	var tire := CylinderMesh.new()
	tire.top_radius = 0.36
	tire.bottom_radius = 0.36
	tire.height = 0.28
	tire.radial_segments = 12
	tire.material = world.material(Color(0.07, 0.07, 0.08))
	for x in [-0.82, 0.82]:
		for z in [-1.05, 1.05]:
			var wheel := Node3D.new()
			wheel.position = Vector3(x, 0.36, z)
			var mi := MeshInstance3D.new()
			mi.mesh = tire
			mi.rotation.z = PI / 2.0
			wheel.add_child(mi)
			var hub: MeshInstance3D = world.box_mesh(Vector3(0.3, 0.3, 0.08), Color(0.75, 0.77, 0.8), "metal")
			wheel.add_child(hub)
			add_child(wheel)
			_wheels.append(wheel)
	camera = Camera3D.new()
	camera.position = Vector3(0, 3.4, 6.5)
	camera.rotation_degrees.x = -18
	camera.fov = 70
	add_child(camera)

func _box(pos: Vector3, size: Vector3, c: Color, mat: String) -> void:
	var mi: MeshInstance3D = world.box_mesh(size, c, mat)
	mi.position = pos
	add_child(mi)

func _physics_process(delta: float) -> void:
	var input := drive if active else Vector2.ZERO
	if active:
		var keys := Vector2(
			float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)),
			float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W)))
		if keys != Vector2.ZERO:
			input = keys
	speed = move_toward(speed, -input.y * 14.0, delta * (9.0 if absf(input.y) > 0.1 else 5.0))
	rotation.y -= input.x * delta * 1.9 * clampf(speed / 6.0, -1.0, 1.0)
	var forward := -basis.z
	_ram -= delta
	# таран: на скорости сносим то, что впереди
	if absf(speed) > 4.0 and _ram <= 0.0:
		_ram = 0.1
		var dir := forward * signf(speed)
		world.damage(position + dir * 2.0 + Vector3.UP * 0.95, 0.9, dir, absf(speed) * 0.7)
	velocity = forward * speed
	move_and_slide()
	position.y = 0.0
	position.x = clampf(position.x, -34.0, 34.0)
	position.z = clampf(position.z, -34.0, 34.0)
	if get_slide_collision_count() > 0:
		speed *= 0.93
	for w in _wheels:
		w.rotate_x(-speed * delta / 0.36)
