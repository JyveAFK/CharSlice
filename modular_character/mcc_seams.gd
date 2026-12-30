class_name MCCSeams
extends RefCounted
## Finds the edge loops that characters have in common, one per joint.
##
## POLYGON characters are mostly built on the same body, so the ring of vertices
## round the neck, shoulder, elbow and so on repeats from one to the next. Cutting
## along that ring needs no new triangles and leaves rims that match exactly.

const SAME: float = 0.003      ## metres; points this close count as the same vertex
const MAX_EDGES: int = 4000  ## denser meshes than this get a flat cut instead


## Returns {cut key: seam}. A seam is {points, infl, shared, of}: a closed ring in
## the reference rest pose, bone weights per point, and how many characters have it.
static func learn(slicer: MCCSlicer, sources: Array) -> Dictionary:
	var cuts: Array[MCCSlicer.Cut] = slicer.cuts(true)
	var tables: Dictionary = {}
	for c: MCCSlicer.Cut in cuts:
		tables[c.key] = {pts = [], cells = {}, infl = [], edges = {}}
	for src: MCCSource in sources:
		slicer.prepare(src)
		var shells: Array = slicer.shells()
		for c: MCCSlicer.Cut in cuts:
			_collect(slicer, c, shells, tables[c.key])
	var out: Dictionary = {}
	for c: MCCSlicer.Cut in cuts:
		var ring: Dictionary = _best_ring(c, tables[c.key], sources.size())
		if not ring.is_empty():
			out[c.key] = ring
	return out


static func _collect(s: MCCSlicer, c: MCCSlicer.Cut, shells: Array, table: Dictionary) -> void:
	var ids: Dictionary = {}
	var seen: Dictionary = {}
	for shell: PackedInt32Array in shells:
		var span: Vector2 = s.beyond_range(shell, c)
		if span.x >= 0.5 or span.y <= 0.5:
			continue
		for t: int in shell:
			var tri: PackedInt32Array = s._tris[t]
			for k: int in 3:
				var a: int = tri[k]
				var b: int = tri[(k + 1) % 3]
				if not (_near(s._pos[a], c) and _near(s._pos[b], c)):
					continue
				var ga: int = _id(s, a, ids, table)
				var gb: int = _id(s, b, ids, table)
				var key: Vector2i = Vector2i(mini(ga, gb), maxi(ga, gb))
				if ga != gb and not seen.has(key):
					seen[key] = true
					table.edges[key] = table.edges.get(key, 0) + 1


static func _near(p: Vector3, c: MCCSlicer.Cut) -> bool:
	var d: Vector3 = p - c.point
	var h: float = d.dot(c.normal)
	return absf(h) < c.reach and (d - c.normal * h).length() < c.reach_out


static func _id(s: MCCSlicer, v: int, ids: Dictionary, table: Dictionary) -> int:
	var w: int = s._weld[v]
	if ids.has(w):
		return ids[w]
	var p: Vector3 = s._pos[v]
	var cell: Vector3i = Vector3i((p / SAME).floor())
	var best: int = -1
	var best_d: float = SAME
	for x: int in range(-1, 2):
		for y: int in range(-1, 2):
			for z: int in range(-1, 2):
				for i: int in table.cells.get(cell + Vector3i(x, y, z), []):
					var d: float = table.pts[i].distance_to(p)
					if d < best_d:
						best_d = d
						best = i
	if best < 0:
		best = table.pts.size()
		table.pts.append(p)
		table.infl.append(s.influences(v))
		if not table.cells.has(cell):
			table.cells[cell] = []
		table.cells[cell].append(best)
	ids[w] = best
	return best


## The ring that most characters share; among those, the one closest to the ideal cut.
static func _best_ring(c: MCCSlicer.Cut, table: Dictionary, total: int) -> Dictionary:
	var top: int = 0
	for n: int in table.edges.values():
		top = maxi(top, n)
	for level: int in range(top, 1, -1):  # a loop only one character has is no use
		var ring: Dictionary = _ring_at(c, table, level, total)
		if ring.is_empty():
			continue
		# Arms have a second ring just past the shoulder, and necks one under the jaw.
		# Take the one right at the joint, even if fewer characters have it.
		if c.name in ["shoulder", "neck"] and level > 2:
			var closer: Dictionary = _ring_at(c, table, maxi(2, ceili(level * 0.5)), total)
			if not closer.is_empty():
				return closer
		return ring
	return {}


