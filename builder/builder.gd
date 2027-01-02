extends Control
## The character builder window. Press F5 to run it.

const LIBRARY: String = "res://library/library.tres"
const CUT_LABELS: Dictionary = {neck = "Neck", shoulder = "Shoulders", elbow = "Elbows", wrist = "Wrists",
	waist = "Waist", knee = "Knees", ankle = "Ankles"}
const SLOT_LABELS: Dictionary = {Head = "Head", Headgear = "Headgear", Torso = "Torso", UpperArmL = "Upper arm L", UpperArmR = "Upper arm R",
	LowerArmL = "Lower arm L", LowerArmR = "Lower arm R", HandL = "Hand L", HandR = "Hand R", Hips = "Hips",
	LegL = "Leg L", LegR = "Leg R", FootL = "Foot L", FootR = "Foot R"}

const SKINS: Array = ["ffdbb0", "e8b894", "c7986a", "a8754f", "906850", "6b4630", "45291d", "9aa3a8",
	"8fbf5a", "4f7a45", "5f9ea8", "4a6fb0", "362d55", "7a4fa0", "b04848", "d8d4c8"]

const SKIN_FOLDER: String = "res://modular_character/skins"
const UV2_CHECK: String = "res://modular_character/skins/uv2_check.gdshader"

var library: MCCLibrary
var character: ModularCharacter
var busy: bool = false
var spread: float = 0.0
var walking: bool = false
var clock: float = 0.0
var yaw: float = 0.45
var pitch: float = 0.1
var distance: float = 3.4

var _list: ItemList
var _log: Label
var _slots_box: GridContainer
var _pickers: Dictionary = {}
var _locks: Dictionary = {}
var _matching: CheckBox
var _combine: CheckBox
var _feet: CheckBox
var _loops: CheckBox
var _colours: CheckBox
var _which: OptionButton
var _rim: HSlider
var _taper: HSlider
var _dots: MultiMeshInstance3D
var _sliders: Dictionary = {}
var _swatches: HFlowContainer
var _picker: ColorPickerButton
var _follow_head: CheckBox
var _skin_type: OptionButton
var _blotches: Button
var _uv2: CheckBox
var _show_uv2: CheckBox
var _glb_size: OptionButton
var _name: LineEdit
var _pivot: Node3D
var _camera: Camera3D
var _dialog: FileDialog


func _ready() -> void:
	if ResourceLoader.exists(LIBRARY):
		library = load(LIBRARY)
	if library == null:
		library = MCCLibrary.new()
		library.offsets = MCCSlicer.DEFAULT_OFFSETS.duplicate()
		DirAccess.make_dir_recursive_absolute(LIBRARY.get_base_dir())
		ResourceSaver.save(library, LIBRARY)
		library.take_over_path(LIBRARY)
	_build_ui()
	character = ModularCharacter.new()
	_pivot.add_child(character)
	get_window().files_dropped.connect(func(files: PackedStringArray) -> void: add_files(files))
	refresh(true)
	if library.characters.is_empty():
		say("Add some character files to start. You can also drop them on this window.")


# --- library -------------------------------------------------------------------

func add_files(files: PackedStringArray) -> void:
	if busy:
		return
	busy = true
	var notes: PackedStringArray = PackedStringArray()
	var first: bool = library.characters.is_empty()
	var fresh: Array = []
	for i: int in files.size():
		var f: String = files[i]
		if not f.get_extension().to_lower() in ["fbx", "glb", "gltf", "tscn", "scn"]:
			continue
		await _show("Reading %s (%d of %d)" % [f.get_file(), i + 1, files.size()])
		var got: Dictionary = MCCSource.load_file(f, _combine.button_pressed)
		notes.append_array(got.notes)
		for src: MCCSource in got.characters:
			library.dress(src, f)
			fresh.append([src, f, _combine.button_pressed])
	var old: Array = await _read_library(notes, fresh)
	await _show("Looking for shared edges and clothing")
	var changed: bool = library.learn_seams((old + fresh).map(func(e: Array) -> MCCSource: return e[0]))
	await _cut(old + fresh if changed else fresh, notes)
	busy = false
	refresh(first or changed)
	say("Added %d. %s %s\n%s" % [fresh.size(), library.seam_report(), library.uv2_report(), "\n".join(notes)])


