extends Node3D

# Слои: 1 = неподвижный мир, 2 = мелкие осколки, 4 = крупные предметы
const FRAGMENT_BUDGET := 64   # новых осколков за кадр физики

# прочность пролёта (м), плотность
const MATS := {
	"brick": {"span": 4.0, "density": 1.8},
	"wood": {"span": 4.0, "density": 0.7},
	"glass": {"span": 2.5, "density": 1.2},
	"stone": {"span": 3.0, "density": 2.2},
	"metal": {"span": 6.0, "density": 2.5},
	"leaf": {"span": 3.0, "density": 0.15},
	"food": {"span": 1.0, "density": 0.5},
	"screen": {"span": 1.0, "density": 1.2},
}

var max_debris := 160
var cars := []
var player: Node3D
var pieces := {}          # id -> части построек
var frozen := []          # мебель и товары, стоящие на месте
var debris := []
var destroyed := 0
var _next_id := 0
var _materials := {}
var _meshes := {}
var _dirty := false
var _explosions := []
var _batches := {}        # одинаковые блоки рисуются одним вызовом
var _textures := {}
var _shapes := {}
var _surfaces := {}
var _spawned := 0
var _effects := 0
var _impacts := []

func texture(mat: String) -> ImageTexture:
	if not _textures.has(mat):
		var img := Image.create(64, 64, false, Image.FORMAT_RGB8)
		var rng := RandomNumberGenerator.new()
		rng.seed = hash(mat)
		for x in 64:
			for y in 64:
				var v := rng.randf_range(0.9, 1.0)
				if mat == "brick":
					var shift := 16 if (y / 16) % 2 == 1 else 0
					if y % 16 < 2 or (x + shift) % 32 < 2:
						v = 0.68
				elif mat == "wood":
					v = 0.86 + 0.1 * sin(y * 0.8 + sin(x * 0.1) * 2.0) + rng.randf_range(-0.03, 0.03)
					if y % 16 == 0:
						v = 0.65
				elif mat == "stone":
					v = rng.randf_range(0.8, 1.0)
					if x % 64 < 2 or y % 64 < 2:
						v = 0.65
				elif mat == "leaf" or mat == "grass":
					v = rng.randf_range(0.65, 1.0)
				img.set_pixel(x, y, Color(v, v, v))
		img.generate_mipmaps()
		_textures[mat] = ImageTexture.create_from_image(img)
	return _textures[mat]

func material(color: Color, mat := "") -> StandardMaterial3D:
	var key := [color, mat]
	if not _materials.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 0.9
		if color.a < 1.0:
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.roughness = 0.05
			m.metallic = 0.4
		elif mat == "metal":
			m.metallic = 0.55
			m.roughness = 0.35
		elif mat == "screen":
			m.emission_enabled = true
			m.emission = color
			m.emission_energy_multiplier = 0.8
		elif mat != "" and mat != "food":
			m.albedo_texture = texture(mat)
			m.uv1_triplanar = true
			m.uv1_offset = Vector3(0.5, 0.5, 0.5)
		_materials[key] = m
	return _materials[key]

func mesh_for(size: Vector3, color: Color, mat: String) -> BoxMesh:
	var key := [size, color, mat]
	if not _meshes.has(key):
		var mesh := BoxMesh.new()
		mesh.size = size
		mesh.material = material(color, mat)
		_meshes[key] = mesh
	return _meshes[key]

func box_mesh(size: Vector3, color: Color, mat := "") -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh_for(size, color, mat)
	return mi

func _shape(size: Vector3) -> CollisionShape3D:
	var cs := CollisionShape3D.new()
	if not _shapes.has(size):
		var b := BoxShape3D.new()
		b.size = size
		_shapes[size] = b
	cs.shape = _shapes[size]
	return cs

# ---------- неподвижные части ----------
func piece(pos: Vector3, size: Vector3, color: Color, mat: String) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	body.collision_layer = 1
	body.add_child(_shape(size))
	var batch := [size, color, mat]
	if not _batches.has(batch):
		_batches[batch] = {"items": [], "mm": null}
	_batches[batch].items.append(pos)
	add_child(body)
	_next_id += 1
	body.set_meta("id", _next_id)
	pieces[_next_id] = {
		"node": body, "size": size, "color": color, "mat": mat,
		"aabb": AABB(pos - size / 2.0, size), "n": [],
		"span": MATS[mat].span, "explosive": false,
		"batch": batch, "index": _batches[batch].items.size() - 1,
	}

func _build_batches() -> void:
	for key in _batches:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh_for(key[0], key[1], key[2])
		mm.instance_count = _batches[key].items.size()
		for i in mm.instance_count:
			mm.set_instance_transform(i, Transform3D(Basis(), _batches[key].items[i]))
		var node := MultiMeshInstance3D.new()
		node.multimesh = mm
		add_child(node)
		_batches[key].mm = mm

func explosive(pos: Vector3, size: Vector3, color: Color) -> void:
	piece(pos, size, color, "metal")
	pieces[_next_id].explosive = true

