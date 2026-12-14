# NegSwift

**Turn film negative scans into finished photos on your Mac.**

NegSwift is a simple, fast app for converting scanned colour and black-and-white negatives. Open a folder of scans, let NegSwift crop, straighten and expose each frame, fine-tune what you need, and export. It's built on the colour science of [NegPy](https://github.com/marcinz606/NegPy) and keeps your edits compatible with it.

<img width="1524" alt="NegSwift main window" src="docs/images/screenshot.jpg" />

## Features

### Open and browse
- Open a folder of scans or individual files, or drag them onto the window.
- Works with TIFF, PNG, JPEG, HEIC and camera RAW files (RAF, NEF, DNG and others).
- Browse every frame in the film strip. Select several with ⌘-click or ⇧-click, and move between frames with the arrow keys.

### Automatic first pass
Each new scan gets a sensible starting point, and you can turn each step off in Settings:
- **Colour or B&W:** detects whether a frame is a C-41 colour negative or a black-and-white negative.
- **Auto crop:** trims the scanner bed around the frame.
- **Straighten:** levels the frame to the film edges.
- **Upright:** turns sideways or upside-down photos of people and pets the right way up.
- **Dust removal:** optionally finds and removes small dust specks, with no infrared scan needed.

### Tone and colour
- **Auto Density** and **Auto Grade** set exposure and contrast from the image.
- Adjust **Print Density**, **Grade** (ISO-R) and **Chroma**.
- **Zone controls:** separate density and grade for shadows and highlights.
- **Colour filtration:** cyan, magenta and yellow, like a colour enlarger.
- Every slider shows its effect in its track. Double-click a slider's knob to reset it.

### Crop and rotate
- Draw and adjust the crop on the image, freely or at a fixed ratio (1:1, 3:2, 4:5, 6:7, 65:24, 16:9 and more).
- Fine-rotate to straighten, rotate in 90° steps, or flip horizontally or vertically.

### Clean up
- **Scratch tool:** click along a scratch or hair and NegSwift heals it. Undo the last heal with ⌘Z.

### Export
- **Quick Export:** one click saves a JPEG sized for sharing to your Downloads folder.
- **Export…:** choose JPEG or TIFF, full size or a long-edge size in pixels, JPEG quality, and destination.
- Export the current frame, the selected frames, or the whole roll at once.

### Your edits are safe
- Edits save automatically in a small `.negpy` file next to each scan. Your original scans are never changed.
- The same files open in [NegPy](https://github.com/marcinz606/NegPy) desktop, so you can move a frame there for advanced work and back again.

## Keyboard shortcuts

| Shortcut | Action |
|----------|--------|
| ⌘O | Open a folder or scans |
| ⌘E | Export… |
| Space | Toggle Fit / 100% zoom |
| ⇧C | Crop tool |
| ⇧S | Scratch tool |
| Return | Apply the crop, or heal the scratch you traced |
| Esc | Clear the scratch points you placed |
| ⌘Z | Undo last heal (scratch tool) |
| `\` (hold) | Compare with default settings |
| ⌃⌘I | Show or hide the inspector |

Pinch to zoom the preview, and scroll to pan when zoomed in.

## What NegSwift doesn't do

NegSwift focuses on getting a roll from scans to good-looking photos quickly. For scanner or camera capture, dodging and burning, paint-style healing, toning, soft proofing, contact sheets or export presets, use [NegPy](https://github.com/marcinz606/NegPy) desktop. It reads the same edit files.

## Getting NegSwift

NegSwift needs **macOS 26.5 or later**. For now it's built from source with Xcode:

```bash
git clone --recurse-submodules https://github.com/gacevedo/NegSwift.git
cd NegSwift
brew install libraw libomp   # for camera RAW files
make build-app               # or open App/NegSwift.xcodeproj and press ⌘R
```

Building, testing and contributing are covered in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Credits and license

NegSwift is by Gabriel Acevedo and is free software under the [GPL-3.0](LICENSE).

- Colour science comes from [NegPy](https://github.com/marcinz606/NegPy) by the NegPy contributors (GPL-3.0).
- Camera RAW decoding uses [LibRaw](https://www.libraw.org/) (LGPL-2.1 or CDDL-1.0).

See [NOTICE](NOTICE) for details.