## Reads every source file again and cuts it with the current settings.
func recut() -> void:
	if busy or library.characters.is_empty():
		return
	busy = true
	library.split_feet = _feet.button_pressed
	library.follow_loops = _loops.button_pressed
	library.follow_colours = _colours.button_pressed
	library.make_uv2 = _uv2.button_pressed
	library.rim_match = _rim.value * 0.01
	library.taper = _taper.value
	for k: String in _sliders:
		library.offsets[k] = _sliders[k].value
	var notes: PackedStringArray = PackedStringArray()
	var all: Array = await _read_library(notes, [])
	await _show("Looking for shared edges and clothing")
	library.learn_seams(all.map(func(e: Array) -> MCCSource: return e[0]))
	await _cut(all, notes)
	busy = false
	refresh(true)
	say("Cuts updated. %s %s\n%s" % [library.seam_report(), library.uv2_report(), "\n".join(notes)])


func _show(text: String) -> void:
	say(text)
	await get_tree().process_frame
	await get_tree().process_frame


## Everything already in the library as [source, file, combine], except what `skip` replaces.
func _read_library(notes: PackedStringArray, skip: Array) -> Array:
	var out: Array = []
	var by_file: Dictionary = {}
	for c: String in library.characters:
		var e: Dictionary = library.characters[c]
		by_file[[e.source, e.combine]] = true
	for s: Array in skip:
		by_file.erase([s[1], s[2]])
	for key: Array in by_file:
		await _show("Reading %s" % key[0].get_file())
		if not FileAccess.file_exists(key[0]) and not ResourceLoader.exists(key[0]):
			notes.append("%s has moved, so its old cuts were kept" % key[0].get_file())
			continue
		for src: MCCSource in MCCSource.load_file(key[0], key[1]).characters:
			if _in_library(src.name, key[0]):  # else the user removed it earlier
				library.dress(src, key[0])
				out.append([src, key[0], key[1]])
	return out


func _cut(list: Array, notes: PackedStringArray) -> void:
	for i: int in list.size():
		await _show("Cutting %s (%d of %d)" % [list[i][0].name, i + 1, list.size()])
		var note: String = library.add(list[i][0], list[i][1], list[i][2])
		if note != "":
			notes.append(note)
	library.save()


func _in_library(mesh_name: String, file: String) -> bool:
	for e: Dictionary in library.characters.values():
		if e.source == file and e.mesh == mesh_name:
			return true
	return false


func selected() -> String:
	var s: PackedInt32Array = _list.get_selected_items()
	return _list.get_item_text(s[0]) if s.size() > 0 else ""


## Uses an image, or a Godot material, for the chosen material of every selected
## character. Packs have several atlases, so each character remembers its own.
func set_texture(path: String) -> void:
	var is_image: bool = path.get_extension().to_lower() in ["png", "tga", "jpg", "jpeg"]
	if not is_image:
		path = ProjectSettings.localize_path(path)
		if not path.begins_with("res://") or not load(path) is Material:
			say("%s isn't a material in this project. Copy it and its textures into the project first, or choose an image." % path.get_file())
			return
	var which: String = "" if _which.selected <= 0 else _which.get_item_text(_which.selected)
	for i: int in _list.get_selected_items():
		var e: Dictionary = library.characters[_list.get_item_text(i)]
		if which == "":
			e.texture = path
		elif which in e.get("materials", PackedStringArray()):
			var extra: Dictionary = e.get("extra", {}).duplicate()
			extra[which] = path
			e.extra = extra
	await recut()


