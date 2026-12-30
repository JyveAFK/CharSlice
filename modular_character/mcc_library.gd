class_name MCCLibrary
extends Resource
## Every sliced part, plus the one skeleton they all share. Saved as library.tres;
## copy its folder together with modular_character/ into a game to use the parts.

@export var bone_names: PackedStringArray = PackedStringArray()
@export var bone_parents: PackedInt32Array = PackedInt32Array()
@export var bone_rests: Array[Transform3D] = []
@export var skeleton_xform: Transform3D = Transform3D.IDENTITY
@export var skin: Skin
## Character name -> {source, combine, mesh, texture, parts: {slot: path of the mesh}}
@export var characters: Dictionary = {}
@export var offsets: Dictionary = {}
@export var split_feet: bool = false
@export var follow_loops: bool = true
@export var rim_match: float = 0.02
@export var seams: Dictionary = {}

var _rig: MCCRig


func rig() -> MCCRig:
	if _rig == null and not bone_names.is_empty():
		_rig = MCCRig.new()
		_rig.names = bone_names
		_rig.parents = bone_parents
		_rig.rests = bone_rests
		_rig.node_xform = skeleton_xform
		_rig.setup()
	return _rig


func set_rig(r: MCCRig) -> void:
	_rig = r
	bone_names = r.names
	bone_parents = r.parents
	bone_rests = r.rests
	skeleton_xform = r.node_xform
	skin = r.make_skin()


func slots() -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	for p: String in MCCSlicer.PARTS:
		if split_feet or not p.begins_with("Foot"):
			out.append(p)
	return out


func names_with(slot: String) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	for c: String in characters:
		if characters[c].parts.has(slot):
			out.append(c)
	return out


func mesh(character: String, slot: String) -> Mesh:
	if not characters.has(character) or not characters[character].parts.has(slot):
		return null
	return load(characters[character].parts[slot])


# --- writing (used by the builder) ---------------------------------------------

func folder() -> String:
	return resource_path.get_base_dir()


func save() -> Error:
	return ResourceSaver.save(self, resource_path)


func make_slicer() -> MCCSlicer:
	var slicer: MCCSlicer = MCCSlicer.new()
	slicer.ref = rig()
	slicer.split_feet = split_feet
	slicer.offsets.merge(offsets, true)
	slicer.seams = seams
	slicer.rim_match = rim_match
	return slicer


## Looks for the edge loops these characters share. Returns true if the seams changed,
## in which case everything needs cutting again.
func learn_seams(sources: Array) -> bool:
	if sources.is_empty():
		return false
	if rig() == null:
		set_rig(sources[0].rig)
	var before: int = _seam_key()
	seams = MCCSeams.learn(make_slicer(), sources) if follow_loops else {}
	return before != _seam_key()


func _seam_key() -> int:
	var all: Array = []
	for k: String in seams:
		all.append([k, seams[k].points])
	return hash(all)


## One line for the user, e.g. "Shared loops: neck 3 of 3, shoulder 2 of 3. Flat cut: waist."
func seam_report() -> String:
	var got: Dictionary = {}
	var flat: Dictionary = {}
	for c: MCCSlicer.Cut in make_slicer().cuts():
		if seams.has(c.key):
			var s: Dictionary = seams[c.key]
			got[c.name] = "%s %d of %d" % [c.name, s.shared, s.of]
		else:
			flat[c.name] = true
	var out: String = ""
	if not got.is_empty():
		out = "Loops followed: %s. " % ", ".join(got.values())
	if not flat.is_empty():
		out += "Flat cut: %s." % ", ".join(flat.keys())
	return out


## Slices one character and writes its parts. Returns a note for the user, or "".
func add(src: MCCSource, source_path: String, combine: bool, texture: String = "") -> String:
	if rig() == null:
		set_rig(src.rig)
	var slicer: MCCSlicer = make_slicer()
	var key: String = src.name.validate_filename().replace(".", "_")
	var old: Dictionary = characters.get(key, {})
	if not old.is_empty() and (old.source != source_path or old.mesh != src.name):
		var n: int = 2
		while characters.has("%s_%d" % [key, n]) and characters["%s_%d" % [key, n]].source != source_path:
			n += 1
		key = "%s_%d" % [key, n]
		old = characters.get(key, {})
	if texture == "":
		texture = old.get("texture", "")
	var bare: bool = false
	var main: int = _main_material(src)
	for i: int in src.materials.size():
		var is_main: bool = i == main or _same_atlas(src.materials[i], src.materials[main])
		src.materials[i] = _store_material(src.materials[i], source_path, texture if is_main else "", "%s_%d" % [key, i], is_main)
		if is_main and src.materials[i].albedo_texture == null:
			bare = true
	var parts: Dictionary = slicer.slice(src)
	var dir: String = folder().path_join("parts").path_join(key)
	DirAccess.make_dir_recursive_absolute(dir)
	var paths: Dictionary = {}
	for slot: String in parts:
		var path: String = dir.path_join(slot + ".res")
		var err: Error = ResourceSaver.save(parts[slot].mesh, path)
		if err != OK:
			return "%s: couldn't write %s (%s)" % [key, path, error_string(err)]
		ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
		paths[slot] = path
	characters[key] = {source = source_path, combine = combine, mesh = src.name, texture = texture, parts = paths}
	var missing: PackedStringArray = PackedStringArray()
	for slot: String in slots():
		if not paths.has(slot):
			missing.append(slot)
	if not missing.is_empty():
		return "%s: nothing found for %s" % [key, ", ".join(missing)]
	return "%s: no texture found, use Set texture" % key if bare else ""