static func _ring_at(c: MCCSlicer.Cut, table: Dictionary, level: int, total: int) -> Dictionary:
	var ids: PackedInt32Array = _shortest_ring(c, table, level)
	if ids.is_empty():
		return {}
	var pts: PackedVector3Array = PackedVector3Array()
	var infl: Array = []
	var shared: int = total
	for i: int in ids.size():
		var a: int = ids[i]
		var b: int = ids[(i + 1) % ids.size()]
		pts.append(table.pts[a])
		infl.append(table.infl[a])
		shared = mini(shared, table.edges[Vector2i(mini(a, b), maxi(a, b))])
	var shape: MCCSlicer.SeamShape = MCCSlicer.SeamShape.new(pts, infl, c.normal)
	if not shape.valid or not _sensible(pts, shape):
		return {}
	return {points = pts, infl = infl, shared = shared, of = total}


## Rules out scraps, zigzags, and dense meshes whose vertices only line up by chance.
static func _sensible(pts: PackedVector3Array, shape: MCCSlicer.SeamShape) -> bool:
	var length: float = 0.0
	var wide: float = 0.0
	var climb: float = 0.0
	for i: int in pts.size():
		climb += absf(shape.high[i] - shape.high[(i + 1) % pts.size()])
		length += pts[i].distance_to(pts[(i + 1) % pts.size()])
		wide += shape.flat[i].length() / pts.size()
	return pts.size() >= 5 and climb < length * 0.4 and length / pts.size() > SAME * 4.0 and wide > SAME * 6.0


## Shortest closed path of edges that goes once round the bone, preferring rings that
## stay level. Tries a few heights, since the ring is rarely exactly at the joint.
static func _shortest_ring(c: MCCSlicer.Cut, table: Dictionary, level: int) -> PackedInt32Array:
	var bx: Vector3 = c.normal.cross(Vector3.UP if absf(c.normal.y) < 0.9 else Vector3.RIGHT).normalized()
	var by: Vector3 = c.normal.cross(bx)
	var links: Dictionary = {}
	var starts: Dictionary = {}
	var used: int = 0
	var angle: Dictionary = {}
	for e: Vector2i in table.edges:
		if table.edges[e] < level:
			continue
		used += 1
		for i: int in [e.x, e.y]:
			if not angle.has(i):
				var d: Vector3 = table.pts[i] - c.point
				angle[i] = atan2(d.dot(by), d.dot(bx))
		var turn: float = angle[e.y] - angle[e.x]
		var wrap: int = 0
		if turn > PI:
			wrap = -1
		elif turn < -PI:
			wrap = 1
		var pa: Vector3 = table.pts[e.x]
		var pb: Vector3 = table.pts[e.y]
		var length: float = pa.distance_to(pb)
		for l: Array in [[e.x, e.y, wrap], [e.y, e.x, -wrap]]:
			if not links.has(l[0]):
				links[l[0]] = []
			links[l[0]].append([l[1], l[2], length, pa - c.point, pb - c.point])
		if wrap != 0:
			starts[e.x] = true
	if used > MAX_EDGES:
		return PackedInt32Array()
	var tilts: Array[Vector3] = [c.normal]
	if c.name == "shoulder":  # how far this ring leans differs between bodies
		var flat: Vector3 = Vector3(c.normal.x, 0.0, c.normal.z).normalized()
		tilts = [(flat + Vector3.DOWN * 0.4).normalized(), (flat + Vector3.DOWN * 0.7).normalized(), (flat + Vector3.DOWN).normalized()]
	elif c.name == "neck":  # lower at the throat than at the nape
		tilts = [c.normal, (c.normal + c.ahead * 0.3).normalized(), (c.normal + c.ahead * 0.6).normalized()]
	var best: PackedInt32Array = PackedInt32Array()
	var best_cost: float = INF
	for tilt: Vector3 in tilts:
		for shift: float in [0.0, 0.2, -0.2, 0.4, -0.4, 0.6, -0.6]:
			var far: float = 1.0 + shift * shift
			var costs: Dictionary = {}
			for i: int in links:
				costs[i] = links[i].map(func(l: Array) -> Array:
					var x: float = l[3].dot(tilt) / c.reach - shift
					var y: float = l[4].dot(tilt) / c.reach - shift
					return [l[0], l[1], l[2] * (1.0 + 20.0 * (x * x + y * y)) * far])
			for s: int in starts:
				var r: Array = _walk(costs, s, best_cost)
				if not r.is_empty():
					best = r[0]
					best_cost = r[1]
	return best


