extends SceneTree


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await process_frame
	_test_project_and_export_config()
	_test_audio_baking()
	await _test_gameplay_assets_and_multitouch()
	await _test_menu_android_back()
	print("All Android mobile & APK readiness checks passed.")
	quit(0)


func _test_project_and_export_config() -> void:
	assert(int(ProjectSettings.get_setting("display/window/handheld/orientation", -1)) == 4)
	var presets := ConfigFile.new()
	assert(presets.load("res://export_presets.cfg") == OK)
	assert(str(presets.get_value("preset.0.options", "package/unique_name", "")) == "com.di.babydragonsadventure")
	assert(bool(presets.get_value("preset.0.options", "package/signed", false)) == true)
	assert(int(presets.get_value("preset.0.options", "screen/orientation", -1)) == 4)
	assert(bool(presets.get_value("preset.0.options", "gradle_build/use_gradle_build", true)) == false)
	for key in [
		"launcher_icons/main_192x192",
		"launcher_icons/adaptive_foreground_432x432",
		"launcher_icons/adaptive_background_432x432",
	]:
		var icon_path := str(presets.get_value("preset.0.options", key, ""))
		assert(not icon_path.is_empty() and ResourceLoader.exists(icon_path))


func _test_audio_baking() -> void:
	var audio_script := load("res://audio_manager.gd") as Script
	var audio_mgr: Node = audio_script.new()
	for sfx_name in audio_mgr.SFX_RECIPES.keys():
		var wav: AudioStreamWAV = audio_mgr._bake_tones_wav(audio_mgr.SFX_RECIPES[sfx_name])
		assert(wav != null and wav.data.size() > 0)
		assert(wav.format == AudioStreamWAV.FORMAT_16_BITS)
	var music_wav: AudioStreamWAV = audio_mgr._bake_pattern_wav([220.0, 277.0, 330.0, 277.0])
	assert(music_wav != null and music_wav.data.size() > 0)
	assert(music_wav.loop_mode == AudioStreamWAV.LOOP_FORWARD)
	assert(music_wav.loop_end > 0)
	audio_mgr.free()


func _check(condition: bool, message: String) -> void:
	if not condition:
		push_error("ASSERTION FAILED: %s" % message)
		quit(1)


