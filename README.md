# Notty

Native iPad notebook application for handwriting, PDF annotation, and lecture review.

Notty combines **SwiftUI** navigation with a **UIKit / PencilKit** canvas on a continuous, A4-segmented paper surface designed for future page-wise export. The primary target is the **12.9-inch iPad Pro (5th generation)** running **iPadOS 27.0.1** with Apple Pencil.

> **Status:** Active engineering study — not yet intended for daily use.

---

## Features & Editor

* **Continuous Canvas:** Native PencilKit drawing, finger scrolling, and pinch-to-zoom (down to a full A4 section). Paper grows from 3 to 12 A4 sections manually or automatically when ink is added near the end of the final section.
* **Paper & Theme:** Ivory paper with a pre-rendered fibre texture generated once per launch off the main thread. Automatically falls back to flat colors when *Reduce Transparency* or *Increase Contrast* is enabled. *(Theme colors and tool presets are preliminary proposals pending on-device review.)*
* **Dockable Toolbar:** Overlays the canvas in top-left, center, or right dock positions, or floats freely with a collapsible handle. Includes horizontal tool scrolling, PencilKit inks (fine, medium, bold), quick/recent color swatches, color picker, object/pixel erasers, lasso, and ruler.
* **Apple Pencil Gestures:** Double-tap and squeeze follow system settings to switch tools or reveal the app's color palette (expanding or scrolling the toolbar as needed). Tool changes apply only when admitted by the canvas or after an active stroke finishes.
* **Safe Editing Controls:** Guarded Undo/Redo commands, fixed toolbar save-status indicator with an action/error popover, and read-only recovery viewers (no Pencil input or tool state allocated).
* **State Separation:** Single-window architecture with scene-scoped tool selection. App-wide toolbar placement, collapse state, and recent colors are stored separately from notebook data.
* **UI Placeholders:** Disabled placeholders mark planned capabilities (`Text`, `Insert`, `Record audio`, `Bookmark`, `Notebooks`, `Search`, `Summarize`, `Export`, and `Backup`).

---

## Architecture: Storage & Recovery

Notty prioritizes crash resilience, edit ordering, and non-destructive error handling.

### Content-Addressed History (Schema 2)
* **Immutable Stroke Archives:** Individual strokes are deduplicated and shared across hash-linked delta events (recording changed strokes, deletions, ordering, title, and paper extent). Requires iPadOS 27 stable PencilKit stroke identities.
* **Transactions & Save Queue:** A FIFO coordinator batches up to 8 pending edits per head publication (64 MiB publication budget) while preserving original timestamps and edit order.
* **Integrity Auditing:** Full selected-history audits run asynchronously off the writer lock. If damage is detected outside the active reading path, existing content remains readable while new edits are blocked.
* **Schema 1 Migration:** Legacy notebooks migrate side-by-side prior to their next save (or explicitly) with receipt verification and anchor-only rollback before any Schema 2 edit is accepted.

### Recovery Copies (Schema 3)
* **Automatic & Manual Preservation:** Failed saves trigger background-leased or manual self-contained recovery bundles (manifest, shared stroke archives, and per-edit binary references) without duplicating already-covered pending states.
* **Independent Inspection & Restore:** Copies remain inspectable even when the main notebook fails to open, with per-edit verification so healthy edits inside partially damaged copies can still be restored. Legacy Schema 1 and Schema 2 recovery copies remain readable.
* **Selection Isolation:** Notebook and recovery roots are strictly separated behind an atomic compare-and-swap selection pointer. Missing or ambiguous storage never silently overwrites or creates a blank notebook.

### Study Limits

| Scope | Limits |
| :--- | :--- |
| **Normal Notebook** | 10,000 strokes · 10 MiB/stroke asset · 64 MiB aggregate current stroke data · 2 MiB metadata · 3–12 sections |
| **Capacity Warning** | Appears at 9,000 strokes or ≥ 60,397,978 bytes (~57.6 MiB) of encoded drawing data |
| **Recovery Copy (Schema 3)** | 32 edits/copy · 20,000 strokes/state · 128 MiB/archive & state · 512 MiB total logical data · 4 KiB title · 2 MiB manifest · 1–12 sections |

---

## Testing & CI

* **Test Suite:** 267 core unit tests (`NottyCore`) and 265 hosted iPad tests (`NottyTests`), plus manual stress fixtures (2,000-edit history, eight ~60 MiB recovery states, and 60 sustained drawing offers at 4 Hz on a 2,000-stroke note).
* **GitHub Actions (`Native checks`):** Runs on macOS 27 / Xcode 27, building unsigned Simulator and device targets and executing hosted tests in an iPadOS 27.0 tablet simulator (15-minute job cap, 7-day log/metric retention, no Apple Developer credentials required).
* **Scope Note:** Cloud checks validate geometry, persistence, recovery, and archive behavior within declared fixtures. Physical Pencil latency, thermal behavior, file protection, OS suspension, and abrupt power-loss durability remain on-device acceptance checks.

---

## Repository Layout

* `Notty/App` — Application entry point and configuration
* `Notty/Features/Notebook` — Native UIKit/PencilKit editor and recovery inspection UI
* `NottyTests` — Hosted iPad notebook session and lifecycle tests
* `Packages/NottyCore` — Paper geometry, tool/toolbar models, versioned storage, recovery store, stroke codec, FIFO save coordinator, and core tests
* `Notty.xcodeproj` — Shared project and schemes
* `.github/workflows` — Cloud validation workflows

---

## Roadmap

1. **First Usable Release:** Organized local notebook library, PDF annotation, built-in audio recording, linked bookmarks, and PDF/archive export.
2. **Later Releases:** Opt-in on-device AI features and private AWS backup/restore.
3. **Out of Scope:** Multi-device synchronization and real-time collaboration.