## Lists the materials of the selected characters: the atlas, then any others.
func _list_materials() -> void:
	var was: String = "" if _which.selected <= 0 else _which.get_item_text(_which.selected)
	_which.clear()
	_which.add_item("Main material")
	var seen: Dictionary = {}
	for i: int in _list.get_selected_items():
		var names: PackedStringArray = library.characters[_list.get_item_text(i)].get("materials", PackedStringArray())
		for m: String in names.slice(1):
			if not seen.has(m):
				seen[m] = true
				_which.add_item(m)
				if m == was:
					_which.select(_which.item_count - 1)
	_which.disabled = _which.item_count < 2


## Makes the given file's skeleton the one all parts are fitted to.
func set_reference(path: String) -> void:
	var root: Node = MCCSource.open_scene(path)
	var sk: Skeleton3D = null
	if root != null:
		for n: Node in root.find_children("*", "Skeleton3D", true, false):
			sk = n
			break
	if sk == null:
		say("No skeleton in %s" % path.get_file())
	else:
		var rig: MCCRig = MCCRig.from_skeleton(sk, root)
		if rig.error != "":
			say("Can't use that skeleton: %s" % rig.error)
		else:
			library.set_rig(rig)
			library.save()
			await recut()
			say("Everything now fits the skeleton in %s" % path.get_file())
	if root != null:
		root.free()


func remove_selected() -> void:
	for i: int in _list.get_selected_items():
		library.characters.erase(_list.get_item_text(i))
	library.save()
	for slot: String in character.parts.keys():
		if not library.characters.has(character.parts[slot]):
			character.set_part(slot, "")
	refresh(false)


func wear(who: String) -> void:
	for slot: String in library.slots():
		if library.is_head_only(who) and not slot in ["Head", "Headgear"]:
			continue  # keep the body that is on
		if not _locks[slot].button_pressed:
			character.set_part(slot, who if library.characters[who].parts.has(slot) else "")
	_sync_pickers()


func randomise() -> void:
	if library.characters.is_empty():
		return
	var locked: PackedStringArray = PackedStringArray()
	for slot: String in _locks:
		if _locks[slot].button_pressed:
			locked.append(slot)
	character.randomize_parts(null, _matching.button_pressed, locked)
	character.skin_variation = randf() * 10.0
	_sync_pickers()


func refresh(rebuild: bool) -> void:
	_list.clear()
	for c: String in library.characters:
		_list.add_item(c)
	_list_materials()
	if rebuild:
		var keep: Dictionary = character.parts.duplicate()
		character.library = library
		for slot: String in keep.keys():
			if not library.names_with(slot).has(keep[slot]) or not slot in library.slots():
				keep.erase(slot)
		if keep.is_empty() and not library.characters.is_empty():
			for slot: String in library.slots():
				if library.characters.values()[0].parts.has(slot):
					keep[slot] = library.characters.keys()[0]
		character.parts = keep
	_build_slots()
	_build_swatches()
	_apply_spread()
	_place_dots()
	_check_uv2()


# --- saving --------------------------------------------------------------------

func save_scene(path: String) -> void:
	var root: Node3D = character.to_plain_scene(path.get_file().get_basename())
	var ps: PackedScene = PackedScene.new()
	ps.pack(root)
	var err: Error = ResourceSaver.save(ps, path)
	root.free()
	say("Saved %s" % path if err == OK else "Couldn't save: %s" % error_string(err))


func export_glb(path: String) -> void:
	if busy:
		return
	busy = true
	var note: String = ""
	var root: Node3D = character.to_plain_scene(path.get_file().get_basename(), true)
	if character.skin_material is ShaderMaterial:  # a GLB can't hold its shader, but can hold pictures of it
		await _show("Baking the skin into textures")
		if await MCCBake.bake(root, self, _glb_size.get_selected_id()):
			note = ", with the skin baked into textures"
		else:
			note = ". This skin material couldn't be baked, so the skin has its plain colour."
			var material: Material = character.skin_material
			character.skin_material = null
			root.free()
			root = character.to_plain_scene(path.get_file().get_basename(), true)
			character.skin_material = material
	MCCBake.tidy(root)
	var doc: GLTFDocument = GLTFDocument.new()
	var state: GLTFState = GLTFState.new()
	var err: Error = doc.append_from_scene(root, state)
	if err == OK:
		err = doc.write_to_filesystem(state, path)
	root.free()
	busy = false
	say("Saved %s%s" % [path, note] if err == OK else "Couldn't export: %s" % error_string(err))


