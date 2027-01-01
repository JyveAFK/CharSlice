class_name MCCSlicer
extends RefCounted
## Cuts a character into parts at the joints of a reference rig.
##
## 1. The mesh is moved from its own rest pose onto the reference rig's, bone by
##    bone. After that every character has its joints in the same places.
## 2. Every character is cut at the same seams. A seam is an edge loop the
##    characters share (see MCCSeams), or a flat plane where there isn't one. At
##    the waist and knees each character's clothing is slid onto the plane first, so
##    the cut runs along the top of a belt or boot (see MCCColours).
## 3. Each cut is capped, and the rim's bone weights depend only on the seam, so
##    the two sides of a joint stay together in every pose, whoever they came from.

const RING_LIMIT: float = 0.045    ## metres; how far a mesh's own ring may stray from the seam
const SNAP: float = 0.001          ## metres; vertices closer to a plane than this are moved onto it
const SORE_SKIN: int = -2          ## in place of a shade, for discoloured skin
const PARTS: Array = ["Head", "Headgear", "Torso", "UpperArmL", "UpperArmR", "LowerArmL", "LowerArmR",
	"HandL", "HandR", "Hips", "LegL", "LegR", "FootL", "FootR"]

## How far each cut sits from its joint, as a fraction of the bone it slides along.
const DEFAULT_OFFSETS: Dictionary = {neck = 0.35, shoulder = 0.12, elbow = 0.0, wrist = 0.0,
	waist = 0.0, knee = 0.0, ankle = -0.15}

var ref: MCCRig
var offsets: Dictionary = DEFAULT_OFFSETS.duplicate()
var split_feet: bool = false
var seams: Dictionary = {}              ## from MCCSeams.learn(); joints without one get a flat cut
var levels: Dictionary = {}             ## from MCCColours.learn(); joints cut where clothing ends
var taper: float = 0.0             ## 0 to 1; how far rims are brought to the shared outlines
var outlines: Dictionary = {}           ## from MCCTaper.learn()
var images: Dictionary = {}             ## texture -> its Image, kept while cutting
var skin: Dictionary = {}               ## from MCCSkin.learn(), for the character being cut
var rim_match: float = 0.02        ## metres; rims this close to the seam are moved onto it

# working copy of the mesh
var _pos: PackedVector3Array
var _nrm: PackedVector3Array
var _uv: PackedVector2Array
var _uv2: PackedVector2Array
var _col: PackedColorArray
var _bone: PackedInt32Array
var _wt: PackedFloat32Array
var _weld: PackedInt32Array
var _weld_count: int = 0
var _tris: Array[PackedInt32Array] = []  ## [a, b, c, surface] per triangle
var _part: PackedInt32Array              ## index into PARTS per triangle
var _cap_count: Dictionary = {}                     ## part index -> number of caps
var _ring: Dictionary = {}                          ## edges to cut along, when the mesh has its own ring
var _on_plane: Dictionary = {}                      ## welded points lying on the current cut


class Cut:
	var name: String
	var key: String
	var reach: float = 0.0         ## how far from the ideal cut to look for a loop, along the bone
	var reach_out: float = 0.0     ## and away from the bone
	var parent: String
	var child: String
	var point: Vector3
	var normal: Vector3      ## points from the parent part to the child part
	var beyond: Dictionary   ## reference bones that belong to the child side
	var bone_a: int          ## parent-side bone at the rim
	var bone_b: int          ## child-side bone at the rim
	var weight_b: float
	var span: float = 1.0    ## length of the bone the cut slides along
	var ahead: Vector3 = Vector3.BACK  ## the way the character faces


## A closed ring seen as a surface: height and radius by angle round its middle.
class SeamShape:
	var points: PackedVector3Array
	var infl: Array
	var centre: Vector3 = Vector3.ZERO
	var normal: Vector3 = Vector3.ZERO
	var bx: Vector3
	var by: Vector3
	var flat: PackedVector2Array = PackedVector2Array()
	var high: PackedFloat32Array = PackedFloat32Array()
	var valid: bool = false

	func _init(p: PackedVector3Array, weights: Array, toward: Vector3) -> void:
		points = p
		infl = weights
		if p.size() < 3:
			return
		for q: Vector3 in p:
			centre += q / p.size()
		for i: int in p.size():
			normal += (p[i] - centre).cross(p[(i + 1) % p.size()] - centre)
		if normal.length() < 1e-7:
			return
		normal = normal.normalized()
		if normal.dot(toward) < 0.0:
			points = p.duplicate()
			points.reverse()
			infl = weights.duplicate()
			infl.reverse()
			normal = -normal
		if normal.dot(toward) < 0.5:
			return
		bx = normal.cross(Vector3.UP if absf(normal.y) < 0.9 else Vector3.RIGHT).normalized()
		by = normal.cross(bx)
		for q: Vector3 in points:
			var d: Vector3 = q - centre
			flat.append(Vector2(d.dot(bx), d.dot(by)))
			high.append(d.dot(normal))
		for i: int in flat.size():  # the middle must see the whole ring
			if flat[i].cross(flat[(i + 1) % flat.size()]) <= 1e-9:
				return
		valid = true

	func height(p: Vector3) -> float:
		return (p - centre).dot(normal)

	## [segment, fraction along it, ring radius, own radius] in the direction of p.
	func locate(p: Vector3) -> Array:
		var q: Vector2 = Vector2((p - centre).dot(bx), (p - centre).dot(by))
		var own: float = q.length()
		if own < 1e-6:
			return [0, 0.0, flat[0].length(), 0.0]
		var dir: Vector2 = q / own
		for i: int in flat.size():
			var a: Vector2 = flat[i]
			var b: Vector2 = flat[(i + 1) % flat.size()]
			if a.cross(dir) >= -1e-9 and dir.cross(b) >= -1e-9 and dir.dot(a + b) > 0.0:
				var f: float = clampf(a.cross(dir) / (a.cross(dir) + dir.cross(b)), 0.0, 1.0)
				return [i, f, a.lerp(b, f).length(), own]
		return [0, 0.0, flat[0].length(), own]

	## Signed distance along the normal from the seam's surface.
	func offset(p: Vector3, at: Array) -> float:
		var h: float = lerpf(high[at[0]], high[(at[0] + 1) % high.size()], at[1])
		return height(p) - h * minf(at[3] / maxf(at[2], 1e-6), 1.0)

	func on_ring(at: Array) -> Vector3:
		return points[at[0]].lerp(points[(at[0] + 1) % points.size()], at[1])

	func weights_at(at: Array) -> Dictionary:
		var out: Dictionary = {}
		for pair: Array in [[infl[at[0]], 1.0 - at[1]], [infl[(at[0] + 1) % infl.size()], at[1]]]:
			for b: int in pair[0]:
				out[b] = out.get(b, 0.0) + pair[0][b] * pair[1]
		return out


