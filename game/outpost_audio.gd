class_name OutpostAudio
extends Node3D

enum Voice { SEARCH, QUIET, LOUD, BEHIND, SPOTTED, STOP, CHASE, COVER, RELOAD, GRENADE, HIT, DOWN, LOST }
const PATH := "res://assets/audio/"
const VOICE_PATH := PATH+"voice/"
const VOICE_FILES := [
	"01_spotted_here.wav","02_spotted_contact.wav","03_spotted_there.wav",
	"04_spotted_over_there.wav","05_spotted_saw_him.wav","06_search_looking.wav",
	"07_search_nothing.wav","08_search_where.wav","09_search_quiet.wav",
	"10_alert_behind.wav","11_combat_cover.wav","12_combat_reloading.wav",
	"13_combat_under_fire.wav","14_combat_too_loud.wav","15_combat_get_him.wav",
	"16_alert_grenade.wav","17_combat_fallback.wav","18_hurt_hit.wav",
	"19_hurt_dying.wav","20_hurt_breathe.wav","21_order_stop.wav","22_lost_contact.wav",
]
const VOICE_LINES := [
	[6,7,8],[9],[14],[10],[1,2,3,4,5],[21],[15],[11,17],[12],[16],[13,18],[19,20],[22],
]
const VOICE_BASE_DB := [-2.,-2.,-1.,-1.,1.,1.,1.,-1.,-1.,1.,-.8,-.5,-1.5]
const VOICE_VARIANT_DB := {"mid":5.2,"far":10.3}
const VOICE_NEAR_DISTANCE := 2.
const VOICE_FAR_DISTANCE := 25.
const VOICE_NEAR_GAIN := 1.05
const VOICE_FAR_GAIN := .80
const MUSIC_PATHS := [
	"res://assets/audio/music/desert.wav",
	"res://assets/audio/music/jungle.wav",
	"res://assets/audio/music/snow.wav",
]
# Source RMS differs by up to 4.7 dB; these trims keep ambience comparable.
const MUSIC_LEVELS_DB := [-4.7,0.,-3.]
const PISTOL_LEVEL := -5.0
const SCOUT_RIFLE_LEVEL := -2.5
const GUARD_RIFLE_LEVEL := -5.5
const HEAVY_ROTARY_LEVEL := -5.
const EXPLOSION_BLAST_LEVEL := 2.
const EXPLOSION_IMPACT_LEVEL := 0.
const SCOUT_FOOTSTEP_TRIM_DB := -6.
const GUARD_FOOTSTEP_TRIM_DB := -10.
const SCOUT_FOOTSTEP_OUTPUT_GAIN := .10
const GUARD_FOOTSTEP_OUTPUT_GAIN := .20
const SPATIAL_MAX_DISTANCE := 85.
const NO_LINE := -1
const FIRST_SIGHT_CHANCE := .92
const RECONTACT_CHANCE := .10
const SEARCH_CHANCE := .14
const ALERT_CHANCE := .55
const COVER_CHANCE := .35
const LOST_CHANCE := .50
var rng := RandomNumberGenerator.new()
var dialogue_rng := RandomNumberGenerator.new()
var effects_ready := false
var banks: Dictionary[StringName, Array] = {}
var last_pick: Dictionary[StringName, int] = {}
var guard_state: Dictionary[int, int] = {}
var followup_after: Dictionary[int, float] = {}
var voices: Dictionary[int, AudioStreamPlayer3D] = {}
var down_requested: Dictionary[int, bool] = {}
var voice_banks: Array[Array] = []
var voice_last_pick := PackedInt32Array()
var voice_gain_db := {}
var guard_dodging: Dictionary[int,bool] = {}
var next_first_line := 0.0
var next_followup_line := 0.0
var next_context_line := 0.0
var next_urgent_line := 0.0
var music := AudioStreamPlayer.new()
var music_biome := -1