# --- preview -------------------------------------------------------------------

func _process(delta: float) -> void:
	if walking:
		clock += delta
		pose(clock)
	_camera.position = Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * distance + Vector3(0, 0.95, 0)
	_camera.look_at(Vector3(0, 0.95, 0))


## A rough walk with bent elbows and a turning head, to show every joint moving.
func pose(t: float) -> void:
	var a: float = sin(t * 5.0)
	turn("spine0", Vector3.UP, a * 0.15)
	turn("neck", Vector3.UP, sin(t * 1.3) * 0.6)
	turn("head", Vector3.RIGHT, sin(t * 2.1) * 0.25)
	for s: String in ["l", "r"]:
		var k: float = 1.0 if s == "l" else -1.0
		var down: Basis = Basis(Vector3.BACK, -k * 1.15)
		turn("upperarm_" + s, Vector3.ZERO, 0.0, Basis(Vector3.RIGHT, k * a * 0.6) * down)
		turn("lowerarm_" + s, Vector3.UP, -k * (0.7 + 0.4 * k * -a))
		turn("hand_" + s, Vector3.BACK, sin(t * 3.0) * 0.4)
		turn("upperleg_" + s, Vector3.RIGHT, -k * a * 0.6)
		turn("lowerleg_" + s, Vector3.RIGHT, 0.45 + 0.45 * k * a)
		turn("foot_" + s, Vector3.RIGHT, -0.25)


## Rotates a bone about axes given in world space at rest.
func turn(role: String, axis: Vector3, angle: float, by: Basis = Basis.IDENTITY) -> void:
	var rig: MCCRig = library.rig()
	if rig == null or character.skeleton == null or not rig.has(role):
		return
	var b: int = rig.bone_of[role]
	var w: Basis = rig.world[b].basis.orthonormalized()
	var r: Basis = by if axis == Vector3.ZERO else Basis(axis, angle)
	character.skeleton.set_bone_pose_rotation(b, (rig.rests[b].basis.orthonormalized() * (w.inverse() * r * w)).get_rotation_quaternion())


func _apply_spread() -> void:
	var dirs: Dictionary = {Head = Vector3(0, 1, 0), Headgear = Vector3(0, 1.6, 0), Torso = Vector3.ZERO, UpperArmL = Vector3(.7, 0, 0), LowerArmL = Vector3(1.4, 0, 0),
		HandL = Vector3(2.1, 0, 0), Hips = Vector3(0, -.8, 0), LegL = Vector3(.3, -1.6, 0), FootL = Vector3(.3, -2.2, 0)}
	for slot: String in library.slots():
		var mi: MeshInstance3D = character.part_node(slot)
		if mi == null:
			continue
		var d: Vector3 = dirs[slot.left(-1) + "L"] if slot.ends_with("R") else dirs[slot]
		if slot.ends_with("R"):
			d.x = -d.x
		mi.position = character.skeleton.transform.basis.inverse() * d * spread * 0.3


## Yellow dots on the points of every shared loop, shown for the rest pose.
func _place_dots() -> void:
	var pts: PackedVector3Array = PackedVector3Array()
	for k: String in library.seams:
		pts.append_array(library.seams[k].points)
	_dots.multimesh.instance_count = pts.size()
	for i: int in pts.size():
		_dots.multimesh.set_instance_transform(i, Transform3D(Basis.IDENTITY, pts[i]))


func _on_view_input(e: InputEvent) -> void:
	if e is InputEventMouseMotion and e.button_mask & (MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_RIGHT):
		yaw -= e.relative.x * 0.01
		pitch = clampf(pitch + e.relative.y * 0.01, -1.4, 1.4)
	elif e is InputEventMouseButton and e.pressed:
		if e.button_index == MOUSE_BUTTON_WHEEL_UP:
			distance = maxf(0.6, distance * 0.9)
		elif e.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			distance = minf(8.0, distance * 1.1)


