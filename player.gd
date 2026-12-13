extends CharacterBody3D

const SPEED := 5.5

var world: Node3D
var camera: Camera3D
var hammer: Node3D
var move_input := Vector2.ZERO
var want_jump := false
var hitting := false
var _busy := false
var _shake := 0.0

func _ready() -> void:
	collision_layer = 8
	collision_mask = 1 | 4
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

func look(delta_pos: Vector2) -> void:
	rotation.y -= delta_pos.x * 0.005
	camera.rotation.x = clampf(camera.rotation.x - delta_pos.y * 0.005, -1.45, 1.45)

func swing() -> void:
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
