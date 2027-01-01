# Rigstep

A rigging tool made for gamers: give a 3D character a skeleton and skin weights, with controls that feel like a game editor instead of a professional 3D suite.

## Purpose

Rigging a character means placing a skeleton inside the model and deciding which bones move which parts of the mesh. General 3D tools such as Blender can do this, but they are built for professionals. Their navigation and keyboard shortcuts differ from what people know from games and game engines, and the tutorials all assume those shortcuts. Editing a skeleton and painting weights can take hours of learning before the first character moves.

Rigstep does one job, rigging, and does it with controls a gamer already knows:

- Fly through the scene with the right mouse button and WASD (ZQSD on AZERTY), like in Unity, Unreal or Godot.
- Start from a skeleton that is fitted to the model and drag its joints into place, instead of building bones from scratch.
- Let Rigstep propose the skin weights, then test them by grabbing a limb and pulling it.
- Fix weights by painting on the model, with the bone you are fixing highlighted.

Rigstep is a standalone app. It is also the rigging step of [Brikstep](https://github.com/VincentVancalbergh/Brikstep), which will hand it the 3D models its pipelines generate. Rigstep does not need Brikstep.

This README describes what Rigstep does now. What is still to come is under [Planned](#planned).

## Get Rigstep

- **In the browser:** <https://vincentvancalbergh.github.io/Rigstep/>, without installing anything.
- **As an app** for Windows, macOS and Linux, from the [latest release](https://github.com/VincentVancalbergh/Rigstep/releases/latest). The builds are not signed by a known publisher, so Windows and macOS warn when you first open the app. AI Access, Suggest and the room of the user in VR only work in the app.

Both are the same project, built with [Godot 4](https://godotengine.org).

## Workflow

1. **Import** a model (a mesh without a skeleton, or one with a skeleton that needs work).
2. **Skeleton:** choose a template. Rigstep fits it to the model, and you correct the joints.
3. **Skinning:** Rigstep proposes weights for every bone.
4. **Refine:** test poses, adjust joints and paint weights until the model deforms well.
5. **Export** the rigged model.

### 1. Import

- glTF and GLB (the main format; it carries mesh, skeleton and weights in one file).
- When a file already has a skeleton, Rigstep asks whether to use it or to start without one. Using it also keeps its skin weights. These count as painted by hand: they stay the same when a joint moves, until the user computes new weights. Animations in the file are not kept.
- **Open Example** shows a finished character in a second window, on another monitor when there is one, or in a new tab of the browser. Beginners can look there where the joints sit and what every bone moves while they work on their own model.

### 2. Skeleton

- **Templates:** humanoid and quadruped. The humanoid has the bone names of Godot's humanoid skeleton profile.
- **Humanoid:** Rigstep follows the arms, legs and fingers of the model from their tips to the body, and puts the joints there as a start. The arms can point sideways, hang down or be bent.
  - The joints of the spine, neck and head follow from the hips and shoulders. Under a skirt or a coat the hips are a guess.
  - Fingers that are apart are found one by one. Otherwise the hand gets fingers of the usual proportions, turned the way the hand points.
  - The feet show which way the model faces. A person that faces sideways or backwards is turned to face forward (+Z), also in the export.
  - When Rigstep cannot find two arms and two legs, the skeleton only gets the height of the model.
- **From a file:** the skeleton of another character, from a glTF, GLB or FBX file, so animations made for that character fit this model too. The bones keep their names. Rigstep finds the joints on the model when it is the skeleton of a person with the bone names of Godot, Unreal Engine or Mixamo, or an animal that was rigged with Rigstep. Any other skeleton only gets the size of the model, and the user puts the joints in place. The weights in the file are not used.
- **Quadruped:** engines have no standard skeleton for animals, so Rigstep uses one of its own, with names in the style of Godot's humanoid (such as `FrontLeftUpperLeg`).
  - Hips, spine, chest, neck, head, jaw, eyes, ears and tail, with four bones per leg and a shoulder blade for each front leg. Paws and hooves use the same bones: only the height of the joints differs. The number of neck and tail bones can be chosen.
  - `Nose` marks where the head ends, so the head bone points forward instead of up. Automatic weights leave it alone, like the jaw and the eyes.
  - Rigstep finds the feet, the back, the nose and the tail of the model and puts the joints there as a start.
  - An animal that faces sideways or backwards is turned to face forward (+Z), also in the export. Rigstep takes the larger end for the head. "Head is at the other end" corrects a wrong guess.
- **Fitting:** drag joints onto the model. A dropped joint lands inside the mesh, halfway between the front and back surface under the cursor, so it is always roughly in the right place. Turning off Snap to Middle keeps the depth the joint already has, seen from the camera. That way joints such as the eyes can be moved to the front of the model from a side view. Mirroring is on by default: placing the left elbow also places the right one. Child joints move along with their parent; holding Shift leaves them where they are.
- **Only Selected** hides every joint except the selected one and all joints below it, to work in crowded places such as the hands and the face. The bone list still shows the whole skeleton, to pick another joint.
- **Add Chain** adds a row of bones to the selected bone, for hair, a beard, a tail, a skirt or a cape. Those usually move with physics in the engine, such as `SpringBoneSimulator3D` in Godot. Wings are animated by hand instead, and are not what this is for.
  - Draw a line on the model, from the root to the tip, and choose a name and the number of bones. The bone it hangs on stays selected, to draw the next chain.
  - The joints lie in the middle of the model under the line. With Snap to Middle off they stay just below the surface, for a beard or the front of a skirt.
  - With Mirror on, the other side gets the same chain when the model has something there. A chain in the middle of the body becomes straight.
  - Added bones can be renamed and removed. Those of a template or a file cannot, because engines look for their names.
  - Added bones never change how the other bones point, so animations for the standard skeleton keep working.
- **Joint controls:** a panel in the corner of the screen, for small corrections to the selected joint. Three arrows move it along X, Y and Z, and three fields take exact numbers. They never snap to the middle of the model, whatever Snap to Middle says. Mirroring, Shift and undo work as when dragging the joint itself. The panel is seen from the same side as the model.
- **Bone roll:** the green ring in the joint controls rolls the bone of the selected joint around its own length. A green dot next to the joint itself shows which way the bone faces, and the status bar shows the angle. Rolling moves no joints and keeps the weights. With mirroring on, the bone on the other side rolls the opposite way.

### 3. Skinning proposal

- Rigstep computes starting weights from the skeleton and the mesh. It uses each vertex's distance to the nearest bones, followed by smoothing. The distance is how far it is to travel through the inside of the model and along its surface, not a straight line through the air. That way a hand does not pull at the clothes or wings next to it. A model that is only a thin shell counts as solid. A bone that sticks out of the model gets in through its parent bone. Where two parts are really fused together, such as a hand that is one surface with a pocket, the weights can still cross. Automatic weights are kept separate from hand-painted ones, so moving a bone only changes the automatic weights.
- Models made of several separate parts (body, armour, hair) are handled per part, so a sword does not get weights from the hand's neighbours. A part that no bone runs through, such as a belt or an armour plate, follows what it lies on.
- What lies behind the joint of a bone counts as further away. So an upper arm does not pull at the ribs through the armpit.
- Chains lie on top of the other bones. First the body gets its weights as if there were no chains. Then a chain takes over what is past its root and close to it, up to about half its own length. That way hair does not pull at the face. Reach makes that area larger or smaller.
- **Reach:** a slider sets how far the selected bone reaches out over the model, from 10% to 200%. The weights change right away, also in a test pose. For example, less reach for the lower arm gives the elbow more to the upper arm. The other side follows when mirroring is on. The slider only works for weights that Rigstep computed, not for weights that came with the file.
- **Show Weights** colours the model by the influence of the selected bone: grey for none, then from blue for a little to red for completely.

### 4. Refinement

- **Test Pose:** grab any joint and drag it to see the mesh deform. Test poses never change the skeleton itself. Three rings in the joint controls turn the selected joint in any direction, also at the end of a chain, such as a fingertip or an eye. Mirroring applies to the rings, not to dragging a joint. Test poses have their own undo history, which is cleared when Test Pose is turned off.
- **Example Pose and Test Animation:** two lists under the toolbar, which show while Test Pose is on. They show how the model bends when it moves for real, with all joints together, also the shoulders. There are twelve poses, such as a T-pose, arms up, a crouch and a sword swing, and eleven animations, such as walking, jumping and rolling.
  - An animation repeats until it is paused. A slider goes to any moment of it. From there, as from an example pose, joints can be dragged further and weights painted. Painting or dragging pauses the animation.
  - They are fitted to the skeleton, so the model can have other proportions and can stand with its arms down. They are never part of the export.
  - Those of a person work on the humanoid skeleton, and on one from a file that uses the bone names of Godot, Unreal Engine or Mixamo.
  - A quadruped gets those of a dog and a horse instead: twelve poses and twelve animations, such as walking, galloping, jumping and grazing.
  - **From a File:** the first item under Test Animation loads the animations of a glTF, GLB or FBX file. They work on any skeleton of a person, also one with other proportions or with its arms down at rest. On other skeletons, the bones need the same names as in the file. These animations are only for testing and are not exported.
- **Moving a joint later:** with Test Pose off, a joint can still be moved without moving the mesh. The automatic weights are then computed again for its new place.
- **Weight painting:** select a bone, then paint its influence with a brush (add, subtract, smooth) or select an area with a lasso and set its weight with a slider. A heat-map colours the mesh by the selected bone's influence. Painting mirrors to the other side by default. A stroke follows the connections between the vertices, so it never paints a distant part of the mesh by accident. The "hover area" shows how the mesh is connected around the mouse: it starts at the vertex under the mouse and fades away with every connection, in purple, which the weights do not use. A slider sets how many connections it covers, because a dense mesh needs more than a low-poly one.
  - **Paint** in the toolbar turns painting on, also in a test pose, where the model bends along during the stroke. Only the bone being painted shows then. Another bone can be picked in the bone list.
  - The brush size is a part of the height of the model. One stroke never changes a weight by more than the strength, however often it passes the same place.
  - The lasso selects the side of the model that faces the camera. Select Through also selects what lies behind it.
  - **Snap to Edges** moves the border of a lasso to the nearest edge of the part inside it, such as an armor plate, belt or boot. An edge is a crease in the surface, or a change of colour or metal. Where there is no edge, the border stays on the line. It also takes the rim and the inside of a thin plate.
  - **Make Rigid** lets the selected part follow only the selected bone, so it moves without bending. Painting and Compute Weights leave a rigid part alone, so the material around it can be smoothed safely. **Release** gives it its automatic weights again. Generated models often have their armor fused with the body, so the plates cannot be recognised as separate pieces.
  - Only the weight of the painted bone is fixed. The other bones share what is left, so they still follow the automatic weights. Weight that is taken from the only bone of a place goes to the nearest bone attached to it.
  - Compute Weights removes the paint, except for rigid parts, and starts over from automatic weights. This can be undone.
- **Undo** for every change to the skeleton and the weights, including weight strokes. Importing a model and adding a skeleton cannot be undone. Changes to the weights made in a test pose can still be undone after Test Pose is turned off.

### 5. Export

- glTF or GLB with mesh, skeleton and weights. The browser version writes GLB. The exports are tested in Godot, not yet in Unity, Unreal Engine or Three.js.
- Every bone of the skeleton is exported as a skin joint, including end bones without weights (such as fingertips and the top of the head). Godot 4.7.2's own glTF export writes those end bones as plain nodes, so Rigstep has to correct this to keep the skeleton identical to its template.
- An exported file can be opened again with its skeleton and weights, to change it further.

## Controls

Rigstep uses the conventions of game editors.

Keys that belong together, such as those to fly, follow their place on the keyboard. So they also work on AZERTY, without a setting.

| Action | QWERTY | AZERTY |
|---|---|---|
| Fly the camera | Hold right mouse button, mouse to look | Same |
| Move while flying | W, A, S, D | Z, Q, S, D |
| Up and down while flying | Space and C | Same |
| Move faster while flying | Shift | Same |
| Change the flying speed | Scroll wheel (when flying) | Same |
| Move the focus point forward and back | Scroll wheel (when not flying) | Same |
| Orbit around the focus point | Alt + left mouse button | Same |
| Pan | Middle mouse button | Same |
| Focus on the selection | F | Same |
| Select a joint, bone or part | Left click | Same |
| Move a joint | Drag it with the left mouse button | Same |
| Move a joint without its child joints | Shift while dragging | Same |
| Roll a bone, or turn a joint in Test Pose | Drag a ring in the corner with the left mouse button | Same |
| Paint weights, or draw a lasso | Left mouse button, with Paint on | Same |
| Toggle mirroring | M | Same |
| Brush size | [ and ] | ^ and $ (the same two keys, right of P) |
| Undo, redo | Ctrl+Z, Ctrl+Y | Same |

## AI Access

An AI app such as Claude, Codex or ChatGPT can help with the model that is open in Rigstep. It is an extra: Rigstep never needs it, and works offline.

- **Who does what:** the AI app looks at pictures and decides, for example which skeleton suits the character, or where a tail needs a chain. Rigstep itself fits the joints and computes the weights, because language models are not good at exact places.
- **AI Access** in the status bar turns it on. It is off until the user turns it on, and Rigstep remembers the choice. When two windows are open, only the first one has access. The same window shows what to give to the AI app, which is needed only once.
- **Commands:** get the state and the bones, take a picture, import, add a skeleton, move a joint, roll a bone, add, rename and remove chains, place a tail, cape or skirt, compute weights, set the reach, bend a test pose, show an example pose or animation, load animations from a file, undo, redo, and export. They do the same as the buttons and the mouse, so the user sees them happen and can undo them. Importing and adding a skeleton cannot be undone, like when the user does that. Painting weights is left to the user.
- **Pictures** have no perspective and a fixed size. They can show the skeleton, or what one bone moves. The AI app can point at a place in the last picture, to move a joint or to draw a chain. The camera of the user does not move.
- An AI app cannot replace a file without saying so explicitly, and has to wait while the user is dragging something or has a question on the screen.
- **How it works:** the AI app starts a second copy of Rigstep without a window (`rigstep --headless ++ --mcp <key>`). That copy speaks the [Model Context Protocol](https://modelcontextprotocol.io) over its standard input and output, and passes the commands on to the window over `127.0.0.1:47613`. The window only takes commands from this computer that have the key, and none from websites.
- ChatGPT in a browser cannot reach Rigstep. The ChatGPT desktop app can, and shares its settings with Codex.
- Pictures of the model go to the company behind the AI app.

## Browser version

The same app also runs [in a browser](https://vincentvancalbergh.github.io/Rigstep/), without installing anything. A web page needs no code signing, so there are no warnings about an unknown publisher.

- Models stay on the computer of the user. **Import** opens the file window of the browser, and **Export** puts a GLB file with the downloads. For a glTF file with separate files, pick all of them together.
- Reading, fitting, computing weights and exporting run in the background, on all processor cores. Browsers only allow that with a service worker, so the page loads itself again on the first visit. Where that fails, such as in some private windows, a basic version opens instead. It can do the same, but stands still while it computes.
- On the first visit, the browser prepares the graphics card when it shows a new kind of material. That can take a few seconds.
- A new version loads by itself at the next visit.
- Left out: AI Access and Suggest, because a web page cannot start programs or be reached by them. [VR](#vr) works in the browser of a headset, but does not show the room of the user.
- Tested in Edge and Chrome on Windows. The weekly job tests it in Chrome on Linux. Firefox, Safari and macOS are not tested yet.

## VR

**Open in VR** in the status bar shows the model in a VR headset. For now it is only for looking: it shows the model as it was imported, without its skeleton and weights.

- The model stands on the floor in front of the user, at the size it has in the file. Models smaller than 30 cm or taller than 4 m start at the height of a person.
- Hold the grip button of one controller to move and turn the model, or both to make it larger or smaller. A or X puts it back. B or Y hides or shows the help text.
- Not tested with a real headset yet. The tests imitate one for the browser.

**In the browser version**, the button only shows in a browser that can show VR, such as that of a Meta Quest. It never shows the room of the user.

**In the desktop app**, there are two ways. Both can show the room of the user around the model, so the monitor and the desk stay in sight. That is optional, and pressing a thumbstick changes it.

- **Through this computer:** for a headset that is connected with SteamVR or Meta Quest Link. The computer does the drawing, so it suits heavy models. The model opens in a second window, which moves to the corner of the screen once the headset is found.
  - Rigstep uses [OpenXR](https://www.khronos.org/openxr/), which both support. The headset has to be connected before the button is pressed. Rigstep itself never looks for a headset, only the second window does.
  - **Show my room around the model** makes the background pure green (`#00FF00`), for software that can replace a color with the cameras. SteamVR 2.19 does this for a Quest that is connected with Steam Link, for now only with the beta version of the Steam Link app. Choose Translucent Pass-Through as the Room View Style, and give Rigstep the Key Mode "Key Content" with green as the Key Color. Parts of the model that are pure green become transparent too.
  - When the headset software can blend the picture with its cameras, the room needs no settings. Meta Quest Link only offers that to developer accounts and needs an extra plugin for Godot, so there the background stays green.
- **In the browser of the headset:** without a cable or other software. Rigstep starts a small web server and shows its address, also as a QR code. The page gets the model from the computer and shows it with [WebXR](https://immersiveweb.dev), in the room of the user or in VR.
  - The headset has to be in the same network. The headset does the drawing, so heavy models can be slow.
  - Browsers only allow VR on secure pages. Rigstep makes its own certificate for that, which browsers do not know, so they warn the first time. Windows can ask whether Rigstep may use the network: private networks are enough.
  - The server only runs while its window is open. It offers that one model and the page, at an address with a part that nobody can guess. The model does not leave the network.

## Suggest

**Suggest**, in the Add Skeleton window, lets an AI model look at the character and fill in that window. The model runs on the computer of the user, so no picture leaves it. Suggest is an extra too: everything can be chosen by hand.

- It needs [Ollama](https://ollama.com) with the model `qwen3-vl:8b`, a download of 6 GB. Rigstep tells how to get them when they are missing, and never downloads anything itself.
- The model sees the character from the front, the side and the back. It counts arms and legs, and looks for hair, a tail, a skirt and a cape. Rigstep picks the skeleton from the counts, and says so when no skeleton fits.
- It can be wrong, so the user sees the result and can change it before adding the skeleton. It does not place joints: Rigstep fits those to the model itself.
- **Loose parts:** for every part that is ticked, with or without Suggest, Rigstep gets the chain ready after adding the skeleton. It selects the bone, fills in a name and a number of bones, turns the camera and tells what to draw. The user draws as many chains as needed and goes on to the next part.
- **Placed automatically:** for a character on two legs, Rigstep looks for a tail, cape or skirt itself when it is ticked, and gives it chains. The user can undo that and draw them anyway, and draws what Rigstep cannot find.
  - A *tail* is something long and thin behind the hips. A short tail, or one that touches the body or itself, still has to be drawn.
  - A *skirt* gets up to eight chains: the front, the back and three around every leg, each down to its own hem. A loincloth only gets the front and the back. The chains start at the hips, also when the skirt starts higher.
  - A *cape* gets three chains, from the shoulders to the hem. The back of a coat or robe counts as a cape too.
  - Hair is always drawn by hand.

## Planned

None of this is built yet.

- **Import:**
  - OBJ for meshes without a skeleton.
  - FBX for models. Skeletons and animations can come from FBX files already. Tested with binary FBX in an exported Windows build of Godot 4.7.2: skeletons, skin weights (up to 8 bones per vertex), blend shapes, embedded textures and animations load at runtime. Text-format (ASCII) FBX, versions older than 7.4, macOS and Linux are not tested yet. Godot marks its FBX classes as experimental, so Rigstep pins the Godot version.
  - When a model refers to texture files that are missing, Rigstep tells the user which ones.
- **Skeleton:**
  - Templates for a bird, and a single chain for tails, tentacles and snakes.
  - Bone names and layouts for Unity (Humanoid avatar), Unreal Engine (Mannequin) and Mixamo as templates, without a file.
  - Adding single bones and giving bones another parent.
- **Weights:** a heat-diffusion method like Blender's automatic weights.
- **Moving joints in a test pose:** the change then applies to the skeleton without the pose.
- **Project file:** keeps the source model, template choice and painted weights, so a rig can be reopened and changed.
- **Controls:**
  - Every control can be remapped in the settings: keys, mouse buttons, the scroll wheel, modifier keys (Shift, Ctrl, Alt) and gamepad input.
  - A profile is a complete set of controls. Users can keep several and switch between them in the settings. Two are built in: QWERTY and AZERTY. On first start, Rigstep picks the one that matches the keyboard layout, or QWERTY if it does not recognise the layout.
  - The built-in profiles cannot be changed or deleted. Changing a control in one of them creates a copy, so the defaults are always available.
  - When a new mapping conflicts with an existing one, Rigstep shows the conflict and lets the user choose which one to keep.
  - Hints and tooltips show the controls of the active profile.
  - A gamepad can fly the camera: left stick to move, right stick to look, triggers for down and up.
- **VR:** moving joints, test poses and painting with the controllers.
- **Brikstep:** it starts Rigstep with the model generated by its 3D pipeline and the target engine. The exact command line is to be decided when both sides are built.

  ```
  rigstep --input entity.glb --output entity-rigged.glb --engine godot
  ```

  Rigstep opens with that model loaded and the skeleton template of the engine chosen. When the user exports, Rigstep writes the output file and exits, and Brikstep stores the result in its design document.

## Example character

The example is the male character of the [Universal Base Characters](https://quaternius.com/packs/universalbasecharacters.html) by Quaternius, released under [CC0](https://creativecommons.org/publicdomain/zero/1.0/). See [example/LICENSE.txt](example/LICENSE.txt).

The example poses and test animations come from the [Universal Animation Library](https://quaternius.com/packs/universalanimationlibrary.html) and, for the dog and the horse, the [Ultimate Animated Animal Pack](https://quaternius.com/packs/ultimateanimatedanimals.html) by Quaternius, also released under [CC0](https://creativecommons.org/publicdomain/zero/1.0/). See [animations/LICENSE.txt](animations/LICENSE.txt).

## Development

Open the folder in Godot 4.7.2 and press F5. To run the tests, after opening the project once:

```
godot --headless --path . -s tests/test_rigging.gd
godot --headless --path . -s tests/test_commands.gd
godot --headless --path . -s tests/test_vr.gd
```

To try the browser version, export both of its presets and serve the folder:

```
mkdir -p build/web/basic
touch build/.gdignore
godot --headless --path . --export-release Web
godot --headless --path . --export-release "Web Basic"
python -m http.server 8000 --bind 127.0.0.1 --directory build/web
```

The desktop app can only offer the page for a headset after the basic version is packed:

```
godot --headless --path . -s web/pack_headset_page.gd
```

After those exports, this test uses the browser version like a user would, in Chrome or Edge. It also tests VR with an imitation of a headset. It needs Node.js 22 or later, that packed page, and Godot as `godot` or in the environment variable `GODOT`. It clicks at fixed places, so a change to the toolbar also needs a change at the top of the test.

```
node tests/test_browser.mjs
```

### Releases

Every Sunday morning (05:17 UTC), a [GitHub workflow](.github/workflows/release.yml) checks whether any commit on `main` has changed the source code since the last release. Changes to only documentation, tests or the workflow itself do not count. If there are source changes, the workflow runs the tests, builds Rigstep for Windows, macOS and Linux, tests the browser version in Chrome, publishes a [release](https://github.com/VincentVancalbergh/Rigstep/releases) with the list of commits, and puts the browser version on GitHub Pages. Nothing is published when a test fails. Publishing the page needs "GitHub Actions" as the source in the Pages settings of the repository. The version is the date, such as `2026.12.27`. The workflow can also be started by hand from the Actions tab.

## License

GNU Affero General Public License v3.0, see [LICENSE](LICENSE).
