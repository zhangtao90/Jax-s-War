extends RefCounted
## Debug-only counterfactual replay of REAL inputs. Separate World3Ds contain
## the same shape resources, transforms, capsule, margin, gravity and timestep.
## Terrain tiles only repartition original triangles; they do not decimate them.
const CASES:=["full","no_floor","no_props","no_peers","floor_only","empty","tiled","heightfield","single_slide","no_snap","local_box","local_two_faces"]
var game:Node3D
var samples:Array=[]
var rooms:Array=[]
var keep:Array[Shape3D]=[]
var rids:Array[RID]=[]
var floor_ids:Dictionary={}
var cursor:=0
var tick:=0
var last_tick:=-1
var finished:=false
var file:FileAccess
var props:=0
var phase:=0
var ground_heights:=PackedFloat32Array()
var ground_grid:=0

func configure(g:Node3D)->void:
	game=g
	for body:StaticBody3D in game.arena.find_children("*","StaticBody3D",true,false):
		var path:=str(game.arena.get_path_to(body))
		if "ContinuousFloor50m/" in path or "CoreFoundation/" in path or "JungleGround50m/" in path or "SnowGround50m/" in path:
			floor_ids[body.get_rid()]=true

func capture(actor:OutpostActor,xf:Transform3D,v:Vector3,dt:float,cost:int)->void:
	if phase!=0 or tick<90 or tick%2 or last_tick==tick:return
	if actor!=game.guards[floori(tick/2.)%game.guards.size()].body:return
	last_tick=tick
	var counts:=[0,0,0]
	var slope:=0.
	for i in actor.get_slide_collision_count():
		var hit:=actor.get_slide_collision(i)
		for j in hit.get_collision_count():
			var rid:=hit.get_collider_rid(j)
			if floor_ids.has(rid):
				counts[0]+=1
				slope=maxf(slope,rad_to_deg(acos(clampf(hit.get_normal(j).y,-1.,1.))))
			elif hit.get_collider(j) is OutpostActor:counts[2]+=1
			else:counts[1]+=1
	var peers:Array=[]
	for body:OutpostActor in game.get_tree().get_nodes_in_group(OutpostActor.LIVE_BODY_GROUP):
		if body!=actor and body.alive():peers.append([body.global_transform,body.capsule.transform,(body.capsule.shape as CapsuleShape3D).height,(body.capsule.shape as CapsuleShape3D).radius])
	samples.append([xf,v,dt,cost,counts,peers,actor.capsule.transform,(actor.capsule.shape as CapsuleShape3D).height,
		actor.global_position,slope])

func _body(space:RID,shape:Shape3D,xf:Transform3D,layer:int)->RID:
	var body:=PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(body,PhysicsServer3D.BODY_MODE_STATIC)
	PhysicsServer3D.body_add_shape(body,shape.get_rid())
	PhysicsServer3D.body_set_state(body,PhysicsServer3D.BODY_STATE_TRANSFORM,xf)
	PhysicsServer3D.body_set_collision_layer(body,layer)
	PhysicsServer3D.body_set_collision_mask(body,0)
	PhysicsServer3D.body_set_space(body,space)
	rids.append(body)
	return body

