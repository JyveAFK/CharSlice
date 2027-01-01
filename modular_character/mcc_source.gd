class_name MCCSource
extends RefCounted
## One character read from a file: its rig, plus its mesh as a plain triangle list
## in world space at rest. Handles FBX, GLB/GLTF and scenes already in the project.

var name: String = ""
var rig: MCCRig
var pos: PackedVector3Array = PackedVector3Array()
var nrm: PackedVector3Array = PackedVector3Array()
var uv: PackedVector2Array = PackedVector2Array()
var uv2: PackedVector2Array = PackedVector2Array()
var col: PackedColorArray = PackedColorArray()
var bones: PackedInt32Array = PackedInt32Array()     ## 4 per vertex, bone indices in `rig`
var weights: PackedFloat32Array = PackedFloat32Array() ## 4 per vertex
var tris: PackedInt32Array = PackedInt32Array()
var tri_surf: PackedInt32Array = PackedInt32Array()
var materials: Array[Material] = []
var pieces: PackedStringArray = PackedStringArray()  ## per surface: Sidekick piece code such as "HEAD", or ""
var sidekick: bool = false         ## a Synty Sidekick character, of which only the head is read
var borrowed_texture: String = ""  ## taken from another Sidekick head in the library
var uv2_state: String = ""         ## see MCCLibrary.characters
var has_uv2: bool = false
var has_col: bool = false
var dressed: bool = false          ## its materials are the ones it will be saved with
var bare: bool = false             ## no texture was found for its atlas
var material_names: PackedStringArray = PackedStringArray()  ## the atlas first, then the others
var colour_rings: Dictionary = {}  ## cut key -> rings, filled in by MCCColours


## Sidekick characters are built from separate meshes with names like
## SK_ELVN_BASE_01_01HEAD_EV01. These are the ones that belong to the head.
const SIDEKICK_HEAD: Array = ["HEAD", "HAIR", "EBRL", "EBRR", "EYEL", "EYER", "EARL", "EARR", "FCHR",
	"NOSE", "TETH", "TONG", "AHED", "AFAC"]
const SIDEKICK_GEAR: Array = ["AHED", "AFAC"]  ## helmets, hats, masks and glasses
const SHAPES: StringName = &"shape_weights"


## Loads the file and returns an instanced scene, or null.
static func open_scene(path: String) -> Node:
	if path.get_extension().to_lower() in ["tscn", "scn"]:
		var ps: PackedScene = load(path) as PackedScene
		return ps.instantiate() if ps else null
	if path.begins_with("res://") and ResourceLoader.exists(path):
		var res: Resource = load(path)
		if res is PackedScene:
			return res.instantiate()
	var doc: GLTFDocument
	var state: GLTFState
	if path.get_extension().to_lower() == "fbx":
		doc = FBXDocument.new()
		state = FBXState.new()
	else:
		doc = GLTFDocument.new()
		state = GLTFState.new()
	if doc.append_from_file(path, state) != OK:
		return null
	var root: Node = doc.generate_scene(state)
	_note_shapes(state)
	return root


## Godot leaves every blend shape at 0 here, so note the amounts the file was saved with.
static func _note_shapes(state: GLTFState) -> void:
	var nodes: Array = state.json.get("nodes", [])
	var meshes: Array = state.json.get("meshes", [])
	for i: int in nodes.size():
		if not nodes[i].has("mesh"):
			continue
		var amounts: Array = nodes[i].get("weights", meshes[int(nodes[i]["mesh"])].get("weights", []))
		var n: Node = state.get_scene_node(i)
		if n != null and not amounts.is_empty():
			n.set_meta(SHAPES, PackedFloat32Array(amounts))


## The four-letter code in a Sidekick mesh's name, or "".
static func piece_of(mesh_name: String) -> String:
	var m: RegExMatch = RegEx.create_from_string("^SK_.*_\\d\\d([A-Z]{4})_").search(mesh_name)
	return m.get_string(1) if m != null else ""


