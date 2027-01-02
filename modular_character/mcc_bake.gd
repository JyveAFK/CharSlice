class_name MCCBake
extends RefCounted
## Turns a skin material into textures, for files that can't hold a shader, such as GLB.
##
## All the skin of a finished character is laid out in one square. Its own shader is then
## drawn flat on that square, once each for its colour, its bumps and its roughness.

const SIZES: Array = [1024, 2048, 4096]  ## pixels across the colour and bump textures; roughness gets half
const SPREAD: float = 0.006    ## how far colour runs on past the edge of a piece, as a share of the width

const START: String = """
	NORMAL = normalize(mcc_n);
"""
## What is drawn: 0 colour, 1 bumps, 2 roughness. Some renderers turn what they draw into
## sRGB, which is right for colour. The other two are changed beforehand to come out as they were.
const FINISH: String = """
	vec3 mcc_out = ALBEDO;
	if (mcc_part == 1) {
		mcc_out = vec3(dot(NORMAL, normalize(mcc_t)), dot(NORMAL, normalize(mcc_b)), dot(NORMAL, normalize(mcc_n)));
		mcc_out = normalize(mcc_out) * 0.5 + 0.5;
	} else if (mcc_part == 2) {
		mcc_out = vec3(ROUGHNESS);
	}
	if (mcc_part != 0 && mcc_encodes) {
		mcc_out = mix(pow((mcc_out + 0.055) / 1.055, vec3(2.4)), mcc_out / 12.92, lessThan(mcc_out, vec3(0.04045)));
	}
	ALBEDO = mcc_out;
"""
const EXTRAS: String = """
uniform int mcc_part = 0;
uniform bool mcc_encodes = false;
uniform bool mcc_flipped = false;
varying vec3 mcc_n;
varying vec3 mcc_t;
varying vec3 mcc_b;
"""
const PLACE: String = """
	mcc_n = NORMAL;
	mcc_t = TANGENT;
	mcc_b = BINORMAL;
	POSITION = vec4(CUSTOM2.x * 2.0 - 1.0, (1.0 - CUSTOM2.y * 2.0) * (mcc_flipped ? -1.0 : 1.0), 0.5, 1.0);
"""
## Fills the gaps between pieces with the nearest colour.
const GROW: String = """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D picture : filter_nearest;
uniform int reach;
void fragment() {
	vec4 c = texture(picture, UV);
	vec2 dot_size = 1.0 / vec2(textureSize(picture, 0));
	for (int r = 1; r <= reach && c.a < 0.5; r++) {
		for (int i = 0; i < 16 && c.a < 0.5; i++) {
			float turn = float(i) * 0.3926991;
			c = texture(picture, UV + round(vec2(cos(turn), sin(turn)) * float(r)) * dot_size);
		}
	}
	COLOR = vec4(c.a < 0.5 ? vec3(0.5) : c.rgb, 1.0);
}
"""


