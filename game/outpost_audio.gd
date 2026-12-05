class_name OutpostAudio
extends Node3D

enum Voice { SEARCH, CONTACT, PAIN, DOWN }
const PATH := "res://assets/audio/"
const SCORE_LEVEL := -8.5
const SCORE_DUCK := -15.0
const NO_LINE := -1
const FIRST_SIGHT_CHANCE := .92
const RECONTACT_CHANCE := .10
const SEARCH_CHANCE := .14
static var music_enabled := true

var rng := RandomNumberGenerator.new()
var dialogue_rng := RandomNumberGenerator.new()
var music: AudioStreamPlayer
var banks: Dictionary[StringName, Array] = {}
var last_pick: Dictionary[StringName, int] = {}
var guard_state: Dictionary[int, int] = {}
var followup_after: Dictionary[int, float] = {}
var voices: Dictionary[int, AudioStreamPlayer3D] = {}
var next_first_line := 0.0
var next_followup_line := 0.0

func _ready() -> void:
	# A headless run with the dummy driver has no listener or audio output.
	if AudioServer.get_driver_name() == "Dummy":
		set_process(false)
		return
	rng.randomize()
	dialogue_rng.randomize()
	for group: StringName in [&"scout_shot", &"guard_shot", &"step", &"reload"]:
		_load_bank(group, "sfx", 6 if group == &"step" else 4 if group == &"reload" else 3)
	for group: StringName in [&"search", &"contact", &"pain", &"down"]:
		_load_bank(group, "voice", 5 if group == &"search" else 4)
	banks[&"impact"] = [load(PATH + "sfx/impact.wav")]
	var score := load(PATH + "music/the_wire_at_dawn.ogg") as AudioStreamOggVorbis
	score.loop = true
	music = AudioStreamPlayer.new()
	music.name = "Score"
	music.stream = score
	music.bus = &"Music"
	music.volume_db = SCORE_LEVEL if music_enabled else -64.0
	add_child(music)
	music.play()

func _exit_tree() -> void:
	if is_instance_valid(music):
		music.stop()
		music.stream = null

func _process(delta: float) -> void:
	var goal := (SCORE_LEVEL if voices.is_empty() else SCORE_DUCK) if music_enabled else -64.0
	var rate := 50.0 if goal < music.volume_db else 16.0
	music.volume_db = move_toward(music.volume_db, goal, rate*delta)

func toggle_music() -> void:
	music_enabled = not music_enabled

func _load_bank(group: StringName, folder: String, count: int) -> void:
	var clips: Array[AudioStream] = []
	for number in range(1, count+1):
		clips.append(load(PATH + "%s/%s_%02d.wav" % [folder, group, number]) as AudioStream)
	banks[group] = clips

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

func _spatial(clip: AudioStream, p: Vector3, bus: StringName, level: float, radius: float,
		pitch := 1.0, follow: Node3D = null) -> AudioStreamPlayer3D:
	var player := AudioStreamPlayer3D.new()
	player.stream = clip
	player.bus = bus
	player.unit_size = radius
	player.max_db = 0.0
	player.max_distance = 85.0
	player.volume_db = level
	player.pitch_scale = pitch
	player.panning_strength = .78
	var emitter := follow if follow != null else self
	emitter.add_child(player)
	player.global_position = p
	player.finished.connect(player.queue_free)
	return player

func gunshot(p: Vector3, guard: bool) -> void:
	if music == null:
		return
	var group := &"guard_shot" if guard else &"scout_shot"
	_spatial(_take(group), p, &"Effects", -6.5 if guard else -3.5, 17.0, rng.randf_range(.96, 1.045)).play()

func impact(p: Vector3, actor_hit: bool) -> void:
	if music == null:
		return
	_spatial(_take(&"impact"), p, &"Effects", -12.0 if actor_hit else -19.0, 12.0,
		rng.randf_range(.89, 1.12)).play()

func footstep(p: Vector3, intensity: float, guard := false) -> void:
	if music == null:
		return
	var level := linear_to_db(intensity) - (10.0 if guard else 6.0)
	_spatial(_take(&"step"), p, &"Effects", level, 13.0, rng.randf_range(.90, 1.09)).play()

func reload_at(p: Vector3, cue: int) -> void:
	if music == null:
		return
	var clips: Array = banks[&"reload"]
	_spatial(clips[clampi(cue-1, 0, clips.size()-1)], p+Vector3.UP*.80, &"Effects", -11.0, 12.0).play()

func guard_activity(brain: GuardBrain, time: float) -> void:
	if music == null:
		return
	var body := brain.body
	var id := body.get_instance_id()
	var previous := int(guard_state.get(id, GuardBrain.State.IDLE))
	guard_state[id] = brain.state
	if not body.alive():
		return
	if body.ground_stride.made_contact:
		var level := .26 if body.crouch_amount > .23 else clampf(.39+body.move_speed*.15, .46, .88)
		footstep(body.ground_stride.contact_position, level, true)
	var line := _guard_line(brain, id, previous != brain.state, time)
	if line != NO_LINE:
		say(body, line as Voice)

func _guard_line(brain: GuardBrain, id: int, entered: bool, time: float) -> int:
	if entered and brain.state == GuardBrain.State.SPOTTED:
		followup_after[id] = time + dialogue_rng.randf_range(11.0, 18.0)
		if time < next_first_line or dialogue_rng.randf() >= FIRST_SIGHT_CHANCE:
			return NO_LINE
		# Nearby guards may confirm the same sighting together.
		next_first_line = time + dialogue_rng.randf_range(1.35, 2.6)
		next_followup_line = maxf(next_followup_line, time+5.0)
		return Voice.CONTACT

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
	return Voice.CONTACT if recontact else Voice.SEARCH

func say(body: OutpostActor, cue: Voice) -> bool:
	if music == null:
		return false
	var id := body.get_instance_id()
	var older: AudioStreamPlayer3D = voices.get(id)
	if is_instance_valid(older) and older.playing:
		if int(older.get_meta(&"priority")) >= cue:
			return false
		older.stop()
		older.queue_free()
	var keys: Array[StringName] = [&"search", &"contact", &"pain", &"down"]
	var volume := 1.0 if cue == Voice.CONTACT else -.5 if cue == Voice.DOWN else -2.0
	var radius := 31.0 if cue == Voice.CONTACT else 25.0 if cue == Voice.SEARCH else 23.0
	# Small, stable timbre differences distinguish individual guards.
	var pitch := .94 + float(absi(hash(body.name)) % 11)*.012
	var player := _spatial(_take(keys[cue]), body.joint_world(body.head_joint), &"Voice", volume,
		radius, pitch*rng.randf_range(.974, 1.026), body)
	player.set_meta(&"priority", cue)
	voices[id] = player
	player.finished.connect(_retire_voice.bind(id, player))
	player.play()
	return true

func _retire_voice(id: int, player: AudioStreamPlayer3D) -> void:
	if voices.get(id) == player:
		voices.erase(id)

func suspend_actor(body: OutpostActor) -> void:
	var id := body.get_instance_id()
	var player: AudioStreamPlayer3D = voices.get(id)
	if is_instance_valid(player):
		player.stop()
		player.queue_free()
	voices.erase(id)