## Returns {characters: Array[MCCSource], notes: PackedStringArray}.
static func load_file(path: String, combine: bool = false) -> Dictionary:
	var notes: PackedStringArray = PackedStringArray()
	var found: Array[MCCSource] = []
	var out: Dictionary = {characters = found, notes = notes}
	var base: String = path.get_file().get_basename()
	var root: Node = open_scene(path)
	if root == null:
		notes.append("%s: couldn't be opened" % path.get_file())
		return out
	var by_skeleton: Dictionary = {}
	for mi: Node in root.find_children("*", "", true, false):
		var im: Dictionary = _as_mesh_instance(mi)
		if im.is_empty():
			continue
		if im.skeleton == null:
			notes.append("%s: skipped '%s', it isn't rigged" % [base, mi.name])
			continue
		if not by_skeleton.has(im.skeleton):
			by_skeleton[im.skeleton] = []
		by_skeleton[im.skeleton].append(im)
	for sk: Skeleton3D in by_skeleton:
		var rig: MCCRig = MCCRig.from_skeleton(sk, root)
		if rig.error != "":
			notes.append("%s: %s" % [base, rig.error])
			continue
		var meshes: Array = by_skeleton[sk]
		var is_sidekick: bool = meshes.any(func(im: Dictionary) -> bool: return piece_of(im.name) == "HEAD")
		if is_sidekick:
			meshes = meshes.filter(func(im: Dictionary) -> bool: return piece_of(im.name) in SIDEKICK_HEAD)
		var full: Array[MCCSource] = []
		var partial: Array[MCCSource] = []
		for im: Dictionary in meshes:
			var src: MCCSource = MCCSource.new()
			src.rig = rig
			src.name = String(im.name)
			src._read(im, sk)
			if src._covers_body():
				full.append(src)
			else:
				partial.append(src)
		if combine or is_sidekick or full.size() <= 1:
			var all: Array[MCCSource] = full + partial
			for i: int in range(1, all.size()):
				all[0]._append(all[i])
			all[0].sidekick = is_sidekick
			if by_skeleton.size() == 1:
				all[0].name = base
			elif is_sidekick:
				all[0].name = "%s_%d" % [base, found.size() + 1]
			found.append(all[0])
		else:
			found.append_array(full)
			for p: MCCSource in partial:
				notes.append("%s: skipped '%s', it isn't a whole body" % [base, p.name])
	root.free()
	if found.is_empty() and notes.is_empty():
		notes.append("%s: no rigged character in this file" % base)
	return out


static func _as_mesh_instance(n: Node) -> Dictionary:
	var mesh: Mesh
	if n is MeshInstance3D:
		mesh = n.mesh
	elif n is ImporterMeshInstance3D:
		mesh = n.mesh.get_mesh()
	else:
		return {}
	if mesh == null:
		return {}
	var path: NodePath = n.skeleton if n is MeshInstance3D else n.skeleton_path
	var sk: Skeleton3D = n.get_node_or_null(path) as Skeleton3D
	if n.skin == null and sk != null:
		sk = null
	var mats: Array[Material] = []
	for i: int in mesh.get_surface_count():
		var m: Material = mesh.surface_get_material(i)
		if n is MeshInstance3D and n.get_surface_override_material(i):
			m = n.get_surface_override_material(i)
		mats.append(m)
	var shapes: PackedFloat32Array = n.get_meta(SHAPES, PackedFloat32Array())
	if shapes.is_empty() and n is MeshInstance3D:
		for i: int in n.get_blend_shape_count():
			shapes.append(n.get_blend_shape_value(i))
	return {name = n.name, mesh = mesh, skin = n.skin, skeleton = sk, materials = mats, shapes = shapes}


## Moves a surface's vertices and normals to the blend shapes the character was saved with.
static func _apply_shapes(mesh: Mesh, s: int, shapes: PackedFloat32Array, a: Array) -> void:
	if not mesh is ArrayMesh or mesh.get_blend_shape_count() == 0:
		return
	var targets: Array[Array] = mesh.surface_get_blend_shape_arrays(s)
	var absolute: bool = mesh.blend_shape_mode == Mesh.BLEND_SHAPE_MODE_NORMALIZED
	for field: int in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL]:
		if a[field] == null:
			continue
		var base: PackedVector3Array = a[field]
		var out: PackedVector3Array = base.duplicate()
		for i: int in mini(shapes.size(), targets.size()):
			if shapes[i] == 0.0 or targets[i][field] == null:
				continue
			var to: PackedVector3Array = targets[i][field]
			for v: int in out.size():
				out[v] += (to[v] - base[v] if absolute else to[v]) * shapes[i]
		a[field] = out


