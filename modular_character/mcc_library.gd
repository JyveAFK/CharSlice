class_name MCCLibrary
extends Resource
## Every sliced part, plus the one skeleton they all share. Saved as library.tres;
## copy its folder together with modular_character/ into a game to use the parts.

const SKIN_META: StringName = &"skin"

@export var bone_names: PackedStringArray = PackedStringArray()
@export var bone_parents: PackedInt32Array = PackedInt32Array()
@export var bone_rests: Array[Transform3D] = []
@export var skeleton_xform: Transform3D = Transform3D.IDENTITY
@export var skin: Skin  ## every bone; only for parts cut before they had skins of their own
## Character name -> {source, combine, mesh, texture, extra, materials, head_only, skin_colour,
## uv2, parts: {slot: path of the mesh}}. `skin_colour` is clear if no skin was found.
## `texture` is the image or material chosen for the atlas; `extra` holds the same for
## its other materials, by name. `materials` lists all their names, the atlas first.
## `uv2` is "own" or "made" if it has a usable second UV map, or else what is wrong.
@export var characters: Dictionary = {}
@export var offsets: Dictionary = {}
@export var split_feet: bool = false
@export var follow_loops: bool = true
@export var follow_colours: bool = true
@export var make_uv2: bool = false  ## give characters without a usable second UV map a new one
@export var levels: Dictionary = {}
@export var rim_match: float = 0.02
@export var taper: float = 0.0
@export var outlines: Dictionary = {}
@export var seams: Dictionary = {}
@export var rig_from_head: bool = false  ## a Sidekick head came first; the first body replaces its skeleton

var _rig: MCCRig
var _rounded: Dictionary = {}  ## [mesh, amount] -> copy lit as if it were rounder
var _stored: Dictionary = {}  ## image file and its date -> texture made from it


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
	rig_from_head = false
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


## The part itself, or a copy whose skin is shaded rounder, which suits detailed skin.
func rounded(part: Mesh, amount: float) -> Mesh:
	if amount <= 0.0 or part == null or not part.has_meta(MCCSkin.META) and not part.has_meta(MCCSkin.SORE):
		return part
	var key: Array = [part, amount]
	if not _rounded.has(key):
		_rounded[key] = MCCSkin.rounded_copy(part, amount)
	return _rounded[key]


## The colour of a character's bare skin; clear if it has none or was cut before this was noted.
func skin_colour_of(character: String) -> Color:
	return characters.get(character, {}).get("skin_colour", Color(0, 0, 0, 0))


## True for Sidekick characters, which only supply a head and headgear.
func is_head_only(character: String) -> bool:
	return characters.get(character, {}).get("head_only", false)


## The bones that move a part. It is stored with the mesh, whose weights count along it.
func skin_of(part: Mesh) -> Skin:
	if part != null and part.has_meta(SKIN_META):
		return part.get_meta(SKIN_META)
	return skin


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
	slicer.levels = levels
	slicer.rim_match = rim_match
	slicer.taper = taper
	slicer.outlines = outlines
	return slicer


## Looks for the edge loops these characters share. Returns true if the seams changed,
## in which case everything needs cutting again.
func learn_seams(sources: Array) -> bool:
	sources = sources.filter(func(s: MCCSource) -> bool: return not s.sidekick)
	if sources.is_empty():
		return false
	var refit: bool = rig_from_head
	if rig() == null or refit:
		set_rig(sources[0].rig)
	var before: int = _seam_key()
	levels = {}
	seams = MCCSeams.learn(make_slicer(), sources) if follow_loops else {}
	levels = MCCColours.learn(make_slicer(), sources) if follow_colours else {}
	outlines = MCCTaper.learn(make_slicer(), sources) if taper > 0.0 else {}
	return refit or before != _seam_key()


func _seam_key() -> int:
	var all: Array = []
	for k: String in seams:
		all.append([k, seams[k].points])
	for k: String in levels:
		all.append([k, levels[k].shift])
	for k: String in outlines:
		all.append([k, outlines[k]])
	return hash(all)


## One line for the user, e.g. "Shared loops: neck 3 of 3, shoulder 2 of 3. Flat cut: waist."
func seam_report() -> String:
	var got: Dictionary = {}
	var flat: Dictionary = {}
	var worn: PackedStringArray = PackedStringArray()
	for joint: String in levels:
		worn.append("%s %d of %d" % [joint, levels[joint].shared, levels[joint].of])
	for c: MCCSlicer.Cut in make_slicer().cuts():
		if levels.has(c.name):
			continue
		if seams.has(c.key):
			var s: Dictionary = seams[c.key]
			got[c.name] = "%s %d of %d" % [c.name, s.shared, s.of]
		else:
			flat[c.name] = true
	var out: String = ""
	if not worn.is_empty():
		out = "Clothing edges followed: %s. " % ", ".join(worn)
	if not got.is_empty():
		out += "Loops followed: %s. " % ", ".join(got.values())
	if not flat.is_empty():
		out += "Flat cut: %s." % ", ".join(flat.keys())
	return out


## One line on the second UV maps, or "" when they weren't asked for.
func uv2_report() -> String:
	if not make_uv2:
		return ""
	var made: int = 0
	var own: int = 0
	var failed: PackedStringArray = PackedStringArray()
	for c: String in characters:
		match characters[c].get("uv2", ""):
			"made":
				made += 1
			"own":
				own += 1
			_:
				failed.append(c)
	var out: String = "Second UV map: made for %d, already fine on %d." % [made, own]
	return out if failed.is_empty() else out + " None for %s." % ", ".join(failed)


