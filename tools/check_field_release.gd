extends SceneTree
var failures:=0
func _initialize()->void:run.call_deferred()
func expect(ok:bool,msg:String)->void:
	failures+=int(not ok); print("PASS " if ok else "FAIL ",msg)
func run()->void:
	var screen:=preload("res://game/swan_screen.gd").new()
	screen.loading=false;screen.page=screen.Page.PRESET_SCENES
	screen.pointer=screen.difficulty_rect(1).get_center()
	expect(screen.pick_difficulty() and screen.hell_mode,"Preset-map difficulty selects Hell without starting a mission")
	screen.mr_scene_choice=true;screen.pointer=screen.difficulty_rect(0).get_center()
	expect(screen.pick_difficulty() and not screen.hell_mode,"Scanned-map selector switches back to Easy")
	screen.free()
	for theme in 3:
		var g:Node3D=load("res://game/outpost.tscn").instantiate()
		g.set_biome(theme);g.hell_mode=theme==1
		root.add_child(g)
		if g.hero==null:await g.desktop_ready
		g.set_physics_process(false);g.set_process(false)
		var a:OutpostArena=g.arena
		var types:=[{}, {}, {}, {}]
		for k:Vector3i in a.field_inventory:types[k.y][k.z]=a.field_inventory[k]
		if theme==0:
			for id in 3:
				var n:=a.basin.get_node(a.Catalog.TREES[0][id]) as MultiMeshInstance3D
				types[3][id]=n.multimesh.instance_count
		expect(types[0].size()==9 and types[1].size()==9 and types[2].size()==15 and types[3].size()==3,
			"Theme %d actually contains every added model family: %s"%[theme,types.map(func(d:Dictionary):return d.size())])
		if theme==1:
			var grass:=a.get_node("LowRainforestGrass")
			var blades:=0
			for tile:MultiMeshInstance3D in grass.get_children():blades+=tile.multimesh.instance_count
			expect(blades>9000 and grass.find_children("*","CollisionObject3D",true,false).is_empty(),
				"%d independent grass blades with zero physics bodies"%blades)
			var actual_faces:=0
			for tile:MultiMeshInstance3D in grass.get_children():
				actual_faces+=tile.multimesh.mesh.get_faces().size()/3*tile.multimesh.instance_count
			expect(actual_faces==blades and actual_faces<=16000 and grass.get_child_count()==64,
				"One triangle per blade; full-map geometry stays within 16,000 faces in 64 culled tiles")
			await verify_hell(g)
		else:
			expect(g.hell_director==null and g.guards.all(func(b:GuardBrain):return b.hell==null),"Easy has no Hell director or callbacks")
		g.free()
	print("FIELD_RELEASE failures=",failures);quit(failures)

func verify_hell(g:Node3D)->void:
	var d:RefCounted=g.hell_director
	var ids:Array=g.enemy_stream.active_ids.duplicate()
	var s:GuardBrain=g.guards[0]
	var near_point:=s.body.global_position+s.body.facing()*2.
	d.sound(near_point,true)
	var original:=near_point
	g.hero.position=near_point+Vector3(75,0,75)
	expect(s.state==GuardBrain.State.SEARCH and s.interest.is_equal_approx(original) and not s.has_seen,
		"Audible shot without sight searches only the saved source position")
	var count:int=d.heard
	d.sound(g.hero.position,false)
	expect(d.heard==count,"Out-of-range sprint cannot wake the squad")
	var evidence:=s.body.position+Vector3(1,0,2)
	d.report(s,evidence)
	expect(d.reports==0 and d.deliveries==0,"Confirmed reports wait before alerting peers")
	d.step(1.5)
	var offsets:Dictionary={}
	var correct:=true
	for peer:GuardBrain in g.guards:
		if peer==s:continue
		correct=correct and peer.state==GuardBrain.State.SEARCH and peer.interest.is_equal_approx(evidence) and not peer.has_seen
		offsets[peer.search_offset]=true
	expect(correct and offsets.size()>=4 and d.deliveries==8 and ids==g.enemy_stream.active_ids,
		"One confirmed report reaches only eight active peers; distinct navigable search slots; no inherited sight")
	var shots:=0
	s.hell_clue(s.body.position+s.body.facing()*4.,-1)
	s.speculative_wait=0. # Exercise the due event, not a random wait <=3.2 s.
	for i in 440:
		await physics_frame
		if s.step(1./60.,g.hero,[]):shots+=1
		if shots:break
	expect(shots>0 and d.speculative_shots==shots and not s.has_seen,"Search can emit a bounded speculative burst with the hero nowhere near the clue")
