# Penumbra

A photo editor for iPhone and iPad, and for Apple silicon Macs through "Designed for iPad". Edits are
non-destructive, and every AI feature runs on the device.

The penumbra is the soft edge between light and shadow. It is also what a feathered mask is.

## Status

This is an early version. It builds with Xcode, and CI runs its tests on iPhone and iPad simulators. It has not
been tried on a real iPhone, iPad or Mac yet.

The simulator runs the AI models on the CPU, because its graphics path returned blank results for object
selection. How well they run on Apple's own chips still has to be checked on a device.

## Run it

You need Xcode 16 or later. The deployment target is iOS 17. Describe needs Xcode 26 or later to be built in, and
Xcode 27 for the model to see the photo.

1. Run `Scripts/fetch-models.sh` to download the selection and depth models (about 145 MB). The app also works
   without them: Smart Erase is in the repository, and object selection has a simpler fallback.
2. Open `Penumbra.xcodeproj`, choose your team under Signing & Capabilities, and change the bundle identifier
   (`io.github.predatorray.penumbra`) if you want another one.
3. Run on an iPhone, an iPad, or "My Mac (Designed for iPad)". From Xcode 26 on, Metal is a separate download:
   `xcodebuild -downloadComponent MetalToolchain`.

The `-demo` launch argument is in the scheme, switched off. Turn it on to start with a drawn landscape, which
is useful in the simulator.

## What it does

| | |
|---|---|
| Light and color | Exposure, brilliance, highlights, shadows, contrast, brightness, black point, whites, blacks, warmth, tint, vibrance, saturation, hue, auto, neutral-grey picker |
| Effects and detail | Definition, texture, dehaze, drama, glow, vignette, grain, sharpening with edge masking, noise reduction, defringe, lens falloff |
| Color tools | Curves (all, red, green, blue), eight-band mixer, black & white, three-way grading plus global |
| Masks | Subject, background, sky, people, mountains, vegetation, water, ground, architecture, any object, brush, linear, radial, color range, luminance range, depth range |
| Combining masks | Add, subtract, intersect, invert, amount; every mask has its own sliders, curve, mixer and grading |
| Repair | Smart Erase, heal, clone, object removal, red eye |
| Crop | Aspect ratios, straighten, auto level, vertical and horizontal perspective, rotate, flip |
| Looks | 21 looks with an amount slider, six that first find the subject, sky or landscape, and your own saved ones |
| Describe | Say how the photo should look, and Apple's on-device model sets the sliders for you |
| Photo info | Correct the date taken, camera, lens, exposure, caption, artist and copyright; set the location on a map, by searching or from coordinates; remove any of them |
| Library | A Home tab with recent edits and looks to start from, every photo on the device, and a Studio with everything you have edited |
| Filters | Favorites, RAW, date and shape in both; portraits, Live, selfies, panoramas and screenshots on the device; look, black & white, retouched and masked in the Studio |
| History | Every edit is a step you can go back to, adjust or take out; the steps after it are made again on top |
| Everything else | Lens blur, text, drawing, versions, undo, copy and paste of edits, batch export, RAW files |

## How tools appear

Every tool is always on screen. Order does the sorting (`Penumbra/Core/Panel.swift`): everyday panels and
controls come first, specialist ones such as grading, optics and vignette feather come last. The order never changes.

Inside a mask, only the controls that work there are listed.

On iPhone you adjust one thing at a time with a dial, or by dragging sideways on the photo. On iPad there is an
inspector with sections, a histogram and a tool rail. Hold the photo to compare it with the original.

Tap the photo to hide the controls and see it larger, and tap it again to bring them back as they were. Where a tap
already does something, such as in Heal or with a mask brush, it goes on doing that.

## Going back to a step

The stack button in the top bar lists every edit, from the original photo to the latest. On an iPad with room beside
the photo it is a column on the left, everywhere else a strip under the photo. The steps are saved with the photo.

Tap a step and the photo looks as it did right after it, with the controls of that step open. What you change now goes
into that step. A control the step doesn't cover starts a new step right after it. Tap Show Latest, or any other step,
to see the change carried through. The trash button takes out the selected step; for any other, hold it and choose
Remove. Undo brings back what you changed or took out.

Looks are there to be tried out: picking one right after another replaces it, smart looks included. Once you have
adjusted a look or made any other edit, the next look you pick becomes a step of its own.

When steps are made again:

- Sliders add up. If one step sets contrast to +20 and a later one moves it on to +30, taking out the first leaves
  +10. Auto, the grey picker and pasted edits set their sliders to fixed values instead.
