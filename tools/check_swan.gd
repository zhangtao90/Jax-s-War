extends SceneTree

const SceneScale := preload("res://game/scene_scale.gd")

var failures := 0
var checks := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	print("PASS " if ok else "FAIL ",message)
	failures += int(not ok)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var forward := SwanControls.controller_ground_direction(Vector2(0,1),Basis.IDENTITY)
	check(forward.is_equal_approx(Vector3.FORWARD),"OpenXR +Y stick moves along controller -Z")
	var yaw := Basis(Vector3.UP,PI*.5)
	check(SwanControls.controller_ground_direction(Vector2(0,1),yaw).is_equal_approx(Vector3.LEFT),"left controller yaw rotates movement into world")
	var tilt := Basis(Vector3.RIGHT,PI/3.)
	check(SwanControls.controller_ground_direction(Vector2(0,1),tilt).is_equal_approx(Vector3(0,0,-.5)),"full pitch applies before ground projection")
	var roll := Basis(Vector3.FORWARD,PI/3.)
	check(SwanControls.controller_ground_direction(Vector2(1,0),roll).is_equal_approx(Vector3(.5,0,0)),"full roll applies before ground projection")
	check(SwanControls.controller_ground_direction(Vector2.ONE,Basis.IDENTITY).length() <= 1.00001,"diagonal input cannot accelerate above maximum")
	var scaled := Basis.IDENTITY.scaled(Vector3.ONE*SceneScale.units_per_metre(SceneScale.DEFAULT))
	check(SwanControls.controller_ground_direction(Vector2(0,1),scaled).is_equal_approx(Vector3.FORWARD),"XR world scale cannot multiply hero movement")
	check(is_equal_approx(SceneScale.DEFAULT,.05),"Swan starts at the requested 0.05 scene scale")
	var initial_head := Transform3D(Basis(Vector3.UP,.7),Vector3(2,26,-4))
	var placed_head := SwanControls.initial_origin(initial_head)*initial_head
	check(Vector2(placed_head.origin.x,placed_head.origin.z).is_equal_approx(Vector2(-24,52)) and
		is_equal_approx(placed_head.origin.y*SceneScale.DEFAULT,1.65),
		"Fallback floor keeps 1.65 m of real eye height")
	var floor_y_metres := -.4
	var floor_origin := SwanControls.initial_origin(initial_head,SceneScale.DEFAULT,floor_y_metres)
	var local_floor := Vector3(0,floor_y_metres*SceneScale.units_per_metre(SceneScale.DEFAULT),0)
	check(is_zero_approx((floor_origin*local_floor).y),
		"OpenXR floor datum maps exactly to virtual ground")
	var raised_floor := SwanControls.floor_adjusted_origin(floor_origin,.07,SceneScale.DEFAULT)
	check(is_equal_approx(raised_floor.origin.y,
		floor_origin.origin.y-.07*SceneScale.units_per_metre(SceneScale.DEFAULT)),
		"Manual floor adjustment moves the confirmed floor by real metres")
	check(is_equal_approx(SwanControls.FLOOR_HAND_OFFSET_METRES,.10),
		"Floor-to-hand placement uses a ten-centimetre downward contact point")
	var map := load("res://game/swan_action_map.tres") as OpenXRActionMap
	var saw_y := false
	var saw_b := false
	var saw_a := false
	var saw_stick := false
	var saw_aim := false
	var saw_menu := false
	var saw_right_grip := false
	for profile in map.get_interaction_profiles():
		check(profile.interaction_profile_path in ["/interaction_profiles/bytedance/pico4_controller","/interaction_profiles/oculus/touch_controller"],"only verified PICO and Touch profiles exported")
		for binding in profile.get_bindings():
			saw_y = saw_y or (binding.action.resource_name == "by_button" and binding.binding_path == "/user/hand/left/input/y/click")
			saw_b = saw_b or (binding.action.resource_name == "by_button" and binding.binding_path == "/user/hand/right/input/b/click")
			saw_a = saw_a or (binding.action.resource_name == "ax_button" and binding.binding_path == "/user/hand/right/input/a/click")
			saw_stick = saw_stick or (binding.action.resource_name == "primary" and binding.binding_path == "/user/hand/left/input/thumbstick")
			saw_aim = saw_aim or (binding.action.resource_name == "aim_pose" and binding.binding_path == "/user/hand/right/input/aim/pose")
			saw_menu = saw_menu or (binding.action.resource_name == "menu_button" and binding.binding_path == "/user/hand/left/input/menu/click")
			saw_right_grip = saw_right_grip or (binding.action.resource_name == "grip" and binding.binding_path.begins_with("/user/hand/right/"))
	check(saw_y,"Y is bound to left crouch action")
	check(saw_b,"B is bound to right reload action")
	check(saw_a,"A is bound to the right controller weapon-cycle action")
	check(saw_stick,"left stick uses native two axis vector")
	check(saw_aim,"right aiming uses runtime aim pose")
	check(saw_menu,"left menu button is mapped separately from system buttons")
	check(not saw_right_grip,"Right aim uses tracking without an analog grip binding")
	var config := ConfigFile.new()
	config.load("res://project.godot")
	check(config.get_value("application","run/main_scene") == "res://game/swan.tscn","PC and Swan share the same startup scene")
	check(not config.has_section_key("application","run/main_scene.swan"),"The Swan build does not override the shared startup scene")
	check(config.get_value("xr","openxr/reference_space",-1) == 1,
		"OpenXR project setting requests the system STAGE reference space")
	var controls_source := FileAccess.get_file_as_string("res://game/swan_controls.gd")
	var floor_request := controls_source.find("xr.set_play_area_mode(floor_mode)")
	var xr_initialize := controls_source.find("xr.initialize()")
	check(floor_request >= 0 and xr_initialize > floor_request,
		"Floor tracking origin is requested before OpenXR initialization")
	check(controls_source.contains("floor_snap_active = true") and
		controls_source.contains("func right_button_released(action: String)"),
		"Hold and release B controls floor-to-hand placement")
	check(controls_source.contains("start_floor_passthrough()") and
		controls_source.contains("NOTIFICATION_APPLICATION_PAUSED") and
		controls_source.contains("stop_floor_passthrough()"),
		"Floor confirmation VST is restored when the app pauses")
	var tracking := XRControllerTracker.new()
	tracking.type = XRServer.TRACKER_CONTROLLER
	tracking.name = "left_hand"
	tracking.hand = XRPositionalTracker.TRACKER_HAND_LEFT
	tracking.set_pose("grip",Transform3D.IDENTITY,Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	XRServer.add_tracker(tracking)
	var origin := XROrigin3D.new()
	root.add_child(origin)
	var hand := XRController3D.new()
	hand.tracker = "left_hand"
	hand.pose = "grip"
	origin.add_child(hand)
	tracking.set_pose("grip",Transform3D(Basis.IDENTITY,Vector3(.1,0,0)),Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	await process_frame
	check(hand.get_has_tracking_data(),"controller tracking is read through actual native method")
	var controls := SwanControls.new()
	controls.left = hand
	controls.right = hand
	controls.active = true
	tracking.set_input("primary",Vector2(0,1))
	check(controls.move_intent().is_equal_approx(Vector3.FORWARD),"live XR tracker input reaches movement interface")
	tracking.set_input("grip",.8)
	tracking.set_input("trigger",.9)
	controls.sample_trigger(0.,0)
	check(controls.sprint() and controls.trigger(),"native left grip and right trigger reach game controls")
	controls.left_button("by_button")
	check(controls.crouched,"native Y button toggles crouch")
	controls.right_button("by_button")
	check(controls.take_reload() and not controls.take_reload(),"native B button creates one reload request")
	controls.right_button("ax_button")
	check(controls.take_switch() and not controls.take_switch(),"Right A creates one weapon-cycle request")
	controls.input_locked = true
	controls.right_button("ax_button")
	check(not controls.take_switch(),"Right A is ignored while gameplay input is locked")
	controls.input_locked = false
	var camera := Camera3D.new()
	camera.far = 30.
	camera.position = Vector3(3,4,5)
	root.add_child(camera)
	controls.camera = camera
	var before := camera.global_transform
	controls.step_view(1.,Vector3(99,0,-99))
	check(camera.global_transform == before,"hero movement cannot move the Swan camera")
	var guide := PulseFX.new()
	root.add_child(guide)
	controls.controller_guide = guide
	controls.pointer_enabled = true
	tracking.set_input("grip",0.0)
	var target := StaticBody3D.new()
	target.position = Vector3(.1,0,-5)
	target.collision_layer = MeshTargets.LEVEL
	var collision := CollisionShape3D.new()
	var box := BoxMesh.new()
	collision.shape = box.create_trimesh_shape()
	target.add_child(collision)
	root.add_child(target)
	await physics_frame
	var hit := controls.update_controller_guide(hand.get_world_3d())
	check(not hit.is_empty() and Vector3(hit.position).is_equal_approx(Vector3(.1,0,-4.5)),
		"controller ray ends at the actual scene triangle intersection")
	check(guide.line.visible and guide.endpoint.visible and
		guide.endpoint.global_position.is_equal_approx(Vector3(.1,0,-4.5)),
		"ray and intersection remain visible with grip released")
	check(guide.line.to_global(Vector3.DOWN*.5).is_equal_approx(hand.global_position)
		and guide.line.to_global(Vector3.UP*.5).is_equal_approx(hit.get("position",Vector3.INF)),
		"rendered beam spans the controller origin to the exact hit")
	controls.deactivate()
	check(not controls.update_controller_guide(hand.get_world_3d()).is_empty() and guide.line.visible and not controls.active,
		"mission end disables aim without hiding the tracked pointer")
	target.free()
	check(controls.update_controller_guide(hand.get_world_3d()).is_empty() and guide.line.visible and not guide.endpoint.visible
		and is_equal_approx(guide.line.global_basis.y.length()*controls.physical_scale,2.0),
		"a miss displays a two-metre beam without inventing a scene intersection")
	controls.pointer_enabled = false
	check(controls.update_controller_guide(hand.get_world_3d()).is_empty() and not guide.line.visible,
		"loss of session focus hides the beam")
	controls.pointer_enabled = true
	controls.active = true
	tracking.invalidate_pose("grip")
	await process_frame
	check(controls.move_intent() == Vector3.ZERO and not controls.trigger(),"tracking loss disables movement and firing")
	check(controls.update_controller_guide(hand.get_world_3d()).is_empty() and not guide.line.visible and not guide.endpoint.visible,
		"tracking loss hides both ray and marker")
	controls.free()
	guide.free()
	camera.free()
	origin.free()
	XRServer.remove_tracker(tracking)
	check_rig_scale()
	print("SWAN_CHECKS ",checks," failures=",failures)
	quit(1 if failures else 0)

func check_rig_scale() -> void:
	var rig := SwanControls.new()
	rig.desktop_preview = true
	root.add_child(rig)
	check(is_equal_approx(rig.origin.world_scale,20.) and is_equal_approx(rig.camera.far*rig.physical_scale,50.),
		"Cold startup uses the default XR scale with a 50 m far plane")
	for scale_m: float in [1.,SceneScale.DEFAULT]:
		rig.set_physical_scale(scale_m)
		rig.controller_guide.guide(true,Vector3.ZERO,Vector3.FORWARD*30.,true)
		var guide := rig.controller_guide
		var hit_radius := (guide.endpoint.mesh as SphereMesh).radius*guide.endpoint.global_basis.x.length()
		check(is_equal_approx(rig.camera.near*scale_m,.005) and is_equal_approx(rig.camera.far*scale_m,50.)
			and (rig.hud.position*scale_m).is_equal_approx(Vector3(0,0,-1.08))
			and is_equal_approx(rig.hud.scale.x*scale_m,1.)
			and is_equal_approx(guide.line.global_basis.x.length()*scale_m,.0012)
			and is_equal_approx(hit_radius*scale_m,.0042),
			"Clipping, HUD and pointer keep their real dimensions at scale %s" % scale_m)
		var old_dimensions := [Vector2(.256666667,.139027778),Vector2(.286805556,.167222222),
			Vector2(.405416667,.155555556)]
		var previous_centres := [Vector2(-.534722222,.332986111),Vector2(-.519652778,-.317916667),
			Vector2(.460347222,-.32375)]
		for i in rig.hud.status_panels.size():
			var status:MeshInstance3D = rig.hud.status_panels[i]
			var physical_size:Vector2 = status.mesh.size*status.global_basis.x.length()*scale_m
			var to_eye := (rig.camera.global_position-status.global_position).normalized()
			check(physical_size.distance_to(old_dimensions[i]*.75)<.00001
				and status.global_basis.z.normalized().dot(to_eye)>.9999
				and absf(status.position.x)<absf(previous_centres[i].x)
				and absf(status.position.y)<absf(previous_centres[i].y),
				"%s is 1.5 times larger, expands inward and faces eye centre at scale %s" % [status.name,scale_m])
	rig.free()