## `ideal` gives the places to look for edge loops rather than the flat cuts.
func cuts(ideal: bool = false) -> Array[Cut]:
	var out: Array[Cut] = []
	var chest: String = "spine%d" % (ref.spine.size() - 1)
	for s: String in ["l", "r"]:
		var S: String = s.to_upper()
		var up: String = "upperarm_" + s
		var lo: String = "lowerarm_" + s
		var ha: String = "hand_" + s
		var cl: String = "clavicle_" + s if ref.has("clavicle_" + s) else chest
		var arm: Cut = _cut("shoulder", "Torso", "UpperArm" + S, cl, up, up, lo, [up, lo])
		# Lean the cut from the top of the shoulder out to the armpit, the way sleeves
		# are sewn. A straight one would shave the sides off a wide torso.
		# The body's own ring leans the other way: out at the top, in at the armpit.
		var lean: float = -0.5 if ideal else 0.5
		arm.normal = (arm.normal + (Vector3.UP - arm.normal * arm.normal.y).normalized() * lean).normalized()
		out.append(arm)
		out.append(_cut("elbow", "UpperArm" + S, "LowerArm" + S, up, lo, lo, ha, [up, lo, ha]))
		out.append(_cut("wrist", "LowerArm" + S, "Hand" + S, lo, ha, lo, ha, [lo, ha], true))
	if ref.has("neck"):
		out.append(_cut("neck", "Torso", "Head", chest, "neck", "neck", "head", ["neck", "head"]))
		if ideal:  # the ring sits where the neck meets the shoulders
			out[-1].point = ref.pos("neck").lerp(ref.pos("head"), offsets.neck - DEFAULT_OFFSETS.neck + 0.1)
	else:
		out.append(_cut("neck", "Torso", "Head", chest, "head", chest, "head", [chest, "head"]))
	# The hips hang off the torso, so everything that isn't above the spine is "beyond".
	var w: Cut = _cut("waist", "Torso", "Hips", "spine0", "hips", "spine0",
		"spine1" if ref.has("spine1") else ("neck" if ref.has("neck") else "head"), [])
	w.normal = Vector3.DOWN
	w.beyond = {}
	for i: int in ref.names.size():
		if not ref.is_under(i, ref.spine[0]):
			w.beyond[i] = true
	out.append(w)
	for s: String in ["l", "r"]:
		var S: String = s.to_upper()
		var ul: String = "upperleg_" + s
		var ll: String = "lowerleg_" + s
		var fo: String = "foot_" + s
		out.append(_cut("knee", "Hips", "Leg" + S, ul, ll, ll, fo, [ul, ll, fo]))
		if split_feet:
			out.append(_cut("ankle", "Leg" + S, "Foot" + S, ll, fo, ll, fo, [ll, fo], true))
	var tall: float = ref.pos("head").y - _floor(ref)
	for c: Cut in out:
		c.key = c.name + c.child.right(1) if c.name not in ["neck", "waist"] else c.name
		c.ahead = MCCSource.facing_of(ref)
		c.reach = tall * (0.045 if c.name in ["elbow", "wrist", "ankle"] else 0.06)
		c.reach_out = tall * (0.2 if c.name == "waist" else 0.11)
		if levels.has(c.name) and not ideal:
			var shift: float = levels[c.name].shift
			c.point += c.normal * shift
			c.weight_b = clampf(c.weight_b + shift / c.span, 0.1, 0.9)
	return out


## `from`/`to` is the bone the cut slides along; `line` gives the cut's normal.
func _cut(key: String, parent: String, child: String, a: String, b: String,
		from: String, to: String, line: Array, at_end: bool = false) -> Cut:
	var c: Cut = Cut.new()
	c.name = key
	c.parent = parent
	c.child = child
	c.bone_a = ref.bone_of[a]
	c.bone_b = ref.bone_of[b]
	var t: float = offsets[key]
	c.span = maxf(ref.pos(from).distance_to(ref.pos(to)), 0.001)
	c.point = ref.pos(from).lerp(ref.pos(to), t + (1.0 if at_end else 0.0))
	var n: Vector3 = Vector3.ZERO
	for i: int in range(1, line.size()):
		n += (ref.pos(line[i]) - ref.pos(line[i - 1])).normalized()
	c.normal = n.normalized() if n.length() > 0.001 else Vector3.UP
	c.weight_b = clampf(0.5 + (-t if key == "waist" else t), 0.1, 0.9)
	for i: int in ref.names.size():
		if ref.is_under(i, c.bone_b):
			c.beyond[i] = true
	return c


## Loads a character into the working mesh, fitted to the reference rig.
func prepare(src: MCCSource) -> void:
	_fit_to_reference(src)
	_weld_vertices()
	_tris.clear()
	_cap_count.clear()
	_part = PackedInt32Array()
	for i: int in src.tri_surf.size():
		var a: int = src.tris[i * 3]
		var b: int = src.tris[i * 3 + 1]
		var c: int = src.tris[i * 3 + 2]
		if _weld[a] == _weld[b] or _weld[b] == _weld[c] or _weld[a] == _weld[c]:
			continue
		_tris.append(PackedInt32Array([a, b, c, src.tri_surf[i]]))
		# Cuts start from the torso, so headgear set apart here is never cut.
		_part.append(PARTS.find("Headgear" if src.pieces[src.tri_surf[i]] in MCCSource.SIDEKICK_GEAR else "Torso"))


## Returns {part name: {mesh: ArrayMesh, tris: int, loops: int}}. Each mesh carries its own
## skin (see MCCLibrary.skin_of), which lists only the bones that move that part.
func slice(src: MCCSource) -> Dictionary:
	prepare(src)
	skin = MCCSkin.learn(self, src)
	var list: Array[Cut] = cuts()
	var rings: Dictionary = slide_clothing(src)
	if taper > 0.0:
		for c: Cut in list:
			if outlines.has(c.key) and MCCTaper.applies(self, c):
				MCCTaper.apply(self, c, rings.get(c.key, PackedInt32Array()), outlines[c.key], taper)
	for c: Cut in list:
		var done: bool = false
		if levels.has(c.name):
			done = rings.has(c.key) and _apply_ring(c, rings[c.key])
			# On legs that bend backwards, like an animal's, the shin runs beside the flat
			# cut and not through it. Part them behind the knee, which still leaves the
			# thigh reaching down to the shared level.
			if c.name == "knee" and not done and MCCTaper.outline(self, c, PackedInt32Array()).is_empty():
				c.normal = (c.normal * 0.4 - c.ahead).normalized()
		elif seams.has(c.key):
			var shape: SeamShape = SeamShape.new(seams[c.key].points, seams[c.key].infl, c.normal)
			done = shape.valid and _apply_seam(c, shape)
		if not done:
			_apply(c)
	return _build(src)


## Moves the ends of a prepared character's clothing onto the shared levels. Returns the
## rings to cut along, by cut key.
func slide_clothing(src: MCCSource) -> Dictionary:
	var rings: Dictionary = {}
	if levels.is_empty():
		return rings
	var found: Dictionary = MCCColours.find(self, src)
	for c: Cut in cuts():
		if levels.has(c.name) and found.has(c.key):
			var ring: MCCColours.Ring = MCCColours.choose(found[c.key], levels[c.name].shift)
			if ring != null:
				_slide_onto(c, ring.ids)
				rings[c.key] = ring.ids
	return rings


# --- 1. fitting ---------------------------------------------------------------