# ---------- физические предметы ----------
# parts: [[смещение, размер, цвет], ...]
func body_from_parts(pos: Vector3, parts: Array, mat: String, layer: int) -> RigidBody3D:
	var rb := RigidBody3D.new()
	rb.position = pos
	rb.collision_layer = layer
	rb.collision_mask = 1 | 4 | (2 if layer == 4 else 0)
	var volume := 0.0
	if not _surfaces.has(mat):
		var surface := PhysicsMaterial.new()
		surface.friction = {"glass": 0.4, "metal": 0.5, "food": 0.6}.get(mat, 0.85)
		surface.bounce = {"food": 0.3, "wood": 0.15, "metal": 0.2}.get(mat, 0.05)
		_surfaces[mat] = surface
	rb.physics_material_override = _surfaces[mat]
	rb.angular_damp = 0.3
	for p in parts:
		var mi := box_mesh(p[1], p[2], p[3] if p.size() > 3 else mat)
		if layer == 2:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if p.size() > 4:
			var round_mesh := CylinderMesh.new()
			round_mesh.top_radius = p[1].x / 2.0
			round_mesh.bottom_radius = p[1].x / 2.0
			round_mesh.height = p[1].y
			round_mesh.radial_segments = 10
			round_mesh.rings = 1
			round_mesh.material = material(p[2])
			mi.mesh = round_mesh
		mi.position = p[0]
		mi.visibility_range_end = 34.0
		rb.add_child(mi)
		var cs := _shape(p[1])
		cs.position = p[0]
		rb.add_child(cs)
		volume += p[1].x * p[1].y * p[1].z
	rb.mass = clampf(volume * MATS[mat].density * 20.0, 0.3, 200.0)
	rb.set_meta("parts", parts)
	rb.set_meta("mat", mat)
	add_child(rb)
	return rb

func prop(pos: Vector3, parts: Array, mat: String) -> void:
	var rb := body_from_parts(pos, parts, mat, 4)
	rb.freeze = true
	frozen.append(rb)

func wake(area: AABB) -> void:
	for rb in frozen.duplicate():
		if area.grow(0.7).has_point(rb.position):
			rb.freeze = false
			frozen.erase(rb)
			debris.append(rb)
	for rb in debris:
		if is_instance_valid(rb) and area.grow(1.0).has_point(rb.position):
			rb.sleeping = false

func add_debris(rb: RigidBody3D) -> void:
	debris.append(rb)
	while debris.size() > max_debris:
		# первыми убираем мелкие осколки, крупные обломки остаются
		var index := 0
		for i in mini(debris.size(), 60):
			if is_instance_valid(debris[i]) and debris[i].collision_layer == 2:
				index = i
				break
		var old = debris.pop_at(index)
		if is_instance_valid(old):
			old.queue_free()

# ---------- разрушение ----------
func damage(point: Vector3, radius: float, dir: Vector3, power: float) -> void:
	# сначала уже упавшие предметы, чтобы новые осколки не дробились дважды
	for rb in (debris + frozen):
		if not is_instance_valid(rb) or rb.is_queued_for_deletion():
			continue
		if _body_distance(rb, point) > radius:
			continue
		if frozen.has(rb):
			frozen.erase(rb)
			rb.freeze = false
			debris.append(rb)
		if not break_body(rb, dir * power):
			rb.apply_central_impulse((dir + Vector3.UP * 0.4) * power * minf(rb.mass, 8.0))
	for id in pieces.keys():
		if not pieces.has(id):
			continue
		var box: AABB = pieces[id].aabb
		var closest := point.clamp(box.position, box.end)
		if closest.distance_to(point) <= radius:
			shatter(id, (dir + (box.get_center() - point).normalized() * 0.6) * power)

func _body_distance(rb: RigidBody3D, point: Vector3) -> float:
	var best := 1e9
	for p in rb.get_meta("parts"):
		var local: Vector3 = rb.to_local(point) - p[0]
		var half: Vector3 = p[1] / 2.0
		best = minf(best, local.distance_to(local.clamp(-half, half)))
	return best

func break_body(rb: RigidBody3D, impulse: Vector3) -> bool:
	var parts: Array = rb.get_meta("parts")
	var mat: String = rb.get_meta("mat")
	if parts.size() > 1:
		for p in parts:
			var child := body_from_parts(rb.to_global(p[0]), [[Vector3.ZERO, p[1], p[2]]], p[3] if p.size() > 3 else mat, 4 if p[1].length() > 0.9 else 2)
			child.basis = rb.basis
			child.apply_central_impulse((impulse * 0.5 + _rand() * 2.0) * child.mass * 0.6)
			add_debris(child)
	else:
		var size: Vector3 = parts[0][1]
		if size.length() < 0.55:
			return false
		fragments(rb.to_global(parts[0][0]), rb.basis, size, parts[0][2], mat, impulse)
	debris.erase(rb)
	rb.queue_free()
	wake(AABB(rb.position - Vector3.ONE * 0.6, Vector3.ONE * 1.2))
	return true

func shatter(id: int, impulse: Vector3) -> void:
	var p: Dictionary = pieces[id]
	_remove_piece(id)
	destroyed += 1
	var center: Vector3 = p.aabb.get_center()
	if p.explosive:
		_explosions.append([center, 0.15])
		burst(center, Color(1.0, 0.5, 0.1), 20)
	else:
		fragments(center, Basis(), p.size, p.color, p.mat, impulse)
		if _effects < 10 and p.mat in ["brick", "stone", "wood"]:
			dust(center, p.color.lerp(Color(0.75, 0.72, 0.68), 0.7))
	wake(p.aabb)