func _ready() -> void:
	set_process(false)
	music.name = "SceneMusic"
	music.bus = &"Music"
	add_child(music)
	# A headless run with the dummy driver has no listener or audio output.
	if AudioServer.get_driver_name() == "Dummy":
		return
	rng.randomize()
	dialogue_rng.randomize()
	for group: StringName in [&"scout_shot", &"pistol_shot", &"guard_shot", &"step", &"reload"]:
		_load_bank(group, "sfx", 6 if group == &"step" else 4 if group == &"reload" else 3)
	_load_voice_banks()
	banks[&"impact"] = [load(PATH + "sfx/impact.wav")]
	effects_ready = true

func _process(_delta: float) -> void:
	for id in voices.keys():
		var player: AudioStreamPlayer3D = voices[id]
		if not is_instance_valid(player):
			voices.erase(id)
			continue
		if not player.playing:
			continue
		var body := player.get_parent() as OutpostActor
		if body != null:
			player.volume_db = float(player.get_meta(&"base_db"))+voice_distance_db(body)
	if voices.is_empty():
		set_process(false)

func prepare_music(biome: int) -> void:
	assert(biome>=0 and biome<MUSIC_PATHS.size())
	music.stop()
	music_biome = biome
	var imported := load(MUSIC_PATHS[biome]) as AudioStreamWAV
	var loop := imported.duplicate() as AudioStreamWAV
	loop.loop_mode = AudioStreamWAV.LOOP_FORWARD
	loop.loop_begin = 0
	loop.loop_end = roundi(loop.get_length()*loop.mix_rate)
	music.stream = loop
	music.volume_db = MUSIC_LEVELS_DB[biome]

func begin_scene_music(biome: int, has_intro: bool) -> void:
	prepare_music(biome)
	if not has_intro:
		play_music()

func play_music() -> void:
	if music.stream!=null and not music.playing:
		music.play()

func stop_music() -> void:
	music.stop()

func _load_bank(group: StringName, folder: String, count: int) -> void:
	var clips: Array[AudioStream] = []
	for number in range(1, count+1):
		clips.append(load(PATH + "%s/%s_%02d.wav" % [folder, group, number]) as AudioStream)
	banks[group] = clips

func _load_voice_banks() -> void:
	voice_banks.resize(VOICE_LINES.size())
	voice_last_pick.resize(VOICE_LINES.size())
	voice_last_pick.fill(-1)
	for cue in VOICE_LINES.size():
		var clips: Array[AudioStream] = []
		for number: int in VOICE_LINES[cue]:
			for variant in ["mid","far"]:
				var clip := load(VOICE_PATH+variant+"/"+VOICE_FILES[number-1]) as AudioStream
				clips.append(clip)
				voice_gain_db[clip] = float(VOICE_VARIANT_DB[variant])
		voice_banks[cue] = clips

func _take(group: StringName) -> AudioStream:
	var clips: Array = banks[group]
	var last := int(last_pick.get(group, -1))
	var index := rng.randi_range(0, clips.size()-1)
	if clips.size() > 1 and last >= 0:
		index = rng.randi_range(0, clips.size()-2)
		if index >= last:
			index += 1
	last_pick[group] = index
	return clips[index] as AudioStream

func _take_voice(cue: Voice) -> AudioStream:
	var clips: Array = voice_banks[cue]
	var last := voice_last_pick[cue]
	var index := rng.randi_range(0,clips.size()-1)
	if clips.size()>1 and last>=0:
		index = rng.randi_range(0,clips.size()-2)
		if index>=last: index += 1
	voice_last_pick[cue] = index
	return clips[index] as AudioStream

func _spatial(clip: AudioStream, p: Vector3, bus: StringName, level: float, radius: float,
		pitch := 1.0, follow: Node3D = null) -> AudioStreamPlayer3D:
	var player := AudioStreamPlayer3D.new()
	player.stream = clip
	player.bus = bus
	player.unit_size = radius
	player.max_db = 0.0
	player.max_distance = SPATIAL_MAX_DISTANCE
	player.volume_db = level
	player.pitch_scale = pitch
	player.panning_strength = .78
	var emitter := follow if follow != null else self
	emitter.add_child(player)
	player.global_position = p
	var reference := swan_distance_reference()
	if reference != null:
		# Preserve head-relative panning, but keep head movement from changing
		# loudness in the tabletop view. Swan loudness follows the scout.
		player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
		player.max_distance = 0.
		player.volume_db = spatial_distance_db(level,radius,p.distance_to(reference.global_position))
		player.set_meta(&"distance_reference",&"hero")
	player.finished.connect(player.queue_free)
	return player