# --- interface -----------------------------------------------------------------

func say(text: String) -> void:
	_log.text = text.strip_edges()


func _button(text: String, tip: String, action: Callable) -> Button:
	var b: Button = Button.new()
	b.text = text
	b.tooltip_text = tip
	b.size_flags_horizontal = SIZE_EXPAND_FILL
	b.pressed.connect(action)
	return b


func _check(text: String, tip: String, on: bool = false) -> CheckBox:
	var c: CheckBox = CheckBox.new()
	c.text = text
	c.tooltip_text = tip
	c.button_pressed = on
	return c


func _heading(text: String) -> Label:
	var l: Label = Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 18)
	return l


func _row(items: Array) -> HBoxContainer:
	var r: HBoxContainer = HBoxContainer.new()
	for i: Control in items:
		r.add_child(i)
	return r


func _side(width: int) -> VBoxContainer:
	var m: MarginContainer = MarginContainer.new()
	for s: String in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + s, 10)
	m.custom_minimum_size.x = width
	var v: VBoxContainer = VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	m.add_child(v)
	return v


func _build_ui() -> void:
	var cols: HBoxContainer = HBoxContainer.new()
	cols.set_anchors_preset(PRESET_FULL_RECT)
	add_child(cols)
	_dialog = FileDialog.new()
	_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_dialog.use_native_dialog = true
	add_child(_dialog)

	var left: VBoxContainer = _side(300)
	cols.add_child(left.get_parent())
	left.add_child(_heading("Characters"))
	left.add_child(_button("Add characters...", "Choose one or more FBX, GLB or scene files",
		func() -> void: _ask(FileDialog.FILE_MODE_OPEN_FILES, ["*.fbx,*.glb,*.gltf,*.tscn,*.scn;Characters"], add_files)))
	_combine = _check("Treat each file as one character", "Turn on if a file holds one character split over several meshes.\nLeave off for files that hold many characters on one skeleton.")
	left.add_child(_combine)
	_list = ItemList.new()
	_list.select_mode = ItemList.SELECT_MULTI
	_list.size_flags_vertical = SIZE_EXPAND_FILL
	_list.tooltip_text = "Double-click to wear the whole character"
	_list.item_activated.connect(func(i: int) -> void: wear(_list.get_item_text(i)))
	_list.multi_selected.connect(func(_i: int, _on: bool) -> void: _list_materials())
	left.add_child(_list)
	_which = OptionButton.new()
	_which.tooltip_text = "Which material Set texture changes. Some characters have a second one, such as a chain."
	_which.clip_text = true
	_which.fit_to_longest_item = false
	left.add_child(_which)
	left.add_child(_row([
		_button("Set texture...", "Choose an image or a Godot material for the selected characters", func() -> void:
			if selected() == "":
				say("Select a character first.")
				return
			_ask(FileDialog.FILE_MODE_OPEN_FILE, ["*.png,*.tga,*.jpg,*.jpeg;Textures", "*.tres,*.res,*.material;Godot materials"], set_texture)),
		_button("Remove", "Take the selected characters out of the library", remove_selected)]))
	left.add_child(_button("Fit to skeleton...", "Fit every part to the skeleton in this file.\nUse the model your animations were made for.",
		func() -> void: _ask(FileDialog.FILE_MODE_OPEN_FILE, ["*.fbx,*.glb,*.gltf,*.tscn,*.scn;Characters"], set_reference)))
	_log = Label.new()
	_log.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_log.custom_minimum_size.y = 165
	_log.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_log.clip_text = true
	left.add_child(_log)

	var box: SubViewportContainer = SubViewportContainer.new()
	box.stretch = true
	box.size_flags_horizontal = SIZE_EXPAND_FILL
	box.gui_input.connect(_on_view_input)
	cols.add_child(box)
	var view: SubViewport = SubViewport.new()
	view.own_world_3d = true
	view.msaa_3d = Viewport.MSAA_4X
	box.add_child(view)
	var env: WorldEnvironment = WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.30, 0.33, 0.38)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color.WHITE
	env.environment.ambient_light_energy = 0.55
	view.add_child(env)
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.rotation = Vector3(-0.8, 0.6, 0)
	view.add_child(sun)
	_pivot = Node3D.new()
	view.add_child(_pivot)
	_dots = MultiMeshInstance3D.new()
	_dots.multimesh = MultiMesh.new()
	_dots.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	var ball: SphereMesh = SphereMesh.new()
	ball.radius = 0.006
	ball.height = 0.012
	ball.radial_segments = 8
	ball.rings = 4
	var glow: StandardMaterial3D = StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.albedo_color = Color(1.0, 0.95, 0.35)
	glow.no_depth_test = true
	ball.material = glow
	_dots.multimesh.mesh = ball
	_dots.visible = false
	view.add_child(_dots)
	_camera = Camera3D.new()
	_camera.fov = 40
	view.add_child(_camera)

	var right: VBoxContainer = _side(360)
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.custom_minimum_size.x = 380
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.get_parent().size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(right.get_parent())
	cols.add_child(scroll)
	right.add_child(_heading("Parts"))
	_slots_box = GridContainer.new()
	_slots_box.columns = 3
	right.add_child(_slots_box)
	_matching = _check("Match left and right", "Randomise gives both arms and both legs the same source", true)
	right.add_child(_matching)
	right.add_child(_button("Randomise", "Locked parts stay as they are", randomise))

	right.add_child(_heading("Skin"))
	_skin_type = OptionButton.new()
	_skin_type.size_flags_horizontal = SIZE_EXPAND_FILL
	_skin_type.tooltip_text = "What bare skin is made of. Materials saved in modular_character/skins are listed here."
	_skin_type.add_item("Painted")
	_skin_type.set_item_metadata(0, "")
	for f: String in ResourceLoader.list_directory(SKIN_FOLDER):
		if f.get_extension() == "tres":
			_skin_type.add_item(f.get_basename().capitalize())
			_skin_type.set_item_metadata(-1, SKIN_FOLDER.path_join(f))
	_skin_type.item_selected.connect(func(i: int) -> void: set_skin_type(_skin_type.get_item_metadata(i)))
	var type: Label = Label.new()
	type.text = "Type"
	type.custom_minimum_size.x = 100
	right.add_child(_row([type, _skin_type]))
	_blotches = _button("Move the blotches", "Puts the marks on a zombie or realistic skin in other places", func() -> void:
		character.skin_variation = randf() * 10.0)
	_blotches.disabled = true
	right.add_child(_blotches)
	_follow_head = _check("Match the head", "Bare skin on the body takes the colour of the head that is on.\nPick a swatch below to use another colour for the head and body.", true)
	_follow_head.toggled.connect(func(on: bool) -> void: set_skin(Color(0, 0, 0, 0) if on else character.current_skin()))
	right.add_child(_follow_head)
	_swatches = HFlowContainer.new()
	right.add_child(_swatches)
	_picker = ColorPickerButton.new()
	_picker.size_flags_horizontal = SIZE_EXPAND_FILL
	_picker.edit_alpha = false
	_picker.custom_minimum_size.y = 28
	_picker.color_changed.connect(set_skin)
	var any: Label = Label.new()
	any.text = "Any colour"
	any.custom_minimum_size.x = 100
	right.add_child(_row([any, _picker]))

	right.add_child(_heading("Preview"))
	var walk: CheckBox = _check("Walk", "Moves every joint so you can check the seams")
	walk.toggled.connect(func(on: bool) -> void:
		walking = on
		if not on and character.skeleton != null:
			character.skeleton.reset_bone_poses())
	right.add_child(walk)
	var dots: CheckBox = _check("Show shared loops", "Yellow dots mark the points your characters have in common")
	dots.toggled.connect(func(on: bool) -> void: _dots.visible = on)
	right.add_child(dots)
	_show_uv2 = _check("Show second UV map", "Paints every part with squares laid out by its second UV map (UV2).\nParts without one are grey.")
	_show_uv2.toggled.connect(func(_on: bool) -> void: _check_uv2())
	right.add_child(_show_uv2)
	right.add_child(_slider("Pull apart", 0.0, 1.0, 0.0, func(v: float) -> void:
		spread = v
		_apply_spread())[0])

	right.add_child(_heading("Cuts"))
	_loops = _check("Follow shared edge loops", "Cut along the ring of edges your characters have in common.\nOff: flat cuts at the sliders below.", library.follow_loops)
	right.add_child(_loops)
	_colours = _check("Cut where clothing ends", "At the waist and knees, use the colours to find the top of a belt or boot\nand cut there. Needs the characters' textures.", library.follow_colours)
	right.add_child(_colours)
	var rim: Array = _slider("Match rims (cm)", 0.0, 5.0, library.rim_match * 100.0, Callable())
	rim[0].tooltip_text = "Rims this close to the shared loop are moved onto it"
	_rim = rim[1]
	right.add_child(rim[0])
	var taper: Array = _slider("Taper joins", 0.0, 1.0, library.taper, Callable())
	taper[0].tooltip_text = "Brings both sides of the waist and knee joins towards one size, so there is less\nof a step. Thick clothing is drawn in near the cut and slim parts are let out."
	_taper = taper[1]
	right.add_child(taper[0])
	for k: String in CUT_LABELS:
		var s: Array = _slider(CUT_LABELS[k], -0.6, 0.9, library.offsets.get(k, 0.0), Callable())
		_sliders[k] = s[1]
		right.add_child(s[0])
	_feet = _check("Separate feet", "Also cut at the ankles", library.split_feet)
	right.add_child(_feet)
	_uv2 = _check("Unwrap a second UV map", "Gives a new UV2 to characters that have none, or one that overlaps or runs off the square.\nUsable ones are kept. Takes effect with Re-cut everything.", library.make_uv2)
	right.add_child(_uv2)
	right.add_child(_button("Re-cut everything", "Cut every character again with these settings", recut))

	right.add_child(_heading("Save"))
	_name = LineEdit.new()
	_name.text = "NewCharacter"
	right.add_child(_name)
	_glb_size = OptionButton.new()
	_glb_size.size_flags_horizontal = SIZE_EXPAND_FILL
	_glb_size.tooltip_text = "How wide to make the textures when a zombie or realistic skin is saved in a GLB.\nLarger is sharper, but makes a bigger file."
	for size: int in MCCBake.SIZES:
		_glb_size.add_item("%d pixels" % size, size)
	_glb_size.select(1)
	var wide: Label = Label.new()
	wide.text = "GLB skin"
	wide.custom_minimum_size.x = 100
	right.add_child(_row([wide, _glb_size]))
	right.add_child(_row([
		_button("Godot scene", "Saves into res://characters", func() -> void:
			DirAccess.make_dir_recursive_absolute("res://characters")
			save_scene("res://characters/%s.tscn" % _name.text.validate_filename())),
		_button("GLB", "For other engines or Blender", func() -> void:
			DirAccess.make_dir_recursive_absolute("res://characters")
			export_glb("res://characters/%s.glb" % _name.text.validate_filename()))]))


