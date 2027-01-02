# Modular Character Builder

Cuts rigged characters into sealed, swappable parts and mixes them on one skeleton.
Made and tested with Godot 4.8. No plugins or Blender needed.

## Start

1. Open this folder as a project in Godot and press F5.
2. **Add characters...** and pick your FBX files (or drop them on the window). GLB and
   project scenes work too.
3. Pick parts on the right, or press **Randomise**. Lock the ones you want to keep.
4. **Walk** and **Pull apart** let you check the seams.
5. **Godot scene** or **GLB** saves the result into `characters/`.

A file with many characters on one skeleton gives one library entry per character. If a
single character is split over several meshes, tick *Treat each file as one character*.

If characters come in white or grey, select them and use **Set texture...** with the pack's
atlas. It looks for one by itself in the model's folder and in `Textures` folders above it.
Each character keeps its own choice, so select the ones that share a texture and set it for
them together. You can also pick a Godot material (`.tres`) from this project. If a character
has a second material, such as a chain, choose it in the list above the button first.

## Sidekick heads

Add a Synty Sidekick character (GLB or FBX, with its separate `SK_...` meshes) like any other
file. Only its head is used: face, eyes, ears, hair and headgear are moved onto the shared
skeleton and the neck is cut to match. The rest of its body is left out.

- **Headgear** is a part of its own, so a helmet can go on and off. **(none)** takes it off.
  Randomise puts a head's own headgear on about half the time.
- Double-clicking a Sidekick in the list changes the head and headgear and keeps the body.
- The face keeps the shape it was saved with. Expressions are not kept.
- If the file has no texture, choose one with **Set texture...** once. Later Sidekick heads
  start with the same one.

## Skin colour

With **Match the head** on, bare skin on the whole body takes the colour of the head you pick.
Click a swatch, or the **Any colour** bar, to use another colour for the head and the body.
Randomise leaves your choice alone. Tick **Match the head** to go back.

Skin is found by its colour: the one that covers the face and turns up on the body too. Paint,
scars, slime and very discoloured skin on mutants stay as they are. Parts cut with an older
version don't change colour until you press **Re-cut everything**.

### Skin materials

Skin can take a whole material in place of a colour. Choose it under **Type**:

- **Painted** is the flat colour the characters come with.
- **Zombie** has blotches, veins, wet sores and black dead limbs.
- **Realistic** has pores, flushed patches, freckles and softer light.

**Move the blotches** puts the marks in other places, and **Randomise** does so too. Any
material (`.tres`) you save in `modular_character/skins/` is listed as well, from the next start.
In a game, set it from code:

    c.skin_material = load("res://modular_character/skins/zombie.tres")
    c.skin_variation = randf() * 10.0  # other blotches for each character

- Open a `.tres` to change it, for example `rot` and `wetness`, or `freckles` and `blood`.
- The skin colour still counts: it tints the material.
- Parts cut with an older version need **Re-cut everything** first.
- These two use no UV map. Each skin point stores where it sits on the resting character, and the
  pattern is looked up there, so it runs across cuts and stays put when the character moves.
  A material of your own can read the place from `CUSTOM0.xyz`; see `skin_common.gdshaderinc`.
- Mutants' bruised limbs take the material too, though a plain skin colour leaves them alone.
  Slime, eyes and paint keep their own look.
- GLB files can't hold these shaders, so **GLB** bakes the skin into colour, bump and roughness
  textures made for that one character. **GLB skin** sets how wide they are: 2048 pixels makes a
  file of about 17 MB, 1024 about 5 MB. The baked skin looks nearly the same, but light no
  longer bleeds red into the shade of a realistic one. A **Godot scene** keeps the live material.
- A shader of your own is baked the same way if it has a plain `fragment()` function. If it
  can't be, the GLB gets the painted skin and a message says so.

## Second UV map

Polygon characters take their colours from small patches of one texture, so their first UV map
can't hold a painted or baked texture of their own. For that, tick **Unwrap a second UV map**
under Cuts and press **Re-cut everything**. Characters with no second map (UV2), or with one
that overlaps, leaves parts out or runs off the square, get a new one. Usable ones are kept.

- **Show second UV map** under Preview draws a chequerboard with it. Grey means there is none.
- The map is made for the whole character before it is cut, so one texture covers all the parts
  that came from that character. Parts from two characters need a texture each.
