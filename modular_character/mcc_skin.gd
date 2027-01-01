class_name MCCSkin
extends RefCounted
## Finds which triangles are bare skin, so that it can take another colour.
##
## Characters are painted from flat patches of a texture, so skin is a colour that covers
## much of the head and, as a rule, turns up again on the hands, neck or arms. Some have
## a darker shade or two of it as well. Skin is stored as surfaces of its own, one per shade.

const META: StringName = &"skin_shades"  ## on a mesh: surface -> how bright it is beside the skin colour
const COLOUR: StringName = &"skin_colour"  ## on a mesh: the skin colour it was painted with
const SAME: float = 0.03      ## how far apart two samples of one patch may be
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
