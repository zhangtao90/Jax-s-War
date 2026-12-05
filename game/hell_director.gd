extends RefCounted
## Mission-local director. Messages contain a saved game position, never a
## player reference. No idle slot is activated by hearing or a radio report.
const RUN_RADIUS := 10.
const SHOT_RADIUS := 18.
var game: Node3D
var reports:=0
var deliveries:=0
var heard:=0
var speculative_shots:=0
var event_us:=Vector3i.ZERO # sound / radio / speculative aim; instrumented sessions only

func _init(owner: Node3D) -> void: game=owner

func sound(point: Vector3, loud: bool) -> void:
	var start:=Time.get_ticks_usec() if game.measure_guard_cost else 0
	var reach:=SHOT_RADIUS if loud else RUN_RADIUS
	for brain:GuardBrain in game.guards:
		if brain.body.alive() and not brain.tracking() and brain.body.global_position.distance_squared_to(point)<=reach*reach:
			brain.hell_clue(point,-1)
			heard+=1
	if start:event_us.x+=Time.get_ticks_usec()-start

func report(observer: GuardBrain, point: Vector3) -> void:
	var start:=Time.get_ticks_usec() if game.measure_guard_cost else 0
	reports+=1
	var slot:=0
	for peer:GuardBrain in game.guards:
		if peer==observer or not peer.body.alive():continue
		peer.hell_clue(point,slot)
		slot+=1
		deliveries+=1
	if start:event_us.y+=Time.get_ticks_usec()-start
