extends SceneTree

class MissionStub:
	extends Node3D
	var vr_mode := true
	var hero: Node3D

var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func expect(ok: bool, label: String) -> void:
	checks += 1
	failures += int(not ok)
	print("PASS " if ok else "FAIL ",label)

func run() -> void:
	var mission := MissionStub.new()
	mission.hero = Node3D.new()
	mission.add_child(mission.hero)
	root.add_child(mission)
	var audio := OutpostAudio.new()
	mission.add_child(audio)
	audio.set_process(false)
	var clip := AudioStreamWAV.new()
	var source := Vector3(30,0,0)
	var base := -5.5
	var radius := 17.
	var player := audio._spatial(clip,source,&"Effects",base,radius)
	var expected := OutpostAudio.spatial_distance_db(base,radius,30.)
	expect(player.attenuation_model==AudioStreamPlayer3D.ATTENUATION_DISABLED and
		is_zero_approx(player.max_distance) and is_equal_approx(player.volume_db,expected) and
		player.get_meta(&"distance_reference")==&"hero",
		"Swan spatial volume uses source-to-scout distance and disables listener attenuation")
	mission.hero.position = Vector3(29,0,0)
	var near := audio._spatial(clip,source,&"Effects",base,radius)
	expect(near.volume_db>player.volume_db and near.volume_db>-1.,
		"Moving the scout near a source raises Swan volume independently of the headset")
	expect(OutpostAudio.spatial_distance_db(base,radius,OutpostAudio.SPATIAL_MAX_DISTANCE)==-80.,
		"Swan spatial sounds retain the existing finite maximum range")
	audio.effects_ready = true
	audio.banks[&"step"] = [clip]
	audio.footstep(mission.hero.global_position,1.,false)
	var scout_step := audio.get_child(audio.get_child_count()-1) as AudioStreamPlayer3D
	audio.footstep(mission.hero.global_position,1.,true)
	var guard_step := audio.get_child(audio.get_child_count()-1) as AudioStreamPlayer3D
	var scout_reduction_db := linear_to_db(OutpostAudio.SCOUT_FOOTSTEP_OUTPUT_GAIN)
	var guard_reduction_db := linear_to_db(OutpostAudio.GUARD_FOOTSTEP_OUTPUT_GAIN)
	expect(OutpostAudio.SCOUT_FOOTSTEP_TRIM_DB-OutpostAudio.GUARD_FOOTSTEP_TRIM_DB==4. and
		is_equal_approx(scout_step.max_db,scout_reduction_db) and
		is_equal_approx(guard_step.max_db,guard_reduction_db) and
		is_equal_approx(float(scout_step.get_meta(&"output_gain")),0.10) and
		is_equal_approx(float(guard_step.get_meta(&"output_gain")),0.20),
		"Scout footsteps use 10% output gain while guard footsteps use 20%")
	audio.banks[&"pistol_shot"] = [clip]
	audio.gunshot(mission.hero.global_position,false,true)
	var pistol := audio.get_child(audio.get_child_count()-1)
	expect(pistol is AudioStreamPlayer3D and
		pistol.attenuation_model==AudioStreamPlayer3D.ATTENUATION_DISABLED,
		"Swan suppressed shots use the same scout-relative spatial path")
	for sound in [player,near,scout_step,guard_step,pistol]:
		sound.stop()
		sound.stream = null
	mission.queue_free()
	await process_frame
	var pc_mission := MissionStub.new()
	pc_mission.vr_mode = false
	pc_mission.hero = Node3D.new()
	pc_mission.add_child(pc_mission.hero)
	root.add_child(pc_mission)
	var pc_audio := OutpostAudio.new()
	pc_mission.add_child(pc_audio)
	var pc := pc_audio._spatial(clip,source,&"Effects",base,radius)
	expect(pc.attenuation_model==AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE and
		is_equal_approx(pc.max_distance,OutpostAudio.SPATIAL_MAX_DISTANCE) and
		is_equal_approx(pc.volume_db,base),
		"PC keeps camera-relative engine attenuation")
	pc.stop()
	pc.stream = null
	pc_mission.queue_free()
	await process_frame
	print("SWAN_AUDIO_DISTANCE checks=",checks," failures=",failures)
	quit(failures)