func _remove_piece(id: int) -> void:
	var p: Dictionary = pieces[id]
	for other in p.n:
		if pieces.has(other):
			pieces[other].n.erase(id)
	pieces.erase(id)
	var hidden := Transform3D(Basis().scaled(Vector3.ZERO), p.node.position)
	_batches[p.batch].mm.set_instance_transform(p.index, hidden)
	p.node.queue_free()
	_dirty = true

func _rand() -> Vector3:
	return Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5)

func fragments(center: Vector3, rot: Basis, size: Vector3, color: Color, mat: String, impulse: Vector3) -> void:
	var cuts := Vector3i(1, 1, 1)
	var cell := size
	var splits := 3 if mat == "glass" else 2
	if _spawned > FRAGMENT_BUDGET:
		splits = 1
	for i in splits:
		var axis := cell.max_axis_index()
		cuts[axis] *= 2
		cell[axis] /= 2.0
	for x in cuts.x:
		for y in cuts.y:
			for z in cuts.z:
				var offset := (Vector3(x, y, z) + Vector3(0.5, 0.5, 0.5)) * cell - size / 2.0
				var s := cell * randf_range(0.75, 0.95)
				var rb := body_from_parts(center + rot * offset, [[Vector3.ZERO, s, color]], mat, 2)
				rb.basis = rot
				_spawned += 1
				rb.apply_central_impulse((impulse * 0.5 + _rand() * 3.0) * rb.mass * 0.7)
				rb.angular_velocity = _rand() * 8.0
				add_debris(rb)
	burst(center, Color(color.r, color.g, color.b, 1.0), 6)

func dust(pos: Vector3, color: Color) -> void:
	var mesh := QuadMesh.new()
	mesh.size = Vector2.ONE * 0.7
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	var grad := Gradient.new()
	grad.set_color(0, Color(1, 1, 1, 1))
	grad.set_color(1, Color(1, 1, 1, 0))
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	m.albedo_texture = tex
	mesh.material = m
	var fade := Gradient.new()
	fade.set_color(0, Color(color.r, color.g, color.b, 0.55))
	fade.set_color(1, Color(color.r, color.g, color.b, 0.0))
	var fx := CPUParticles3D.new()
	fx.mesh = mesh
	fx.color_ramp = fade
	fx.amount = 8
	fx.one_shot = true
	fx.explosiveness = 0.9
	fx.lifetime = 1.4
	fx.spread = 180.0
	fx.gravity = Vector3(0, 0.3, 0)
	fx.initial_velocity_min = 0.4
	fx.initial_velocity_max = 1.4
	fx.scale_amount_min = 0.6
	fx.scale_amount_max = 1.6
	fx.position = pos
	_emit(fx, 1.8)

func _emit(fx: CPUParticles3D, time: float) -> void:
	_effects += 1
	add_child(fx)
	fx.emitting = true
	get_tree().create_timer(time).timeout.connect(func():
		_effects -= 1
		fx.queue_free())

func burst(pos: Vector3, color: Color, amount: int) -> void:
	if _effects >= 14:
		return
	var fx := CPUParticles3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3.ONE * 0.08
	mesh.material = material(color)
	fx.mesh = mesh
	fx.amount = amount
	fx.one_shot = true
	fx.explosiveness = 1.0
	fx.lifetime = 0.8
	fx.spread = 180.0
	fx.initial_velocity_min = 2.0
	fx.initial_velocity_max = 6.0
	fx.position = pos
	_emit(fx, 1.2)

func explode(pos: Vector3) -> void:
	burst(pos, Color(1.0, 0.75, 0.15), 60)
	dust(pos, Color(0.2, 0.2, 0.2))
	dust(pos + Vector3.UP, Color(0.35, 0.33, 0.3))
	var light := OmniLight3D.new()
	light.position = pos + Vector3.UP
	light.light_color = Color(1.0, 0.6, 0.2)
	light.light_energy = 8.0
	light.omni_range = 14.0
	add_child(light)
	var tw := create_tween()
	tw.tween_property(light, "light_energy", 0.0, 0.5)
	tw.tween_callback(light.queue_free)
	damage(pos, 2.6, Vector3.UP * 0.5, 7.0)
	for rb in debris:
		if not is_instance_valid(rb):
			continue
		var d: Vector3 = rb.position - pos
		if d.length() < 7.0:
			rb.apply_central_impulse((d.normalized() + Vector3.UP * 0.5) * (7.0 - d.length()) * rb.mass * 1.4)
	if player and player.position.distance_to(pos) < 6.0:
		player.velocity += (player.position - pos).normalized() * 9.0 + Vector3.UP * 4.0

var _fuses := []

func fuse(rb: RigidBody3D, time: float) -> void:
	_fuses.append([rb, time])

func push(rb: RigidBody3D, dir: Vector3) -> void:
	if frozen.has(rb):
		frozen.erase(rb)
		rb.freeze = false
		debris.append(rb)
	dir.y = 0.0
	rb.apply_central_impulse(dir * minf(rb.mass, 10.0) * 0.25)