func _fit_to_reference(src: MCCSource) -> void:
	_uv = src.uv.duplicate()
	_uv2 = src.uv2.duplicate()
	_col = src.col.duplicate()
	_pos = src.pos.duplicate()
	_nrm = src.nrm.duplicate()
	_bone = PackedInt32Array()
	_bone.resize(src.bones.size())
	_wt = src.weights.duplicate()
	var rig: MCCRig = src.rig
	var same: bool = rig == ref
	var warp: Dictionary = {} if same else _warps(rig)
	var target: PackedInt32Array = PackedInt32Array()
	var xf: Array[Transform3D] = []
	for b: int in rig.names.size():
		var owner: int = rig.nearest_with_role(b)
		if owner < 0:
			owner = rig.bone_of["hips"]
		target.append(b if same else _target_bone(rig, b, owner))
		if src.sidekick and not same:  # a head alone moves as one piece, so the face keeps its shape
			owner = rig.bone_of["head"]
		xf.append(Transform3D.IDENTITY if same else warp[owner])
	for v: int in _pos.size():
		var p: Vector3 = Vector3.ZERO
		var n: Vector3 = Vector3.ZERO
		var infl: Dictionary = {}
		for k: int in range(v * 4, v * 4 + 4):
			var w: float = _wt[k]
			if w <= 0.0:
				continue
			var b: int = src.bones[k]
			p += (xf[b] * src.pos[v]) * w
			n += (xf[b].basis * src.nrm[v]) * w
			infl[target[b]] = infl.get(target[b], 0.0) + w
		_pos[v] = p
		_nrm[v] = n.normalized()
		_set_weights(v, infl)


func _set_weights(v: int, infl: Dictionary) -> void:
	var t: Array = MCCSource.top4(infl)
	for k: int in 4:
		_bone[v * 4 + k] = t[0][k]
		_wt[v * 4 + k] = t[1][k]


func _target_bone(rig: MCCRig, b: int, owner: int) -> int:
	if b != owner:  # extra bones such as eyes or a cape: keep them if the reference has them too
		var twin: int = ref.names.find(rig.names[b])
		if twin >= 0 and not ref.role_of.has(twin):
			return twin
	return _ref_bone(rig, rig.role_of[owner])


func _ref_bone(rig: MCCRig, role: String) -> int:
	if role.begins_with("spine"):
		var f: float = 1.0
		if rig.spine.size() > 1:
			f = float(role.trim_prefix("spine").to_int()) / (rig.spine.size() - 1)
		return ref.spine[roundi(f * (ref.spine.size() - 1))]
	if ref.has(role):
		return ref.bone_of[role]
	var s: String = role.right(1)
	if role == "neck":
		return ref.bone_of["head"]
	if role.begins_with("clavicle"):
		return ref.spine[ref.spine.size() - 1]
	if role.begins_with("toe"):
		return ref.bone_of["foot_" + s]
	if role[-3].is_valid_int():  # a finger joint the reference lacks: use the one before it
		var n: int = role[-3].to_int()
		if n > 1:
			return _ref_bone(rig, role.left(-3) + str(n - 1) + role.right(2))
	return ref.bone_of["hand_" + s]


## Per role-bone transforms that carry a mesh from `rig`'s rest onto the reference's.
func _warps(rig: MCCRig) -> Dictionary:
	var size: float = (ref.pos("head").y - _floor(ref)) / maxf(rig.pos("head").y - _floor(rig), 0.001)
	var out: Dictionary = {}
	var turn: Dictionary = {}
	var facing: Basis = _facing(ref) * _facing(rig).inverse()
	if facing.get_euler().length() < 0.15:  # hips that sit a little askew, not another heading
		facing = Basis.IDENTITY
	var order: Array = rig.role_of.keys()
	order.sort_custom(func(x: int, y: int) -> bool: return rig._depth(x) < rig._depth(y))
	for b: int in order:
		var role: String = rig.role_of[b]
		var up: int = rig.nearest_with_role(rig.parents[b]) if rig.parents[b] >= 0 else -1
		var r: Basis = turn.get(up, facing)
		if role.begins_with("foot"):
			r = facing  # keep soles flat whatever the shin does
		var next: String = _next_role(role)
		var stretch: Basis = Basis.IDENTITY
		if next != "" and rig.has(next) and ref.has(next) and ref.has(role):
			var from: Vector3 = r * (rig.pos(next) - rig.pos(role))
			var to: Vector3 = ref.pos(next) - ref.pos(role)
			if from.length() > 0.0001 and to.length() > 0.0001:
				r = Basis(Quaternion(from.normalized(), to.normalized())) * r
				if not role.begins_with("hand"):
					stretch = _stretch(to.normalized(), clampf(to.length() / (from.length() * size), 0.6, 1.7))
		turn[b] = r
		var target: Vector3 = ref.world[_ref_bone(rig, role)].origin
		if role.begins_with("spine"):
			target = _along_spine(float(role.trim_prefix("spine").to_int()) / maxi(rig.spine.size() - 1, 1))
		var m: Basis = stretch * r * Basis.from_scale(Vector3.ONE * size)
		out[b] = Transform3D(m, target - m * rig.world[b].origin)
	return out


func _along_spine(f: float) -> Vector3:
	var x: float = f * (ref.spine.size() - 1)
	var i: int = mini(int(x), ref.spine.size() - 1)
	var j: int = mini(i + 1, ref.spine.size() - 1)
	return ref.world[ref.spine[i]].origin.lerp(ref.world[ref.spine[j]].origin, x - i)


static func _next_role(role: String) -> String:
	var s: String = role.right(2)
	for pair: Array in [["upperarm", "lowerarm"], ["lowerarm", "hand"], ["hand", "middle1"], ["upperleg", "lowerleg"], ["lowerleg", "foot"]]:
		if role == pair[0] + s:
			return pair[1] + s
	return ""


static func _stretch(axis: Vector3, k: float) -> Basis:
	var d: Vector3 = axis * (k - 1.0)
	return Basis(Vector3.RIGHT + d * axis.x, Vector3.UP + d * axis.y, Vector3.BACK + d * axis.z)


static func _facing(rig: MCCRig) -> Basis:
	var x: Vector3 = rig.pos("upperleg_l") - rig.pos("upperleg_r")
	x.y = 0.0
	x = x.normalized()
	return Basis(x, Vector3.UP, x.cross(Vector3.UP))


static func _floor(rig: MCCRig) -> float:
	return (rig.pos("foot_l").y + rig.pos("foot_r").y) * 0.5


# --- 2. cutting ---------------------------------------------------------------

func _weld_vertices() -> void:
	# Copies of a point (hard edges, UV seams) can differ by rounding, so look in
	# the neighbouring grid cell too when a point is close to the cell's edge.
	var seen: Dictionary = {}
	_weld = PackedInt32Array()
	_weld.resize(_pos.size())
	_weld_count = 0
	for v: int in _pos.size():
		var g: Vector3 = _pos[v] / 0.0002
		var cell: Vector3i = Vector3i(g.floor())
		var id: int = -1
		if seen.has(cell):
			id = seen[cell]
		else:
			var near: Vector3i = Vector3i((g + Vector3.ONE * 0.05).floor()) - cell
			var far: Vector3i = Vector3i((g - Vector3.ONE * 0.05).floor()) - cell
			var step: Vector3i = near + far
			if step != Vector3i.ZERO:
				for m: int in range(1, 8):
					var other: Vector3i = cell + Vector3i(step.x * (m & 1), step.y * ((m >> 1) & 1), step.z * (m >> 2))
					if other != cell and seen.has(other):
						id = seen[other]
						break
			if id < 0:
				id = _weld_count
				_weld_count += 1
			seen[cell] = id
		_weld[v] = id


func influences(v: int) -> Dictionary:
	var out: Dictionary = {}
	for k: int in range(v * 4, v * 4 + 4):
		if _wt[k] > 0.0:
			out[_bone[k]] = out.get(_bone[k], 0.0) + _wt[k]
	return out


## Every connected piece of the working mesh, as lists of triangles.
func shells() -> Array:
	return _groups(PackedInt32Array(range(_tris.size()))).values()


