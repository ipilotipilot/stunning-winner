# MyOS V0.5 Preview 2 — Desktop

- **F5** opens Settings. **F11** (or the scale button) cycles 100%, 125%, 150%, 175% and 200%. Only ratios that can fit a 640×480 logical desktop are offered at a given physical screen size; the oldest low-resolution modes retain 100% and the panned canvas. **F12** restores safe 640×480. Mode preview still supports timed rollback, Enter and Escape.
- **F5 → Appearance** (or **T** in Settings) swaps the palette and contour antialias lookup. The indexed DAC and direct-color scanouts both use the same theme. Appearance is session-local and resets on reboot.
- **Files**, **Text Editor** and **Terminal** can be resized at their lower-right handle. Dragging the title bar still moves the window. About and Settings keep fixed dialogs. Changing scale or video mode reflows windows to defaults.
- **F4 → Activity Monitor** (or **M**) presents a read-only thread table: TID, scheduler state, CPU ticks, exit code. The monitor refreshes with the desktop clock; use PgUp/PgDn for more rows. It displays up to 96 snapshot rows. It is not a process inspector or a memory profiler.
- Window controls, button corners, menus, Dock tiles, glyphs and the pointer use antialiased geometric outlines. Terminal/editor grids keep 8×12 logical cells; the chrome retains proportional text. Latin/basic Cyrillic coverage is unchanged, with a fallback glyph for unsupported code points.
- The pointer is composited only when presenting; restoring its small backing rectangle keeps the desktop back buffer cursor-free. All paths are rasterized onto the real guest framebuffer, not stretched by the host. This is a CPU renderer using an indexed canvas, not SVG or a GPU compositor; the earlier wallpaper silhouettes remain simple geometric fills.
- Reference emulation: QEMU Standard VGA with a 16 MiB BAR. Both 3440×1440 and 3840×2160 use RGB565 to fit that BAR. 3440×1440 is the last Settings entry on the reference catalogue. Preview 2 preserves the 75 verified modes. Native GPU hardware and Windows wheel/physical mouse input are not equivalent to this QEMU test configuration.

Testing from the source directory (NASM and QEMU on PATH):

```sh
python3 tools/build.py
python3 tests/test_mouse_v05.py
python3 tests/test_display.py
python3 tests/test_display_v05.py
python3 tests/test_desktop_p2.py
```

The display tests use regular Settings and PS/2 actions through QMP and read the complete VGA scanout, with independently evaluated geometric coverage and guard bytes. See `build/display-modes.json`, `build/desktop-p2.json` and direct captures under `docs/screenshots/p2-*.png`.