## The ring of this mesh's own edges that runs closest to a shared seam, as welded
## points in order, or empty if none stays near it.
static func own_ring(s: MCCSlicer, shell: PackedInt32Array, shape: MCCSlicer.SeamShape, limit: float, rough: float = 0.4) -> PackedInt32Array:
	var at: Dictionary = {}
	var far: Dictionary = {}
	var angle: Dictionary = {}
	for t: int in shell:
		for v: int in s._tris[t].slice(0, 3):
			var w: int = s._weld[v]
			if at.has(w):
				continue
			var p: Vector3 = s._pos[v]
			at[w] = p
			far[w] = p.distance_to(shape.on_ring(shape.locate(p)))
			angle[w] = atan2((p - shape.centre).dot(shape.by), (p - shape.centre).dot(shape.bx))
	var links: Dictionary = {}
	var starts: Dictionary = {}
	var seen: Dictionary = {}
	for t: int in shell:
		var tri: PackedInt32Array = s._tris[t]
		for k: int in 3:
			var a: int = s._weld[tri[k]]
			var b: int = s._weld[tri[(k + 1) % 3]]
			var key: Vector2i = Vector2i(mini(a, b), maxi(a, b))
			if a == b or seen.has(key) or far[a] > limit or far[b] > limit:
				continue
			seen[key] = true
			var turn: float = angle[b] - angle[a]
			var wrap: int = -1 if turn > PI else (1 if turn < -PI else 0)
			var off: float = (far[a] + far[b]) * 0.5 / 0.01
			var cost: float = at[a].distance_to(at[b]) * (1.0 + off * off)
			for l: Array in [[a, b, wrap], [b, a, -wrap]]:
				if not links.has(l[0]):
					links[l[0]] = []
				links[l[0]].append([l[1], l[2], cost])
			if wrap != 0:
				starts[a] = true
	var best: PackedInt32Array = PackedInt32Array()
	var best_cost: float = INF
	if seen.size() <= MAX_EDGES:
		for i: int in starts:
			var got: Array = _walk(links, i, best_cost)
			if not got.is_empty():
				best = got[0]
				best_cost = got[1]
	if best.size() < 4:
		return PackedInt32Array()
	var climb: float = 0.0
	var length: float = 0.0
	for i: int in best.size():
		var a: Vector3 = at[best[i]]
		var b: Vector3 = at[best[(i + 1) % best.size()]]
		climb += absf(shape.offset(a, shape.locate(a)) - shape.offset(b, shape.locate(b)))
		length += a.distance_to(b)
	return best if climb < length * rough else PackedInt32Array()


## Dijkstra over (vertex, times round), from (s, 0) to (s, 1).
static func _walk(links: Dictionary, s: int, limit: float) -> Array:
	var start: Vector2i = Vector2i(s, 0)
	var goal: Vector2i = Vector2i(s, 1)
	var dist: Dictionary = {start: 0.0}
	var from: Dictionary = {}
	var done: Dictionary = {}
	var heap: Array = [[0.0, start]]
	while not heap.is_empty():
		var top: Array = heap[0]
		var last: Array = heap.pop_back()
		if not heap.is_empty():
			var i: int = 0
			while true:
				var k: int = i * 2 + 1
				if k >= heap.size():
					break
				if k + 1 < heap.size() and heap[k + 1][0] < heap[k][0]:
					k += 1
				if heap[k][0] >= last[0]:
					break
				heap[i] = heap[k]
				i = k
			heap[i] = last
		var at: Vector2i = top[1]
		if done.has(at):
			continue
		done[at] = true
		if top[0] >= limit:
			return []
		if at == goal:
			var ids: PackedInt32Array = PackedInt32Array()
			var seen: Dictionary = {}
			while from.has(at):
				at = from[at]
				if seen.has(at.x):
					return []  # crosses itself
				seen[at.x] = true
				ids.append(at.x)
			return [ids, top[0]]
		for l: Array in links[at.x]:
			var to: Vector2i = Vector2i(l[0], at.y + l[1])
			if absi(to.y) > 1 or done.has(to):
				continue
			var d: float = top[0] + l[2]
			if d < dist.get(to, INF):
				dist[to] = d
				from[to] = at
				var i: int = heap.size()
				heap.append(null)
				while i > 0 and heap[(i - 1) >> 1][0] > d:
					heap[i] = heap[(i - 1) >> 1]
					i = (i - 1) >> 1
				heap[i] = [d, to]
	return []