func _physics_process(delta: float) -> void:
	_spawned = 0
	for f in _fuses.duplicate():
		f[1] -= get_physics_process_delta_time()
		if f[1] <= 0.0:
			_fuses.erase(f)
			if is_instance_valid(f[0]):
				var pos: Vector3 = f[0].position
				f[0].queue_free()
				explode(pos)
	# скорость до удара нужна, чтобы понять силу столкновения
	for rb in debris:
		if is_instance_valid(rb) and rb.contact_monitor:
			rb.set_meta("speed", rb.linear_velocity.length())
	for i in mini(_impacts.size(), 4):
		var hit: Array = _impacts.pop_front()
		if pieces.has(hit[0]):
			shatter(hit[0], hit[1])
	for e in _explosions.duplicate():
		e[1] -= delta
		if e[1] <= 0.0:
			_explosions.erase(e)
			explode(e[0])
	if _dirty:
		_dirty = false
		collapse()

# ---------- опора и обрушение ----------
func link_all() -> void:
	var grid := {}
	for id in pieces:
		var box: AABB = pieces[id].aabb.grow(0.03)
		var seen := {}
		var a := Vector3i((box.position / 2.0).floor())
		var b := Vector3i((box.end / 2.0).floor())
		for x in range(a.x, b.x + 1):
			for y in range(a.y, b.y + 1):
				for z in range(a.z, b.z + 1):
					var key := Vector3i(x, y, z)
					if not grid.has(key):
						grid[key] = []
					for other in grid[key]:
						if not seen.has(other) and box.intersects(pieces[other].aabb):
							seen[other] = true
							pieces[id].n.append(other)
							pieces[other].n.append(id)
					grid[key].append(id)
	# всё, что стоит изначально, должно стоять устойчиво
	var dist := support()
	for id in pieces:
		if dist.has(id):
			pieces[id].span = maxf(pieces[id].span, dist[id] + 0.5)
		else:
			pieces[id].aabb.position.y = minf(pieces[id].aabb.position.y, 0.0)

# расстояние "вбок" от каждой части до опоры на земле
func support() -> Dictionary:
	var dist := {}
	var queue := []
	for id in pieces:
		if pieces[id].aabb.position.y <= 0.05:
			dist[id] = 0.0
			queue.append(id)
	var head := 0
	while head < queue.size():
		var id = queue[head]
		head += 1
		var a: Vector3 = pieces[id].aabb.get_center()
		for other in pieces[id].n:
			var b: Vector3 = pieces[other].aabb.get_center()
			var cost: float = dist[id]
			if pieces[other].aabb.position.y < pieces[id].aabb.end.y - 0.05:
				cost += Vector2(a.x - b.x, a.z - b.z).length()
				if b.y < a.y - 0.1:
					cost += a.y - b.y
			if cost <= pieces[other].span and (not dist.has(other) or cost < dist[other] - 0.01):
				dist[other] = cost
				queue.append(other)
	return dist

func collapse() -> void:
	var dist := support()
	var loose := {}
	for id in pieces:
		if not dist.has(id):
			loose[id] = true
	while not loose.is_empty():
		# связанные куски падают одной глыбой (стена, крыша, дерево)
		var start = loose.keys()[0]
		var group := [start]
		loose.erase(start)
		var i := 0
		while i < group.size() and group.size() < 24:
			for other in pieces[group[i]].n:
				if loose.has(other) and group.size() < 24:
					loose.erase(other)
					group.append(other)
			i += 1
		_drop(group)

func _drop(group: Array) -> void:
	var center := Vector3.ZERO
	for id in group:
		center += pieces[id].aabb.get_center()
	center /= group.size()
	var parts := []
	var mat: String = pieces[group[0]].mat
	var area: AABB = pieces[group[0]].aabb
	var bombs := []
	for id in group:
		var p: Dictionary = pieces[id]
		area = area.merge(p.aabb)
		if p.explosive:
			bombs.append(p.aabb.get_center())
		else:
			parts.append([p.aabb.get_center() - center, p.size * 0.97, p.color, p.mat])
		_remove_piece(id)
		destroyed += 1
	for pos in bombs:
		_explosions.append([pos, 0.5])
	if not parts.is_empty():
		var rb := body_from_parts(center, parts, mat, 4)
		rb.angular_velocity = _rand() * 0.8
		rb.contact_monitor = true
		rb.max_contacts_reported = 1
		rb.body_entered.connect(_on_impact.bind(rb))
		add_debris(rb)
	wake(area)

func _on_impact(other: Node, rb: RigidBody3D) -> void:
	if rb.is_queued_for_deletion():
		return
	var speed: float = rb.get_meta("speed", 0.0)
	# тяжёлая глыба проламывает то, на что упала
	if speed > 4.0 and other.has_meta("id") and pieces.has(other.get_meta("id")):
		var id: int = other.get_meta("id")
		var weak: bool = pieces[id].mat in ["glass", "leaf"]
		if weak or (rb.mass > 30.0 and pieces[id].mat in ["wood", "brick"]):
			_impacts.append([id, Vector3.DOWN * speed * 0.5])
	if speed > 3.5:
		_break_later.call_deferred(rb)

func _break_later(rb) -> void:
	if is_instance_valid(rb) and not rb.is_queued_for_deletion():
		break_body(rb, rb.linear_velocity * 0.3)