func setup()->void:
	ground_grid=101 if game.biome==0 else 81
	var pitch:=50./(ground_grid-1)
	for z in ground_grid:
		for x in ground_grid:
			ground_heights.append(game.arena.basin.height_at(x*pitch-25.,z*pitch-25.) if game.biome==0 else game.arena.height_at(x*pitch-25.,z*pitch-25.))
	for label:String in CASES:
		var view:=SubViewport.new()
		view.world_3d=World3D.new()
		view.render_target_update_mode=SubViewport.UPDATE_DISABLED
		game.add_child(view)
		var actor:=CharacterBody3D.new()
		actor.collision_layer=0
		actor.collision_mask=MeshTargets.MOVEMENT
		actor.floor_snap_length=.2
		if label=="single_slide":actor.max_slides=1
		if label=="no_snap":actor.floor_snap_length=0.
		var col:=CollisionShape3D.new()
		var cap:=CapsuleShape3D.new();cap.radius=OutpostActor.GUARD_RADIUS
		col.shape=cap;actor.add_child(col);view.add_child(actor)
		var space:=view.world_3d.space
		var proxies:Array=[]
		if label not in ["empty","no_peers","floor_only"]:
			for i in 9:
				var shape:=CapsuleShape3D.new();shape.radius=.25;shape.height=1.68
				keep.append(shape)
				proxies.append([_body(space,shape,Transform3D(Basis.IDENTITY,Vector3(999,999,999)),MeshTargets.CAMEL_BODY),shape])
		rooms.append({"view":view,"actor":actor,"cap":cap,"col":col,"label":label,"space":space,"peers":proxies,"local_floor":RID()})
	for body:StaticBody3D in game.arena.find_children("*","StaticBody3D",true,false):
		if not (body.collision_layer & MeshTargets.MOVEMENT):continue
		var floor_body:=floor_ids.has(body.get_rid())
		for cs:CollisionShape3D in body.get_children().filter(func(n:Node):return n is CollisionShape3D):
			if cs.disabled or cs.shape==null:continue
			props+=int(not floor_body)
			for room:Dictionary in rooms:
				if room.label=="empty" or (floor_body and room.label=="no_floor") or (not floor_body and room.label in ["floor_only","no_props"]):continue
				if floor_body and cs.shape is ConcavePolygonShape3D and room.label=="tiled":
					var buckets:Dictionary={}
					var f:PackedVector3Array=cs.shape.get_faces()
					for t in range(0,f.size(),3):
						var mid:Vector3=(f[t]+f[t+1]+f[t+2])/3.
						var tile:=Vector2i(floori(mid.x/4.),floori(mid.z/4.))
						if not buckets.has(tile):buckets[tile]=[]
						buckets[tile].append(f[t]);buckets[tile].append(f[t+1]);buckets[tile].append(f[t+2])
					for verts:Array in buckets.values():
						var shape:=ConcavePolygonShape3D.new()
						shape.set_faces(PackedVector3Array(verts));shape.backface_collision=cs.shape.backface_collision
						keep.append(shape);_body(room.space,shape,cs.global_transform,body.collision_layer)
				elif floor_body and cs.shape is ConcavePolygonShape3D and room.label=="heightfield":
					var n:=ground_grid
					var shape:=HeightMapShape3D.new();shape.map_width=n;shape.map_depth=n
					var step:=50./(n-1)
					# HeightMapShape uses uniform native scale; divide heights
					# before scaling so world-space elevations remain intact.
					var h:=PackedFloat32Array()
					for y in ground_heights:h.append(y/step)
					shape.map_data=h
					keep.append(shape);_body(room.space,shape,cs.global_transform.scaled_local(Vector3.ONE*step),body.collision_layer)
				elif floor_body and cs.shape is ConcavePolygonShape3D and room.label in ["local_box","local_two_faces"]:
					var shape:Shape3D
					if room.label=="local_box":
						var box:=BoxShape3D.new();box.size=Vector3(4.,.4,4.);shape=box
					else:
						var mesh:=ConcavePolygonShape3D.new()
						mesh.set_faces(PackedVector3Array([Vector3(-2,0,-2),Vector3(2,0,-2),Vector3(-2,0,2),Vector3(2,0,-2),Vector3(2,0,2),Vector3(-2,0,2)]))
						mesh.backface_collision=cs.shape.backface_collision;shape=mesh
					keep.append(shape);room.local_floor=_body(room.space,shape,Transform3D.IDENTITY,body.collision_layer)
				else:_body(room.space,cs.shape,cs.global_transform,body.collision_layer)
	var path:="user://performance/motion-%d.csv"%int(Time.get_unix_time_from_system())
	file=FileAccess.open(path,FileAccess.WRITE)
	file.store_line("sample,case,actual_us,actual_floor_contacts,actual_prop_contacts,actual_peer_contacts,max_floor_slope_deg,slide_us,query_us,down_query_us,replay_contacts,floor,endpoint_error_m")
	print("SWAN_MOTION_STUDY ",ProjectSettings.globalize_path(path)," backend=",ProjectSettings.get_setting("physics/3d/physics_engine")," props=",props," samples=",samples.size())