func _slider(text: String, lo: float, hi: float, value: float, changed: Callable) -> Array:
	var l: Label = Label.new()
	l.text = text
	l.custom_minimum_size.x = 100
	var s: HSlider = HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = 0.01
	s.value = value
	s.size_flags_horizontal = SIZE_EXPAND_FILL
	s.size_flags_vertical = SIZE_SHRINK_CENTER
	var n: Label = Label.new()
	n.text = "%.2f" % value
	n.custom_minimum_size.x = 44
	s.value_changed.connect(func(v: float) -> void:
		n.text = "%.2f" % v
		if changed.is_valid():
			changed.call(v))
	return [_row([l, s, n]), s]


## Colours all bare skin; a clear colour goes back to matching the head.
func set_skin(colour: Color) -> void:
	character.skin_colour = colour
	_sync_skin()


## Gives bare skin the material in this file, or its painted look for "".
func set_skin_type(path: String) -> void:
	character.skin_material = null if path == "" else load(path) as Material
	_blotches.disabled = character.skin_material == null
	if path != "" and character.skin_is_outdated():
		say("Some of these parts were cut with an older version. Press Re-cut everything to give them this skin.")


func _check_uv2() -> void:
	var m: ShaderMaterial = null
	if _show_uv2.button_pressed:
		m = ShaderMaterial.new()
		m.shader = load(UV2_CHECK)
	for slot: String in library.slots():
		var mi: MeshInstance3D = character.part_node(slot)
		if mi != null:
			mi.material_override = m


