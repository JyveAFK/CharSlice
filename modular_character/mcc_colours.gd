class_name MCCColours
extends RefCounted
## Reads the colours a character is painted with and finds where they change: the top
## of a belt, the end of a trouser leg, the top of a boot.
##
## POLYGON characters take their colours from flat patches of a shared texture, so each
## triangle is one colour and clothing ends exactly along mesh edges.

const DIFFERENT: float = 0.10   ## how far apart two colours must be to count as two materials
const PLAIN: float = 5.0        ## how much longer an edge counts when its two sides match
const MOSTLY: float = 0.8       ## share of a ring that must follow a change of colour
const REACH: float = 0.1        ## metres either side of the joint to look in
const MAX_SLIDE: float = 0.07   ## metres; clothing that ends further off than this is left alone
const MAX_SPREAD: float = 0.1   ## metres; rings that wander up and down more than this are too ragged
const FADE: float = 0.17        ## metres over which the mesh beside a moved ring gives way
const BAND: float = 0.065       ## metres; two rings closer than this are the edges of one belt or strap
const JOINTS: Array = ["waist", "knee"]  ## arms and necks line up better by shape
const SPACING: float = 0.02     ## metres between the heights that are searched


## One closed ring of mesh edges that goes round the body or a leg.
class Ring:
	var ids: PackedInt32Array = PackedInt32Array()    ## welded points, in order
	var height: float = 0.0     ## metres from the cut along its normal, averaged round the ring
	var spread: float = 0.0     ## metres between its lowest and highest point
	var under: bool = false     ## the lower edge of a band whose upper edge is also a ring
	var clear: float = 0.0      ## share of its length that runs along a change of colour


## Works out the height at which most characters' clothing ends at each joint. Returns
## {joint: {shift, shared, of}}; shift is in metres from the slider's cut, along it.
static func learn(slicer: MCCSlicer, sources: Array) -> Dictionary:
	var options: Dictionary = {}  # joint -> one list of rings per character and side
	slicer.levels = {}
	for src: MCCSource in sources:
		slicer.prepare(src)
		var found: Dictionary = find(slicer, src)
		for c: MCCSlicer.Cut in slicer.cuts():
			if not found.has(c.key):
				continue
			if not options.has(c.name):
				options[c.name] = []
			options[c.name].append(found[c.key])
	var out: Dictionary = {}
	for joint: String in options:
		var best: float = 0.0
		var best_cost: float = INF
		for mm: int in range(-80, 81, 5):
			var shift: float = mm * 0.001
			var cost: float = absf(shift) * 0.1 * options[joint].size()
			for list: Array[Ring] in options[joint]:
				var ring: Ring = choose(list, shift)
				cost += MAX_SLIDE if ring == null else minf(_cost(ring, shift), MAX_SLIDE)
			if cost < best_cost:
				best_cost = cost
				best = shift
		var got: int = 0  # characters with a usable ring, on either leg
		for src: MCCSource in sources:
			for key: String in src.colour_rings:
				if key.begins_with(joint) and choose(src.colour_rings[key], best) != null:
					got += 1
					break
		if got > 0 and got >= sources.size() * 0.2:
			out[joint] = {shift = best, shared = got, of = sources.size()}
	return out


## The usable rings of a prepared character at each joint, by cut key. Kept on the
## source, since learning and cutting both need them.
static func find(s: MCCSlicer, src: MCCSource) -> Dictionary:
	if src.colour_rings.is_empty():
		var colours: PackedVector3Array = paint(s, src, s.images)
		var levels: Dictionary = s.levels
		s.levels = {}  # rings are measured from the slider's cut, not the learned one
		for c: MCCSlicer.Cut in s.cuts():
			if c.name in JOINTS:
				var good: Array[Ring] = []
				for r: Ring in (rings(s, c, colours, REACH) if not colours.is_empty() else [] as Array[Ring]):
					if r.clear >= MOSTLY and r.spread <= MAX_SPREAD:
						good.append(r)
				for r: Ring in good:
					for o: Ring in good:
						r.under = r.under or (r.height - o.height > 0.015 and r.height - o.height < BAND)
				src.colour_rings[c.key] = good
		s.levels = levels
	return src.colour_rings