func swan_distance_reference() -> Node3D:
	var mission := get_parent()
	if mission==null or not ("vr_mode" in mission) or not bool(mission.get("vr_mode")):
		return null
	if not ("hero" in mission):
		return null
	return mission.get("hero") as Node3D

static func spatial_distance_db(level: float, radius: float, distance: float) -> float:
	if distance>=SPATIAL_MAX_DISTANCE:
		return -80.
	var inverse_db := linear_to_db(radius/maxf(distance,.001))
	var inverse_with_level := minf(0.,level+inverse_db)
	var range_gain := maxf(.0001,1.-distance/SPATIAL_MAX_DISTANCE)
	return inverse_with_level+linear_to_db(range_gain)

func gunshot(p: Vector3, guard: bool, suppressed := false, heavy := false) -> void:
	if not effects_ready:
		return
	if suppressed:
		# Local weapon feedback must stay audible from the overhead PC camera.
		# AI hearing is generated separately by the mission, never by this player.
		if swan_distance_reference()!=null:
			_spatial(_take(&"pistol_shot"),p,&"Effects",PISTOL_LEVEL,17.,
				rng.randf_range(.98,1.025)).play()
			return
		var player := AudioStreamPlayer.new()
		player.stream = _take(&"pistol_shot")
		player.bus = &"Effects"
		player.volume_db = PISTOL_LEVEL
		player.pitch_scale = rng.randf_range(.98,1.025)
		add_child(player)
		player.finished.connect(player.queue_free)
		player.play()
		return
	var group := &"guard_shot" if guard else &"scout_shot"
	var level := HEAVY_ROTARY_LEVEL if heavy else GUARD_RIFLE_LEVEL if guard else SCOUT_RIFLE_LEVEL
	_spatial(_take(group),p,&"Effects",level,17.0,rng.randf_range(.96,1.045)).play()

func explosion(p: Vector3) -> void:
	if not effects_ready:
		return
	_spatial(_take(&"guard_shot"),p,&"Effects",EXPLOSION_BLAST_LEVEL,22.,.55).play()
	_spatial(_take(&"impact"),p,&"Effects",EXPLOSION_IMPACT_LEVEL,20.,.65).play()

func impact(p: Vector3, actor_hit: bool) -> void:
	if not effects_ready:
		return
	_spatial(_take(&"impact"), p, &"Effects", -12.0 if actor_hit else -19.0, 12.0,
		rng.randf_range(.89, 1.12)).play()

func footstep(p: Vector3, intensity: float, guard := false) -> void:
	if not effects_ready:
		return
	var trim := GUARD_FOOTSTEP_TRIM_DB if guard else SCOUT_FOOTSTEP_TRIM_DB
	var level := linear_to_db(intensity)+trim
	var player := _spatial(_take(&"step"),p,&"Effects",level,13.,
		rng.randf_range(.90,1.09))
	var output_gain := GUARD_FOOTSTEP_OUTPUT_GAIN if guard else SCOUT_FOOTSTEP_OUTPUT_GAIN
	var reduction_db := linear_to_db(output_gain)
	player.volume_db = maxf(-80.,player.volume_db+reduction_db)
	# Close sounds can otherwise be raised back to max_db by inverse-distance
	# gain. Cap footsteps too, so the requested output reduction is always real.
	player.max_db = minf(player.max_db,reduction_db)
	player.set_meta(&"output_gain",output_gain)
	player.play()