## Least and most weight on the child side of a cut, over a list of triangles.
func beyond_range(list: PackedInt32Array, c: Cut) -> Vector2:
	var out: Vector2 = Vector2(1.0, 0.0)
	for t: int in list:
		for k: int in 3:
			var w: float = _beyond_weight(_tris[t][k], c)
			out.x = minf(out.x, w)
			out.y = maxf(out.y, w)
	return out


## Average child-side weight over a list of triangles, by area.
func _beyond_mean(list: PackedInt32Array, c: Cut) -> float:
	var sum: float = 0.0
	var area: float = 0.0
	for t: int in list:
		var tri: PackedInt32Array = _tris[t]
		var s: float = (_pos[tri[1]] - _pos[tri[0]]).cross(_pos[tri[2]] - _pos[tri[0]]).length() + 1e-9
		area += s
		for k: int in 3:
			sum += s * _beyond_weight(tri[k], c) / 3.0
	return sum / area


func _beyond_weight(v: int, c: Cut) -> float:
	var w: float = 0.0
	for k: int in range(v * 4, v * 4 + 4):
		if c.beyond.has(_bone[k]):
			w += _wt[k]
	return w


static func _root(uf: PackedInt32Array, i: int) -> int:
	while uf[i] != i:
		uf[i] = uf[uf[i]]
		i = uf[i]
	return i


func _groups(list: PackedInt32Array) -> Dictionary:
	var uf: PackedInt32Array = PackedInt32Array(range(_weld_count))
	for t: int in list:
		var tri: PackedInt32Array = _tris[t]
		var a: int = _root(uf, _weld[tri[0]])
		uf[_root(uf, _weld[tri[1]])] = a
		uf[_root(uf, _weld[tri[2]])] = a
	var out: Dictionary = {}
	for t: int in list:
		var r: int = _root(uf, _weld[_tris[t][0]])
		if not out.has(r):
			out[r] = PackedInt32Array()
		out[r].append(t)
	return out


func _apply(c: Cut) -> void:
	var parent: int = PARTS.find(c.parent)
	var child: int = PARTS.find(c.child)
	var here: PackedInt32Array = PackedInt32Array()
	for t: int in _tris.size():
		if _part[t] == parent:
			here.append(t)
	var above: PackedInt32Array = PackedInt32Array()
	var below: PackedInt32Array = PackedInt32Array()
	var edge_verts: Dictionary = {}
	var dead: Dictionary = {}
	_on_plane.clear()
	for shell: PackedInt32Array in _groups(here).values():
		# A shell that follows one side only (helmet, hair, backpack, knee pad) is
		# never cut; it goes with the bones it is attached to.
		var span: Vector2 = beyond_range(shell, c)
		if span.x >= 0.5:
			for t: int in shell:
				_part[t] = child
			continue
		if span.y <= 0.5:
			continue
		var moved: Dictionary = {}
		for t: int in shell:
			for v: int in _tris[t].slice(0, 3):
				var x: float = (_pos[v] - c.point).dot(c.normal)
				if absf(x) < SNAP and not moved.has(v):
					moved[v] = true
					_pos[v] -= c.normal * x
					_on_plane[_weld[v]] = true
		for t: int in shell:
			_split(t, c, above, below, edge_verts, dead)
	# Loose bits on the "wrong" side of the plane go back to the bones they follow,
	# e.g. the other leg, or long hair that hangs below the neck cut.
	for side: Array in [[above, child], [below, parent]]:
		for bit: PackedInt32Array in _groups(side[0]).values():
			var goes: int = side[1] as int
			var mean: float = _beyond_mean(bit, c)
			if side[1] == child and mean < 0.5:
				goes = parent
			elif side[1] == parent and mean > 0.5:
				goes = child
			for t: int in bit:
				_part[t] = goes
	_cap(c, _plane_edges(above, child), _plane_edges(below, parent), parent, child, null)
	_drop(dead)


## Slides the mesh along the bone until a ring lies on the cut's plane. The shift is
## greatest at the ring and fades out above and below, so a slanted or low belt moves
## as a whole and every character ends at the same level.
func _slide_onto(c: Cut, ids: PackedInt32Array) -> void:
	var bx: Vector3 = c.normal.cross(Vector3.UP if absf(c.normal.y) < 0.9 else Vector3.RIGHT).normalized()
	var by: Vector3 = c.normal.cross(bx)
	var on_ring: Dictionary = {}
	for w: int in ids:
		on_ring[w] = true
	var where: Dictionary = {}
	for v: int in _pos.size():
		if on_ring.has(_weld[v]):
			where[_weld[v]] = _pos[v] - c.point
	# Height of the ring by direction, as points sorted by angle.
	var round_it: Array[Vector2] = []
	for w: int in ids:
		var d: Vector3 = where[w]
		round_it.append(Vector2(atan2(d.dot(by), d.dot(bx)), d.dot(c.normal)))
	round_it.sort_custom(func(x: Vector2, y: Vector2) -> bool: return x.x < y.x)
	round_it.append(round_it[0] + Vector2(TAU, 0.0))
	round_it.insert(0, round_it[-2] - Vector2(TAU, 0.0))
	var other: Vector3 = Vector3.INF
	if c.name == "knee":
		other = ref.pos("lowerleg_" + ("r" if c.key.ends_with("L") else "l"))
	for v: int in _pos.size():
		var d: Vector3 = _pos[v] - c.point
		var h: float = d.dot(c.normal)
		if on_ring.has(_weld[v]):
			_pos[v] -= c.normal * h
			continue
		var side: Vector3 = d - c.normal * h
		if absf(h) > MCCColours.FADE * 2.0 or side.length() > c.reach_out * 1.3:
			continue
		if other != Vector3.INF:
			var there: Vector3 = _pos[v] - other
			if (there - c.normal * there.dot(c.normal)).length() < side.length():
				continue  # on the other leg
		var a: float = atan2(d.dot(by), d.dot(bx))
		var i: int = 1
		while i < round_it.size() - 1 and round_it[i].x < a:
			i += 1
		var low: Vector2 = round_it[i - 1]
		var high: Vector2 = round_it[i]
		var level: float = lerpf(low.y, high.y, clampf((a - low.x) / maxf(high.x - low.x, 1e-6), 0.0, 1.0))
		_pos[v] -= c.normal * level * (1.0 - smoothstep(0.0, MCCColours.FADE, absf(h - level)))


## Cuts along one of the mesh's own rings, which must already lie on the cut's plane.
## Returns false, leaving the mesh untouched, if that doesn't bring it apart.
func _apply_ring(c: Cut, ids: PackedInt32Array) -> bool:
	var parent: int = PARTS.find(c.parent)
	var child: int = PARTS.find(c.child)
	var here: PackedInt32Array = PackedInt32Array()
	for t: int in _tris.size():
		if _part[t] == parent:
			here.append(t)
	var body: PackedInt32Array = PackedInt32Array()
	var whole: PackedInt32Array = PackedInt32Array()
	var ring_points: Dictionary = {}
	for w: int in ids:
		ring_points[w] = true
	for shell: PackedInt32Array in _groups(here).values():
		var has_ring: bool = false
		for t: int in shell:
			has_ring = has_ring or ring_points.has(_weld[_tris[t][0]])
		var span: Vector2 = beyond_range(shell, c)
		if has_ring:
			body = shell
		elif span.x >= 0.5:
			whole.append_array(shell)
		elif span.y > 0.5:
			if shell.size() > here.size() * 0.15:
				return false  # a second large piece crosses the joint and needs a flat cut
			if _beyond_mean(shell, c) > 0.5:
				whole.append_array(shell)
	if body.is_empty():
		return false
	_ring.clear()
	_on_plane.clear()
	for i: int in ids.size():
		_ring[Vector2i(mini(ids[i], ids[(i + 1) % ids.size()]), maxi(ids[i], ids[(i + 1) % ids.size()]))] = true
		_on_plane[ids[i]] = true
	var was: PackedInt32Array = _part.duplicate()
	var done: bool = _flood(body, c, null, true, parent, child)
	_ring.clear()
	if not done:
		_part = was
		return false
	for t: int in whole:
		_part[t] = child
	return true