## The ring to cut along when the shared level is `shift`, or null if none is near.
static func choose(list: Array[Ring], shift: float) -> Ring:
	var best: Ring = null
	for r: Ring in list:
		if absf(r.height - shift) <= MAX_SLIDE and (best == null or _cost(r, shift) < _cost(best, shift)):
			best = r
	return best


## Distance to the level. The lower edge of a band costs extra, so that belts, straps
## and boot cuffs stay in one piece on the part below.
static func _cost(r: Ring, shift: float) -> float:
	return absf(r.height - shift) + (0.05 if r.under else 0.0) + (1.0 - r.clear) * 0.15 + r.spread * 0.1


## The colour of every working triangle, as a point in a space where distance is roughly
## how different two colours look. Empty if the character has no texture.
static func paint(s: MCCSlicer, src: MCCSource, images: Dictionary) -> PackedVector3Array:
	var flat: Array[Color] = []
	var image: Array[Image] = []
	var any: bool = false
	for m: Material in src.materials:
		var im: Image = null
		var tint: Color = Color.WHITE
		if m is BaseMaterial3D:
			tint = m.albedo_color
		im = _image(texture_of(m), images)
		any = any or im != null
		image.append(im)
		flat.append(tint)
	var out: PackedVector3Array = PackedVector3Array()
	if not any:
		return out
	for tri: PackedInt32Array in s._tris:
		var im: Image = image[tri[3]]
		var c: Color = flat[tri[3]]
		if im != null:
			var sum: Color = Color(0, 0, 0, 0)
			var mid: Vector2 = (s._uv[tri[0]] + s._uv[tri[1]] + s._uv[tri[2]]) / 3.0
			for k: int in 3:  # three spots inside the triangle, so a pattern gives its average
				sum += _pixel(im, mid.lerp(s._uv[tri[k]], 0.5)) / 3.0
			c *= sum
		out.append(_look(c))
	return out


## The texture that colours a material. Shader materials don't say which one that is, so
## take the one whose name sounds like it, or else the first.
static func texture_of(m: Material) -> Texture2D:
	if m is BaseMaterial3D:
		return m.albedo_texture
	var first: Texture2D = null
	if m is ShaderMaterial and m.shader != null:
		for u: Dictionary in m.shader.get_shader_uniform_list():
			var tex: Texture2D = m.get_shader_parameter(u.name) as Texture2D
			if tex == null:
				continue
			for word: String in ["albedo", "base", "diffuse", "colo"]:
				if String(u.name).to_lower().contains(word):
					return tex
			if first == null:
				first = tex
	return first


static func _image(tex: Texture2D, images: Dictionary) -> Image:
	if tex == null:
		return null
	if not images.has(tex):
		var im: Image = tex.get_image()
		if im != null and im.is_compressed():
			im = im.duplicate()
			if im.decompress() != OK:
				im = null
		images[tex] = null if im == null or im.is_empty() else im
	return images[tex]


static func _pixel(im: Image, uv: Vector2) -> Color:
	var w: int = im.get_width()
	var h: int = im.get_height()
	return im.get_pixel(clampi(floori(fposmod(uv.x, 1.0) * w), 0, w - 1), clampi(floori(fposmod(uv.y, 1.0) * h), 0, h - 1))


## Oklab, with lightness counting for less: folds and shadows are painted as darker
## patches of the same cloth and shouldn't look like a new material.
static func _look(c: Color) -> Vector3:
	var k: Color = c.srgb_to_linear()
	var l: float = pow(maxf(0.4122 * k.r + 0.5363 * k.g + 0.0514 * k.b, 0.0), 1.0 / 3.0)
	var m: float = pow(maxf(0.2119 * k.r + 0.6807 * k.g + 0.1074 * k.b, 0.0), 1.0 / 3.0)
	var s: float = pow(maxf(0.0883 * k.r + 0.2817 * k.g + 0.6300 * k.b, 0.0), 1.0 / 3.0)
	return Vector3((0.2105 * l + 0.7936 * m - 0.0041 * s) * 0.6,
		(1.9780 * l - 2.4286 * m + 0.4506 * s) * 1.6, (0.0259 * l + 0.7828 * m - 0.8087 * s) * 1.6)


