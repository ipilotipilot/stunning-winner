# Fluid Desktop / Preview 4

## Using the desktop

- **F2 → Ctrl+O** opens the Editor’s document chooser. **Ctrl+S** saves; on an untitled document it opens the chooser. **Ctrl+A** opens Save As (the existing Editor binding). The chooser shows the actual directories and files on the booted MyFS3 volume, with directories first. Double-click a folder, or select a row with ↑/↓ and press Enter. PgUp/PgDn scroll. Backspace in an empty name goes up. Root and Up work by mouse. Relative or absolute paths are still accepted.
- The chooser remembers this editor’s last folder for the session. Opening a document from Files or Terminal also adopts that document’s actual parent. Editor controls are modal while choosing; other windows need not stop. Replace is never implicit: an existing name requires **Y** or **Replace**. Esc cancels; if another app changes the content, identity or path before confirmation, the old document is not overwritten.
- **F5 → Recommend** selects **1024×768×32** only when advertised; Enter tests it, then Enter keeps it. The initial setting on a clean disk is still 640×480×8. Unconfirmed mode changes automatically revert after 15 seconds. **F12** restores safe graphics. **F11** advances the UI scale if the selected mode is large enough.
- Confirmed width and height, depth, UI scale and theme survive shutdown on a writable MyFS3 system disk. Storage is a twelve-byte versioned record at `/.myos-display.p4`: magic `MD04`, width and height (u16 LE), bpp, scale in quarter units, theme (0/1) and reserved zero. Only valid records produced in this format are replaced. An unrelated file is not overwritten; a corrupt or unavailable setting is ignored. Baseline defaults require no file. An installer or damaged/read-only volume is not written. Mode restore matches geometry and depth in the *current* validated inventory before the first desktop paint.
- The top **ENG / RUS** indicator opens the input-source menu. Keyboard & Pointer is accessible from that menu or **F5 → K**. Selecting a source does not change the UI language. When built with the Preview 4 input driver, the page also changes switch shortcuts and pointer speed.

## Rendering

MyOS still owns a cursor-free indexed back buffer and converts to native scanout. Pure drag/resize input batches invalidate the union of the old and new window bounds, including the shadow. Rectangle and path primitives are clipped in native pixels; only the affected region and old/new cursor areas are copied to the physical framebuffer. Clock/application refreshes, mode previews, panning and unrelated input keep the full-scene path. There is no full-screen redraw loop while idle.

Text uses the checked-in, licensed DejaVu-derived Harbor subset. The outline generator now aligns baseline, x-height, capitals and descenders to design metrics and gently snaps near-aligned x coordinates. UI chrome has a conservative Latin/Cyrillic pair-kerning set; the editor and terminal retain their fixed-position document grids. A bounded 128-slot coverage cache is keyed by outline identity, target scale and x/y subpixel phase. Coverage (not pre-coloured pixels) is shared between themes; the bitmap is never stretched. This is native grid fitting, not a complete TrueType hinting interpreter or full Unicode shaping. 2×2 coverage sampling remains in use.

## Reproduce

From the checkout with NASM, QEMU and Python (Pillow on the host for images):

```sh
python tools/build.py
python tests/test_desktop_p4.py
python tests/test_display_v05.py
python tests/bench_desktop_p4.py --baseline /path/to/clean-preview3 --samples 80
```

All test disks are disposable copies; no physical or host disk is opened. `build/preview4-evidence` contains the exact samples, full PNGs, non-rescaled crops and an 18-frame capture of a real QEMU title-bar drag. The GIF is time-normalized for viewing; do not time the GIF. The benchmark measures QMP input submission → guest scene-present completion via a test-only marker after actual scanout blitting. The valid comparison uses a **clean** Preview 3 checkout at `252f9f5`. It includes host/TCG/polling delays; it is not display refresh, camera-to-photon timing or guaranteed sustained FPS. Performance and resource contention depend on the host.

Not implemented in this component: an independent surface for every window, hardware vsync, a general timed animation/easing engine, inertial scroll, Reduce Motion controls or 60/120/144-Hz certification; multi-select, file filters, VFS/ACL-aware cross-volume picking, global picker use by all apps, editor picker history across reboot, full desktop localization, or secure login/UAC. Unavailable volumes/favorites are not presented as usable choices.
