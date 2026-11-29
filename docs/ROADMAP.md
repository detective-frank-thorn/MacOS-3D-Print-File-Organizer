# Roadmap & feature ideas

Ideas for Print Archive, grouped by theme. A ✅ means the feature is already in v1. Some ideas came from looking at Meshory and LayerMate. Others are specific to a Mac-native, maker-focused tool.

## Library intelligence
- ✅ Content fingerprints, auto re-link after Finder moves, duplicate finder
- **Live folder watching** (FSEvents): new downloads show up instantly, with no ⌘R.
- **Model sets:** group loose parts (`body.stl`, `base.stl`, `stand.stl`) plus their images and PDFs into one library item, with a part list in the detail view.
- **Smart collections:** saved searches that update themselves (e.g. `tag:camera status:unprinted`). A collection can also hold files from many folders without moving them.
- **Full-file verify** for duplicate groups (a complete SHA-256) before you delete anything, plus a "keep newest / keep in folder X" auto-select that never removes the last copy.
- **Spotlight integration:** index titles, tags and notes so the library is searchable from ⌘Space.
- **Downloads inbox:** watch `~/Downloads` for STL/3MF/ZIP files and suggest a category, tags and a destination folder, then file them in one click.

## Previews & inspection
- ✅ Holo / Solid / Wire viewer with dimensions, plus slicer and G-code thumbnails
- **Measure tool:** click two points to get the distance.
- Bed-fit check against your printer's build volume (P1S: 256 × 256 × 256 mm).
- **Per-plate 3MF browsing:** pick plate 1, 2, 3… and apply component transforms.
- **G-code layer scrubber:** step through toolpaths one layer at a time.
- **STEP rendering** via OpenCascade, or by converting to STL behind the scenes.
- **PNG screenshot / turntable GIF export** from the 3D viewer, for posting builds.
- A **Quick Look extension** so Finder's spacebar preview uses the same hologram renderer.

## Print workflow
- ✅ Print log with printer, material, duration, grams and result; history CSV
- **Print photos:** attach photos of the finished print to a log entry, for a before/after "as printed" gallery.
- **Print queue board:** columns per printer, with drag to reorder and to mark copies done.
- **Filament inventory:** spools with brand, type, color, remaining grams and cost per kg. Logging a run subtracts the grams used.
- **Cost calculator:** filament cost plus electricity, computed per run and as a lifetime total for each model.
- **Bambu Lab live status:** use LAN-mode MQTT to show the active job, layer, temperatures and time remaining in the status bar, and auto-log finished prints.
- **Re-print reminders**, for consumables you print regularly.

## Provenance & licensing
- ✅ Creator, license and source URL, with metadata pre-filled from 3MF files
- A **"commercial use OK?"** flag, plus a filter, for selling prints from your shops.
- A **browser bookmarklet or share extension** that saves a MakerWorld or Printables page's creator, license and URL alongside the downloaded file.
- An **attribution sheet generator** (Markdown or PDF) for the models used in a project.

## AI assist (optional, local first)
- Auto-tags and descriptions generated from the rendered thumbnail plus the filename. You start it yourself, and it runs on a local model (Ollama) or an API key you supply.
- "Find similar" based on shape (bounding box, volume and a silhouette hash).

## Web companion (later)
- A read-only web view of the library (JSON export and a static or Flask page) that you can host on a home server. You could browse and download from a phone at the printer.
- Possibly a sync mode that turns `library.json` into a small local REST API.

## Interface
- ✅ Scanlines, glow, boot sequence and HUD panels, all adjustable
- Alternate palettes (green phosphor, ice-blue hologram)
- An ambient "rain" particle layer behind the idle panel
- Optional sound design: soft UI blips and a hum while scanning
- Keyboard-first command palette (⌘K)
