extends CharacterBody3D

const SPEED := 5.5

var world: Node3D
var camera: Camera3D
var hammer: Node3D
var move_input := Vector2.ZERO
var want_jump := false
var hitting := false
const WEAPONS := ["КУВАЛДА", "ДРОБОВИК", "ГРАНАТОМЁТ", "ДИНАМИТ"]
var weapon := 0
var car: CharacterBody3D
var _models := []
var _busy := false
var _shake := 0.0

func _ready() -> void:
	collision_layer = 8
	collision_mask = 1 | 4 | 8
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.32
	cap.height = 1.7
	cs.shape = cap
	cs.position.y = 0.85
	add_child(cs)

	camera = Camera3D.new()
	camera.position.y = 1.6
	camera.fov = 75
	camera.near = 0.05
	add_child(camera)

	# кувалда
	hammer = Node3D.new()
	hammer.position = Vector3(0.38, -0.42, -0.55)
	camera.add_child(hammer)
	var handle: MeshInstance3D = world.box_mesh(Vector3(0.05, 0.65, 0.05), Color(0.55, 0.33, 0.12))
	handle.position.y = 0.2
	hammer.add_child(handle)
	var head: MeshInstance3D = world.box_mesh(Vector3(0.16, 0.16, 0.32), Color(0.3, 0.32, 0.36))
	head.position.y = 0.55
	hammer.add_child(head)
	hammer.rotation_degrees = Vector3(-10, 0, -12)
	_models = [hammer,
		_gun([[Vector3(0, 0, -0.2), Vector3(0.09, 0.09, 0.6), Color(0.2, 0.2, 0.23)], [Vector3(0, -0.07, 0.15), Vector3(0.08, 0.14, 0.3), Color(0.5, 0.3, 0.12)]]),
		_gun([[Vector3(0, 0, -0.15), Vector3(0.18, 0.18, 0.75), Color(0.25, 0.38, 0.2)], [Vector3(0, 0, -0.55), Vector3(0.22, 0.22, 0.08), Color(0.1, 0.1, 0.1)]]),
		_gun([[Vector3(-0.05, 0, 0), Vector3(0.08, 0.3, 0.08), Color(0.8, 0.12, 0.1)], [Vector3(0.05, 0, 0), Vector3(0.08, 0.3, 0.08), Color(0.8, 0.12, 0.1)], [Vector3(0, 0.19, 0), Vector3(0.02, 0.1, 0.02), Color(1.0, 0.9, 0.3)]])]

func look(delta_pos: Vector2) -> void:
	rotation.y -= delta_pos.x * 0.005
	camera.rotation.x = clampf(camera.rotation.x - delta_pos.y * 0.005, -1.45, 1.45)

func _gun(parts: Array) -> Node3D:
	var node := Node3D.new()
	node.position = Vector3(0.3, -0.28, -0.55)
	node.visible = false
	for p in parts:
		var mi: MeshInstance3D = world.box_mesh(p[1], p[2])
		mi.position = p[0]
		node.add_child(mi)
	camera.add_child(node)
	return node

func next_weapon() -> void:
	_models[weapon].visible = false
	weapon = (weapon + 1) % WEAPONS.size()
	_models[weapon].visible = true

# сесть в ближайшую машину или выйти из неё
func toggle_car() -> void:
	if car:
		car.active = false
		car.drive = Vector2.ZERO
		position = car.position + car.basis.x * 1.8 + Vector3.UP * 0.3
		position.x = clampf(position.x, -34.0, 34.0)
		car = null
		visible = true
		collision_layer = 8
		collision_mask = 1 | 4 | 8
		camera.make_current()
		return
	var found := nearest_car()
	if found:
		car = found
		car.active = true
		visible = false
		hitting = false
		collision_layer = 0
		collision_mask = 0
		car.camera.make_current()

func nearest_car() -> CharacterBody3D:
	for c in world.cars:
		if c.position.distance_to(position) < 3.5:
			return c
	return null

func _shoot() -> void:
	_busy = true
	var from := camera.global_position
	var forward := -camera.global_basis.z
	var space := get_world_3d().direct_space_state
	var model: Node3D = _models[weapon]
	var pause := 0.5
	if weapon == 1:
		for i in 5:
			var dir := (forward + Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * 0.14).normalized()
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + dir * 22.0, 1 | 2 | 4))
			if hit:
				world.damage(hit.position, 0.3, dir, 7.0)
	elif weapon == 2:
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + forward * 50.0, 1 | 4))
		if hit:
			world.explode(hit.position - forward * 0.2)
		pause = 1.1
	else:
		var stick: RigidBody3D = world.body_from_parts(from + forward * 0.8, [[Vector3.ZERO, Vector3(0.16, 0.4, 0.16), Color(0.8, 0.12, 0.1)]], "wood", 4)
		stick.linear_velocity = forward * 11.0 + Vector3.UP * 3.0
		world.fuse(stick, 2.0)
		pause = 0.8
	_shake = 0.05
	var tw := create_tween()
	tw.tween_property(model, "position:z", -0.38, 0.06)
	tw.tween_property(model, "position:z", -0.55, pause)
	tw.tween_callback(func(): _busy = false)

func swing() -> void:
	if car:
		return
	if weapon != 0:
		if not _busy:
			_shoot()
		return
	if _busy:
		return
	_busy = true
	var tw := create_tween()
	tw.tween_property(hammer, "rotation_degrees", Vector3(35, 0, -20), 0.12)
	tw.tween_property(hammer, "rotation_degrees", Vector3(-95, 10, 0), 0.09)
	tw.tween_callback(_impact)
	tw.tween_property(hammer, "rotation_degrees", Vector3(-10, 0, -12), 0.18)
	tw.tween_callback(func(): _busy = false)

func _impact() -> void:
	var from := camera.global_position
	var dir := -camera.global_basis.z
	var query := PhysicsRayQueryParameters3D.create(from, from + dir * 3.4, 1 | 2 | 4)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit:
		world.damage(hit.position, 0.65, dir, 6.0)
		_shake = 0.07

func _physics_process(delta: float) -> void:
	if car:
		car.drive = move_input
		position = car.position
		return
	var input := move_input
	var keys := Vector2(
		float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)),
		float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W)))
	if keys != Vector2.ZERO:
		input = keys.normalized()
	var dir := basis * Vector3(input.x, 0, input.y)
	velocity.x = lerpf(velocity.x, dir.x * SPEED, minf(delta * 10.0, 1.0))
	velocity.z = lerpf(velocity.z, dir.z * SPEED, minf(delta * 10.0, 1.0))
	if not is_on_floor():
		velocity.y -= 14.0 * delta
	elif want_jump or Input.is_physical_key_pressed(KEY_SPACE):
		velocity.y = 5.5
	want_jump = false
	move_and_slide()
	# толкаем мебель и обломки
	for i in get_slide_collision_count():
		var col := get_slide_collision(i)
		var body = col.get_collider()
		if body is RigidBody3D:
			world.push(body, -col.get_normal())
	if position.y < -5.0:
		position = Vector3(0, 1, 0)
	if hitting:
		swing()
	_shake = move_toward(_shake, 0.0, delta * 0.4)
	camera.h_offset = randf_range(-_shake, _shake)
	camera.v_offset = randf_range(-_shake, _shake)