# ---------- город ----------
func build_town() -> void:
	var ground := StaticBody3D.new()
	ground.position.y = -0.5
	ground.add_child(box_mesh(Vector3(70, 1, 70), Color(0.36, 0.55, 0.26), "grass"))
	ground.add_child(_shape(Vector3(70, 1, 70)))
	add_child(ground)

	# дорога
	var road := box_mesh(Vector3(60, 0.02, 6), Color(0.23, 0.23, 0.25), "grass")
	road.position.y = 0.01
	add_child(road)
	for i in range(-9, 10):
		var line := box_mesh(Vector3(1.4, 0.01, 0.15), Color(0.95, 0.9, 0.5))
		line.position = Vector3(i * 3.0, 0.03, 0)
		add_child(line)

	# тротуар
	for i in range(-18, 18):
		for z in [-4.0, 4.0]:
			var shade := 0.62 if i % 2 == 0 else 0.56
			piece(Vector3(i + 0.5, 0.075, z), Vector3(1, 0.15, 2), Color(shade, shade, shade), "stone")

	house(Vector3(-14, 0, -12), Color(0.72, 0.32, 0.22), 1.0)
	house(Vector3(8, 0, -12), Color(0.85, 0.75, 0.45), 1.0)
	house(Vector3(-14, 0, 12), Color(0.45, 0.6, 0.75), -1.0)
	shop(Vector3(5, 0, 11))

	for x in [-18.0, -5.0, 0.0, 5.0, 17.0]:
		tree(Vector3(x, 0, -6.5))
	for x in [-18.0, -4.0, 15.0]:
		tree(Vector3(x, 0, 7.0))

	for pos in [Vector3(-3, 0.55, -9), Vector3(-2.1, 0.55, -9.4), Vector3(17, 0.55, -10), Vector3(17, 0.55, 9)]:
		explosive(pos, Vector3(0.7, 1.1, 0.7), Color(0.85, 0.12, 0.1))
	drivable(Vector3(-8, 0, 1.6), Color(0.15, 0.4, 0.85), -PI / 2)
	drivable(Vector3(11, 0, -1.6), Color(0.9, 0.65, 0.1), PI / 2)
	drivable(Vector3(1, 0, 17), Color(0.8, 0.12, 0.12), 0.0)
	cafe(Vector3(-6, 0, -24))
	office(Vector3(9, 0, -24))
	flat(Vector3(-18, 0, 22))
	grass()

	for x in [-16.0, -6.0, 4.0, 14.0]:
		lamp(Vector3(x, 0, -4.6))
	for i in 12:
		fence(Vector3(-6.0 + i * 0.5, 0, -12.0))
	bench(Vector3(-2, 0, 6.0))
	bench(Vector3(2, 0, -5.8))

	link_all()
	_build_batches()

# стена вдоль X или Z из блоков 1 x 0.75
func wall(start: Vector3, length: int, along_x: bool, color: Color, openings: Dictionary) -> void:
	for i in length:
		for row in 4:
			var kind: String = openings.get(Vector2i(i, row), "")
			if kind == "door":
				continue
			var step := Vector3(i + 0.5, 0, 0) if along_x else Vector3(0, 0, i + 0.5)
			var size := Vector3(1, 0.75, 0.25) if along_x else Vector3(0.25, 0.75, 1)
			var pos := start + step + Vector3(0, 0.375 + row * 0.75, 0)
			if kind == "glass":
				size = Vector3(1, 0.75, 0.06) if along_x else Vector3(0.06, 0.75, 1)
				piece(pos, size, Color(0.65, 0.85, 1.0, 0.35), "glass")
			else:
				var tint := color.darkened(0.08) if (i + row) % 2 == 0 else color
				piece(pos, size, tint, "brick")

# front: 1 = дверь смотрит в +Z, -1 = в -Z
func shell(o: Vector3, w: int, d: int, color: Color, front: float, front_open: Dictionary) -> void:
	var zf := float(d) - 0.125 if front > 0 else 0.125
	var zb := 0.125 if front > 0 else float(d) - 0.125
	var back := {}
	var side := {}
	for i in [1, 2, w - 3, w - 2]:
		for r in [1, 2]:
			back[Vector2i(i, r)] = "glass"
	for i in [1, 2]:
		for r in [1, 2]:
			side[Vector2i(i, r)] = "glass"
	wall(o + Vector3(0, 0, zf), w, true, color, front_open)
	wall(o + Vector3(0, 0, zb), w, true, color, back)
	# боковые стены между передней и задней
	for x in [0.125, w - 0.125]:
		for i in d:
			for row in 4:
				var length := 1.0
				var z := i + 0.5
				if i == 0:
					length = 0.75
					z = 0.625
				elif i == d - 1:
					length = 0.75
					z = d - 0.625
				var pos := o + Vector3(x, 0.375 + row * 0.75, z)
				if side.has(Vector2i(i, row)):
					piece(pos, Vector3(0.06, 0.75, length), Color(0.65, 0.85, 1.0, 0.35), "glass")
				else:
					piece(pos, Vector3(0.25, 0.75, length), color, "brick")
	# крыша
	for x in w:
		for z in d:
			piece(o + Vector3(x + 0.5, 3.1, z + 0.5), Vector3(1, 0.2, 1), Color(0.55, 0.22, 0.17), "wood")
	for x in range(1, w - 1):
		for z in range(1, d - 1):
			piece(o + Vector3(x + 0.5, 3.35, z + 0.5), Vector3(1, 0.3, 1), Color(0.48, 0.18, 0.14), "wood")

func floor_tiles(o: Vector3, w: int, d: int, color: Color) -> void:
	var mi := box_mesh(Vector3(w, 0.02, d), color, "stone")
	mi.position = o + Vector3(w / 2.0, 0.01, d / 2.0)
	add_child(mi)