func _drop(dead: Dictionary) -> void:
	if not dead.is_empty():
		var keep: Array[PackedInt32Array] = []
		var keep_part: PackedInt32Array = PackedInt32Array()
		for t: int in _tris.size():
			if not dead.has(t):
				keep.append(_tris[t])
				keep_part.append(_part[t])
		_tris = keep
		_part = keep_part


## Cuts along a seam. Unlike a plane, the seam's surface ends just outside the ring,
## so it can't slice into the ribs below an arm. Returns false if the mesh didn't
## come apart, leaving it untouched.
func _apply_seam(c: Cut, shape: SeamShape) -> bool:
	var parent: int = PARTS.find(c.parent)
	var child: int = PARTS.find(c.child)
	var here: PackedInt32Array = PackedInt32Array()
	for t: int in _tris.size():
		if _part[t] == parent:
			here.append(t)
	var whole: PackedInt32Array = PackedInt32Array()
	var mixed: Array[PackedInt32Array] = []
	for shell: PackedInt32Array in _groups(here).values():
		var span: Vector2 = beyond_range(shell, c)
		if span.x >= 0.5:
			whole.append_array(shell)
		elif span.y > 0.5:
			mixed.append(shell)
	if mixed.is_empty():
		return false
	var saved: Array = [_pos.duplicate(), _nrm.duplicate(), _uv.duplicate(), _uv2.duplicate(), _col.duplicate(),
		_bone.duplicate(), _wt.duplicate(), _weld.duplicate(), _weld_count, _tris.duplicate(), _part.duplicate()]
	var body: int = _closest_shell(mixed, shape)
	var cut: bool = false
	for i: int in mixed.size():
		var apart: bool = false
		# A small loose piece, such as a shoulder pad or a sleeve, stays in one piece.
		if i != body and mixed[i].size() < mixed[body].size() * 0.15:
			if _beyond_mean(mixed[i], c) > 0.5:
				whole.append_array(mixed[i])
			continue
		for wide: float in [1.25, 1.7, 2.4, 3.5]:
			var before: Array = [_pos.duplicate(), _nrm.duplicate(), _uv.duplicate(), _uv2.duplicate(), _col.duplicate(),
				_bone.duplicate(), _wt.duplicate(), _weld.duplicate(), _weld_count, _tris.duplicate(), _part.duplicate()]
			if _part_shell(mixed[i], c, shape, wide, i == body, parent, child):
				apart = true
				break
			_restore(before)
		if i == body and not apart:
			_restore(saved)
			return false
		cut = cut or apart
		if not apart and _beyond_mean(mixed[i], c) > 0.5:
			whole.append_array(mixed[i])
	for t: int in whole:
		_part[t] = child
	# Dead triangles were marked with part -1.
	var dead: Dictionary = {}
	for t: int in _tris.size():
		if _part[t] < 0:
			dead[t] = true
	_drop(dead)
	return cut


func _restore(from: Array) -> void:
	_pos = from[0]
	_nrm = from[1]
	_uv = from[2]
	_uv2 = from[3]
	_col = from[4]
	_bone = from[5]
	_wt = from[6]
	_weld = from[7]
	_weld_count = from[8]
	_tris = from[9]
	_part = from[10]


## The shell that lies nearest the ring: the body itself, not a sleeve or strap.
func _closest_shell(list: Array[PackedInt32Array], shape: SeamShape) -> int:
	var best: int = 0
	var best_sum: float = INF
	for i: int in list.size():
		var near: PackedFloat32Array = PackedFloat32Array()
		near.resize(shape.points.size())
		near.fill(0.2)
		for t: int in list[i]:
			for k: int in 3:
				var p: Vector3 = _pos[_tris[t][k]]
				for j: int in near.size():
					near[j] = minf(near[j], p.distance_to(shape.points[j]))
		var sum: float = 0.0
		for n: float in near:
			sum += n
		if sum < best_sum:
			best_sum = sum
			best = i
	return best


func _part_shell(shell: PackedInt32Array, c: Cut, shape: SeamShape, wide: float, is_body: bool, parent: int, child: int) -> bool:
	_on_plane.clear()
	var copies: Dictionary = {}  # welded point -> its vertices
	for t: int in shell:
		for k: int in 3:
			var v: int = _tris[t][k]
			var w: int = _weld[v]
			if not copies.has(w):
				copies[w] = {}
			copies[w][v] = true
	# Cut along the character's own ring if it has one that follows the seam. Bulky
	# clothing gets a second, looser try.
	_ring.clear()
	for attempt: Vector2 in [Vector2(RING_LIMIT, 0.4), Vector2(RING_LIMIT * 1.8, 0.7)] if is_body else []:
		var own: PackedInt32Array = MCCSeams.own_ring(self, shell, shape, attempt.x, attempt.y)
		for i: int in own.size():
			var a: int = own[i]
			var b: int = own[(i + 1) % own.size()]
			_ring[Vector2i(mini(a, b), maxi(a, b))] = true
			_on_plane[a] = true
		if not _ring.is_empty() and _flood(shell, c, shape, true, parent, child):
			return true
		_ring.clear()
		_on_plane.clear()
	# No ring: slice along the seam's surface, using nearby points where possible.
	if is_body and rim_match > 0.0:
		var pairs: Array = []
		for w: int in copies:
			var p: Vector3 = _pos[copies[w].keys()[0]]
			for i: int in shape.points.size():
				var d: float = p.distance_to(shape.points[i])
				if d < rim_match:
					pairs.append([d, w, i])
		pairs.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
		var taken: Dictionary = {}
		for q: Array in pairs:
			if _on_plane.has(q[1]) or taken.has(q[2]):
				continue
			taken[q[2]] = true
			_on_plane[q[1]] = true
			for v: int in copies[q[1]]:
				_pos[v] = shape.points[q[2]]
	var off: Dictionary = {}
	var inside: Dictionary = {}
	for w: int in copies:
		var p: Vector3 = _pos[copies[w].keys()[0]]
		var at: Array = shape.locate(p)
		inside[w] = at[3] < at[2] * wide + 0.005
		off[w] = 0.0 if _on_plane.has(w) else shape.offset(p, at)
		if inside[w] and off[w] != 0.0 and absf(off[w]) < SNAP * 3.0:
			for v: int in copies[w]:
				_pos[v] -= shape.normal * off[w]
			off[w] = 0.0
			_on_plane[w] = true
	var live: PackedInt32Array = PackedInt32Array()
	var cache: Dictionary = {}
	for t: int in shell:
		_split_seam(t, shape, wide, off, inside, live, cache)
	return _flood(live, c, shape, is_body, parent, child)


func _is_cut(a: int, b: int) -> bool:
	if not _ring.is_empty():
		return _ring.has(Vector2i(mini(a, b), maxi(a, b)))
	return _on_plane.has(a) and _on_plane.has(b)


