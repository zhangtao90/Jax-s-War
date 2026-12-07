class_name DesktopControls
extends Node

const HOME_VIEW := Vector3(.28,.60,30.)

var camera: Camera3D
var arena: OutpostArena
var azimuth := HOME_VIEW.x
var elevation := HOME_VIEW.y
var radius := HOME_VIEW.z
var offset := Vector3.ZERO
var inspect := 0
var inspect_front := Vector3.FORWARD
var prompt := false
var fire_consumed := false
var active := false
var crouched := false
var reload_requested := false
var switch_requested := false
var home_view := HOME_VIEW
var input_locked := false

func _ready() -> void:
	var bindings := {
		"left": KEY_A, "right": KEY_D, "forward": KEY_W, "back": KEY_S,
		"orbit_left": KEY_LEFT, "orbit_right": KEY_RIGHT, "orbit_up": KEY_UP, "orbit_down": KEY_DOWN,
		"slide_left": KEY_J, "slide_right": KEY_L, "slide_far": KEY_I, "slide_near": KEY_K,
		"slide_up": KEY_U, "slide_down": KEY_O,
		"restart": KEY_F5, "crouch": KEY_C, "sprint": KEY_SHIFT, "reload": KEY_R, "switch_weapon": KEY_Q,
		"inspect": KEY_F2, "preview_motion": KEY_F3, "help": KEY_F1, "reset_view": KEY_HOME,
	}
	for action: StringName in bindings:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
			var key := InputEventKey.new()
			key.physical_keycode = bindings[action]
			InputMap.action_add_event(action, key)
	if not InputMap.has_action("trigger"):
		InputMap.add_action("trigger")
		var button := InputEventMouseButton.new()
		button.button_index = MOUSE_BUTTON_LEFT
		InputMap.action_add_event("trigger", button)

func _input(event: InputEvent) -> void:
	if input_locked:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_ESCAPE:
			deactivate()
		elif active and not inspect and event.is_action_pressed("crouch"):
			crouched = not crouched
		elif active and not inspect and event.is_action_pressed("reload"):
			reload_requested = true
		elif active and not inspect and event.is_action_pressed("switch_weapon"):
			switch_requested = true
	if event is InputEventMouseButton and event.pressed:
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				if not active:
					active = true
					Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
					fire_consumed = true
			MOUSE_BUTTON_WHEEL_UP:
				radius = maxf(.95 if inspect else 4.2, radius * .89)
			MOUSE_BUTTON_WHEEL_DOWN:
				radius = minf(28.0 if inspect else 64.0, radius * 1.12)

func deactivate() -> void:
	active = false
	reload_requested = false
	switch_requested = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func activate() -> void:
	if input_locked: return
	active = true
	Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
	fire_consumed = Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		deactivate()

func pointer() -> Vector2:
	return get_viewport().get_mouse_position()

func pointer_inside() -> bool:
	return get_viewport().get_visible_rect().has_point(pointer())

func take_switch() -> bool:
	var requested := switch_requested
	switch_requested = false
	return requested

func trigger() -> bool:
	if fire_consumed:
		if not Input.is_action_pressed("trigger"):
			fire_consumed = false
		return false
	return active and Input.is_action_pressed("trigger")

func take_reload() -> bool:
	var requested := reload_requested
	reload_requested = false
	return requested

func sprint() -> bool:
	return active and Input.is_physical_key_pressed(KEY_SHIFT)

func move_intent() -> Vector3:
	return PoseInput.ground_direction(Input.get_vector("left", "right", "forward", "back"),camera.global_basis)

func set_mode(next: int, facing := Vector3.FORWARD) -> void:
	inspect = next
	offset = Vector3.ZERO
	if inspect:
		inspect_front = facing
		azimuth = atan2(inspect_front.x, inspect_front.z) + .52
		elevation = .16
		radius = 3.0
	else:
		azimuth = home_view.x
		elevation = home_view.y
		radius = home_view.z

func step_view(delta: float, subject: Vector3) -> void:
	if Input.is_action_just_pressed("reset_view"):
		set_mode(inspect, inspect_front)
	if Input.is_action_just_pressed("help"):
		prompt = not prompt
	azimuth = wrapf(azimuth + Input.get_axis("orbit_left", "orbit_right") * delta * 1.12, -PI, PI)
	elevation = clampf(elevation + Input.get_axis("orbit_down", "orbit_up") * delta * .89, -.46 if inspect else .14, 1.39)
	var slide := Input.get_vector("slide_left", "slide_right", "slide_far", "slide_near")
	offset += Basis(Vector3.UP, azimuth) * Vector3(slide.x, 0, slide.y) * delta * (1.2 if inspect else 4.0)
	offset.y += Input.get_axis("slide_down", "slide_up") * delta * (1.0 if inspect else 2.7)
	var center := subject + offset
	var direction := Vector3(sin(azimuth) * cos(elevation), sin(elevation), cos(azimuth) * cos(elevation))
	var at := center+direction*radius
	if not inspect and is_instance_valid(arena):
		at = arena.camera_position(at)
	var up := Vector3.UP
	if (center-at).slide(Vector3.UP).length_squared() < .01:
		up = -direction.slide(Vector3.UP).normalized()
	camera.look_at_from_position(at,center,up)
