extends RefCounted
## The nearest nine living guards simulate; all other living models stand.
## Corpses finish falling then remain visible as their own baked static meshes.

const StaticMesh := preload("res://game/actor_static_mesh.gd")

const MAX_LOADED := 9
const REFRESH_SECONDS := .35
const GUARDS_PER_GROUP := 5

class Slot:
	var id: int
	var heavy: bool
	var extraction_guard := false
	var route: PackedVector3Array
	var brain: GuardBrain
	var standing: Node3D

	func position() -> Vector3:
		return brain.body.position if brain != null else route[0]

	func alive() -> bool:
		return brain == null or brain.body.alive()

var game: Node3D
var slots: Array[Slot] = []
var active_ids: Array[int] = []
var next_refresh := 0.0
var enabled := true

func _init(owner_game: Node3D, routes: Array[PackedVector3Array], extra: Array[PackedVector3Array] = []) -> void:
	game = owner_game
	var all_routes: Array[PackedVector3Array] = routes.duplicate()
	all_routes.append_array(extra)
	for i in all_routes.size():
		var slot := Slot.new()
		slot.id = i
		slot.extraction_guard = i>=routes.size()
		slot.heavy = slot.extraction_guard or i % GUARDS_PER_GROUP == GUARDS_PER_GROUP-1
		slot.route = all_routes[i]
		slot.standing = StaticMesh.standing(OutpostActor.HEAVY_PATROL if slot.heavy else OutpostActor.PATROL)
		slot.standing.name = "DormantGuard%d" % i
		slot.standing.position = slot.route[0]
		game.add_child(slot.standing)
		slots.append(slot)

func refresh(delta: float, force := false) -> void:
	if not enabled:
		return
	next_refresh -= delta
	if not force and next_refresh > 0.0:
		return
	next_refresh = REFRESH_SECONDS
	var desired := ranked_ids()
	if desired != active_ids:
		activate(desired)

func ranked_ids() -> Array[int]:
	var ranked := []
	for slot in slots:
		if not slot.alive():
			continue
		ranked.append([slot.position().distance_squared_to(game.hero.position),slot.id])
	ranked.sort_custom(func(a: Array,b: Array):
		return a[1] < b[1] if a[0] == b[0] else a[0] < b[0])
	var desired: Array[int] = []
	for i in mini(MAX_LOADED,ranked.size()):
		desired.append(ranked[i][1])
	return desired

func activate(requested: Array) -> void:
	assert(requested.size() <= MAX_LOADED, "Enemy scene budget exceeded")
	var desired: Array[int] = []
	for id: int in requested:
		if slots[id].alive():
			desired.append(id)
	for id in active_ids:
		if id in desired:
			continue
		var actor := slots[id].brain.body
		if actor.alive():
			game.audio.suspend_actor(actor)
			slots[id].standing.transform = actor.transform
			game.remove_child(actor)
			slots[id].standing.show()
		elif slots[id].brain.state != GuardBrain.State.DOWN:
			slots[id].brain.step(0.0, game.hero)
		# A dead actor stays in the world to finish its short fall, then keeps
		# only its unique static visual. It has no AI or movement body.
	# Remove first, so even during a transition at most nine living actors simulate.
	var ticks := {}
	for i in game.guards.size():
		ticks[game.guards[i]] = game.guard_ticks[i]
	game.guards.clear()
	game.guard_ticks.clear()
	for id in desired:
		var slot := slots[id]
		slot.standing.hide()
		if slot.brain == null:
			var actor: OutpostActor = game.spawn_actor(true,slot.route[0],slot.heavy)
			actor.name = ("HeavyGuard%d" if slot.heavy else "Guard%d") % id
			slot.brain = GuardBrain.new(actor,game.arena,slot.route,-(id%3)*.48)
			slot.brain.hell=game.hell_director
			slot.brain.avoidance.coordinator=game.crowd
			actor.pose_barrel(actor.facing().lerp(Vector3.DOWN,.33).normalized())
		elif not slot.brain.body.is_inside_tree():
			var actor := slot.brain.body
			game.add_child(actor)
			# CollisionObject3D reattaches its bodies on entering World3D.
			# Exact triangle targets remain query-only after restoration too.
			if actor.surfaces != null:
				PhysicsServer3D.body_set_space(actor.surfaces.get_rid(),RID())
			if not actor.alive():
				PhysicsServer3D.body_set_space(actor.get_rid(),RID())
			slot.brain.visible = false
			slot.brain.exposure = 0.0
			slot.brain.seen_time = 0.0
			slot.brain.unseen_time = 0.0
			slot.brain.next_sense = 0.0
		game.guards.append(slot.brain)
		game.guard_ticks.append(ticks.get(slot.brain,0.0))
	active_ids.assign(desired)

func sensing_squad() -> Array[GuardBrain]:
	# Corpses do not occupy active slots, but remain discoverable by nearby AI.
	var result: Array[GuardBrain] = game.guards.duplicate()
	for slot in slots:
		if slot.brain != null and not slot.alive():
			result.append(slot.brain)
	return result

func alive_count() -> int:
	var count := 0
	for slot in slots:
		count += int(slot.alive())
	return count

func dispose() -> void:
	# Detached nodes have no parent to free them when this session ends.
	for slot in slots:
		if slot.brain != null and is_instance_valid(slot.brain.body) and not slot.brain.body.is_inside_tree():
			slot.brain.body.free()
	slots.clear()
	active_ids.clear()
