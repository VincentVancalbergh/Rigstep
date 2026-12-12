# Rigstep

A rigging tool made for gamers: give a 3D character a skeleton and skin weights, with controls that feel like a game editor instead of a professional 3D suite.

## Purpose

Rigging a character means placing a skeleton inside the model and deciding which bones move which parts of the mesh. General 3D tools such as Blender can do this, but they are built for professionals. Their navigation and keyboard shortcuts differ from what people know from games and game engines, and the tutorials all assume those shortcuts. Editing a skeleton and painting weights can take hours of learning before the first character moves.

Rigstep does one job, rigging, and does it with controls a gamer already knows:

- Fly through the scene with the right mouse button and WASD, like in Unity, Unreal or Godot.
- Start from a skeleton that fits the target engine and drag its joints into place, instead of building bones from scratch.
- Let Rigstep propose the skin weights, then test them by grabbing a limb and pulling it.
- Fix weights by painting on the model, with the bone you are fixing highlighted.

Rigstep is a standalone app. It is also the rigging step of [Brikstep](https://github.com/VincentVancalbergh/Brikstep), which hands it the 3D models its pipelines generate. Rigstep does not need Brikstep.

## Target platform

A desktop app for Windows, macOS and Linux, built with [Godot 4](https://godotengine.org). Godot provides the 3D viewport, skeletons and skinned meshes, glTF import and export while the app runs, and physics for test poses.

## Workflow

1. **Import** a model (a mesh without a skeleton, or one with a skeleton that needs work).
2. **Skeleton:** choose a template and fit it to the model.
3. **Skinning:** Rigstep proposes weights for every bone.
4. **Refine:** test poses, adjust joints and paint weights until the model deforms well.
5. **Export** the rigged model.

### 1. Import

- glTF and GLB (the main format; it carries mesh, skeleton and weights in one file).
- OBJ for meshes without a skeleton.
- FBX (to verify: how well Godot's FBX import works at runtime).

### 2. Skeleton

- **Templates:** humanoid, quadruped, bird, and a single chain for tails, tentacles and snakes. Each template is available with the bone names and layout a target engine expects:
  - Godot (humanoid skeleton profile),
  - Unity (Humanoid avatar),
  - Unreal Engine (Mannequin),
  - Mixamo naming, so Mixamo animations can be retargeted.
- **Import a skeleton** from another rigged glTF file.
- **Fitting:** drag joints onto the model. A dropped joint lands inside the mesh, halfway between the front and back surface under the cursor, so it is always roughly in the right place. Mirroring is on by default: placing the left elbow also places the right one.
- **Editing:** add, remove, rename and re-parent bones; adjust bone roll with a handle instead of typing numbers.

### 3. Skinning proposal

- Rigstep computes starting weights from the skeleton and the mesh. A first version uses each vertex's distance to the nearest bones, followed by smoothing; a later version can add a heat-diffusion method like Blender's automatic weights.
- Models made of several separate parts (body, armour, hair) are handled per part, so a sword does not get weights from the hand's neighbours.

### 4. Refinement

- **Pose test:** grab any bone and drag it to see the mesh deform. A test animation (walk cycle, wave, crouch) plays on the current rig to show problems in motion. Test poses never change the skeleton itself.
- **Reposition:** move joints relative to the model at any time; weights follow unless they were painted by hand.
- **Weight painting:** select a bone, then paint its influence with a brush (add, subtract, smooth) or select an area with a lasso and set its weight with a slider. A heat-map colours the mesh by the selected bone's influence. Painting mirrors to the other side by default.
- **Undo** for every step, including weight strokes.

### 5. Export

- glTF or GLB with mesh, skeleton and weights, ready for Godot, Unity, Unreal Engine or Three.js.
- Rigstep's own project file keeps the source model, template choice and painted weights, so a rig can be reopened and changed.

## Controls

Rigstep uses the conventions of game editors. All keys can be changed in the settings.

| Action | Control |
|---|---|
| Fly the camera | Hold right mouse button, then WASD to move, Q and E for down and up, mouse to look |
| Move faster or slower while flying | Shift for faster, scroll wheel to change the flying speed |
| Move the focus point forward and back | Scroll wheel (when not flying) |
| Orbit around the focus point | Alt + left mouse button |
| Pan | Middle mouse button |
| Focus on the selection | F |
| Select a joint, bone or part | Left click |
| Move a joint | Drag it |
| Toggle mirroring | M |
| Brush size | [ and ] |
| Undo, redo | Ctrl+Z, Ctrl+Y |

A gamepad can fly the camera too: left stick to move, right stick to look, triggers for down and up.

## Using Rigstep from Brikstep

Brikstep starts Rigstep with the model generated by its 3D pipeline and the target engine:

```
rigstep --input entity.glb --output entity-rigged.glb --engine godot
```

Rigstep opens with that model loaded and the engine's skeleton template chosen. When the user exports, Rigstep writes the output file and exits, and Brikstep stores the result in its design document. The exact command line is to be decided when both sides are built.

## Status

Planned. Nothing is built yet; this README is the specification.

## License

GNU Affero General Public License v3.0, see [LICENSE](LICENSE).