## Gives a character the materials it will be saved with. Do this before learn_seams(),
## which reads their colours.
func dress(src: MCCSource, source_path: String) -> void:
	if src.dressed:
		return
	src.dressed = true
	if make_uv2:
		var fault: String = MCCUnwrap.fault(src)
		src.uv2_state = "own" if fault == "" else ("made" if MCCUnwrap.make(src) else fault)
	var old: Dictionary = entry_for(src.name, source_path)
	var extra: Dictionary = old.get("extra", {})
	var main: int = _main_material(src)
	var main_was: Material = src.materials[main]
	var names: PackedStringArray = PackedStringArray()
	var atlas: String = ""
	for i: int in src.materials.size():
		var m: Material = src.materials[i]
		var label: String = m.resource_name if m != null and m.resource_name != "" else "Material %d" % (i + 1)
		var is_main: bool = i == main or _same_atlas(m, main_was)
		if src.sidekick and (not m is BaseMaterial3D or m.albedo_texture == null):
			is_main = true  # each piece has a blank material of its own
		if i == main:
			atlas = label
		elif not is_main and not names.has(label):
			names.append(label)
		var choice: String = old.get("texture", "") if is_main else extra.get(label, "")
		if is_main and choice == "" and src.sidekick:
			choice = _sidekick_texture()
			src.borrowed_texture = choice
		src.materials[i] = _store_material(m, source_path, choice, "%s_%x_%d" % [src.name, source_path.hash() & 0xffff, i], is_main and not src.sidekick)
		if is_main and MCCColours.texture_of(src.materials[i]) == null:
			src.bare = true
	names.insert(0, atlas)
	src.material_names = names


## Sidekick files often name no texture, and one pack's atlas suits them all, so a new head
## starts with the texture chosen for an earlier one.
func _sidekick_texture() -> String:
	for c: String in characters:
		if is_head_only(c) and characters[c].get("texture", "") != "":
			return characters[c].texture
	return ""


## The library's entry for one mesh of one file, or {}.
func entry_for(mesh_name: String, source_path: String) -> Dictionary:
	for e: Dictionary in characters.values():
		if e.source == source_path and e.mesh == mesh_name:
			return e
	return {}


## Slices one character and writes its parts. Returns a note for the user, or "".
func add(src: MCCSource, source_path: String, combine: bool) -> String:
	if rig() == null:
		set_rig(src.rig)
		rig_from_head = src.sidekick
	dress(src, source_path)
	var slicer: MCCSlicer = make_slicer()
	var key: String = src.name.validate_filename().replace(".", "_")
	var old: Dictionary = characters.get(key, {})
	if not old.is_empty() and (old.source != source_path or old.mesh != src.name):
		var n: int = 2
		while characters.has("%s_%d" % [key, n]) and characters["%s_%d" % [key, n]].source != source_path:
			n += 1
		key = "%s_%d" % [key, n]
		old = characters.get(key, {})
	var parts: Dictionary = slicer.slice(src)
	var dir: String = folder().path_join("parts").path_join(key)
	DirAccess.make_dir_recursive_absolute(dir)
	var paths: Dictionary = {}
	for slot: String in parts:
		# The skin is a file too, so that scenes saved earlier follow when a part is cut again.
		# The names differ from the old "Head.res", whose scenes need the full bone list.
		var mesh: ArrayMesh = parts[slot].mesh
		var path: String = dir.path_join(slot + "_mesh.res")
		var skin_path: String = dir.path_join(slot + "_skin.res")
		var err: Error = ResourceSaver.save(mesh.get_meta(SKIN_META), skin_path)
		if err != OK:
			return "%s: couldn't write %s (%s)" % [key, skin_path, error_string(err)]
		mesh.set_meta(SKIN_META, ResourceLoader.load(skin_path, "", ResourceLoader.CACHE_MODE_REPLACE))
		err = ResourceSaver.save(mesh, path)
		if err != OK:
			return "%s: couldn't write %s (%s)" % [key, path, error_string(err)]
		ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
		paths[slot] = path
	_rounded.clear()
	characters[key] = {uv2 = src.uv2_state, source = source_path, combine = combine, mesh = src.name,
		texture = src.borrowed_texture if src.borrowed_texture != "" else old.get("texture", ""),
		extra = old.get("extra", {}), materials = src.material_names, head_only = src.sidekick,
		skin_colour = slicer.skin.get("colour", Color(0, 0, 0, 0)), parts = paths}
	var missing: PackedStringArray = PackedStringArray()
	var wanted: PackedStringArray = PackedStringArray(["Head"]) if src.sidekick else slots()
	for slot: String in wanted:
		if not paths.has(slot) and slot != "Headgear":
			missing.append(slot)
	if not missing.is_empty():
		return "%s: nothing found for %s" % [key, ", ".join(missing)]
	return "%s: no texture found, use Set texture" % key if src.bare else ""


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


func _store_material(m: Material, source_path: String, texture: String, fallback_name: String, is_main: bool = true) -> Material:
	if texture.get_extension().to_lower() in ["tres", "res", "material"]:
		var chosen: Material = load(texture) as Material if ResourceLoader.exists(texture) else null
		if chosen != null:
			return chosen
		texture = ""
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
	var id: String = "%s %d" % [path, FileAccess.get_modified_time(path)]
	if not _stored.has(id):  # a whole pack shares one large image, so read it once
		var im: Image = Image.new()
		if im.load(path) != OK:
			return null
		_stored[id] = _store_image(im, path.get_file().get_basename())
	return _stored[id]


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