## The material that covers most of the character: the pack's atlas.
static func _main_material(src: MCCSource) -> int:
	var count: Dictionary = {}
	for s: int in src.tri_surf:
		count[s] = count.get(s, 0) + 1
	var best: int = 0
	for s: int in count:
		if count[s] > count.get(best, 0):
			best = s
	return best


## Copies of one material differ only in a prefix, e.g. "pasted__Apoco2_01_A".
static func _same_atlas(a: Material, b: Material) -> bool:
	if a == null or b == null or a.resource_name == "" or b.resource_name == "":
		return a == b
	var x: String = a.resource_name.to_lower()
	var y: String = b.resource_name.to_lower()
	return x.ends_with(y) or y.ends_with(x) or x.right(10) == y.right(10)


func _store_material(m: Material, source_path: String, texture: String, fallback_name: String, is_main: bool = true) -> BaseMaterial3D:
	var out: BaseMaterial3D
	if m is BaseMaterial3D:
		out = m.duplicate()
	else:
		out = StandardMaterial3D.new()
	var tex_path: String = texture
	if tex_path == "" and out.albedo_texture == null:
		tex_path = guess_texture(source_path, m.resource_name if m else "", is_main)
	var id: String = fallback_name
	if tex_path != "":
		var tex: Texture2D = _store_texture_file(tex_path)
		if tex != null:
			out.albedo_texture = tex
			out.albedo_color = Color.WHITE
			out.vertex_color_use_as_albedo = false  # these hold masks, not colours
			id = tex_path.get_file().get_basename() + "_%x" % (tex_path.hash() & 0xffff) + ("_ds" if out.cull_mode == BaseMaterial3D.CULL_DISABLED else "")
	else:
		for slot: int in BaseMaterial3D.TEXTURE_MAX:
			var t: Texture2D = out.get_texture(slot)
			if t != null and (t.resource_path == "" or t.resource_path.contains("::")):
				out.set_texture(slot, _store_image(t.get_image(), "embedded"))
	var path: String = folder().path_join("materials").path_join(id.validate_filename() + ".tres")
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	ResourceSaver.save(out, path)
	return ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)


func _store_texture_file(path: String) -> Texture2D:
	if path.begins_with("res://") and ResourceLoader.exists(path):
		return load(path)
	var im: Image = Image.new()
	if im.load(path) != OK:
		return null
	return _store_image(im, path.get_file().get_basename())


func _store_image(im: Image, stem: String) -> Texture2D:
	if im == null or im.is_empty():
		return null
	var path: String = folder().path_join("textures/%s_%x.res" % [stem.validate_filename(), hash(im.get_data())])
	if not FileAccess.file_exists(path):
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		if im.is_compressed():
			im.decompress()
		im.generate_mipmaps()
		ResourceSaver.save(ImageTexture.create_from_image(im), path)
	return load(path)


## Looks for the atlas near the model: the same folder, then Textures folders above it.
## Only the main material may take a file that merely looks like an atlas; others,
## such as a tiling chain, need one named after them.
static func guess_texture(model: String, material: String, is_main: bool = true) -> String:
	var dirs: PackedStringArray = PackedStringArray([model.get_base_dir()])
	var up: String = model.get_base_dir()
	for i: int in 4:
		dirs.append(up.path_join("Textures"))
		dirs.append(up.path_join("textures"))
		var parent: String = up.get_base_dir()
		if parent == up:
			break
		up = parent
	var best: String = ""
	var best_score: int = 0
	var not_colour: RegEx = RegEx.create_from_string("normal|emis|metal|rough|mask|occlusion|_ao|spec|icon|skybox|noise")
	for d: String in dirs:
		if not DirAccess.dir_exists_absolute(d):
			continue
		for f: String in DirAccess.get_files_at(d):
			var low: String = f.to_lower()
			if not low.get_extension() in ["png", "tga", "jpg", "jpeg"] or not_colour.search(low) != null:
				continue
			var stem: String = low.get_basename()
			var mat: String = material.to_lower()
			var score: int = 0
			if mat != "" and (stem.contains(mat) or mat.contains(stem)):
				score += 4
			if is_main:
				if stem.contains("texture"):
					score += 2
				if stem.contains("character"):
					score += 1
			else:
				for word: String in stem.split("_"):
					if word.length() > 3 and word != "texture" and word in mat.split("_"):
						score += 4
			if score > 0 and stem.contains("01"):
				score += 1
			if score > best_score:
				best_score = score
				best = d.path_join(f)
	return best
