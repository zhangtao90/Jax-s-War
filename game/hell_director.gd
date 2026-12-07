extends RefCounted
## Mission-local director. Messages contain a saved game position, never a
## player reference. No idle slot is activated by hearing or a radio report.
const RUN_RADIUS := 10.
const SHOT_RADIUS := 18.
const REPORT_DELAY := 1.5
var game: Node3D
var reports:=0
var deliveries:=0
var heard:=0
var speculative_shots:=0
var event_us:=Vector3i.ZERO # sound / radio / speculative aim; instrumented sessions only
var death_marks: Array[Dictionary] = []
var grenade_wait := 8.0
var thrown_grenades := 0
var pending_reports := {}

func _init(owner: Node3D) -> void: game=owner

func sound(origin: Vector3, loud: bool, search_point := Vector3.INF) -> void:
	var start:=Time.get_ticks_usec() if game.measure_guard_cost else 0
	var reach:=SHOT_RADIUS if loud else RUN_RADIUS
	var clue := search_point if search_point.is_finite() else origin
	for brain:GuardBrain in game.guards:
		if brain.body.alive() and not brain.tracking() and brain.body.global_position.distance_squared_to(origin)<=reach*reach:
			brain.hell_clue(clue,-1)
			heard+=1
	if start:event_us.x+=Time.get_ticks_usec()-start

func report(observer: GuardBrain, point: Vector3) -> void:
	if not observer.body.alive():
		return
	var id := observer.body.get_instance_id()
	if not pending_reports.has(id):
		# Keep the first event's deadline and saved clue. Continuous visibility
		# or further hits must not restart the delay or track the live player.
		pending_reports[id] = {"observer":weakref(observer),"point":point,"left":REPORT_DELAY}

func _send_report(observer: GuardBrain, point: Vector3) -> void:
	var start:=Time.get_ticks_usec() if game.measure_guard_cost else 0
	reports+=1
	var slot:=0
	for peer:GuardBrain in game.guards:
		if peer==observer or not peer.body.alive():continue
		peer.hell_clue(point,slot)
		slot+=1
		deliveries+=1
	if start:event_us.y+=Time.get_ticks_usec()-start

func mark_death(point: Vector3, actor_id: int) -> void:
	pending_reports.erase(actor_id)
	for mark in death_marks:
		if mark.id == actor_id:
			return
	death_marks.append({"id":actor_id,"position":point})

func discover_deaths(observer: GuardBrain) -> void:
	for mark in death_marks:
		if observer.recognized_deaths.has(mark.id) or not observer.sees_marker(mark.position):
			continue
		observer.recognized_deaths[mark.id] = true
		# A sighted casualty locates the event, not the player who caused it.
		observer.hell_clue(mark.position,-1)
		reports += 1
		var slot := 0
		for peer: GuardBrain in game.guards:
			if peer == observer or not peer.body.alive() or peer.recognized_deaths.has(mark.id):
				continue
			peer.recognized_deaths[mark.id] = true
			peer.hell_clue(mark.position,slot)
			slot += 1
			deliveries += 1

func step(delta: float) -> void:
	for id in pending_reports.keys():
		var entry: Dictionary = pending_reports[id]
		var observer := entry.observer.get_ref() as GuardBrain
		if observer == null or not is_instance_valid(observer.body) or not observer.body.alive() or \
				not observer.body.is_inside_tree() or observer not in game.guards:
			pending_reports.erase(id)
			continue
		entry.left -= delta
		if entry.left <= .000001:
			pending_reports.erase(id)
			_send_report(observer,entry.point)
	grenade_wait -= delta
	if grenade_wait > 0.:
		return
	var nearest: GuardBrain
	var distance := INF
	for peer: GuardBrain in game.guards:
		if not peer.body.alive() or peer.body.is_heavy:
			continue
		var gap := peer.body.global_position.distance_squared_to(game.hero.global_position)
		if gap < distance:
			distance = gap
			nearest = peer
	grenade_wait = .5
	if nearest == null or not nearest.alerted or nearest.clue_age > 6. or nearest.dodging:
		return
	var origin := nearest.eye()+nearest.body.facing()*.35
	var target := nearest.interest+Vector3.UP*.1
	var gap := origin.distance_to(target)
	if gap < 6. or gap > game.grenades.RANGE:
		return
	var safe := true
	for peer: GuardBrain in game.guards:
		if peer.body.alive() and peer.body.global_position.distance_to(target)<5.5:
			safe = false
	if safe and game.grenades.throw_from(nearest.body,origin,target,.35):
		thrown_grenades += 1
		grenade_wait = nearest.aim_rng.randf_range(9.,14.)