## Every ring near a cut that mostly follows a change of colour, lowest height first.
static func rings(s: MCCSlicer, c: MCCSlicer.Cut, colours: PackedVector3Array, reach: float) -> Array[Ring]:
	var out: Array[Ring] = []
	var bx: Vector3 = c.normal.cross(Vector3.UP if absf(c.normal.y) < 0.9 else Vector3.RIGHT).normalized()
	var by: Vector3 = c.normal.cross(bx)
	var sides: Dictionary = {}  # welded edge -> triangles beside it
	var at: Dictionary = {}
	for t: int in s._tris.size():
		var tri: PackedInt32Array = s._tris[t]
		for k: int in 3:
			var a: int = tri[k]
			var b: int = tri[(k + 1) % 3]
			if not (_near(s._pos[a], c, reach) and _near(s._pos[b], c, reach)):
				continue
			var key: Vector2i = Vector2i(mini(s._weld[a], s._weld[b]), maxi(s._weld[a], s._weld[b]))
			at[s._weld[a]] = s._pos[a] - c.point
			at[s._weld[b]] = s._pos[b] - c.point
			if not sides.has(key):
				sides[key] = PackedInt32Array()
			sides[key].append(t)
	var angle: Dictionary = {}
	for w: int in at:
		angle[w] = atan2(at[w].dot(by), at[w].dot(bx))
	var edges: Array = []
	var clear: Dictionary = {}
	for e: Vector2i in sides:
		var contrast: float = 0.0
		for i: int in range(1, sides[e].size()):
			contrast = maxf(contrast, colours[sides[e][0]].distance_to(colours[sides[e][i]]))
		clear[e] = contrast > DIFFERENT
		var turn: float = angle[e.y] - angle[e.x]
		var wrap: int = -1 if turn > PI else (1 if turn < -PI else 0)
		edges.append([e, wrap, at[e.x].distance_to(at[e.y]) * (1.0 if clear[e] else PLAIN),
			(at[e.x].dot(c.normal) + at[e.y].dot(c.normal)) * 0.5])
	var found: Dictionary = {}
	var steps: int = floori(reach / SPACING)
	for step: int in range(-steps, steps + 1):
		var links: Dictionary = {}
		var nearest: Dictionary = {}
		for e: Array in edges:
			if absf(e[3] - step * SPACING) > 0.08:
				continue
			var off: float = (e[3] - step * SPACING) / 0.03
			var cost: float = e[2] * (1.0 + off * off)
			for l: Array in [[e[0].x, e[0].y, e[1]], [e[0].y, e[0].x, -e[1]]]:
				if not links.has(l[0]):
					links[l[0]] = []
				links[l[0]].append([l[1], l[2], cost])
			if e[1] != 0:
				nearest[e[0].x] = minf(nearest.get(e[0].x, INF), cost)
		var best: PackedInt32Array = PackedInt32Array()
		var best_cost: float = INF
		var starts: Array = nearest.keys()  # likely ones first, so the rest give up sooner
		starts.sort_custom(func(x: int, y: int) -> bool: return nearest[x] < nearest[y])
		for i: int in starts:
			var got: Array = MCCSeams._walk(links, i, best_cost)
			if not got.is_empty():
				best = got[0]
				best_cost = got[1]
		if best.size() < 4:
			continue
		var ring: Ring = Ring.new()
		ring.ids = best
		var length: float = 0.0
		var on: float = 0.0
		var low: float = INF
		var high: float = -INF
		for i: int in best.size():
			var a: int = best[i]
			var b: int = best[(i + 1) % best.size()]
			var d: float = at[a].distance_to(at[b])
			var h: float = at[a].dot(c.normal)
			length += d
			ring.height += d * (h + at[b].dot(c.normal)) * 0.5
			on += d if clear[Vector2i(mini(a, b), maxi(a, b))] else 0.0
			low = minf(low, h)
			high = maxf(high, h)
		ring.height /= length
		ring.spread = high - low
		ring.clear = on / length
		var name: PackedInt32Array = best.duplicate()
		name.sort()
		if not found.has(name):
			found[name] = true
			out.append(ring)
	out.sort_custom(func(x: Ring, y: Ring) -> bool: return x.height < y.height)
	return out


static func _near(p: Vector3, c: MCCSlicer.Cut, reach: float) -> bool:
	var d: Vector3 = p - c.point
	var h: float = d.dot(c.normal)
	return absf(h) < reach * 1.4 and (d - c.normal * h).length() < c.reach_out