func reload_at(p: Vector3, cue: int) -> void:
	if not effects_ready:
		return
	var clips: Array = banks[&"reload"]
	_spatial(clips[clampi(cue-1, 0, clips.size()-1)], p+Vector3.UP*.80, &"Effects", -11.0, 12.0).play()

func guard_activity(brain: GuardBrain, time: float) -> void:
	if not effects_ready:
		return
	var body := brain.body
	var id := body.get_instance_id()
	var previous := int(guard_state.get(id, GuardBrain.State.IDLE))
	var dodging_started: bool = brain.dodging and not bool(guard_dodging.get(id,false))
	guard_state[id] = brain.state
	guard_dodging[id] = brain.dodging
	if not body.alive():
		return
	if body.ground_stride.made_contact:
		var level := .26 if body.crouch_amount > .23 else clampf(.39+body.move_speed*.15, .46, .88)
		footstep(body.ground_stride.contact_position, level, true)
	if dodging_started and time>=next_urgent_line:
		next_urgent_line = time+1.6
		say(body,Voice.GRENADE)
		return
	var line := _guard_line(brain,id,previous!=brain.state,time,previous)
	if line != NO_LINE:
		say(body, line as Voice)

func _guard_line(brain: GuardBrain, id: int, entered: bool, time: float,
		previous := GuardBrain.State.IDLE) -> int:
	var first_contact := entered and brain.tracking() and brain.visible and not followup_after.has(id)
	if first_contact:
		followup_after[id] = time + dialogue_rng.randf_range(11.0, 18.0)
		if time < next_first_line or dialogue_rng.randf() >= FIRST_SIGHT_CHANCE:
			return NO_LINE
		# Nearby guards may confirm the same sighting together.
		next_first_line = time + dialogue_rng.randf_range(1.35, 2.6)
		next_followup_line = maxf(next_followup_line, time+5.0)
		return contact_voice(brain)

	if entered:
		var transition := transition_voice(brain,previous)
		if transition!=NO_LINE:
			var chance := LOST_CHANCE if transition==Voice.LOST else \
				COVER_CHANCE if transition in [Voice.COVER,Voice.RELOAD] else ALERT_CHANCE
			return context_line(transition as Voice,time,chance)

	# A noise or a corpse can raise an alert without a confirmed sighting.
	if not brain.has_seen or time < followup_after.get(id, 0.0):
		return NO_LINE
	var recontact := entered and brain.state == GuardBrain.State.ATTACK and brain.visible
	var searching := brain.state in [GuardBrain.State.SEARCH, GuardBrain.State.PEEK] and not brain.visible
	if not recontact and not searching:
		return NO_LINE
	# Consume the opportunity even when the roll misses or another guard
	# just spoke. Repeated physics ticks cannot turn a low chance into certainty.
	followup_after[id] = time + dialogue_rng.randf_range(9.0, 17.0)
	var chance := RECONTACT_CHANCE if recontact else SEARCH_CHANCE
	if time < next_followup_line or dialogue_rng.randf() >= chance:
		return NO_LINE
	next_followup_line = time + dialogue_rng.randf_range(6.5, 11.0)
	next_first_line = maxf(next_first_line, time+.75)
	return Voice.CHASE if recontact else Voice.SEARCH

func contact_voice(brain: GuardBrain) -> Voice:
	var distance := brain.body.global_position.distance_to(brain.visible_aim)
	return Voice.STOP if distance<GuardBrain.CLOSE_RANGE else Voice.SPOTTED

func transition_voice(brain: GuardBrain, previous: int) -> int:
	if brain.state==GuardBrain.State.ALERT and not brain.has_seen:
		return alert_voice(brain)
	if brain.state==GuardBrain.State.SEARCH and brain.has_seen and \
			previous in [GuardBrain.State.SPOTTED,GuardBrain.State.ATTACK]:
		return Voice.LOST
	if brain.state==GuardBrain.State.TAKE_COVER:
		return Voice.RELOAD if previous in [GuardBrain.State.SPOTTED,GuardBrain.State.ATTACK] else Voice.COVER
	return NO_LINE