func house(o: Vector3, color: Color, front: float) -> void:
	var door := {}
	for r in 3:
		door[Vector2i(3, r)] = "door"
	for r in [1, 2]:
		door[Vector2i(1, r)] = "glass"
		door[Vector2i(5, r)] = "glass"
	floor_tiles(o, 7, 6, Color(0.55, 0.38, 0.2))
	shell(o, 7, 6, color, front, door)
	table(o + Vector3(2.0, 0, 2.5))
	chair(o + Vector3(1.0, 0, 2.5), 1.0)
	chair(o + Vector3(3.0, 0, 2.5), -1.0)
	sofa(o + Vector3(5.3, 0, 2.0))
	cabinet(o + Vector3(5.8, 0, 4.3))
	tv(o + Vector3(5.3, 0, 3.6))

func table(p: Vector3) -> void:
	var c := Color(0.5, 0.3, 0.12)
	var parts := [[Vector3(0, 0.78, 0), Vector3(1.2, 0.08, 0.9), c]]
	for x in [-0.52, 0.52]:
		for z in [-0.37, 0.37]:
			parts.append([Vector3(x, 0.37, z), Vector3(0.09, 0.74, 0.09), c])
	prop(p, parts, "wood")
	mug(p + Vector3(0.2, 0.91, 0.1), Color(0.92, 0.92, 0.96))

func chair(p: Vector3, side: float) -> void:
	var c := Color(0.65, 0.42, 0.18)
	var parts := [
		[Vector3(0, 0.47, 0), Vector3(0.5, 0.07, 0.5), c],
		[Vector3(-0.22 * side, 0.82, 0), Vector3(0.07, 0.65, 0.5), c],
	]
	for x in [-0.2, 0.2]:
		for z in [-0.2, 0.2]:
			parts.append([Vector3(x, 0.22, z), Vector3(0.07, 0.44, 0.07), c])
	prop(p, parts, "wood")

func sofa(p: Vector3) -> void:
	var c := Color(0.2, 0.5, 0.35)
	prop(p, [
		[Vector3(0, 0.25, 0), Vector3(1.8, 0.45, 0.8), c],
		[Vector3(0, 0.7, -0.3), Vector3(1.8, 0.5, 0.2), c.lightened(0.1)],
		[Vector3(-0.98, 0.45, 0), Vector3(0.16, 0.8, 0.8), c.darkened(0.2)],
		[Vector3(0.98, 0.45, 0), Vector3(0.16, 0.8, 0.8), c.darkened(0.2)],
	], "wood")

func cabinet(p: Vector3) -> void:
	var c := Color(0.4, 0.24, 0.1)
	prop(p, [
		[Vector3(0, 0.9, 0), Vector3(0.9, 1.8, 0.5), c],
		[Vector3(-0.22, 0.9, 0.27), Vector3(0.4, 1.65, 0.04), c.lightened(0.15)],
		[Vector3(0.22, 0.9, 0.27), Vector3(0.4, 1.65, 0.04), c.lightened(0.15)],
	], "wood")

func tv(p: Vector3) -> void:
	prop(p, [[Vector3(0, 0.3, 0), Vector3(1.1, 0.6, 0.45), Color(0.3, 0.2, 0.12)]], "wood")
	var black := Color(0.04, 0.04, 0.05)
	prop(p + Vector3(0, 0.99, 0), [
		[Vector3.ZERO, Vector3(1.12, 0.66, 0.06), black, "metal"],
		[Vector3(0, 0.14, 0.035), Vector3(1.04, 0.32, 0.012), Color(0.3, 0.6, 0.95), "screen"],
		[Vector3(0, -0.16, 0.035), Vector3(1.04, 0.28, 0.012), Color(0.2, 0.55, 0.25), "screen"],
		[Vector3(0.28, 0.17, 0.045), Vector3(0.14, 0.14, 0.008), Color(1.0, 0.85, 0.3), "screen"],
		[Vector3(0, -0.34, 0), Vector3(0.1, 0.08, 0.05), black, "metal"],
		[Vector3(0, -0.375, 0), Vector3(0.45, 0.03, 0.24), black, "metal"],
		[Vector3(0.48, -0.31, 0.035), Vector3(0.03, 0.02, 0.01), Color(1.0, 0.1, 0.1), "screen"],
	], "glass")

func shop(o: Vector3) -> void:
	var front := {}
	for i in range(0, 10):
		if i == 0 or i == 9:
			continue
		for r in 3:
			front[Vector2i(i, r)] = "door" if i == 5 else "glass"
	floor_tiles(o, 10, 7, Color(0.85, 0.85, 0.82))
	shell(o, 10, 7, Color(0.9, 0.88, 0.8), -1.0, front)
	# вывеска
	for i in 10:
		piece(o + Vector3(i + 0.5, 3.55, 0.3), Vector3(1, 0.7, 0.2), Color(0.1, 0.6, 0.3), "wood")
		if i == 4:
			var board := Label3D.new()
			board.text = "ПРОДУКТЫ"
			board.font_size = 96
			board.position = Vector3(0.5, 0, -0.15)
			board.rotation.y = PI
			pieces[_next_id].node.add_child(board)
	for x in [1.8, 4.2, 7.6]:
		shelf(o + Vector3(x, 0, 4.5))
	# касса
	var c := o + Vector3(8.0, 0, 2.0)
	prop(c, [[Vector3(0, 0.5, 0), Vector3(1.6, 1.0, 0.7), Color(0.55, 0.35, 0.2)]], "wood")
	prop(c + Vector3(0, 1.17, 0), [
		[Vector3.ZERO, Vector3(0.5, 0.3, 0.4), Color(0.15, 0.15, 0.17)],
		[Vector3(0, 0.27, 0.08), Vector3(0.35, 0.22, 0.06), Color(0.2, 0.9, 0.5)],
		[Vector3(0, -0.08, -0.22), Vector3(0.4, 0.1, 0.06), Color(1.0, 0.8, 0.1)],
	], "metal")

