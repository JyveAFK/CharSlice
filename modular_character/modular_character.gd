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

var skeleton: Skeleton3D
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


## Pass "" as the character to leave the slot empty.
func set_part(slot: String, character: String) -> void:
	if character == "":
		parts.erase(slot)
	else:
		parts[slot] = character
	if _meshes.has(slot):
		_wear(_meshes[slot], library.mesh(character, slot))


## A mesh and its skin belong together: the mesh's weights count along that skin's bones.
func _wear(mi: MeshInstance3D, mesh: Mesh) -> void:
	mi.mesh = mesh
	mi.skin = library.skin_of(mesh)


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
		if list_all_bones:
			mi.skin = library.rig().with_all_bones(mi.skin)
			list_all_bones = false
		sk.add_child(mi)
		mi.skeleton = NodePath("..")
		mi.owner = root
	return root
