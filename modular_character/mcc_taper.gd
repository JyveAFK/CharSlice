class_name MCCTaper
extends RefCounted
## Brings the two sides of a join to one size. Every character's outline at the cut is
## measured, the middle one becomes the shared outline, and each mesh is drawn in or let
## out towards it close to the cut.

const STEPS: int = 48           ## directions round the bone in which an outline is measured
const LENGTH: float = 0.1       ## metres above and below the cut over which the change fades
const LEAST: float = 0.5        ## limits on how far a mesh may be drawn in or let out
const MOST: float = 1.8
const JOINTS: Array = ["waist", "knee"]  ## arms and necks already share their rims


## The shared outline at each cut: {cut key: distance from the bone per direction}.
static func learn(slicer: MCCSlicer, sources: Array) -> Dictionary:
	var all: Dictionary = {}
	for src: MCCSource in sources:
		slicer.prepare(src)
		var rings: Dictionary = slicer.slide_clothing(src)
		for c: MCCSlicer.Cut in slicer.cuts():
			if not applies(slicer, c):
				continue
			var own: PackedFloat32Array = outline(slicer, c, rings.get(c.key, PackedInt32Array()))
			if own.is_empty():
				continue
			if not all.has(c.key):
				all[c.key] = []
			all[c.key].append(own)
	var out: Dictionary = {}
	for key: String in all:
		var middle: PackedFloat32Array = PackedFloat32Array()
		for i: int in STEPS:
			var sizes: Array = all[key].map(func(o: PackedFloat32Array) -> float: return o[i])
			sizes.sort()
			middle.append((sizes[floori((sizes.size() - 1) / 2.0)] + sizes[floori(sizes.size() / 2.0)]) * 0.5)
		var smooth: PackedFloat32Array = PackedFloat32Array()
		for i: int in STEPS:
			smooth.append((middle[i - 1] + middle[i] * 2.0 + middle[(i + 1) % STEPS]) * 0.25)
		out[key] = smooth
	return out


## Only flat cuts and clothing cuts: a shared loop already gives matching rims.
static func applies(s: MCCSlicer, c: MCCSlicer.Cut) -> bool:
	return c.name in JOINTS and (s.levels.has(c.name) or not s.seams.has(c.key))


## Draws the working mesh in, or lets it out, beside one cut.
static func apply(s: MCCSlicer, c: MCCSlicer.Cut, ids: PackedInt32Array, target: PackedFloat32Array, strength: float) -> void:
	var own: PackedFloat32Array = outline(s, c, ids)
	if own.is_empty():
		return
	var axes: Array[Vector3] = _axes(c)
	for v: int in s._pos.size():
		var d: Vector3 = s._pos[v] - c.point
		var h: float = d.dot(c.normal)
		if absf(h) >= LENGTH or not _beside(s, s._pos[v], c):
			continue
		var side: Vector3 = d - c.normal * h
		var at: float = fposmod(atan2(d.dot(axes[1]), d.dot(axes[0])) / TAU, 1.0) * STEPS
		var i: int = floori(at) % STEPS
		var j: int = (i + 1) % STEPS
		var f: float = at - floorf(at)
		var k: float = clampf(lerpf(target[i], target[j], f) / maxf(lerpf(own[i], own[j], f), 0.001), LEAST, MOST)
		s._pos[v] += side * (k - 1.0) * strength * (1.0 - smoothstep(0.0, LENGTH, absf(h)))


## How far the mesh reaches from the bone at the cut, by direction. Follows the mesh's
## own ring if it has one there. Empty if the mesh doesn't go round the bone.
static func outline(s: MCCSlicer, c: MCCSlicer.Cut, ids: PackedInt32Array) -> PackedFloat32Array:
	var axes: Array[Vector3] = _axes(c)
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(STEPS)
	for line: PackedVector3Array in _ring_lines(s, ids) if not ids.is_empty() else _plane_lines(s, c):
		var a: Vector2 = Vector2((line[0] - c.point).dot(axes[0]), (line[0] - c.point).dot(axes[1]))
		var b: Vector2 = Vector2((line[1] - c.point).dot(axes[0]), (line[1] - c.point).dot(axes[1]))
		for i: int in STEPS:
			var dir: Vector2 = Vector2.from_angle(i * TAU / STEPS)
			var da: float = dir.cross(a)
			var db: float = dir.cross(b)
			if da * db > 0.0 or da == db:
				continue
			out[i] = maxf(out[i], a.lerp(b, da / (da - db)).dot(dir))
	var known: int = 0
	for r: float in out:
		known += 1 if r > 0.0 else 0
	if known < STEPS * 0.8:
		return PackedFloat32Array()
	for turn: int in 2:  # small gaps in the mesh take the size next to them
		for i: int in STEPS:
			if out[i] <= 0.0:
				out[i] = out[i - 1]
	return out


static func _axes(c: MCCSlicer.Cut) -> Array[Vector3]:
	var bx: Vector3 = c.normal.cross(Vector3.UP if absf(c.normal.y) < 0.9 else Vector3.RIGHT).normalized()
	return [bx, c.normal.cross(bx)]


static func _ring_lines(s: MCCSlicer, ids: PackedInt32Array) -> Array[PackedVector3Array]:
	var at: Dictionary = {}
	for w: int in ids:
		at[w] = Vector3.ZERO
	for v: int in s._pos.size():
		if at.has(s._weld[v]):
			at[s._weld[v]] = s._pos[v]
	var out: Array[PackedVector3Array] = []
	for i: int in ids.size():
		out.append(PackedVector3Array([at[ids[i]], at[ids[(i + 1) % ids.size()]]]))
	return out


static func _plane_lines(s: MCCSlicer, c: MCCSlicer.Cut) -> Array[PackedVector3Array]:
	var out: Array[PackedVector3Array] = []
	for tri: PackedInt32Array in s._tris:
		var line: PackedVector3Array = PackedVector3Array()
		for k: int in 3:
			var a: Vector3 = s._pos[tri[k]]
			var b: Vector3 = s._pos[tri[(k + 1) % 3]]
			var da: float = (a - c.point).dot(c.normal)
			var db: float = (b - c.point).dot(c.normal)
			if (da >= 0.0) != (db >= 0.0):
				line.append(a.lerp(b, da / (da - db)))
		if line.size() == 2 and _beside(s, line[0], c) and _beside(s, line[1], c):
			out.append(line)
	return out


## True for points round this bone rather than on the other leg or an arm.
static func _beside(s: MCCSlicer, p: Vector3, c: MCCSlicer.Cut) -> bool:
	var d: Vector3 = p - c.point
	var side: float = (d - c.normal * d.dot(c.normal)).length()
	if side > c.reach_out * 1.3:
		return false
	if c.name != "knee":
		return true
	var e: Vector3 = p - s.ref.pos("lowerleg_" + ("r" if c.key.ends_with("L") else "l"))
	return (e - c.normal * e.dot(c.normal)).length() >= side