- For everything else, such as a crop, a curve or a text's font, the last step that sets it counts.
- A repair is worked out again when a step changes the photo under it. Detected masks keep the selection they have.
- A step whose mask or text is gone stays in the list, marked "No effect".

Export and Copy Edits use what is on screen, so you can export an earlier step. Closing the photo always saves all
the steps.

## Describing an edit

The tile beside None opens a text field: "warmer, and calm the greens", "make the sky darker", "a quiet winter
morning". It needs Apple Intelligence, so iOS 26 or later on a device that has it switched on. Everywhere else the
tile is not shown, and that includes the simulator. The request and the photo stay on the device.

The result builds on the look in use and takes its place. One undo removes it, the amount slider fades it, and masks
it made can be edited by hand. Asking again builds on it further, and Start Over begins from scratch.

What happens in between (`LookWriter`):

1. The photo is described in a few words: what is in it, which parts can be selected, how light and colorful it is.
2. The model reads the request. It fills in a small form: what is wanted, which parts and colors it is about, and
   what the app can't do, such as removing an object. You are told about those instead of getting a random edit.
3. It fills in a second form with settings. That form only offers what the first one found a use for, in words such
   as "warmth, slightly more". For a mood it starts from one of the app's own looks.
4. Plain code turns the words into slider values, tries them on a small copy of the photo and measures the outcome. If
   "brighter" didn't get brighter, or the highlights blew out, it corrects the values before you see them.

From iOS 27 on the model also looks at the photo itself when it picks settings. All instructions are in
`EditPrompt.swift`. After changing them, run `RequestTests` on a device with Apple Intelligence: it tries a set of
requests on the real model. In the simulator, and so in CI, that test is skipped.

## Keyboard (iPad and Mac)

| Key | Action |
|---|---|
| ⌘1 to ⌘6 | Looks, adjust, crop, heal, mask, text and draw |
| ⌘Z, ⇧⌘Z | Undo, redo |
| ⇧⌘C, ⇧⌘V | Copy and paste edits |
| `\` | Compare with the original |
| `[` and `]` | Brush size |
| O, J | Selection overlay, clipping |
| ⌘0, ⌘=, ⌘- | Fit, zoom in, zoom out |
| ⌘Y | Edit history |
| ⌘I | Photo info |
| ⌘E, ⌘W | Export, close |

## Your photos

Home and the photo picker work without any permission. The Device tab needs access to your photo library and asks
the first time you use it; sharing only some photos works too.

Opening a photo from the Device tab copies the original into Penumbra. If you close it without editing, the copy is
removed again. Once it has an edit, a mark shows on it in the Device tab, and tapping it there reopens that edit.
Photos you add from the picker or Files are always kept: until you edit them, they are in the Studio under Not Edited.

Photo info is edited like everything else: the original file stays as it is, and the changes go into the photos you
export. Exports leave the location out unless you switch it on. Copying and pasting edits never copies photo info.
The map and its search come from Apple, so opening the map or searching for a place sends that request to Apple.

## Layout

- `Penumbra/Core`: recipes, masks, curves, geometry, brush and healing maths, panel order. Plain Swift, also
  built as a package so its tests run anywhere.
- `Penumbra/Render`: the Core Image graph. All shader maths is in `PenumbraMath.h`; `Kernels.metal` only wraps it.
- `Penumbra/AI`: detection, object selection, depth, inpainting and the language model.
- `Penumbra/Editor`, `Library`, `Design`: the interface.

A photo's edit is a `Recipe`, saved as JSON next to an untouched copy of the original. The steps that lead to it are an
`EditStack`, which stores what each step changed and replays them into the recipe that gets rendered. Radii are stored as
fractions of the photo, so a preview and a full-size export match. Masks are stored in the original photo's
coordinates, so cropping never moves them.

```
swift test                              # editing core
pip install numpy scipy pillow
python3 Tools/shadercheck/check.py      # shader maths, needs clang
xcodebuild test -scheme Penumbra -destination 'platform=iOS Simulator,name=iPhone 16'
```

## Not there yet

- Generating new content, from a text prompt or beyond the edges of the photo. Describe only moves the sliders you
  could move yourself, and Smart Erase fills holes only.
- Lens profiles for JPEG and HEIF. RAW files use the correction built into Apple's decoder.
- A RAW decoder of its own. When Apple's can't read a camera or compression mode, the editor opens the JPEG stored
  inside the RAW file and says so.
- LUT import, HDR export, and editing inside the Photos app.
- Sync between devices.

Model licences and the credits for the photos on the look cards are in [THIRD_PARTY.md](THIRD_PARTY.md).