func step()->void:
	if finished:return
	tick+=1
	if phase==0:
		if samples.size()<180:return
		setup();phase=1;return
	if cursor<samples.size():
		var s:Array=samples[cursor]
		for k in rooms.size():
			var room:Dictionary=rooms[(k+cursor)%rooms.size()]
			var actor:CharacterBody3D=room.actor
			if room.local_floor.is_valid():
				var xf:=local_plane(s[0].origin)
				if room.label=="local_box":xf.origin-=xf.basis.y*.2
				PhysicsServer3D.body_set_state(room.local_floor,PhysicsServer3D.BODY_STATE_TRANSFORM,xf)
			for i in room.peers.size():
				var proxy:Array=room.peers[i]
				if i>=s[5].size():continue
				var other:Array=s[5][i]
				var shape:CapsuleShape3D=proxy[1]
				if not is_equal_approx(shape.radius,other[3]):shape.radius=other[3]
				if not is_equal_approx(shape.height,other[2]):shape.height=other[2]
				PhysicsServer3D.body_set_state(proxy[0],PhysicsServer3D.BODY_STATE_TRANSFORM,other[0]*other[1])
			room.cap.height=s[7];room.col.transform=s[6]
			actor.global_transform=s[0];actor.velocity=Vector3.DOWN*.5
			actor.move_and_slide() # initialize per-body floor state outside timing
			actor.global_transform=s[0];actor.velocity=s[1]
			var start:=Time.get_ticks_usec()
			actor.move_and_slide()
			var us:=Time.get_ticks_usec()-start
			var q:=PhysicsTestMotionParameters3D.new();q.from=s[0];q.margin=actor.safe_margin
			q.max_collisions=6;q.recovery_as_collision=true;q.motion=s[1]*s[2]
			var result:=PhysicsTestMotionResult3D.new()
			start=Time.get_ticks_usec()
			PhysicsServer3D.body_test_motion(actor.get_rid(),q,result)
			var query_us:=Time.get_ticks_usec()-start
			q.motion=Vector3.DOWN*.2;start=Time.get_ticks_usec()
			PhysicsServer3D.body_test_motion(actor.get_rid(),q,result)
			var down_us:=Time.get_ticks_usec()-start
			file.store_line("%d,%s,%d,%d,%d,%d,%.4f,%d,%d,%d,%d,%d,%.6f"%[cursor,room.label,s[3],s[4][0],s[4][1],s[4][2],s[9],us,query_us,down_us,actor.get_slide_collision_count(),int(actor.is_on_floor()),actor.global_position.distance_to(s[8])])
		cursor+=1
	if cursor==samples.size():
		file.flush();print("SWAN_MOTION_COMPLETE ",cursor)
		close()

func local_plane(point:Vector3)->Transform3D:
	var pitch:=50./(ground_grid-1)
	var uv:=(Vector2(point.x,point.z)+Vector2(25,25))/pitch
	var cell:=Vector2i(uv.floor()).clamp(Vector2i.ZERO,Vector2i.ONE*(ground_grid-2))
	var f:=uv-Vector2(cell)
	var i:=cell.y*ground_grid+cell.x
	var a:=ground_heights[i];var b:=ground_heights[i+1]
	var c:=ground_heights[i+ground_grid];var d:=ground_heights[i+ground_grid+1]
	var gx:=b-a if f.x+f.y<=1. else d-c
	var gz:=c-a if f.x+f.y<=1. else d-b
	var h:=a+gx*f.x+gz*f.y if f.x+f.y<=1. else d-gx*(1.-f.x)-gz*(1.-f.y)
	return Transform3D(Basis(Quaternion(Vector3.UP,Vector3(-gx,pitch,-gz).normalized())),Vector3(point.x,h,point.z))

func close()->void:
	finished=true
	for rid in rids:PhysicsServer3D.free_rid(rid)
	rids.clear()
	for room:Dictionary in rooms:room.view.queue_free()
	rooms.clear();keep.clear()
	if file!=null:file.close();file=null