func _read(im: Dictionary, sk: Skeleton3D) -> void:
	var skin: Skin = im.skin
	var to_bone: PackedInt32Array = PackedInt32Array()
	var xf: Array[Transform3D] = []
	for i: int in skin.get_bind_count():
		var b: int = skin.get_bind_bone(i)
		var bn: StringName = skin.get_bind_name(i)
		if bn != &"":
			b = sk.find_bone(bn)
		b = maxi(b, 0)
		to_bone.append(b)
		# The rig is already in metres; binds undo the original, unscaled rest.
		xf.append(rig.world[b] * _unscale(sk, b) * skin.get_bind_pose(i))
	var mesh: Mesh = im.mesh
	for s: int in mesh.get_surface_count():
		if mesh is ArrayMesh and mesh.surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
			continue
		var a: Array = mesh.surface_get_arrays(s)
		_apply_shapes(mesh, s, im.shapes, a)
		var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var n: PackedVector3Array = a[Mesh.ARRAY_NORMAL] if a[Mesh.ARRAY_NORMAL] else PackedVector3Array()
		if a[Mesh.ARRAY_BONES] == null or v.is_empty():
			continue
		var bi: PackedInt32Array = PackedInt32Array(a[Mesh.ARRAY_BONES])
		var bw: PackedFloat32Array = PackedFloat32Array(a[Mesh.ARRAY_WEIGHTS])
		var per: int = floori(float(bi.size()) / v.size())
		var start: int = pos.size()
		for i: int in v.size():
			var infl: Dictionary = {}
			for k: int in per:
				var w: float = bw[i * per + k]
				if w > 0.0:
					var bind: int = bi[i * per + k]
					infl[bind] = infl.get(bind, 0.0) + w
			var top: Array = top4(infl)
			var p: Vector3 = Vector3.ZERO
			var q: Vector3 = Vector3.ZERO
			for k: int in 4:
				var bind: int = top[0][k]
				var w: float = top[1][k]
				if w > 0.0:
					p += (xf[bind] * v[i]) * w
					if not n.is_empty():
						q += (xf[bind].basis * n[i]).normalized() * w
				bones.append(to_bone[bind])
				weights.append(w)
			pos.append(p)
			nrm.append(q.normalized())
		uv.append_array(_or_blank(a[Mesh.ARRAY_TEX_UV], v.size(), PackedVector2Array()))
		uv2.append_array(_or_blank(a[Mesh.ARRAY_TEX_UV2], v.size(), PackedVector2Array()))
		has_uv2 = has_uv2 or a[Mesh.ARRAY_TEX_UV2] != null
		if a[Mesh.ARRAY_COLOR] != null:
			col.append_array(a[Mesh.ARRAY_COLOR])
			has_col = true
		else:
			var white: PackedColorArray = PackedColorArray()
			white.resize(v.size())
			white.fill(Color.WHITE)
			col.append_array(white)
		var idx: PackedInt32Array
		if a[Mesh.ARRAY_INDEX] != null:
			idx = a[Mesh.ARRAY_INDEX]
		else:
			idx = PackedInt32Array(range(v.size()))
		var surf: int = materials.size()
		materials.append(im.materials[s])
		pieces.append(piece_of(im.name))
		for i: int in idx.size():
			tris.append(start + idx[i])
		for i: int in floori(idx.size() / 3.0):
			tri_surf.append(surf)


static func _unscale(sk: Skeleton3D, b: int) -> Transform3D:
	# rig.world has the skeleton's scale baked into bone positions, so vertices
	# (which are still in the file's units) need the same scale in bone space.
	var n: Node = sk
	var s: Vector3 = Vector3.ONE
	while n is Node3D:
		s *= n.transform.basis.get_scale().abs()
		n = n.get_parent()
	return Transform3D(Basis.from_scale(Vector3.ONE * s.x), Vector3.ZERO)


static func facing_of(rig: MCCRig) -> Vector3:
	return MCCSlicer._facing(rig).z


static func _or_blank(a: Variant, n: int, blank: PackedVector2Array) -> PackedVector2Array:
	if a != null:
		return a
	blank.resize(n)
	return blank


## The four strongest influences, normalised: [PackedInt32Array, PackedFloat32Array].
static func top4(infl: Dictionary) -> Array:
	var keys: Array = infl.keys()
	if keys.size() > 4:
		keys.sort_custom(func(x: int, y: int) -> bool: return infl[x] > infl[y])
		keys.resize(4)
	var b: PackedInt32Array = PackedInt32Array([0, 0, 0, 0])
	var w: PackedFloat32Array = PackedFloat32Array([0, 0, 0, 0])
	var sum: float = 0.0
	for k: int in keys:
		sum += infl[k]
	for i: int in keys.size():
		b[i] = keys[i]
		w[i] = infl[keys[i]] / sum if sum > 0.0 else 0.0
	if sum <= 0.0:
		w[0] = 1.0
	return [b, w]


func _covers_body() -> bool:
	var need: Array = ["head", "hips", "hand_l", "hand_r", "lowerleg_l", "lowerleg_r"]
	var seen: Dictionary = {}
	for i: int in bones.size():
		if weights[i] > 0.3:
			seen[bones[i]] = true
	var hits: Dictionary = {}
	for b: int in seen:
		var r: int = rig.nearest_with_role(b)
		if r < 0:
			continue
		var role: String = rig.role_of[r]
		for k: int in 6:
			if role == need[k]:
				hits[k] = true
		if role.begins_with("spine") or role.begins_with("upperleg"):
			hits[1] = true
		if role[-3].is_valid_int():  # a finger; some palms aren't weighted to the hand at all
			hits[2 if role.ends_with("l") else 3] = true
		if role.begins_with("foot"):
			hits[4 if role.ends_with("l") else 5] = true
	return hits.size() >= 5


func _append(o: MCCSource) -> void:
	var start: int = pos.size()
	var surf: int = materials.size()
	pos.append_array(o.pos)
	nrm.append_array(o.nrm)
	uv.append_array(o.uv)
	uv2.append_array(o.uv2)
	col.append_array(o.col)
	bones.append_array(o.bones)
	weights.append_array(o.weights)
	for t: int in o.tris:
		tris.append(start + t)
	for s: int in o.tri_surf:
		tri_surf.append(surf + s)
	materials.append_array(o.materials)
	pieces.append_array(o.pieces)
	has_uv2 = has_uv2 or o.has_uv2
	has_col = has_col or o.has_col