func _sync_skin() -> void:
	_follow_head.set_pressed_no_signal(character.skin_colour.a == 0.0)
	_picker.color = Color(character.current_skin(), 1.0)


## The skin colours of the characters in the library, then a set of ready-made ones.
func _build_swatches() -> void:
	for c: Node in _swatches.get_children():
		c.queue_free()
	var shown: Dictionary = {}
	for who: String in library.characters:
		var own: Color = library.skin_colour_of(who)
		if own.a > 0.0 and not shown.has(own.to_html(false)):
			shown[own.to_html(false)] = who
	for html: String in SKINS:
		if not shown.has(html):
			shown[html] = ""
	for html: String in shown:
		var b: Button = Button.new()
		b.custom_minimum_size = Vector2(28, 28)
		b.tooltip_text = "#" + html if shown[html] == "" else "#%s, from %s" % [html, shown[html]]
		for state: String in ["normal", "hover", "pressed"]:
			var box: StyleBoxFlat = StyleBoxFlat.new()
			box.bg_color = Color(html)
			box.set_corner_radius_all(4)
			box.set_border_width_all(0 if state == "normal" else 2)
			box.border_color = Color.WHITE
			b.add_theme_stylebox_override(state, box)
		b.pressed.connect(set_skin.bind(Color(html)))
		_swatches.add_child(b)
	_sync_skin()


