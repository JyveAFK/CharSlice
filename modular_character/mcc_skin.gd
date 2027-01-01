class_name MCCSkin
extends RefCounted
## Finds which triangles are bare skin, so that it can take another colour.
##
## Characters are painted from flat patches of a texture, so skin is a colour that covers
## much of the head and, as a rule, turns up again on the hands, neck or arms. Some have
## a darker shade or two of it as well. Skin is stored as surfaces of its own, one per shade.

const META: StringName = &"skin_shades"  ## on a mesh: surface -> how bright it is beside the skin colour
const COLOUR: StringName = &"skin_colour"  ## on a mesh: the skin colour it was painted with
const SORE: StringName = &"sore_skin"  ## on a mesh: its surfaces of discoloured skin, which keep their colour but can take a material
const MAP_FORMAT: int = Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT \
	| Mesh.ARRAY_CUSTOM_RGB_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT
const SMALL_PATCH: int = 30    ## triangles; a larger patch that isn't bruised is taken for clothing
const BRUISE: Color = Color("2e2d3f")  ## what the discoloured limbs of POLYGON mutants fade into
const STAIN: Color = Color("714e13")   ## the ochre on their fingers and soles
const SAME: float = 0.03      ## how far apart two samples of one patch may be
const STEP: float = 0.25      ## how far apart two neighbouring patches of a fade may be
const SHADE: float = 0.15     ## how far a shade may stray from a darker or lighter skin colour, as a share of it
const SMALL: float = 0.05     ## shades covering less of the head than this are left alone
const BARE: Array = ["HEAD", "NOSE", "EARL", "EARR"]  ## Sidekick pieces that are skin


## Returns {colour: Color, shades: Array[Color]} for a prepared character, or {} if it has
## no texture or nothing that looks like skin.
static func learn(s: MCCSlicer, src: MCCSource) -> Dictionary:
	var on_head: Dictionary = {}  # colour -> area
	var elsewhere: Dictionary = {}
	for tri: PackedInt32Array in s._tris:
		if not _may_be_skin(src, tri):
			continue
		var into: Dictionary = on_head if _on_head(s, tri[0]) else elsewhere
		var area: float = (s._pos[tri[1]] - s._pos[tri[0]]).cross(s._pos[tri[2]] - s._pos[tri[0]]).length()
		for c: Color in _samples(s, src, tri):
			into[c] = into.get(c, 0.0) + area
	on_head = _merge(on_head)
	elsewhere = _merge(elsewhere)
	if on_head.is_empty():
		return {}
	var most: float = on_head.values().max()
	var skin: Color = Color(0, 0, 0, 0)
	var best: float = -1.0
	for c: Color in on_head:
		if on_head[c] < most * 0.5:
			continue
		# Hair can cover as much of a head as the face does, but isn't found on the arms.
		var score: float = on_head[c] * 0.01
		for o: Color in elsewhere:
			if _gap(c, o) < SAME:
				score += elsewhere[o]
		if score > best:
			best = score
			skin = c
	var shades: Array[Color] = [skin]
	for c: Color in on_head:
		if c != skin and (src.sidekick or on_head[c] >= on_head[skin] * SMALL) and _is_shade(c, skin):
			shades.append(c)
	return {colour = skin, shades = shades}


## Which shade of the skin a working triangle is painted with, or -1. One that fades from
## one shade into another counts as the shade nearest its average.
static func shade_of(s: MCCSlicer, src: MCCSource, tri: PackedInt32Array, skin: Dictionary) -> int:
	if skin.is_empty() or not _may_be_skin(src, tri):
		return -1
	var samples: Array[Color] = _samples(s, src, tri)
	var mean: Color = Color(0, 0, 0, 0)
	for c: Color in samples:
		if not skin.shades.any(func(o: Color) -> bool: return _gap(c, o) < SAME):
			return -1
		mean += c / samples.size()
	var best: int = -1
	for i: int in skin.shades.size() if not samples.is_empty() else 0:
		if best < 0 or _gap(mean, skin.shades[i]) < _gap(mean, skin.shades[best]):
			best = i
	return best


