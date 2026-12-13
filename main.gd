extends Node3D

const World = preload("res://world.gd")
const Player = preload("res://player.gd")
const Hud = preload("res://hud.gd")
const Quality = preload("res://quality.gd")

func _ready() -> void:
	var env := Environment.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.25, 0.48, 0.85)
	sky_mat.sky_horizon_color = Color(0.82, 0.85, 0.9)
	sky_mat.ground_horizon_color = Color(0.82, 0.85, 0.9)
	sky_mat.ground_bottom_color = Color(0.35, 0.33, 0.3)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_white = 1.6
	env.fog_enabled = true
	env.fog_light_color = Color(0.8, 0.84, 0.9)
	env.fog_density = 0.006
	env.fog_sky_affect = 0.0
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.77, 0.85)
	env.ambient_light_energy = 0.6
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52, 35, 0)
	sun.light_energy = 1.0
	sun.light_color = Color(1.0, 0.94, 0.84)
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 30.0
	add_child(sun)

	var world := World.new()
	add_child(world)
	world.build_town()

	var player := Player.new()
	player.world = world
	player.position = Vector3(0, 0.3, 12)
	add_child(player)
	world.player = player

	var hud := Hud.new()
	hud.player = player
	hud.world = world
	add_child(hud)

	var quality := Quality.new()
	quality.sun = sun
	quality.world = world
	add_child(quality)
