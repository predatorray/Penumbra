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

You need Xcode 16 or later. The deployment target is iOS 17.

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
| Photo info | Correct the date taken, camera, lens, exposure, caption, artist and copyright; set the location on a map, by searching or from coordinates; remove any of them |
| Library | A Home tab with recent edits and looks to start from, every photo on the device, and a Studio with everything you have edited |
| Filters | Favorites, RAW, date and shape in both; portraits, Live, selfies, panoramas and screenshots on the device; look, black & white, retouched and masked in the Studio |
| Everything else | Lens blur, text, drawing, versions, undo history, copy and paste of edits, batch export, RAW files |

## How tools appear

Every tool is always on screen. Order does the sorting (`Penumbra/Core/Panel.swift`): everyday panels and
controls come first, specialist ones such as grading, optics and vignette feather come last. The order never changes.

Inside a mask, only the controls that work there are listed.

On iPhone you adjust one thing at a time with a dial, or by dragging sideways on the photo. On iPad there is an
inspector with sections, a histogram and a tool rail. Hold the photo to compare it with the original.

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
- `Penumbra/AI`: detection, object selection, depth and inpainting.
- `Penumbra/Editor`, `Library`, `Design`: the interface.

A photo's edit is a `Recipe`, saved as JSON next to an untouched copy of the original. Radii are stored as
fractions of the photo, so a preview and a full-size export match. Masks are stored in the original photo's
coordinates, so cropping never moves them.

```
swift test                              # editing core
pip install numpy scipy pillow
python3 Tools/shadercheck/check.py      # shader maths, needs clang
xcodebuild test -scheme Penumbra -destination 'platform=iOS Simulator,name=iPhone 16'
```

## Not there yet

- Generating new content from a text prompt, or beyond the edges of the photo. Smart Erase fills holes only.
- Lens profiles for JPEG and HEIF. RAW files use the correction built into Apple's decoder.
- A RAW decoder of its own. When Apple's can't read a camera or compression mode, the editor opens the JPEG stored
  inside the RAW file and says so.
- LUT import, HDR export, and editing inside the Photos app.
- Sync between devices.

Model licences and the credit for the photo on the look cards are in [THIRD_PARTY.md](THIRD_PARTY.md).