## Working triangles of discoloured skin: those that fade step by step from the skin into
## a bruise. Clothing that happens to have a colour in between never gets that dark.
static func sore(s: MCCSlicer, src: MCCSource, shades: PackedInt32Array, skin: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	if skin.is_empty() or src.sidekick:
		return out
	var colour: Dictionary = {}  # triangle on the way from skin to bruise -> its colour
	var beside: Dictionary = {}  # welded point -> triangles
	for t: int in s._tris.size():
		var samples: Array[Color] = _samples(s, src, s._tris[t])
		if samples.is_empty():
			continue
		if shades[t] >= 0 or _fades(samples[0], skin.shades):
			colour[t] = samples[0]
			for k: int in 3:
				var w: int = s._weld[s._tris[t][k]]
				if not beside.has(w):
					beside[w] = PackedInt32Array()
				beside[w].append(t)
	var seen: Dictionary = {}
	var plain: Array[PackedInt32Array] = []
	for first: int in colour:
		if shades[first] >= 0 or seen.has(first):
			continue
		var patch: PackedInt32Array = PackedInt32Array([first])
		seen[first] = true
		var dark: int = 0
		var beside_skin: bool = false
		var i: int = 0
		while i < patch.size():
			var t: int = patch[i]
			i += 1
			if _gap(colour[t], BRUISE) < 0.06:
				dark += 1
			for k: int in 3:
				for o: int in beside[s._weld[s._tris[t][k]]]:
					if shades[o] >= 0:
						beside_skin = true
					elif not seen.has(o) and _gap(colour[t], colour[o]) < STEP:
						seen[o] = true
						patch.append(o)
		# Dark boots are one colour all over; a bruise has every step in between.
		if dark >= patch.size() * 0.1 and dark <= patch.size() * 0.9:
			for t: int in patch:
				out[t] = true
		elif beside_skin and patch.size() <= SMALL_PATCH:
			plain.append(patch)
	if out.is_empty():
		return out
	for patch: PackedInt32Array in plain:  # milder marks, only on a character that has bruises
		for t: int in patch:
			out[t] = true
	for t: int in s._tris.size():
		var samples: Array[Color] = _samples(s, src, s._tris[t])
		if shades[t] >= 0 or samples.is_empty():
			continue
		if _gap(samples[0], STAIN) < SAME or _on_limb(s, s._tris[t][0]) \
				and samples.any(func(c: Color) -> bool: return _fades(c, [STAIN])):
			out[t] = true
	return out


static func _on_limb(s: MCCSlicer, v: int) -> bool:
	for role: String in ["lowerarm_l", "lowerarm_r", "foot_l", "foot_r"]:
		var w: float = 0.0
		for k: int in range(v * 4, v * 4 + 4):
			if s.ref.is_under(s._bone[k], s.ref.bone_of[role]):
				w += s._wt[k]
		if w > 0.5:
			return true
	return false


static func _fades(c: Color, shades: Array[Color]) -> bool:
	for from: Color in shades:
		for i: int in 11:
			if _gap(c, from.lerp(BRUISE, i * 0.1)) < 0.06:
				return true
	return false


## Adds what a skin material needs to the arrays of a skin surface. CUSTOM0 is each point's
## place on the resting character, which is the same on both sides of a cut and doesn't
## change as the character moves, and how dark it was painted. CUSTOM1 is a normal rounded
## over the whole skin (see rounded_copy).
static func add_mapping(arr: Array, points: PackedInt32Array, rounded: PackedVector3Array, dark: PackedFloat32Array) -> void:
	var place: PackedFloat32Array = PackedFloat32Array()
	var turn: PackedFloat32Array = PackedFloat32Array()
	for i: int in points.size():
		var p: Vector3 = arr[Mesh.ARRAY_VERTEX][i]
		var n: Vector3 = arr[Mesh.ARRAY_NORMAL][i]
		var r: Vector3 = rounded[points[i]].normalized()
		if r.dot(n) < 0.3:  # a cap, or too sharp an edge to round
			r = n
		place.append_array([p.x, p.y, p.z, dark[points[i]]])
		turn.append_array([r.x, r.y, r.z])
	arr[Mesh.ARRAY_CUSTOM0] = place
	arr[Mesh.ARRAY_CUSTOM1] = turn


## A part whose skin is lit as if it were rounder, by an amount from 0 to 1. Its shape stays.
static func rounded_copy(from: Mesh, amount: float) -> ArrayMesh:
	var out: ArrayMesh = ArrayMesh.new()
	for s: int in from.get_surface_count():
		var arr: Array = from.surface_get_arrays(s)
		if arr[Mesh.ARRAY_CUSTOM1] != null:
			var nrm: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
			var to: PackedFloat32Array = arr[Mesh.ARRAY_CUSTOM1]
			for i: int in nrm.size():
				nrm[i] = nrm[i].lerp(Vector3(to[i * 3], to[i * 3 + 1], to[i * 3 + 2]), amount).normalized()
			arr[Mesh.ARRAY_NORMAL] = nrm
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, MAP_FORMAT if arr[Mesh.ARRAY_CUSTOM1] != null else 0)
		out.surface_set_material(s, from.surface_get_material(s))
	for key: StringName in from.get_meta_list():
		out.set_meta(key, from.get_meta(key))
	return out