## Sorts triangles into the two parts by flooding across every edge that isn't cut.
func _flood(live: PackedInt32Array, c: Cut, shape: SeamShape, is_body: bool, parent: int, child: int) -> bool:
	var uf: PackedInt32Array = PackedInt32Array(range(live.size()))
	var first: Dictionary = {}
	for i: int in live.size():
		var tri: PackedInt32Array = _tris[live[i]]
		for k: int in 3:
			var a: int = _weld[tri[k]]
			var b: int = _weld[tri[(k + 1) % 3]]
			if _is_cut(a, b):
				continue
			var key: Vector2i = Vector2i(mini(a, b), maxi(a, b))
			if first.has(key):
				uf[_root(uf, i)] = _root(uf, first[key])
			else:
				first[key] = i
	var bits: Dictionary = {}
	for i: int in live.size():
		var r: int = _root(uf, i)
		if not bits.has(r):
			bits[r] = PackedInt32Array()
		bits[r].append(live[i])
	var ups: PackedInt32Array = PackedInt32Array()
	var downs: PackedInt32Array = PackedInt32Array()
	for bit: PackedInt32Array in bits.values():
		var up: bool = _beyond_mean(bit, c) > 0.5
		(ups if up else downs).append_array(bit)
		for t: int in bit:
			_part[t] = child if up else parent
	var up_edges: Dictionary = _plane_edges(ups, child)
	var down_edges: Dictionary = _plane_edges(downs, parent)
	var shared: int = 0
	for key: Vector2i in up_edges:
		if down_edges.has(key):
			shared += 1
	if shared < 3 or _touching(ups, downs):
		return false
	_cap(c, up_edges, down_edges, parent, child, shape, is_body)
	return true


## True if the two sides still share an edge away from the seam, i.e. a leak.
func _touching(ups: PackedInt32Array, downs: PackedInt32Array) -> bool:
	var seen: Dictionary = {}
	for list: PackedInt32Array in [ups, downs]:
		for t: int in list:
			for k: int in 3:
				var a: int = _weld[_tris[t][k]]
				var b: int = _weld[_tris[t][(k + 1) % 3]]
				if _is_cut(a, b):
					continue
				var key: Vector2i = Vector2i(mini(a, b), maxi(a, b))
				if list == ups:
					seen[key] = true
				elif seen.has(key):
					return true
	return false


func _split_seam(t: int, shape: SeamShape, wide: float, off: Dictionary, inside: Dictionary, live: PackedInt32Array, cache: Dictionary) -> void:
	var tri: PackedInt32Array = _tris[t]
	var added: PackedInt32Array = PackedInt32Array([-1, -1, -1])
	var count: int = 0
	for k: int in 3:
		var a: int = tri[k]
		var b: int = tri[(k + 1) % 3]
		var da: float = off[_weld[a]]
		var db: float = off[_weld[b]]
		if da * db >= 0.0 or not (inside[_weld[a]] or inside[_weld[b]]):
			continue
		var f: float = da / (da - db)
		var p: Vector3 = _pos[a].lerp(_pos[b], f)
		var at: Array = shape.locate(p)
		if at[3] > at[2] * wide:
			continue
		var fresh: int = _pos.size()
		var v: int = _edge_vertex(a, b, f, cache)
		if v == fresh:
			_pos[v] = p - shape.normal * shape.offset(p, at)
		added[k] = v
		count += 1
	if count == 0:
		live.append(t)
		return
	var parts: Array[PackedInt32Array] = []
	if count == 1:
		var k: int = added[0] if added[0] >= 0 else (added[1] if added[1] >= 0 else added[2])
		var e: int = added.find(k)
		parts = [PackedInt32Array([tri[e], k, tri[(e + 2) % 3]]), PackedInt32Array([k, tri[(e + 1) % 3], tri[(e + 2) % 3]])]
	else:
		var skip: int = added.find(-1)  # the uncut edge; its far corner is cut off alone
		var a: int = tri[skip]
		var b: int = tri[(skip + 1) % 3]
		var o: int = tri[(skip + 2) % 3]
		var bo: int = added[(skip + 1) % 3]
		var oa: int = added[(skip + 2) % 3]
		parts = [PackedInt32Array([bo, o, oa]), PackedInt32Array([a, b, bo]), PackedInt32Array([a, bo, oa])]
	var owner: int = _part[t]
	_part[t] = -1
	for q: PackedInt32Array in parts:
		live.append(_tris.size())
		q.append(tri[3])
		_tris.append(q)
		_part.append(owner)


func _split(t: int, c: Cut, above: PackedInt32Array, below: PackedInt32Array, edge_verts: Dictionary, dead: Dictionary) -> void:
	var tri: PackedInt32Array = _tris[t]
	var d: PackedFloat32Array = PackedFloat32Array()
	var most: float = 0.0
	var least: float = 0.0
	for k: int in 3:
		var x: float = 0.0 if _on_plane.has(_weld[tri[k]]) else (_pos[tri[k]] - c.point).dot(c.normal)
		d.append(x)
		most = maxf(most, x)
		least = minf(least, x)
	if least >= 0.0 and most > 0.0:
		above.append(t)
		return
	if most <= 0.0:
		below.append(t)
		return
	var up: PackedInt32Array = PackedInt32Array()
	var down: PackedInt32Array = PackedInt32Array()
	for k: int in 3:
		var j: int = (k + 1) % 3
		if d[k] >= 0.0:
			up.append(tri[k])
		if d[k] <= 0.0:
			down.append(tri[k])
		if d[k] * d[j] < 0.0:
			var v: int = _edge_vertex(tri[k], tri[j], d[k] / (d[k] - d[j]), edge_verts)
			up.append(v)
			down.append(v)
	dead[t] = true
	for pair: Array in [[up, above], [down, below]]:
		for k: int in range(1, pair[0].size() - 1):
			pair[1].append(_tris.size())
			_tris.append(PackedInt32Array([pair[0][0], pair[0][k], pair[0][k + 1], tri[3]]))
			_part.append(_part[t])


func _edge_vertex(a: int, b: int, f: float, cache: Dictionary) -> int:
	if a > b:
		var x: int = a
		a = b
		b = x
		f = 1.0 - f
	var key: Vector2i = Vector2i(a, b)
	if cache.has(key):
		return cache[key]
	var v: int = _pos.size()
	_pos.append(_pos[a].lerp(_pos[b], f))
	_nrm.append(_nrm[a].lerp(_nrm[b], f).normalized())
	_uv.append(_uv[a].lerp(_uv[b], f))
	_uv2.append(_uv2[a].lerp(_uv2[b], f))
	_col.append(_col[a].lerp(_col[b], f))
	var infl: Dictionary = {}
	for k: int in 4:
		infl[_bone[a * 4 + k]] = infl.get(_bone[a * 4 + k], 0.0) + _wt[a * 4 + k] * (1.0 - f)
	for k: int in 4:
		infl[_bone[b * 4 + k]] = infl.get(_bone[b * 4 + k], 0.0) + _wt[b * 4 + k] * f
	for k: int in 4:
		_bone.append(0)
		_wt.append(0.0)
	_set_weights(v, infl)
	# Copies of this edge on either side of a UV seam must weld to one point.
	var wkey: Vector3i = Vector3i(mini(_weld[a], _weld[b]), maxi(_weld[a], _weld[b]), -1)
	if not cache.has(wkey):
		cache[wkey] = _weld_count
		_weld_count += 1
	_weld.append(cache[wkey])
	_on_plane[cache[wkey]] = true
	cache[key] = v
	return v


