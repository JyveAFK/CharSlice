class_name MCCUnwrap
extends RefCounted
## Gives a character a second UV map (UV2) when it has none that can be used: every
## triangle gets a place of its own in one square, for painted or baked textures.
##
## It is made before cutting, so all parts cut from one character share its layout.
## Godot only has the unwrapper in the editor and in projects run from it.

const GRID: int = 512            ## squares across when looking for overlaps
const OVERLAP: float = 0.05      ## share of the covered squares that may be used twice
const LOST: float = 0.02         ## share of the surface that may have no room on the map
const TEXEL: float = 0.004       ## metres; sets the gaps between pieces


## Why a character can't use the second UV map it came with, or "" if it can.
static func fault(src: MCCSource) -> String:
	if not src.has_uv2:
		return "none"
	for v: int in src.tris:
		var p: Vector2 = src.uv2[v]
		if p.x < -0.001 or p.y < -0.001 or p.x > 1.001 or p.y > 1.001:
			return "runs off the square"
	var used: PackedByteArray = PackedByteArray()
	used.resize(GRID * GRID)
	var covered: int = 0
	var twice: int = 0
	var surface: float = 0.0
	var lost: float = 0.0
	for t: int in range(0, src.tris.size(), 3):
		var i: int = src.tris[t]
		var j: int = src.tris[t + 1]
		var k: int = src.tris[t + 2]
		var area: float = (src.pos[j] - src.pos[i]).cross(src.pos[k] - src.pos[i]).length()
		surface += area
		var a: Vector2 = src.uv2[i] * GRID
		var b: Vector2 = src.uv2[j] * GRID
		var c: Vector2 = src.uv2[k] * GRID
		var turn: float = (b - a).cross(c - a)
		if absf(turn) < 0.0001:
			lost += area
			continue
		var low: Vector2i = Vector2i(a.min(b).min(c).floor()).maxi(0)
		var high: Vector2i = Vector2i(a.max(b).max(c).floor()).mini(GRID - 1)
		for y: int in range(low.y, high.y + 1):
			for x: int in range(low.x, high.x + 1):
				var p: Vector2 = Vector2(x + 0.5, y + 0.5)
				if (b - a).cross(p - a) * turn <= 0.0 or (c - b).cross(p - b) * turn <= 0.0 or (a - c).cross(p - c) * turn <= 0.0:
					continue
				if used[y * GRID + x] == 0:
					used[y * GRID + x] = 1
					covered += 1
				elif used[y * GRID + x] == 1:
					used[y * GRID + x] = 2
					twice += 1
	if lost > surface * LOST:
		return "leaves some of the surface out"
	if twice > covered * OVERLAP:
		return "overlaps itself"
	return ""


## Replaces the second UV map. Points on the edge of a piece are doubled, as they sit in
## two places on the map. Returns false, leaving the character alone, if it didn't work.
static func make(src: MCCSource) -> bool:
	var got: Dictionary = lay_out(src.pos, src.nrm, src.tris)
	if got.is_empty():
		return false
	var surf_of: PackedInt32Array = PackedInt32Array()
	surf_of.resize(src.pos.size())
	for t: int in src.tris.size():
		surf_of[src.tris[t]] = src.tri_surf[floori(t / 3.0)]
	var pos: PackedVector3Array = PackedVector3Array()
	var nrm: PackedVector3Array = PackedVector3Array()
	var uv: PackedVector2Array = PackedVector2Array()
	var col: PackedColorArray = PackedColorArray()
	var bones: PackedInt32Array = PackedInt32Array()
	var weights: PackedFloat32Array = PackedFloat32Array()
	for i: int in got.points:
		pos.append(src.pos[i])
		nrm.append(src.nrm[i])
		uv.append(src.uv[i])
		col.append(src.col[i])
		for k: int in range(i * 4, i * 4 + 4):
			bones.append(src.bones[k])
			weights.append(src.weights[k])
	src.tris = got.tris
	src.tri_surf = PackedInt32Array()
	for t: int in range(0, src.tris.size(), 3):
		src.tri_surf.append(surf_of[got.points[src.tris[t]]])
	src.pos = pos
	src.nrm = nrm
	src.uv = uv
	src.uv2 = got.map
	src.col = col
	src.bones = bones
	src.weights = weights
	src.has_uv2 = true
	return true


## Lays triangles out flat in one square. Returns {points, map, tris}: for each new point,
## the old one it copies and its place on the map, and the triangles between new points.
## Empty if it didn't work.
static func lay_out(pos: PackedVector3Array, nrm: PackedVector3Array, tris: PackedInt32Array) -> Dictionary:
	var ids: PackedVector2Array = PackedVector2Array()  # the unwrapper keeps UVs, so they say which point is which
	for i: int in pos.size():
		ids.append(Vector2(i, 0))
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = pos
	arr[Mesh.ARRAY_NORMAL] = nrm
	arr[Mesh.ARRAY_TEX_UV] = ids
	arr[Mesh.ARRAY_INDEX] = tris
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	if mesh.lightmap_unwrap(Transform3D.IDENTITY, TEXEL) != OK or mesh.get_surface_count() != 1:
		return {}
	var got: Array = mesh.surface_get_arrays(0)
	if got[Mesh.ARRAY_TEX_UV2] == null or got[Mesh.ARRAY_INDEX] == null:
		return {}
	var kept: PackedInt32Array = got[Mesh.ARRAY_INDEX]
	if _surface(got[Mesh.ARRAY_VERTEX], kept) < _surface(pos, tris) * 0.999:
		return {}
	var points: PackedInt32Array = PackedInt32Array()
	for id: Vector2 in got[Mesh.ARRAY_TEX_UV]:
		points.append(roundi(id.x))
	var map: PackedVector2Array = got[Mesh.ARRAY_TEX_UV2]
	# It skips triangles squashed almost to a line. Put them back, so no pinholes open.
	var made_at: Dictionary = {}  # point -> one of its new places
	var there: Dictionary = {}
	for i: int in points.size():
		made_at[points[i]] = i
	for t: int in range(0, kept.size(), 3):
		there[_name(points[kept[t]], points[kept[t + 1]], points[kept[t + 2]])] = true
	for t: int in range(0, tris.size(), 3):
		if not there.has(_name(tris[t], tris[t + 1], tris[t + 2])):
			for k: int in 3:
				if not made_at.has(tris[t + k]):
					map.append(_near(pos, tris[t], made_at, map))
					made_at[tris[t + k]] = points.size()
					points.append(tris[t + k])
				kept.append(made_at[tris[t + k]])
	return {points = points, map = map, tris = kept}


static func _name(a: int, b: int, c: int) -> Vector3i:
	var low: int = mini(a, mini(b, c))
	return Vector3i(a, b, c) if a == low else (Vector3i(b, c, a) if b == low else Vector3i(c, a, b))


## A place on the map for a point that only squashed triangles use: that of a corner beside it.
static func _near(pos: PackedVector3Array, to: int, made_at: Dictionary, map: PackedVector2Array) -> Vector2:
	var best: Vector2 = Vector2(0.5, 0.5)
	var gap: float = INF
	for i: int in made_at:
		var d: float = pos[i].distance_squared_to(pos[to])
		if d < gap:
			gap = d
			best = map[made_at[i]]
	return best


static func _surface(pos: PackedVector3Array, tris: PackedInt32Array) -> float:
	var sum: float = 0.0
	for t: int in range(0, tris.size(), 3):
		sum += (pos[tris[t + 1]] - pos[tris[t]]).cross(pos[tris[t + 2]] - pos[tris[t]]).length()
	return sum