## [rounded normal, brightness beside the skin colour] per welded point, over all the skin.
static func round_off(s: MCCSlicer, src: MCCSource, shades: PackedInt32Array, sores: Dictionary, skin: Dictionary) -> Array:
	var rounded: PackedVector3Array = PackedVector3Array()
	rounded.resize(s._weld_count)
	var dark: PackedFloat32Array = PackedFloat32Array()
	dark.resize(s._weld_count)
	var total: PackedFloat32Array = dark.duplicate()
	for t: int in s._tris.size():
		if shades[t] < 0 and not sores.has(t):
			continue
		var tri: PackedInt32Array = s._tris[t]
		var c: Color = skin.shades[shades[t]] if shades[t] >= 0 else _samples(s, src, tri)[0]
		var n: Vector3 = (s._pos[tri[2]] - s._pos[tri[0]]).cross(s._pos[tri[1]] - s._pos[tri[0]]).normalized()
		for k: int in 3:
			var here: Vector3 = s._pos[tri[k]]
			var wide: float = (s._pos[tri[(k + 1) % 3]] - here).angle_to(s._pos[tri[(k + 2) % 3]] - here)
			var w: int = s._weld[tri[k]]
			rounded[w] += n * wide  # the two caps of a cut cancel out
			dark[w] += brightness_of(c, skin.colour) * wide
			total[w] += wide
	for w: int in dark.size():
		dark[w] = dark[w] / total[w] if total[w] > 0.0 else 1.0
	return [rounded, dark]


static func _may_be_skin(src: MCCSource, tri: PackedInt32Array) -> bool:
	return src.pieces[tri[3]] == "" or src.pieces[tri[3]] in BARE


## The texture's colour in the middle of a triangle and near each corner.
static func _samples(s: MCCSlicer, src: MCCSource, tri: PackedInt32Array) -> Array[Color]:
	var out: Array[Color] = []
	var im: Image = MCCColours._image(MCCColours.texture_of(src.materials[tri[3]]), s.images)
	if im == null:
		return out
	var mid: Vector2 = (s._uv[tri[0]] + s._uv[tri[1]] + s._uv[tri[2]]) / 3.0
	out.append(MCCColours._pixel(im, mid))
	for k: int in 3:
		out.append(MCCColours._pixel(im, mid.lerp(s._uv[tri[k]], 0.8)))
	return out


## The colour a surface gets when the skin is changed to `to`.
static func tinted(to: Color, brightness: float) -> Color:
	return Color(minf(to.r * brightness, 1.0), minf(to.g * brightness, 1.0), minf(to.b * brightness, 1.0))


static func brightness_of(shade: Color, skin: Color) -> float:
	return (shade.r + shade.g + shade.b) / maxf(skin.r + skin.g + skin.b, 0.01)


static func _is_shade(c: Color, skin: Color) -> bool:
	var k: float = brightness_of(c, skin)
	return k > 0.5 and k < 1.5 and _gap(c, Color(skin.r * k, skin.g * k, skin.b * k)) < SHADE * k * maxf(skin.r, maxf(skin.g, skin.b))


static func _gap(a: Color, b: Color) -> float:
	return maxf(maxf(absf(a.r - b.r), absf(a.g - b.g)), absf(a.b - b.b))


## Adds up samples of one patch that differ only by compression or filtering.
static func _merge(areas: Dictionary) -> Dictionary:
	var order: Array = areas.keys()
	order.sort_custom(func(x: Color, y: Color) -> bool: return areas[x] > areas[y])
	var out: Dictionary = {}
	for c: Color in order:
		var into: Color = c
		for o: Color in out:
			if _gap(c, o) < SAME:
				into = o
				break
		out[into] = out.get(into, 0.0) + areas[c]
	return out


static func _on_head(s: MCCSlicer, v: int) -> bool:
	var w: float = 0.0
	for k: int in range(v * 4, v * 4 + 4):
		if s.ref.is_under(s._bone[k], s.ref.bone_of["head"]):
			w += s._wt[k]
	return w > 0.5
