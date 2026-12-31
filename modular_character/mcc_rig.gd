class_name MCCRig
extends RefCounted
## A skeleton at rest, in world space and metres, with each bone's role worked out.
##
## Roles come from the shape of the hierarchy (hand -> forearm -> upper arm) more
## than from names. POLYGON rigs call the upper arm "Shoulder_L", most other rigs
## use that word for the collar bone, so names alone would get it wrong.

const FINGERS: Array = ["thumb", "index", "middle", "ring", "pinky"]

var names: PackedStringArray
var parents: PackedInt32Array
var rests: Array[Transform3D] = []      ## local rests, scale already baked in
var node_xform: Transform3D = Transform3D.IDENTITY  ## rotation and position of the Skeleton3D node
var world: Array[Transform3D] = []      ## rest of each bone in world space
var role_of: Dictionary = {}            ## bone index -> role
var bone_of: Dictionary = {}            ## role -> bone index
var spine: PackedInt32Array             ## from just above the hips to the chest
var error: String = ""


static func from_skeleton(sk: Skeleton3D, root: Node) -> MCCRig:
	var rig: MCCRig = MCCRig.new()
	var full: Transform3D = Transform3D.IDENTITY
	var n: Node = sk
	while n != null:
		if n is Node3D:
			full = n.transform * full
		if n == root:
			break
		n = n.get_parent()
	var s: Vector3 = full.basis.get_scale().abs()
	rig.node_xform = Transform3D(full.basis.orthonormalized(), full.origin)
	for i: int in sk.get_bone_count():
		rig.names.append(sk.get_bone_name(i))
		rig.parents.append(sk.get_bone_parent(i))
		var r: Transform3D = sk.get_bone_rest(i)
		r.origin *= s
		rig.rests.append(r)
	rig.setup()
	return rig


func setup() -> void:
	world.resize(names.size())
	var done: Dictionary = {}
	for i: int in names.size():
		_world(i, done)
	_find_roles()


func _world(i: int, done: Dictionary) -> Transform3D:
	if not done.has(i):
		var p: int = parents[i]
		world[i] = (node_xform if p < 0 else _world(p, done)) * rests[i]
		done[i] = true
	return world[i]


func has(role: String) -> bool:
	return bone_of.has(role)


func pos(role: String) -> Vector3:
	return world[bone_of[role]].origin


func is_under(bone: int, ancestor: int) -> bool:
	while bone >= 0:
		if bone == ancestor:
			return true
		bone = parents[bone]
	return false


## The bone itself or the closest ancestor that has a role; -1 if there is none.
func nearest_with_role(bone: int) -> int:
	while bone >= 0 and not role_of.has(bone):
		bone = parents[bone]
	return bone


func make_skeleton() -> Skeleton3D:
	var sk: Skeleton3D = Skeleton3D.new()
	sk.name = "Skeleton3D"
	for i: int in names.size():
		sk.add_bone(names[i])
	for i: int in names.size():
		sk.set_bone_parent(i, parents[i])
		sk.set_bone_rest(i, rests[i])
	sk.reset_bone_poses()
	sk.transform = node_xform
	return sk


## Binds every bone, or only the ones given, in that order.
func make_skin(only: PackedInt32Array = PackedInt32Array()) -> Skin:
	var skin: Skin = Skin.new()
	for i: int in (PackedInt32Array(range(names.size())) if only.is_empty() else only):
		skin.add_named_bind(names[i], world[i].affine_inverse())
	return skin


## A copy of a skin with the bones it leaves out added at the end, so weights still fit.
func with_all_bones(part: Skin) -> Skin:
	var out: Skin = part.duplicate()
	var listed: Dictionary = {}
	for i: int in part.get_bind_count():
		listed[String(part.get_bind_name(i))] = true
	for i: int in names.size():
		if not listed.has(names[i]):
			out.add_named_bind(names[i], world[i].affine_inverse())
	return out


# --- role detection ---------------------------------------------------------

func _set_role(bone: int, role: String) -> void:
	if bone >= 0 and not role_of.has(bone) and not bone_of.has(role):
		role_of[bone] = role
		bone_of[role] = bone


func _depth(b: int) -> int:
	var d: int = 0
	while parents[b] >= 0:
		b = parents[b]
		d += 1
	return d


static func _rx(p: String) -> RegEx:
	return RegEx.create_from_string(p)


