extends SceneTree


func _initialize() -> void:
	call_deferred("_run")


func _press(controller: Node, keycode: Key) -> bool:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.pressed = true
	return controller.handle_input(event)


func _test_down_melee_spike_bounce(
	gameplay: Node2D,
	player: CharacterBody2D,
	game_state: Node
) -> void:
	var spike := Area2D.new()
	spike.add_to_group("spike_hazards")
	spike.collision_layer = 2
	var spike_collision := CollisionShape2D.new()
	var spike_shape := RectangleShape2D.new()
	spike_shape.size = Vector2(64.0, 26.0)
	spike_collision.shape = spike_shape
	spike.add_child(spike_collision)
	gameplay.add_child(spike)
	Input.action_press("drop_down")
	assert(player.get_attack_direction() == Vector2.DOWN)
	player._set_melee_hitbox(player.get_attack_direction())
	spike.global_position = player.melee_area.global_position
	player.last_attack_direction = Vector2.DOWN
	player.attack_cooldown = 0.0
	player.velocity = Vector2(0.0, 100.0)
	var hearts_before_bounce: int = game_state.hearts
	Input.action_press("melee")
	await physics_frame
	await physics_frame
	assert(player.velocity.y < 0.0)
	assert(game_state.hearts == hearts_before_bounce)
	assert(player.invulnerable > 0.0)
	Input.action_release("drop_down")
	Input.action_release("melee")
	await create_timer(0.3).timeout
	spike.queue_free()


func _test_sentry_webs(gameplay: Node2D) -> void:
	for variant in [5, 6]:
		var sentry: Node = gameplay.spawn_enemy(
			Vector2(900.0 + float(variant) * 180.0, 450.0),
			4,
			false,
			variant,
			false,
			true
		)
		var thread := sentry.get_node_or_null("SentryWebThread") as Line2D
		assert(thread != null)
		assert(thread.points[0].y < thread.points[1].y)
		for particle_index in range(4):
			assert(sentry.get_node_or_null("SentryWebParticle%d" % particle_index) is Polygon2D)


func _run() -> void:
	assert(OS.is_debug_build())
	var game_state: Node = root.get_node("GameState")
	game_state.level = 1
	game_state.tutorial_seen = true
	game_state.story_flags.clear()
	var gameplay := load("res://gameplay.tscn").instantiate() as Node2D
	root.add_child(gameplay)
	current_scene = gameplay
	await process_frame
	var stats := gameplay.get_node("HUD/Info/Stats") as RichTextLabel
	assert(stats != null)
	assert(gameplay.get_node("HUD/StoryCard").visible)
	assert(not game_state.paused)
	await _test_down_melee_spike_bounce(
		gameplay,
		gameplay.get_node("Player") as CharacterBody2D,
		game_state
	)
	_test_sentry_webs(gameplay)
	for icon_name in ["hud_health.svg", "hud_dragon_life.svg", "hud_milk.svg", "hud_coin.svg", "hud_enemy.svg"]:
		assert(load("res://assets/generated/ui/" + icon_name) is Texture2D)
	var controller := gameplay.get_node("DebugController")
	var player := gameplay.get_node("Player") as CharacterBody2D
	assert(_press(controller, KEY_F1))
	assert(controller.debug_panel.visible)
	assert(_press(controller, KEY_F3))
	assert(controller.debug_enemy_variant == 2)
	assert(_press(controller, KEY_F4))
	assert(player.debug_flight)
	assert(_press(controller, KEY_F5))
	assert(player.debug_invulnerable)
	var previous_coins: int = game_state.coins
	var previous_zoom: Vector2 = player.get_node("Camera2D").zoom
	assert(_press(controller, KEY_F6))
	assert(game_state.coins == previous_coins + 100)
	assert(gameplay.get_node("HUD/Info/Stats").get_parsed_text().contains(str(game_state.coins)))
	assert(player.get_node("Camera2D").zoom == previous_zoom)
	var expected_teleport := gameplay.get_global_mouse_position()
	assert(_press(controller, KEY_F7))
	assert(player.global_position.is_equal_approx(expected_teleport))
	var enemies_before := get_nodes_in_group("debug_spawned").size()
	assert(_press(controller, KEY_F2))
	assert(get_nodes_in_group("debug_spawned").size() == enemies_before + 1)
	assert(_press(controller, KEY_F10))
	var summoned_boss_found := false
	for enemy in get_nodes_in_group("enemies"):
		if enemy.get("boss") and enemy.is_in_group("debug_spawned"):
			summoned_boss_found = true
	assert(summoned_boss_found)
	assert(_press(controller, KEY_F8))
	assert(_press(controller, KEY_F9))
	await process_frame
	assert(current_scene != gameplay)
	print("Debug shortcut smoke test passed: F1-F10 actions and F6 zoom conflict.")
	quit(0)