func _test_gameplay_assets_and_multitouch() -> void:
	var game_state := root.get_node("GameState")
	var game_settings := root.get_node("GameSettings")
	game_state.tutorial_seen = true
	game_state.level = 1
	game_state.paused = false
	game_state.set_story_flag(&"level_1_intro_seen")
	game_state.set_story_flag(&"natnat_intro_cutscene_seen")
	game_state.boots_purchased = true
	game_state.equip(&"boots", &"boots")

	var gameplay := (load("res://gameplay.tscn") as PackedScene).instantiate()
	root.add_child(gameplay)
	await process_frame
	await physics_frame

	# 1. Verify ResourceLoader-based textures & <= 4096 player atlas.
	var player := gameplay.get_node("Player")
	assert(player._atlas_texture != null)
	var atlas_size: Vector2 = player._atlas_texture.get_size()
	assert(atlas_size.x <= 4096.0 and atlas_size.y <= 4096.0)
	assert(atlas_size == Vector2(2208.0, 2360.0))
	for anim in ["walk", "idle", "glide", "dash", "hurt_damage", "hurt_knockdown", "life_loss", "melee", "shoot"]:
		assert(not (player._animation_frames.get(anim, []) as Array).is_empty())

	var level_builder := gameplay.get_node("LevelBuilder")
	assert(level_builder._warning_sign_yellow != null)
	assert(level_builder._warning_sign_red != null)
	assert(level_builder._bridge_sign_texture != null)
	assert(level_builder._hazard_thorns_texture() != null)
	assert(level_builder.tree_textures().size() == 2)

	var enemy_script := load("res://enemy.gd") as Script
	assert(enemy_script._load_spider_sheet(enemy_script.DRAGON_LADY_SHEET_PATH) != null)
	assert(enemy_script._load_spider_sheet(enemy_script.SPIDER_WALK_SHEET_PATH) != null)
	assert(enemy_script._load_spider_sheet(enemy_script.SPIDER_CHARGE_SHEET_PATH) != null)

	# 2. Verify multi-touch controls, non-overlapping layout, and modal suppression.
	var touch := gameplay.get_node("TouchControls")
	touch._enabled = true
	touch._suppressed = false
	touch._build_controls()
	touch._layout()
	touch.visible = true

	# Check zero overlap across touch_sensitivity bounds (0.75, 1.0, 1.25).
	for scale_val in [0.75, 1.0, 1.25]:
		game_settings.set_touch_sensitivity(scale_val)
		touch._layout()
		var rects: Array[Rect2] = []
		for btn in touch._action_buttons:
			rects.append((btn as Button).get_rect())
		for i in range(rects.size()):
			for j in range(i + 1, rects.size()):
				assert(not rects[i].intersects(rects[j]))
		assert(not touch._pause_button.get_rect().intersects(touch._gear_button.get_rect()))
	game_settings.set_touch_sensitivity(1.0)

	# Close any intro dialogue card so gameplay is active.
	while gameplay.story_card.visible:
		gameplay._close_story_card()
	gameplay._sync_touch_controls()
	_check(touch.visible, "TouchControls should be visible during active gameplay")

	# Multi-touch test: finger 0 pushes D-pad Right + Up while finger 1 holds Milk.
	var dpad_center: Vector2 = touch._dpad.position + touch._dpad.size * 0.5
	var dpad_r: float = touch._dpad.size.x * 0.38
	var touch0 := InputEventScreenTouch.new()
	touch0.index = 0
	touch0.pressed = true
	touch0.position = dpad_center + Vector2(dpad_r, -dpad_r)
	touch._handle_screen_touch(touch0)

	var milk_btn: Button = touch.get_node("ActionButton_shoot")
	var touch1 := InputEventScreenTouch.new()
	touch1.index = 1
	touch1.pressed = true
	touch1.position = milk_btn.position + milk_btn.size * 0.5
	touch._handle_screen_touch(touch1)

	assert(Input.is_action_pressed("move_right"))
	assert(Input.is_action_pressed("aim_up"))
	assert(Input.is_action_pressed("shoot"))

	# Release finger 1 -> shoot releases while move_right + aim_up stay pressed.
	touch1.pressed = false
	touch._handle_screen_touch(touch1)
	assert(not Input.is_action_pressed("shoot"))
	assert(Input.is_action_pressed("move_right"))
	assert(Input.is_action_pressed("aim_up"))

	# Drag finger 0 to D-pad Down -> drop_down & crouch active, aim_up released.
	var drag0 := InputEventScreenDrag.new()
	drag0.index = 0
	drag0.position = dpad_center + Vector2(0.0, dpad_r)
	touch._handle_screen_drag(drag0)
	assert(Input.is_action_pressed("drop_down"))
	assert(Input.is_action_pressed("crouch"))
	assert(not Input.is_action_pressed("aim_up"))

	# Tapping Gear opens GearScreen and suppresses TouchControls + releases held inputs.
	var gear_tap := InputEventScreenTouch.new()
	gear_tap.index = 2
	gear_tap.pressed = true
	gear_tap.position = touch._gear_button.position + touch._gear_button.size * 0.5
	touch._handle_screen_touch(gear_tap)
	gameplay._sync_touch_controls()
	assert(is_instance_valid(gameplay.gear_screen))
	assert(not touch.visible)
	assert(not Input.is_action_pressed("drop_down"))
	assert(not Input.is_action_pressed("crouch"))

	# Android Back closes GearScreen and restores TouchControls.
	gameplay.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await process_frame
	gameplay._sync_touch_controls()
	assert(not is_instance_valid(gameplay.gear_screen))
	assert(touch.visible)

	# Pause -> Gear -> Back returns cleanly to PausePanel.
	gameplay.toggle_pause()
	assert(gameplay.get_node("HUD/PausePanel").visible)
	gameplay.get_node("HUD/PausePanel/Gear").emit_signal("pressed")
	assert(is_instance_valid(gameplay.gear_screen))
	assert(not gameplay.get_node("HUD/PausePanel").visible)
	gameplay.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await process_frame
	assert(not is_instance_valid(gameplay.gear_screen))
	assert(gameplay.get_node("HUD/PausePanel").visible)
	gameplay.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	assert(not gameplay.get_node("HUD/PausePanel").visible)

	# Sprint toggle test.
	var run_tap := InputEventScreenTouch.new()
	run_tap.index = 3
	run_tap.pressed = true
	run_tap.position = touch._run_button.position + touch._run_button.size * 0.5
	touch._handle_screen_touch(run_tap)
	assert(Input.is_action_pressed("run"))
	touch._handle_screen_touch(run_tap)
	assert(not Input.is_action_pressed("run"))

	touch.release_all_actions(true)
	gameplay.queue_free()
	await process_frame


func _test_menu_android_back() -> void:
	var menu := (load("res://menu.tscn") as PackedScene).instantiate()
	menu.change_scene_on_navigation = false
	root.add_child(menu)
	await process_frame
	menu.open_settings()
	assert(menu.get_node("SettingsPanel").visible)
	menu.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	assert(not menu.get_node("SettingsPanel").visible)
	assert(menu.get_node("VBox").visible)
	menu.open_controls()
	assert(menu.get_node("ControlsPanel").visible)
	menu.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	assert(not menu.get_node("ControlsPanel").visible)
	menu.queue_free()
	await process_frame