## Replaces the skin shader on a plain copy of a character (see to_plain_scene) with one
## ordinary material. `host` is any node in the tree. Returns false, having changed
## nothing, if it can't be done.
static func bake(root: Node3D, host: Node, size: int = 2048) -> bool:
	var material: ShaderMaterial = null
	var spots: Array = []  # [mesh instance, surface, index of its first point]
	var pos: PackedVector3Array = PackedVector3Array()
	var nrm: PackedVector3Array = PackedVector3Array()
	var tris: PackedInt32Array = PackedInt32Array()
	var sheets: Array = []  # the surface's arrays, by spot
	var owner: PackedInt32Array = PackedInt32Array()  # point -> spot
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		for s: int in mi.mesh.get_surface_count():
			if not mi.get_surface_override_material(s) is ShaderMaterial:
				continue
			material = mi.get_surface_override_material(s)
			var arr: Array = mi.mesh.surface_get_arrays(s)
			var first: int = pos.size()
			pos.append_array(arr[Mesh.ARRAY_VERTEX])
			nrm.append_array(arr[Mesh.ARRAY_NORMAL])
			for i: int in arr[Mesh.ARRAY_INDEX]:
				tris.append(first + i)
			for i: int in arr[Mesh.ARRAY_VERTEX].size():
				owner.append(spots.size())
			spots.append([mi, s, first])
			sheets.append(arr)
	if material == null:
		return true  # no bare skin on show
	var shader: Shader = flat_shader(material.shader)
	var laid: Dictionary = MCCUnwrap.lay_out(pos, nrm, tris) if shader != null else {}
	if laid.is_empty():
		return false

	# One mesh per surface, with the map as its UVs. Points keep the order they have in `laid`.
	var place: PackedInt32Array = PackedInt32Array()
	var made: Array = []
	for spot: int in spots.size():
		made.append({from = PackedInt32Array(), uv = PackedVector2Array(), tris = PackedInt32Array()})
	for i: int in laid.points.size():
		var spot: int = owner[laid.points[i]]
		place.append(made[spot].from.size())
		made[spot].from.append(laid.points[i] - spots[spot][2])
		made[spot].uv.append(laid.map[i])
	for i: int in laid.tris:
		made[owner[laid.points[i]]].tris.append(place[i])
	var flat: ArrayMesh = ArrayMesh.new()
	var ready: Array = []
	for spot: int in spots.size():
		var arr: Array = _pick(sheets[spot], made[spot].from)
		var own_uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
		arr[Mesh.ARRAY_TEX_UV] = made[spot].uv
		arr[Mesh.ARRAY_INDEX] = made[spot].tris
		var st: SurfaceTool = SurfaceTool.new()
		st.create_from_arrays(arr)
		st.generate_tangents()
		arr[Mesh.ARRAY_TANGENT] = st.commit_to_arrays()[Mesh.ARRAY_TANGENT]
		ready.append(arr)
		var drawn: Array = arr.duplicate()
		drawn[Mesh.ARRAY_BONES] = null
		drawn[Mesh.ARRAY_WEIGHTS] = null
		drawn[Mesh.ARRAY_TEX_UV] = own_uv
		var at: PackedFloat32Array = PackedFloat32Array()
		for p: Vector2 in made[spot].uv:
			at.append_array([p.x, p.y])
		drawn[Mesh.ARRAY_CUSTOM2] = at
		flat.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, drawn, [], {},
			MCCSkin.MAP_FORMAT | Mesh.ARRAY_CUSTOM_RG_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT)

	var ways: Dictionary = await _ways(host)
	var pictures: Array[Texture2D] = []
	for part: int in 3:
		var m: ShaderMaterial = material.duplicate()
		m.shader = shader
		m.set_shader_parameter("mcc_part", part)
		m.set_shader_parameter("mcc_encodes", ways.encodes)
		m.set_shader_parameter("mcc_flipped", ways.flipped)
		pictures.append(await _draw(flat, m, host, size >> 1 if part == 2 else size))
	var skin: StandardMaterial3D = StandardMaterial3D.new()
	skin.resource_name = "Skin"
	skin.albedo_texture = pictures[0]
	skin.normal_enabled = true
	skin.normal_texture = pictures[1]
	skin.roughness_texture = pictures[2]
	skin.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN

	var by_part: Dictionary = {}  # mesh instance -> {surface: arrays}
	for spot: int in spots.size():
		if not by_part.has(spots[spot][0]):
			by_part[spots[spot][0]] = {}
		by_part[spots[spot][0]][spots[spot][1]] = ready[spot]
	for mi: MeshInstance3D in by_part:
		_rebuild(mi, by_part[mi], skin)
	return true


## Drops what other programs would misread: the skin mapping, and the packs' vertex colours.
## Those hold masks, but a GLB's vertex colours always tint it, which turned characters black.
static func tidy(root: Node3D) -> void:
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		_rebuild(mi, {}, null)


static func _rebuild(mi: MeshInstance3D, baked: Dictionary, skin: Material) -> void:
	var from: Mesh = mi.mesh
	var out: ArrayMesh = ArrayMesh.new()
	var over: Array[Material] = []
	for s: int in from.get_surface_count():
		var arr: Array = baked[s] if baked.has(s) else from.surface_get_arrays(s)
		for c: int in [Mesh.ARRAY_CUSTOM0, Mesh.ARRAY_CUSTOM1]:
			arr[c] = null
		var worn: Material = skin if baked.has(s) else mi.get_active_material(s)
		if not worn is BaseMaterial3D or not worn.vertex_color_use_as_albedo:
			arr[Mesh.ARRAY_COLOR] = null
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		out.surface_set_material(s, skin if baked.has(s) else from.surface_get_material(s))
		over.append(null if baked.has(s) else mi.get_surface_override_material(s))
	out.resource_name = from.resource_name
	mi.mesh = out
	for s: int in over.size():
		mi.set_surface_override_material(s, over[s])


## Chosen points of a surface, in a new order. Leaves out the triangles.
static func _pick(arr: Array, points: PackedInt32Array) -> Array:
	var out: Array = arr.duplicate()
	var n: int = arr[Mesh.ARRAY_VERTEX].size()
	for c: int in Mesh.ARRAY_INDEX:
		if arr[c] == null:
			continue
		var per: int = floori(float(arr[c].size()) / n)
		var got: Variant = arr[c].duplicate()
		got.resize(points.size() * per)
		for i: int in points.size():
			for k: int in per:
				got[i * per + k] = arr[c][points[i] * per + k]
		out[c] = got
	out[Mesh.ARRAY_INDEX] = null
	return out