- Cutting again makes the map again. It only changes if the source file does, or the version of
  Godot, so keep a copy of `library/` once you have painted for it.
- It needs the Godot editor, or a project run from it. An exported game can't make one.
- The zombie and realistic skins don't need it.

## Your animations

The first character you add supplies the skeleton all parts share. To use a different
one, choose **Fit to skeleton...** and pick the model (or imported scene) your animations
were made for. Do this if you retarget with a BoneMap on import, because that renames bones.

## Where it cuts

The builder looks for rings of edges that at least two of your characters have in common
at the neck, shoulders, elbows, wrists, waist and knees, and cuts along those. Rims then
match point for point. **Show shared loops** marks them with yellow dots.

- Add characters from the same pack together. If a later one changes the shared loops,
  everything is cut again for you.
- **Match rims** moves a rim onto the shared loop when it is within that distance, which
  covers thinner arms and thicker sleeves. Set it to 0 to leave every mesh as it was.
- A character without that exact ring is cut along its own nearest ring.
- Joints with no shared loop get a flat cut. The message on the left says which.

### Belts, trousers and boots

At the waist and knees, **Cut where clothing ends** reads each character's own texture to
find where one colour stops and another starts, all the way round: the top of a belt, the
end of a trouser leg, the top of a boot. It then cuts along that edge, so a belt stays whole.

- Clothing ends at different heights, so the builder picks the height that suits most of
  them and slides each character's edge onto it, by up to 7 cm. Parts then meet at one level.
- A character with no such edge near the joint gets a flat cut at the same level.
- It needs textures. Set them first, or set them later and everything is cut again.
- Turn it off, then **Re-cut everything**, to go back to shared loops and flat cuts.

### Tapered joins

Parts from different characters meet at one level but not always at one thickness, so a
bulky belt over a slim waist leaves a step. **Taper joins** draws thick rims in and lets slim
ones out, towards the middle size of all your characters, over 10 cm either side of the
waist and knee cuts. 0 leaves every mesh as it was and 1 brings the rims fully to one size.
Press **Re-cut everything** to apply it.

## Moving a cut

The **Cuts** sliders slide each cut along its bone. With shared loops on, they move where it
looks, so a nudge picks the next ring along. Press **Re-cut everything** to apply.
Keep the source files where they are, since re-cutting reads them again.

## Using the parts in a game

Copy `modular_character/` and `library/` into the game, at the same paths.

    var c: ModularCharacter = ModularCharacter.new()
    c.library = load("res://library/library.tres")
    add_child(c)
    c.randomize_parts()
    c.set_part("Head", "SM_Chr_Astronaut")
    c.skin_colour = Color("8fbf5a")  # leave it out to match the head

A scene saved with **Godot scene** has no script, but it does use the files in `library/`.

Each part lists only the bones that move it, usually 2 to 10, in a skin saved beside its
mesh (`Head_mesh.res`, `Head_skin.res`). To place a part yourself, set both on the
MeshInstance3D: `library.skin_of(mesh)` gives the skin. The shared skeleton keeps every bone,
so animations and attachments work as before. Parts cut with an older version keep the full
list until you press **Re-cut everything**. Scenes saved before that go on using the old
part files, so save them again to update them.

## What stays out of this repository

This repository holds code only. Synty packs are licensed assets, and the parts cut from
them are too, so `.gitignore` leaves out `library/`, `characters/` and model files. Keep pack
textures outside this folder, since images are not ignored.

## Working on the code

- Write types out in full (`var x: float = 2.5`), without `:=`.
- Where a whole-number division should round down, say so with `floori(a / 3.0)`.

The project settings turn on editor warnings for both.

## What to expect

- Helmets, hair, backpacks and pads that follow one bone stay whole.
- Where two parts differ in thickness you see a step, with a flat cap instead of a hole.
  **Taper joins** makes it smaller.
- Legs that bend backwards, like an animal's, are parted behind the knee. They join other
  characters' hips there, with the shin set back.
- The waist and legs vary most between characters, so that is where steps show. Slide the
  cut, or pick parts of a similar cut and thickness.
- Meshes that aren't a whole body, such as a cape attachment, are skipped and listed.
- Blend shapes can't be animated afterwards. Parts keep the shape the file was saved with.
- Red "No loader found" or "Can't open file" lines in the console while adding an FBX are
  Godot looking for the texture path stored in that file. They are harmless.
