extends CanvasLayer

var player: CharacterBody3D
var world: Node3D
var panel: Control
var _move_finger := -1
var _hit_finger := -1
var _look_finger := -1
var _origin := Vector2.ZERO
var _knob := Vector2.ZERO

func _ready() -> void:
	panel = Control.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.draw.connect(_draw_panel)
	add_child(panel)

func _buttons() -> Dictionary:
	var s := panel.size
	var list := {
		"weapon": [Vector2(s.x - 110, s.y - 340), 65.0, player.WEAPONS[player.weapon]],
		"slow": [Vector2(s.x - 210, 70), 50.0, "СЛОУ-МО"],
		"hit": [Vector2(s.x - 150, s.y - 150), 90.0, "БИТЬ"],
		"jump": [Vector2(s.x - 330, s.y - 100), 60.0, "ПРЫЖОК"],
		"reset": [Vector2(s.x - 80, 70), 50.0, "ЗАНОВО"],
	}
	if player.car or player.nearest_car():
		list["car"] = [Vector2(s.x - 330, s.y - 260), 65.0, "ВЫЙТИ" if player.car else "СЕСТЬ"]
	return list

func _process(_delta: float) -> void:
	panel.queue_redraw()

func _draw_panel() -> void:
	var font := ThemeDB.fallback_font
	var s := panel.size
	panel.draw_circle(s / 2.0, 4.0, Color.WHITE)
	for b in _buttons().values():
		panel.draw_circle(b[0], b[1], Color(0, 0, 0, 0.35))
		panel.draw_string(font, b[0] + Vector2(-b[1], 8), b[2], HORIZONTAL_ALIGNMENT_CENTER, b[1] * 2, 19)
	var base := _origin if _move_finger >= 0 else Vector2(170, s.y - 170)
	panel.draw_circle(base, 100.0, Color(0, 0, 0, 0.25))
	panel.draw_circle(base + _knob, 45.0, Color(1, 1, 1, 0.45))
	var text := "Разрушено: %d    FPS: %d" % [world.destroyed, Engine.get_frames_per_second()]
	panel.draw_string(font, Vector2(30, 45), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 30)

func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.pressed:
			_press(event.index, event.position)
		else:
			_release(event.index)
	elif event is InputEventScreenDrag:
		if event.index == _move_finger:
			_knob = (event.position - _origin).limit_length(100.0)
			player.move_input = _knob / 100.0
		elif event.index == _look_finger or event.index == _hit_finger:
			player.look(event.relative)
	# управление на ПК
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode in [KEY_Q, KEY_E, KEY_T]:
		if event.keycode == KEY_Q:
			player.next_weapon()
		elif event.keycode == KEY_E:
			player.toggle_car()
		else:
			Engine.time_scale = 1.0 if Engine.time_scale < 1.0 else 0.3
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		player.hitting = event.pressed
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		player.look(event.relative * 0.6)
	elif event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _press(index: int, pos: Vector2) -> void:
	var buttons := _buttons()
	for key in buttons:
		if pos.distance_to(buttons[key][0]) <= buttons[key][1]:
			if key == "hit":
				_hit_finger = index
				player.hitting = true
				player.swing()
			elif key == "jump":
				player.want_jump = true
			elif key == "weapon":
				player.next_weapon()
			elif key == "car":
				player.toggle_car()
			elif key == "slow":
				Engine.time_scale = 1.0 if Engine.time_scale < 1.0 else 0.3
			else:
				Engine.time_scale = 1.0
				get_tree().reload_current_scene()
			return
	if pos.x < panel.size.x * 0.4:
		_move_finger = index
		_origin = pos
		_knob = Vector2.ZERO
	else:
		_look_finger = index

func _release(index: int) -> void:
	if index == _move_finger:
		_move_finger = -1
		_knob = Vector2.ZERO
		player.move_input = Vector2.ZERO
	if index == _hit_finger:
		_hit_finger = -1
		player.hitting = false
	if index == _look_finger:
		_look_finger = -1
