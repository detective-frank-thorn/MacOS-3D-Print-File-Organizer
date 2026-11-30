# Print Archive — MacOS 3D Print File Organizer

A native macOS (SwiftUI + SceneKit) organizer for 3D print files. It indexes the folders, drives and NAS shares you point it at, leaves the files where they are, and keeps its own record for each one: category, tags, notes, print history, creator and license. Its interface is a neon-noir, retro-futurist terminal.

![icon](Support/AppIcon.png)

---

## Features

### Library
- **Index in place.** Add any folder, external drive or NAS mount as a *location*. Files are never moved, renamed or modified unless you ask.
- **Formats:** STL, 3MF (including Bambu `.gcode.3mf`), OBJ, PLY, STEP/STP, G-code/BGCODE, AMF, SCAD, Fusion (`.f3d/.f3z`) and ZIP archives.
- **Metadata follows the file.** Every file gets a content fingerprint. If you move or rename something in Finder, the next scan re-links it, so tags, notes and print history stay attached.
- **Duplicate finder:** files with the same fingerprint are grouped in the sidebar.
- **Missing-file view**, with a **Locate…** command to re-link by hand.

### Organize
- **Categories** (one per file) and **tags** (as many as you like). You can add, rename or delete either from the sidebar.
- **Drag & drop to classify.** Drop files onto a category to file them there, or onto a tag to tag them.
- **Status:** Unprinted / Queued / Printed / Failed. **Favorites** and a **5-step rating**.
- **Field notes** for each file, plus **provenance**: title, creator, license and source URL (with a button that opens the page).
- **Batch editing:** select several files (⌘-click, ⇧-click, ⌘A in the list, or the ☑ *select all shown* button), or **click a folder in the sidebar** to edit everything inside it, with an option to include subfolders. You can apply a print date (one run logged per file), append, replace or clear notes, set category, status, rating and favorite, add or remove tags, and set creator, license and source. Every batch change can be undone with ⌘Z.
- **Finder tag sync:** write your tags to Finder tags, or import Finder tags, so Spotlight sees them too.

### Move files & folders from inside the app
- **Move To…** (⇧⌘M) or **Move To ▸ Recent / Locations** from the context menu.
- **Drag rows or cards onto any folder in the sidebar** to move them. Files dragged in from Finder are *copied* into that folder.
- **Folders:** New Folder, Rename Folder and Move Folder To… from the sidebar context menu. Everything inside a moved folder stays linked.
- **Everything is undoable** with ⌘Z, including moves, renames, folder moves and Move to Trash.
- An optional **companion-file** setting moves `bracket.stl` together with `bracket.3mf`, `bracket.png` and the like.
- Name collisions are handled automatically (`part 2.stl`).

### Previews
- **Holographic 3D viewer** for STL / 3MF / OBJ / PLY, with Holo, Solid and Wire modes, auto-spin, orbit, zoom and pan. It also shows a **W × D × H mm** readout and the triangle count.
- **Thumbnails:** 3D models are rendered with SceneKit. The app uses the slicer's embedded plate image for 3MF, the embedded preview for G-code (Prusa, Orca, Bambu, Cura), and a bundled image or the first mesh for ZIP downloads. Anything else falls back to Quick Look. Thumbnails are cached on disk.

### Print tracking
- **Log print runs** (⌘L): date, printer, material, color, duration, filament grams, result and notes. You can log one file or a whole selection at once.
- **Slicer telemetry** is read automatically from sliced files: estimated print time, filament grams, printer model, layer height and plate count. The log sheet is pre-filled from it.
- Printers and materials you've used before are remembered and offered as suggestions.
- **Last printed** and **run count** columns, plus a **Print History CSV** export.

### Search
Type to search names, titles, tags, notes, creators and categories. Tokens narrow the search further:

```
tag:bracket   type:3mf   cat:tools   status:printed   creator:nick   in:camera   is:fav   is:missing   is:unprinted
```