func lamp(p: Vector3) -> void:
	var c := Color(0.18, 0.2, 0.23)
	for i in 4:
		piece(p + Vector3(0, 0.4 + i * 0.8, 0), Vector3(0.16, 0.8, 0.16), c, "metal")
	piece(p + Vector3(0, 3.35, 0), Vector3(0.5, 0.3, 0.5), Color(1.0, 0.92, 0.6), "glass")

func fence(p: Vector3) -> void:
	piece(p + Vector3(0, 0.5, 0), Vector3(0.12, 1.0, 0.1), Color(0.85, 0.8, 0.7), "wood")
	piece(p + Vector3(0.25, 0.7, 0), Vector3(0.38, 0.12, 0.07), Color(0.8, 0.74, 0.64), "wood")

func bench(p: Vector3) -> void:
	var c := Color(0.6, 0.38, 0.18)
	var iron := Color(0.15, 0.15, 0.17)
	prop(p, [
		[Vector3(0, 0.45, 0), Vector3(1.6, 0.1, 0.5), c],
		[Vector3(0, 0.85, -0.22), Vector3(1.6, 0.35, 0.08), c],
		[Vector3(-0.7, 0.2, 0), Vector3(0.1, 0.4, 0.45), iron],
		[Vector3(0.7, 0.2, 0), Vector3(0.1, 0.4, 0.45), iron],
	], "wood")

func drivable(p: Vector3, color: Color, angle: float) -> void:
	var c = preload("res://car.gd").new()
	c.world = self
	c.color = color
	c.position = p
	c.rotation.y = angle
	add_child(c)
	cars.append(c)

func mug(p: Vector3, color: Color) -> void:
	prop(p, [
		[Vector3(0, 0.08, 0), Vector3(0.13, 0.16, 0.13), color, "food", true],
		[Vector3(0, 0.162, 0), Vector3(0.11, 0.006, 0.11), Color(0.25, 0.12, 0.05), "food", true],
		[Vector3(0.09, 0.12, 0), Vector3(0.05, 0.02, 0.025), color, "food"],
		[Vector3(0.105, 0.085, 0), Vector3(0.02, 0.07, 0.025), color, "food"],
		[Vector3(0.09, 0.05, 0), Vector3(0.05, 0.02, 0.025), color, "food"],
	], "glass")

func front_wall() -> Dictionary:
	var open := {}
	for r in 3:
		open[Vector2i(3, r)] = "door"
		open[Vector2i(4, r)] = "door"
	for r in [1, 2]:
		for i in [1, 2, 5, 6]:
			open[Vector2i(i, r)] = "glass"
	return open

func cafe(o: Vector3) -> void:
	floor_tiles(o, 9, 7, Color(0.75, 0.55, 0.4))
	shell(o, 9, 7, Color(0.93, 0.82, 0.62), 1.0, front_wall())
	for x in [2.0, 6.5]:
		table(o + Vector3(x, 0, 4.2))
		chair(o + Vector3(x - 1.0, 0, 4.2), 1.0)
		chair(o + Vector3(x + 1.0, 0, 4.2), -1.0)
	var bar := o + Vector3(4.5, 0, 1.6)
	prop(bar, [
		[Vector3(0, 0.5, 0), Vector3(3.0, 1.0, 0.6), Color(0.35, 0.18, 0.1)],
		[Vector3(0, 1.04, 0), Vector3(3.2, 0.08, 0.75), Color(0.85, 0.82, 0.76), "stone"],
	], "wood")
	for i in 4:
		mug(bar + Vector3(-1.1 + i * 0.35, 1.09, 0), Color(0.85, 0.25, 0.2))
	prop(bar + Vector3(0.9, 1.33, 0), [
		[Vector3.ZERO, Vector3(0.55, 0.5, 0.4), Color(0.7, 0.72, 0.75)],
		[Vector3(0, 0.1, 0.21), Vector3(0.35, 0.14, 0.02), Color(0.2, 0.9, 0.5), "screen"],
	], "metal")

func office(o: Vector3) -> void:
	floor_tiles(o, 9, 7, Color(0.45, 0.5, 0.6))
	shell(o, 9, 7, Color(0.62, 0.66, 0.72), 1.0, front_wall())
	for x in [2.0, 4.5, 7.0]:
		var p := o + Vector3(x, 0, 2.5)
		table(p)
		chair(p + Vector3(0, 0, 0.9), 1.0)
		prop(p + Vector3(-0.15, 1.07, -0.15), [
			[Vector3.ZERO, Vector3(0.55, 0.34, 0.04), Color(0.06, 0.06, 0.07), "metal"],
			[Vector3(0, 0, 0.025), Vector3(0.5, 0.29, 0.008), Color(0.25, 0.7, 0.9), "screen"],
			[Vector3(0, -0.21, 0), Vector3(0.07, 0.1, 0.04), Color(0.1, 0.1, 0.12), "metal"],
		], "glass")
	cabinet(o + Vector3(1.0, 0, 5.8))
	cabinet(o + Vector3(8.0, 0, 5.8))