## A version of a surface shader that draws on its map and not in space, or null if the
## shader isn't written in a way that can be changed like this.
static func flat_shader(from: Shader) -> Shader:
	if from == null or from.get_mode() != Shader.MODE_SPATIAL:
		return null
	var code: String = RegEx.create_from_string("//[^\\n]*|(?s:/\\*.*?\\*/)").sub(from.code, "", true)
	code = RegEx.create_from_string("render_mode[^;]*;").sub(code, "", true)
	code = RegEx.create_from_string("#include\\s+\"(?!res://)").sub(code, "#include \"%s/" % from.resource_path.get_base_dir(), true)
	code = RegEx.create_from_string("shader_type\\s+spatial\\s*;").sub(code,
		"shader_type spatial;\nrender_mode unshaded, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;\n" + EXTRAS)
	if RegEx.create_from_string("void\\s+vertex\\s*\\(").search(code) == null:
		code += "\nvoid vertex() {\n}\n"
	code = _wrap(_wrap(code, "vertex", "", PLACE), "fragment", START, FINISH)
	if code == "":
		return null
	var out: Shader = Shader.new()
	out.code = code
	return out if not out.get_shader_uniform_list().is_empty() else null  # it has at least mcc_part, if it compiles


## Adds lines at the start and end of a function.
static func _wrap(code: String, function: String, start: String, finish: String) -> String:
	var found: RegExMatch = RegEx.create_from_string("void\\s+%s\\s*\\([^)]*\\)\\s*\\{" % function).search(code)
	if found == null:
		return ""
	var depth: int = 1
	var i: int = found.get_end()
	while i < code.length() and depth > 0:
		if code[i] == "{":
			depth += 1
		elif code[i] == "}":
			depth -= 1
		i += 1
	return code.left(found.get_end()) + start + code.substr(found.get_end(), i - 1 - found.get_end()) + finish + code.substr(i - 1)


static func _draw(mesh: Mesh, material: Material, host: Node, size: int) -> ImageTexture:
	var view: SubViewport = _scene(mesh, material, size)
	host.add_child(view)
	await RenderingServer.frame_post_draw
	var grown: SubViewport = _view(size)
	var sheet: ColorRect = ColorRect.new()
	sheet.size = Vector2(size, size)
	var grow: ShaderMaterial = ShaderMaterial.new()
	grow.shader = Shader.new()
	grow.shader.code = GROW
	grow.set_shader_parameter("reach", ceili(SPREAD * size))
	grow.set_shader_parameter("picture", ImageTexture.create_from_image(view.get_texture().get_image()))
	view.queue_free()
	sheet.material = grow
	grown.add_child(sheet)
	host.add_child(grown)
	await RenderingServer.frame_post_draw
	var im: Image = grown.get_texture().get_image()
	grown.queue_free()
	im.convert(Image.FORMAT_RGB8)
	return ImageTexture.create_from_image(im)


## Renderers differ in which way up they draw and whether they turn it into sRGB, so draw
## a grey square with a black lower half and look. Returns {encodes, flipped}.
static func _ways(host: Node) -> Dictionary:
	var grey: ShaderMaterial = ShaderMaterial.new()
	grey.shader = Shader.new()
	grey.shader.code = "shader_type spatial;\nrender_mode unshaded, cull_disabled;\nvarying float high;\nvoid vertex() { high = VERTEX.y; POSITION = vec4(VERTEX.xy * 4.0, 0.5, 1.0); }\nvoid fragment() { ALBEDO = vec3(high > 0.0 ? 0.2 : 0.0); }"
	var view: SubViewport = _scene(QuadMesh.new(), grey, 8)
	host.add_child(view)
	await RenderingServer.frame_post_draw
	var im: Image = view.get_texture().get_image()
	view.queue_free()
	var top: float = im.get_pixel(4, 1).r
	var bottom: float = im.get_pixel(4, 6).r
	return {encodes = maxf(top, bottom) > 0.3, flipped = bottom > top}


static func _scene(mesh: Mesh, material: Material, size: int) -> SubViewport:
	var view: SubViewport = _view(size)
	view.own_world_3d = true
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = material
	mi.custom_aabb = AABB(Vector3.ONE * -1000.0, Vector3.ONE * 2000.0)  # always in sight
	view.add_child(mi)
	view.add_child(Camera3D.new())
	return view


static func _view(size: int) -> SubViewport:
	var v: SubViewport = SubViewport.new()
	v.size = Vector2i(size, size)
	v.transparent_bg = true
	v.render_target_update_mode = SubViewport.UPDATE_ONCE
	return v