### Open in your slicer
Print Archive finds the slicers and CAD apps installed on your Mac: Bambu Studio, OrcaSlicer, PrusaSlicer, Cura, Creality Print, Fusion, Blender, OpenSCAD and others. Use **Open With** on a file, or set a default under Settings. Double-click or press ⌘↓ to open. You can also drag files straight from the app into a slicer.

### Data safety
- The library is one JSON file at `~/Library/Application Support/PrintArchive/library.json`. A rolling `library.previous.json` copy is kept.
- If the library ever fails to load, it is set aside instead of being overwritten.
- **Back Up / Restore** (⇧⌘B), plus **CSV export** of the whole library or the current selection.
- Removing a location only clears its index. Files on disk are never touched.

### Interface
- Sodium-amber and holo-cyan on black, monospaced HUD typography, corner-bracket panels, neon glow, CRT scanlines with a vignette, an animated scan-sweep idle screen and a boot sequence.
- Scanline intensity, glow strength, the boot sequence and model spin can all be adjusted or switched off in Settings.

---

## Requirements
- macOS 14 Sonoma or later
- Xcode 15+ (or the Xcode Command Line Tools) to build

## Build & run

```bash
git clone https://github.com/detective-frank-thorn/MacOS-3D-Print-File-Organizer.git
cd MacOS-3D-Print-File-Organizer

# Build a double-clickable app bundle → build/Print Archive.app
./scripts/build-app.sh

# …or build and install to /Applications
./scripts/build-app.sh --install
```

For development, open the folder in Xcode (`File ▸ Open…` and choose the folder, or `xed .`). Xcode reads `Package.swift` directly, so you can press ⌘R to run. `swift run` also works from Terminal.

The app is ad-hoc signed and not sandboxed, so it can move files anywhere you point it. The first time you open the built app, right-click it and choose **Open**.

Every push is compiled on macOS 14 and macOS 15 by GitHub Actions (`.github/workflows/build.yml`). The zipped `.app` is attached to each run as an artifact.

## Keyboard

| Keys | Action |
|---|---|
| ⌘O | Add location |
| ⌘R | Rescan locations |
| ⌘1 / ⌘2 | List / grid view |
| ⌘↓ | Open selection in default app |
| ⇧⌘R | Reveal in Finder |
| ⇧⌘M | Move selection to… |
| ⌘L | Log print run |
| ⌘D | Toggle favorite |
| ⌘⌫ | Move to Trash (undoable) |
| ⌘Z / ⇧⌘Z | Undo / redo file operations |
| ⇧⌘B | Back up library |

## Project layout

```
Sources/PrintArchive/
  App/            PrintArchiveApp.swift — window, menus, keyboard commands
  Models/         Models.swift (PrintFile, PrintLog, Category…), UIState.swift
  Store/          LibraryStore.swift — persistence, scanning, re-linking, undoable file ops
  Services/       Parsers (STL, 3MF, G-code, slicer metadata, folder scanner),
                  ThumbnailService, SlicerLauncher, Exporter + search FilterEngine, utilities
  Rendering/      SceneFactory.swift — SceneKit scenes, hologram shader, offscreen thumbnails
  UI/Components/  Theme (palette, HUD panels, buttons, scanlines), previews / 3D view
  UI/Views/       Sidebar, Library (table + grid), Detail dossier, sheets, settings, root
Support/          Info.plist, AppIcon.png
scripts/          build-app.sh
docs/ROADMAP.md   Ideas and planned features
```

## Notes & limits (v1)
- The 3MF viewer merges every object's mesh without applying component or build transforms, so multi-part plates can overlap in 3D view. The thumbnail uses the slicer's own plate render, which is accurate.
- STEP and Fusion files get Quick Look thumbnails if a Quick Look plug-in is installed. They have no 3D view yet.
- Fingerprints hash the file size plus the first and last 256 KB. This is fast, and reliable enough for re-linking and duplicate detection.
- Locations are re-scanned on launch and with ⌘R. Live folder watching is on the roadmap.

See **[docs/ROADMAP.md](docs/ROADMAP.md)** for planned features.