func flat(o: Vector3) -> void:
	floor_tiles(o, 9, 7, Color(0.6, 0.45, 0.3))
	shell(o, 9, 7, Color(0.55, 0.7, 0.5), -1.0, front_wall())
	var white := Color(0.93, 0.95, 0.97)
	prop(o + Vector3(1.4, 0, 4.8), [
		[Vector3(0, 0.3, 0), Vector3(1.5, 0.35, 2.1), Color(0.4, 0.25, 0.15)],
		[Vector3(0, 0.56, 0), Vector3(1.4, 0.18, 2.0), white, "food"],
		[Vector3(0, 0.7, 0.7), Vector3(0.9, 0.14, 0.4), Color(0.6, 0.75, 0.95), "food"],
		[Vector3(0, 0.65, 1.05), Vector3(1.5, 1.0, 0.1), Color(0.35, 0.2, 0.12)],
	], "wood")
	prop(o + Vector3(7.9, 0, 5.8), [
		[Vector3(0, 0.95, 0), Vector3(0.8, 1.9, 0.7), white, "metal"],
		[Vector3(-0.3, 1.3, -0.37), Vector3(0.05, 0.5, 0.05), Color(0.4, 0.4, 0.45), "metal"],
	], "metal")
	prop(o + Vector3(6.7, 0, 5.8), [
		[Vector3(0, 0.45, 0), Vector3(0.8, 0.9, 0.7), white, "metal"],
		[Vector3(0, 0.45, -0.36), Vector3(0.6, 0.4, 0.02), Color(0.1, 0.1, 0.12), "metal"],
		[Vector3(0, 0.92, 0), Vector3(0.7, 0.04, 0.6), Color(0.08, 0.08, 0.08), "metal"],
	], "metal")
	tv(o + Vector3(4.5, 0, 5.8))
	sofa(o + Vector3(4.5, 0, 3.0))
	table(o + Vector3(7.0, 0, 2.5))

func grass() -> void:
	var blade := PrismMesh.new()
	blade.size = Vector3(0.14, 0.28, 0.02)
	blade.material = material(Color(0.3, 0.6, 0.2))
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = blade
	mm.instance_count = 700
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in mm.instance_count:
		var z := rng.randf_range(8.0, 10.0) if i % 2 == 0 else rng.randf_range(-16.0, -13.0)
		if i % 3 == 0:
			z = rng.randf_range(31.0, 34.0) * signf(z)
		mm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, rng.randf() * TAU), Vector3(rng.randf_range(-33, 33), 0.14, z)))
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)

func shelf(p: Vector3) -> void:
	var wood := Color(0.6, 0.45, 0.28)
	for x in [-0.95, 0.95]:
		piece(p + Vector3(x, 0.8, 0), Vector3(0.1, 1.6, 0.5), wood, "wood")
	var colors := [Color(0.9, 0.2, 0.2), Color(0.95, 0.75, 0.1), Color(0.2, 0.7, 0.3), Color(0.3, 0.4, 0.9)]
	var level := 0
	for y in [0.4, 0.95, 1.5]:
		piece(p + Vector3(0, y, 0), Vector3(1.8, 0.07, 0.5), wood, "wood")
		for i in 4:
			var color: Color = colors[(i + level) % 4]
			prop(p + Vector3(-0.6 + i * 0.4, y + 0.19, 0), [[Vector3.ZERO, Vector3(0.24, 0.3, 0.24), color]], "food")
		level += 1

func tree(p: Vector3) -> void:
	for i in 5:
		piece(p + Vector3(0, 0.3 + i * 0.6, 0), Vector3(0.45, 0.6, 0.45), Color(0.38, 0.23, 0.1), "wood")
	for x in range(-1, 2):
		for y in range(0, 3):
			for z in range(-1, 2):
				if y == 2 and x != 0 and z != 0:
					continue
				var green := Color(0.15, 0.45, 0.15) if (x + y + z) % 2 == 0 else Color(0.22, 0.55, 0.18)
				var pos := p + Vector3(x * 0.8, 3.4 + y * 0.8, z * 0.8)
				piece(pos, Vector3.ONE * 0.8, green, "leaf")

func car(p: Vector3, color: Color) -> void:
	for x in [-1.2, 1.2]:
		for z in [-0.7, 0.7]:
			piece(p + Vector3(x, 0.3, z), Vector3(0.6, 0.6, 0.25), Color(0.08, 0.08, 0.08), "metal")
	for x in [-1.0, 1.0]:
		piece(p + Vector3(x, 0.8, 0), Vector3(1.2, 0.5, 1.6), color, "metal")
	explosive(p + Vector3(0, 0.8, 0), Vector3(0.8, 0.5, 1.6), color)
	piece(p + Vector3(-0.2, 1.35, 0), Vector3(1.5, 0.6, 1.4), Color(0.65, 0.85, 1.0, 0.35), "glass")
	piece(p + Vector3(-0.2, 1.72, 0), Vector3(1.6, 0.14, 1.5), color, "metal")