## Shallowest bone whose name contains one of the words, on the given side.
func _find(words: Array, side: String, deny: String) -> int:
	var no: RegEx = _rx(deny + "|(^|[^a-z])ik([^a-z]|$)|twist|socket|attach|prop|weapon|slot|_end|nub")
	var is_left: RegEx = _rx("left|(^|[^a-z])l([^a-z]|$)|_l\\d*$")
	var is_right: RegEx = _rx("right|(^|[^a-z])r([^a-z]|$)|_r\\d*$")
	for word: String in words:
		var best: int = -1
		for i: int in names.size():
			var n: String = names[i].to_lower()
			if not n.contains(word) or no.search(n) != null:
				continue
			if side != "":
				var l: bool = is_left.search(n) != null
				var r: bool = is_right.search(n) != null
				if l == r:  # name does not say: the character's left is +X
					l = world[i].origin.x > 0.0
				if l != (side == "l"):
					continue
			if best < 0 or _depth(i) < _depth(best):
				best = i
		if best >= 0:
			return best
	return -1


## Bones from `bone` (excluded) up to where the left and right sides meet.
func _own_chain(bone: int, other: int) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	var skip: RegEx = _rx("twist|roll|corrective|helper")
	var b: int = parents[bone]
	while b >= 0 and not is_under(other, b):
		if skip.search(names[b].to_lower()) == null:
			out.append(b)
		b = parents[b]
	return out


func _meet(a: int, b: int) -> int:
	while a >= 0 and not is_under(b, a):
		a = parents[a]
	return a


func _find_roles() -> void:
	var not_hand: String = "thumb|index|middle|ring|pinky|finger|hold"
	var hand: Dictionary = {}
	var foot: Dictionary = {}
	for s: String in ["l", "r"]:
		hand[s] = _find(["hand", "wrist"], s, not_hand)
		foot[s] = _find(["ankle", "foot"], s, "toe|ball|roll")
	var head: int = _find(["head"], "", "top|helmet|headset|gear")
	var missing: PackedStringArray = PackedStringArray()
	for pair: Array in [["left hand", hand.l], ["right hand", hand.r], ["left foot", foot.l], ["right foot", foot.r], ["head", head]]:
		if pair[1] < 0:
			missing.append(pair[0])
	if not missing.is_empty():
		error = "couldn't find these bones: " + ", ".join(missing)
		return
	var hips: int = _meet(foot.l, foot.r)
	var chest: int = _meet(hand.l, hand.r)
	if hips < 0 or chest < 0 or hips == chest:
		error = "couldn't tell the hips from the chest"
		return
	for s: String in ["l", "r"]:
		var o: String = "r" if s == "l" else "l"
		var arm: PackedInt32Array = _own_chain(hand[s], hand[o])
		var leg: PackedInt32Array = _own_chain(foot[s], foot[o])
		if arm.size() < 2 or leg.size() < 2:
			error = "an arm or leg has fewer bones than expected"
			return
		_set_role(hand[s], "hand_" + s)
		_set_role(arm[0], "lowerarm_" + s)
		_set_role(arm[1], "upperarm_" + s)
		if arm.size() > 2:
			_set_role(arm[2], "clavicle_" + s)
		_set_role(foot[s], "foot_" + s)
		_set_role(leg[0], "lowerleg_" + s)
		_set_role(leg[1], "upperleg_" + s)
		_find_fingers(hand[s], s)
		for i: int in names.size():
			if parents[i] == foot[s]:
				_set_role(i, "toe_" + s)
				break
	_set_role(head, "head")
	var neck: int = -1
	var b: int = parents[head]
	while b >= 0 and not is_under(hand.l, b):
		neck = b
		b = parents[b]
	if neck >= 0:
		_set_role(neck, "neck")
	_set_role(hips, "hips")
	b = chest
	while b >= 0 and b != hips and not is_under(hips, b):
		spine.insert(0, b)
		b = parents[b]
	if spine.is_empty():
		error = "couldn't find a spine"
		return
	for i: int in spine.size():
		_set_role(spine[i], "spine%d" % i)


func _find_fingers(hand: int, s: String) -> void:
	var extra: RegEx = _rx("thumb|index|middle|ring|pinky|little|finger")
	for i: int in names.size():
		if i == hand or not is_under(i, hand):
			continue
		var n: String = names[i].to_lower()
		var m: RegExMatch = extra.search(n)
		if m == null:
			continue
		var kind: String = m.get_string()
		if kind == "finger":
			kind = "middle"
		elif kind == "little":
			kind = "pinky"
		_set_role(i, "%s%d_%s" % [kind, _depth(i) - _depth(hand), s])