# --- 3. capping ---------------------------------------------------------------

## Edges of `list` that lie on the cut: weld pair -> [vertex, vertex, triangle].
func _plane_edges(list: PackedInt32Array, part: int) -> Dictionary:
	var out: Dictionary = {}
	for t: int in list:
		if _part[t] != part:
			continue
		var tri: PackedInt32Array = _tris[t]
		for k: int in 3:
			var a: int = _weld[tri[k]]
			var b: int = _weld[tri[(k + 1) % 3]]
			if a != b and _on_plane.has(a) and _on_plane.has(b):
				var key: Vector2i = Vector2i(mini(a, b), maxi(a, b))
				if out.has(key):
					out.erase(key)  # inside this part, not on its rim
				else:
					out[key] = [tri[k], tri[(k + 1) % 3], t]
	return out


func _cap(c: Cut, up: Dictionary, down: Dictionary, parent: int, child: int, shape: SeamShape, match_rim: bool = false) -> void:
	var next: Dictionary = {}
	var at: Dictionary = {}
	var infl: Dictionary = {}
	var normal: Vector3 = c.normal if shape == null else shape.normal
	for key: Vector2i in up:
		if not down.has(key):
			continue
		for e: Array in [up[key], down[key]]:
			for k: int in 2:
				var w: int = _weld[e[k]]
				if not at.has(w):
					at[w] = _pos[e[k]]
					infl[w] = {c.bone_a: 1.0 - c.weight_b, c.bone_b: c.weight_b}
					if shape != null:
						var loc: Array = shape.locate(at[w])
						infl[w] = shape.weights_at(loc)
						if match_rim and absf(loc[3] - loc[2]) < rim_match:
							at[w] = shape.on_ring(loc)
		for pair: Array in [[key.x, key.y], [key.y, key.x]]:
			if not next.has(pair[0]):
				next[pair[0]] = []
			next[pair[0]].append(pair[1])
	# Move every copy of a rim point, so the triangles next to the rim follow it.
	for v: int in _pos.size():
		if at.has(_weld[v]):
			_pos[v] = at[_weld[v]]
			_set_weights(v, infl[_weld[v]])
	var bx: Vector3 = normal.cross(Vector3.UP if absf(normal.y) < 0.9 else Vector3.RIGHT).normalized()
	var by: Vector3 = normal.cross(bx)
	var loops: Array[Dictionary] = []
	var closed: Array[PackedInt32Array] = []
	var open: Array[PackedInt32Array] = []
	var starts: Array = next.keys()
	# open ends first, so an open strip is walked from one end to the other
	starts.sort_custom(func(x: int, y: int) -> bool: return next[x].size() % 2 > next[y].size() % 2)
	for s: int in starts:
		while not next[s].is_empty():
			var ids: PackedInt32Array = PackedInt32Array([s])
			var cur: int = s
			while not next[cur].is_empty():
				var n: int = next[cur].pop_back()
				next[n].erase(cur)
				if n == s:
					cur = s
					break
				ids.append(n)
				cur = n
			if cur == s:
				closed.append(ids)
			else:
				open.append(ids)
	_join_strips(open, at)
	for list: Array[PackedInt32Array] in [closed, open]:
		for ids: PackedInt32Array in list:
			if ids.size() < 3:
				continue
			var length: float = 0.0
			var flat: PackedVector2Array = PackedVector2Array()
			for i: int in ids.size():
				var p: Vector3 = at[ids[i]]
				if i > 0:
					length += p.distance_to(at[ids[i - 1]])
				flat.append(Vector2((p - c.point).dot(bx), (p - c.point).dot(by)))
			if list == open and at[ids[-1]].distance_to(at[ids[0]]) > length * 0.8:
				continue  # a loose flap, nothing to seal
			var area: float = 0.0
			for i: int in flat.size():
				area += flat[i].cross(flat[(i + 1) % flat.size()])
			loops.append({ids = ids, flat = flat, area = absf(area) * 0.5})
	loops.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return x.area > y.area)
	var used: Array[PackedVector2Array] = []
	for l: Dictionary in loops:
		if l.area < 0.000001 or _inside_any(l.flat, used):
			continue  # an arm inside a sleeve: the sleeve's cap already covers it
		used.append(l.flat)
		var fan: PackedInt32Array = Geometry2D.triangulate_polygon(l.flat)
		var pts: PackedVector3Array = PackedVector3Array()
		var ids: PackedInt32Array = PackedInt32Array(l.ids)
		for id: int in ids:
			pts.append(at[id])
		if fan.is_empty():  # self-crossing outline: fall back to a fan from the middle
			var mid: Vector3 = Vector3.ZERO
			var blend: Dictionary = {}
			for p: Vector3 in pts:
				mid += p / pts.size()
			for id: int in l.ids:
				for b: int in infl[id]:
					blend[b] = blend.get(b, 0.0) + infl[id][b]
			infl[_weld_count] = blend
			for i: int in pts.size():
				fan.append_array([i, (i + 1) % pts.size(), pts.size()])
			pts.append(mid)
			ids.append(_weld_count)
			_weld_count += 1
		var keys: Dictionary = {}
		for i: int in l.ids.size():
			var a: int = l.ids[i]
			var b: int = l.ids[(i + 1) % l.ids.size()]
			keys[Vector2i(mini(a, b), maxi(a, b))] = true
		_add_cap(child, -normal, pts, ids, fan, up, keys, infl)
		_add_cap(parent, normal, pts, ids, fan, down, keys, infl)


## A mesh with small gaps in it leaves the rim in several strips, e.g. the front and the
## back of a waist. Joins two strips when their ends meet, or nearly.
static func _join_strips(open: Array[PackedInt32Array], at: Dictionary) -> void:
	var i: int = 0
	while i < open.size():
		var joined: bool = false
		for j: int in range(i + 1, open.size()):
			var a: PackedInt32Array = open[i]
			var b: PackedInt32Array = open[j].duplicate()
			var chord: float = minf(at[a[0]].distance_to(at[a[-1]]), at[b[0]].distance_to(at[b[-1]]))
			if at[a[-1]].distance_to(at[b[-1]]) + at[a[0]].distance_to(at[b[0]]) \
					< at[a[-1]].distance_to(at[b[0]]) + at[a[0]].distance_to(at[b[-1]]):
				b.reverse()
			if maxf(at[a[-1]].distance_to(at[b[0]]), at[a[0]].distance_to(at[b[-1]])) < chord * 0.3:
				a.append_array(b)
				open[i] = a
				open.remove_at(j)
				joined = true
				break
		if not joined:
			i += 1


static func _inside_any(flat: PackedVector2Array, used: Array[PackedVector2Array]) -> bool:
	for big: PackedVector2Array in used:
		var n: int = 0
		for p: Vector2 in flat:
			if Geometry2D.is_point_in_polygon(p, big):
				n += 1
		if n >= flat.size() * 0.8:
			return true
	return false


