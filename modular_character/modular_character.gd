@tool
class_name ModularCharacter
extends Node3D
## A character put together from library parts on one shared skeleton.
##
##     var c: ModularCharacter = ModularCharacter.new()
##     c.library = load("res://library/library.tres")
##     add_child(c)
##     c.randomize_parts()

@export var library: MCCLibrary:
	set(v):
		library = v
		rebuild()
## Slot name -> character the part comes from, e.g. {"Head": "SM_Chr_Astronaut"}.
@export var parts: Dictionary = {}:
	set(v):
		parts = v
		rebuild()

## Colour for all bare skin, head included. Leave it clear (alpha 0) to give the body the
## skin colour of whichever head is on.
@export var skin_colour: Color = Color(0, 0, 0, 0):
	set(v):
		skin_colour = v
		_paint_skin()

## A material for all bare skin in place of a flat colour, e.g. skins/zombie.tres. If it
## has a `tint` setting, that follows the skin colour. Parts must be cut with this version.
@export var skin_material: Material:
	set(v):
		skin_material = v
		_paints.clear()
		for slot: String in _meshes:
			_wear(_meshes[slot], library.mesh(parts.get(slot, ""), slot))
		_paint_skin()

## Moves the blotches, veins and sores about, so that no two characters need look alike.
@export var skin_variation: float = 0.0:
	set(v):
		skin_variation = v
		_paint_skin()

var skeleton: Skeleton3D
var _paints: Dictionary = {}  ## [material, colour] -> the material in that colour
var _meshes: Dictionary = {}


func rebuild() -> void:
	if skeleton != null:
		remove_child(skeleton)
		skeleton.free()
		skeleton = null
	_meshes.clear()
	if library == null or library.rig() == null:
		return
	skeleton = library.rig().make_skeleton()
	add_child(skeleton)
	for slot: String in library.slots():
		var mi: MeshInstance3D = MeshInstance3D.new()
		mi.name = slot
		skeleton.add_child(mi)
		mi.skeleton = NodePath("..")
		_meshes[slot] = mi
		if parts.has(slot):
			_wear(mi, library.mesh(parts[slot], slot))
	_paint_skin()


## Pass "" as the character to leave the slot empty.
func set_part(slot: String, character: String) -> void:
	if character == "":
		parts.erase(slot)
	else:
		parts[slot] = character
	if _meshes.has(slot):
		_wear(_meshes[slot], library.mesh(character, slot))
		_paint_skin()


## A mesh and its skin belong together: the mesh's weights count along that skin's bones.
func _wear(mi: MeshInstance3D, mesh: Mesh) -> void:
	mi.mesh = library.rounded(mesh, _rounding())
	mi.skin = library.skin_of(mesh)


func _rounding() -> float:
	var r: Variant = skin_material.get_shader_parameter("rounding") if skin_material is ShaderMaterial else null
	return r if r != null else 0.0


## The colour the skin has now: the chosen one, or else the head's. Clear if neither is known.
func current_skin() -> Color:
	if skin_colour.a > 0.0 or library == null:
		return skin_colour
	return library.skin_colour_of(parts.get("Head", ""))


func _paint_skin() -> void:
	var to: Color = current_skin()
	for mi: MeshInstance3D in _meshes.values():
		for s: int in mi.get_surface_override_material_count():
			mi.set_surface_override_material(s, null)  # may belong to the part worn before
		if skin_material != null and mi.mesh != null:
			for s: int in mi.mesh.get_meta(MCCSkin.META, {}).keys() + Array(mi.mesh.get_meta(MCCSkin.SORE, [])):
				if mi.mesh.surface_get_format(s) & Mesh.ARRAY_FORMAT_CUSTOM0:
					mi.set_surface_override_material(s, _tint(to))
			continue
		if mi.mesh == null or not mi.mesh.has_meta(MCCSkin.META):
			continue
		var shades: Dictionary = mi.mesh.get_meta(MCCSkin.META)
		if to.a == 0.0 or to.is_equal_approx(mi.mesh.get_meta(MCCSkin.COLOUR)):
			continue
		for s: int in shades:
			mi.set_surface_override_material(s, _paint(mi.mesh.surface_get_material(s), MCCSkin.tinted(to, shades[s])))


## True if a part that is on was cut before skin could take a material.
func skin_is_outdated() -> bool:
	for mi: MeshInstance3D in _meshes.values():
		if mi.mesh != null:
			for s: int in mi.mesh.get_meta(MCCSkin.META, {}):
				if not mi.mesh.surface_get_format(s) & Mesh.ARRAY_FORMAT_CUSTOM0:
					return true
	return false


func _paint(from: Material, colour: Color) -> Material:
	var key: Array = [from, colour]
	if not _paints.has(key):
		if _paints.size() > 64:  # dragging in a colour picker makes many
			_paints.clear()
		var m: BaseMaterial3D = from.duplicate() if from is BaseMaterial3D else StandardMaterial3D.new()
		m.albedo_texture = null
		m.albedo_color = colour
		_paints[key] = m
	return _paints[key]


func _tint(colour: Color) -> Material:
	if not skin_material is ShaderMaterial:
		return skin_material
	var key: Array = [colour, skin_variation]
	if not _paints.has(key):
		if _paints.size() > 64:
			_paints.clear()
		var m: ShaderMaterial = skin_material.duplicate()
		if colour.a > 0.0:
			m.set_shader_parameter("tint", colour)
		m.set_shader_parameter("variation", skin_variation)
		_paints[key] = m
	return _paints[key]


func part_node(slot: String) -> MeshInstance3D:
	return _meshes.get(slot)


## Picks a part for every slot not in `locked`. With `matching`, left and right
## limbs come from the same character.
func randomize_parts(rng: RandomNumberGenerator = null, matching: bool = true, locked: PackedStringArray = PackedStringArray()) -> void:
	if rng == null:
		rng = RandomNumberGenerator.new()
		rng.randomize()
	for slot: String in library.slots():
		if slot in locked:
			continue
		if slot == "Headgear":  # its own head's or none, since others may have a hat already
			var head: String = parts.get("Head", "")
			set_part(slot, head if library.names_with(slot).has(head) and rng.randf() < 0.5 else "")
			continue
		var options: PackedStringArray = library.names_with(slot)
		if options.is_empty():
			continue
		var pick: String = options[rng.randi() % options.size()]
		if matching and slot.ends_with("R"):
			pick = parts.get(slot.left(-1) + "L", pick)
		set_part(slot, pick)


## A plain copy (Skeleton3D + MeshInstance3D nodes, no script) ready to be saved.
## With `list_all_bones`, the first part also lists the bones no part uses. A GLB needs
## that, because importers drop bones that no skin mentions, and animations may use them.
func to_plain_scene(scene_name: String, list_all_bones: bool = false) -> Node3D:
	var root: Node3D = Node3D.new()
	root.name = scene_name
	var sk: Skeleton3D = library.rig().make_skeleton()
	root.add_child(sk)
	sk.owner = root
	for slot: String in _meshes:
		if _meshes[slot].mesh == null:
			continue
		var mi: MeshInstance3D = MeshInstance3D.new()
		mi.name = slot
		mi.mesh = _meshes[slot].mesh
		mi.skin = _meshes[slot].skin
		for s: int in _meshes[slot].get_surface_override_material_count():
			mi.set_surface_override_material(s, _meshes[slot].get_surface_override_material(s))
		if list_all_bones:
			mi.skin = library.rig().with_all_bones(mi.skin)
			list_all_bones = false
		sk.add_child(mi)
		mi.skeleton = NodePath("..")
		mi.owner = root
	return root