func _build_slots() -> void:
	for c: Node in _slots_box.get_children():
		c.queue_free()
	var locked: Dictionary = {}
	for slot: String in _locks:
		locked[slot] = _locks[slot].button_pressed
	_pickers.clear()
	_locks.clear()
	for slot: String in library.slots():
		var l: Label = Label.new()
		l.text = SLOT_LABELS[slot]
		l.custom_minimum_size.x = 100
		var o: OptionButton = OptionButton.new()
		o.size_flags_horizontal = SIZE_EXPAND_FILL
		o.clip_text = true
		o.fit_to_longest_item = false
		o.add_item("(none)")
		for c: String in library.names_with(slot):
			o.add_item(c)
		o.item_selected.connect(func(i: int) -> void:
			character.set_part(slot, "" if i == 0 else o.get_item_text(i))
			_sync_skin())
		var k: CheckBox = _check("Lock", "Keep this part when randomising", locked.get(slot, false))
		_pickers[slot] = o
		_locks[slot] = k
		for n: Control in [l, o, k]:
			_slots_box.add_child(n)
	_sync_pickers()


func _sync_pickers() -> void:
	_sync_skin()
	for slot: String in _pickers:
		var o: OptionButton = _pickers[slot]
		o.select(0)
		for i: int in o.item_count:
			if i > 0 and o.get_item_text(i) == character.parts.get(slot, ""):
				o.select(i)


func _ask(mode: FileDialog.FileMode, filters: Array, then: Callable) -> void:
	if busy:
		return
	for sig: Signal in [_dialog.files_selected, _dialog.file_selected]:
		for c: Dictionary in sig.get_connections():
			sig.disconnect(c.callable)
	_dialog.file_mode = mode
	_dialog.filters = PackedStringArray(filters)
	if mode == FileDialog.FILE_MODE_OPEN_FILES:
		_dialog.files_selected.connect(then)
	else:
		_dialog.file_selected.connect(then)
	_dialog.popup_centered(Vector2i(900, 600))