## Colours the cap like the triangles round its rim. POLYGON textures are flat
## swatches, so one UV taken from the middle of a triangle is one solid colour.
## The cap joins the working mesh, so a later cut that reaches it cuts it too.
func _add_cap(part: int, normal: Vector3, pts: PackedVector3Array, ids: PackedInt32Array, fan: PackedInt32Array,
		edges: Dictionary, keys: Dictionary, infl: Dictionary) -> void:
	var votes: Dictionary = {}
	var best: Array = []
	for key: Vector2i in keys:
		if not edges.has(key):
			continue
		var e: Array = edges[key]
		var tri: PackedInt32Array = _tris[e[2]]
		var u: Vector2 = (_uv[tri[0]] + _uv[tri[1]] + _uv[tri[2]]) / 3.0
		var k: Vector3i = Vector3i(roundi(u.x * 32.0), roundi(u.y * 32.0), tri[3])
		if not votes.has(k):
			votes[k] = [0.0, u, tri]
		votes[k][0] += _pos[e[0]].distance_to(_pos[e[1]])
		if best.is_empty() or votes[k][0] > best[0]:
			best = votes[k]
	var start: int = _pos.size()
	for i: int in pts.size():
		_pos.append(pts[i])
		_nrm.append(normal)
		_uv.append(best[1])
		_uv2.append(_uv2[best[2][0]])
		_col.append(_col[best[2][0]])
		_weld.append(ids[i])
		_bone.append_array([0, 0, 0, 0])
		_wt.append_array([0.0, 0.0, 0.0, 0.0])
		_set_weights(start + i, infl[ids[i]])
	for i: int in range(0, fan.size(), 3):
		var x: int = fan[i]
		var y: int = fan[i + 1]
		var z: int = fan[i + 2]
		if (pts[y] - pts[x]).cross(pts[z] - pts[x]).dot(normal) > 0.0:  # Godot's front faces are clockwise
			y = fan[i + 2]
			z = fan[i + 1]
		_tris.append(PackedInt32Array([start + x, start + y, start + z, best[2][3]]))
		_part.append(part)
	_cap_count[part] = _cap_count.get(part, 0) + 1


# --- output -------------------------------------------------------------------

func _build(src: MCCSource) -> Dictionary:
	var out: Dictionary = {}
	# Meshes that share a material become one surface.
	var same: PackedInt32Array = PackedInt32Array()
	for i: int in src.materials.size():
		same.append(i)
		for j: int in i:
			var a: Material = src.materials[i]
			var b: Material = src.materials[j]
			if a == b or (a != null and b != null and a.resource_path != "" and a.resource_path == b.resource_path):
				same[i] = j
				break
	var shade_at: PackedInt32Array = PackedInt32Array()
	for tri: PackedInt32Array in _tris:
		shade_at.append(MCCSkin.shade_of(self, src, tri, skin))
	var sores: Dictionary = MCCSkin.sore(self, src, shade_at, skin)
	var smooth: Array = MCCSkin.round_off(self, src, shade_at, sores, skin)
	for part: int in PARTS.size():
		if src.sidekick and not PARTS[part] in ["Head", "Headgear"]:
			continue  # the trimmings of the neck
		var by_surf: Dictionary = {}  # [material, shade of skin, or -1, or SORE_SKIN] -> triangles
		for t: int in _tris.size():
			if _part[t] == part:
				var s: Vector2i = Vector2i(same[_tris[t][3]], SORE_SKIN if sores.has(t) else shade_at[t])
				if not by_surf.has(s):
					by_surf[s] = PackedInt32Array()
				by_surf[s].append(t)
		if by_surf.is_empty():
			continue
		var mesh: ArrayMesh = ArrayMesh.new()
		var used: PackedInt32Array = _bones_moving(part)
		var slot_of: Dictionary = {}  # bone -> its place in the part's own skin
		for i: int in used.size():
			slot_of[used[i]] = i
		var count: int = 0
		var shades: Dictionary = {}
		var sore: PackedInt32Array = PackedInt32Array()
		for s: Vector2i in by_surf:
			var remap: Dictionary = {}
			var a: Dictionary = _blank()
			var points: PackedInt32Array = PackedInt32Array()
			for t: int in by_surf[s]:
				for k: int in 3:
					var v: int = _tris[t][k]
					if not remap.has(v):
						remap[v] = remap.size()
						points.append(_weld[v])
						a.v.append(_pos[v])
						a.n.append(_nrm[v])
						a.u.append(_uv[v])
						a.u2.append(_uv2[v])
						a.c.append(_col[v])
						for j: int in range(v * 4, v * 4 + 4):
							var on: bool = _counts(_wt[j])
							a.b.append(slot_of[_bone[j]] if on else 0)
							a.w.append(_wt[j] if on else 0.0)
					a.i.append(remap[v])
			_add_surface(mesh, a, src, src.materials[s.x], [] if s.y == -1 else [points] + smooth)
			if s.y == SORE_SKIN:
				sore.append(mesh.get_surface_count() - 1)
			if s.y >= 0:
				shades[mesh.get_surface_count() - 1] = MCCSkin.brightness_of(skin.shades[s.y], skin.colour)
			count += floori(a.i.size() / 3.0)
		mesh.set_meta(MCCLibrary.SKIN_META, ref.make_skin(used))
		if not shades.is_empty():
			mesh.set_meta(MCCSkin.META, shades)
			mesh.set_meta(MCCSkin.COLOUR, skin.colour)
		if not sore.is_empty():
			mesh.set_meta(MCCSkin.SORE, sore)
		out[PARTS[part]] = {mesh = mesh, tris = count, loops = _cap_count.get(part, 0)}
	return out


## Bones with any weight on a part, in skeleton order.
func _bones_moving(part: int) -> PackedInt32Array:
	var seen: Dictionary = {}
	for t: int in _tris.size():
		if _part[t] != part:
			continue
		for k: int in 3:
			var v: int = _tris[t][k]
			for j: int in range(v * 4, v * 4 + 4):
				if _counts(_wt[j]):
					seen[_bone[j]] = true
	var out: PackedInt32Array = PackedInt32Array(seen.keys())
	out.sort()
	return out


## Meshes store weights in 16 bits, so anything smaller than one step is no weight at all.
static func _counts(weight: float) -> bool:
	return roundi(weight * 65535.0) > 0


static func _blank() -> Dictionary:
	return {v = PackedVector3Array(), n = PackedVector3Array(), u = PackedVector2Array(), u2 = PackedVector2Array(),
		c = PackedColorArray(), b = PackedInt32Array(), w = PackedFloat32Array(), i = PackedInt32Array()}


static func _add_surface(mesh: ArrayMesh, a: Dictionary, src: MCCSource, mat: Material, skin_map: Array) -> void:
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = a.v
	arr[Mesh.ARRAY_NORMAL] = a.n
	arr[Mesh.ARRAY_TEX_UV] = a.u
	if src.has_uv2:
		arr[Mesh.ARRAY_TEX_UV2] = a.u2
	if src.has_col:
		arr[Mesh.ARRAY_COLOR] = a.c
	arr[Mesh.ARRAY_BONES] = a.b
	arr[Mesh.ARRAY_WEIGHTS] = a.w
	arr[Mesh.ARRAY_INDEX] = a.i
	if mat is BaseMaterial3D and mat.normal_enabled:
		var st: SurfaceTool = SurfaceTool.new()
		st.create_from_arrays(arr)
		st.generate_tangents()
		arr[Mesh.ARRAY_TANGENT] = st.commit_to_arrays()[Mesh.ARRAY_TANGENT]
	var flags: int = 0
	if not skin_map.is_empty():
		MCCSkin.add_mapping(arr, skin_map[0], skin_map[1], skin_map[2])
		flags = MCCSkin.MAP_FORMAT
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, flags)
	mesh.surface_set_material(mesh.get_surface_count() - 1, mat)