func alert_voice(brain: GuardBrain) -> Voice:
	var clue := brain.flat(brain.interest-brain.body.global_position).normalized()
	if not clue.is_zero_approx() and brain.body.facing().dot(clue)<-.25:
		return Voice.BEHIND
	if brain.interest_cue in [GuardBrain.Cue.ALLY_FIRE,GuardBrain.Cue.GUNSHOT]:
		return Voice.LOUD
	return Voice.QUIET

func context_line(cue: Voice, time: float, chance: float) -> int:
	if time<next_context_line or dialogue_rng.randf()>=chance:
		return NO_LINE
	next_context_line = time+dialogue_rng.randf_range(4.5,7.5)
	return cue

func say(body: OutpostActor, cue: Voice) -> bool:
	if not effects_ready:
		return false
	var id := body.get_instance_id()
	var older: AudioStreamPlayer3D = voices.get(id)
	if cue == Voice.DOWN:
		if down_requested.has(id):
			return false
		down_requested[id] = true
		if is_instance_valid(older) and older.playing:
			# Finish this line, then speak exactly one terminal reaction.
			older.set_meta(&"down_pending",true)
			return true
	elif not body.alive() or down_requested.has(id):
		return false
	if is_instance_valid(older) and older.playing:
		if int(older.get_meta(&"priority")) >= voice_priority(cue):
			return false
		older.stop()
		older.queue_free()
	_play_voice(body,cue)
	return true

func _play_voice(body: OutpostActor, cue: Voice) -> void:
	var id := body.get_instance_id()
	var clip := _take_voice(cue)
	var volume: float = VOICE_BASE_DB[cue]+float(voice_gain_db[clip])
	# Small, stable timbre differences distinguish individual guards.
	var pitch := .94 + float(absi(hash(body.name)) % 11)*.012
	var player := _spatial(clip,body.joint_world(body.head_joint),&"Voice",volume,
		25.,pitch*rng.randf_range(.974,1.026),body)
	player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
	player.max_distance = 0.
	player.set_meta(&"base_db",volume)
	player.set_meta(&"priority",voice_priority(cue))
	player.set_meta(&"cue",cue)
	voices[id] = player
	player.finished.connect(_retire_voice.bind(id, player))
	set_process(true)
	player.volume_db = volume+voice_distance_db(body)
	player.play()

static func distance_gain(distance: float) -> float:
	var amount := smoothstep(VOICE_NEAR_DISTANCE,VOICE_FAR_DISTANCE,distance)
	return lerpf(VOICE_NEAR_GAIN,VOICE_FAR_GAIN,amount)

func voice_distance_db(body: OutpostActor) -> float:
	var mission := body.get_parent()
	if mission==null or not ("hero" in mission) or not is_instance_valid(mission.hero):
		return linear_to_db(VOICE_NEAR_GAIN)
	return linear_to_db(distance_gain(body.global_position.distance_to(mission.hero.global_position)))

static func voice_priority(cue: Voice) -> int:
	if cue==Voice.DOWN: return 5
	if cue in [Voice.HIT,Voice.GRENADE]: return 4
	if cue in [Voice.SPOTTED,Voice.STOP,Voice.CHASE]: return 3
	if cue==Voice.SEARCH: return 1
	return 2

func _retire_voice(id: int, player: AudioStreamPlayer3D) -> void:
	if voices.get(id) != player:
		return
	voices.erase(id)
	if bool(player.get_meta(&"down_pending",false)):
		var body := player.get_parent() as OutpostActor
		if is_instance_valid(body) and body.is_inside_tree() and not body.is_queued_for_deletion():
			_play_voice(body,Voice.DOWN)
	if voices.is_empty():
		set_process(false)

func suspend_actor(body: OutpostActor) -> void:
	var id := body.get_instance_id()
	var player: AudioStreamPlayer3D = voices.get(id)
	if is_instance_valid(player):
		player.stop()
		player.queue_free()
	voices.erase(id)
	if voices.is_empty():
		set_process(false)
