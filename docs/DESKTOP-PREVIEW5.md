# Preview 5: window compositing, Dock and readable native sizes

## Try it

1. Open Terminal with **F3**. Drag its title bar, or use the lower right grip to resize it. Double-click empty title-bar space to maximize it within the workspace; the menu and Dock remain visible.
2. The **green** traffic light gives the active app the entire guest display. The menu and Dock disappear; the title bar and green button remain so you can leave. Click green again to restore the previous geometry. This also preserves the sequence normal → workspace-maximized → fullscreen → workspace-maximized → normal.
3. **Yellow** or **F8** minimizes the actual window into its Dock tile. Clicking that tile or pressing the app’s original F-key restores it. Reopening while the effect is in progress reverses the flight. The red close button retains each app’s normal close/save handling.
4. Launch Settings, Activity Monitor, Files, Editor, Terminal, About or Installer directly in the Dock. An eighth **Trash** tile opens the real MyFS3 Trash when that storage implementation is present. About, Activity Monitor and Installer share the existing utility window; switching the utility changes that window’s contents, not the number of running processes. Lines below tiles indicate actual visible/minimized window state. They are **not** per-process CPU indicators.
5. In **F5 → Display**, press **A** to apply the recommended native UI scale now. **D → Desktop & Dock** opens the motion and adaptive scale settings. **A** there enables automatic scaling on subsequent mode previews; **M** enables Reduce Motion. Use **Esc** to return. Manual **F11** selection disables automatic scaling. Old confirmed P4 profiles keep their original scale instead of being silently reinterpreted.
6. All five manual scales remain available when the physical mode is large enough; automatic recommendations are 100% below 900 lines, then 125%, 150% at 1080p, 175% at 1440p, 200% at 1800 lines and above. To see the sharper UI, use 1:1 host display scaling or a guest mode matching your monitor: enlarging an already-rendered guest image in the emulator is not the same as rerasterizing the text.

### What changed inside

* The optional compositor (assembler define P5_EXPERIMENTAL_LAYERS) captures **two independent indexed surfaces**: the scene below it, and its client area at native resolution. As the pointer moves, the compositor restores the damage union from the background plane; it reuses client pixels only when both axes have the same fractional raster phase. The live title, frame and cursor are composited separately. Resizing, stale surfaces, insufficient memory and special display modes use the safe live-paint path. The Release default keeps the P4 damage path: copying these layers was slower in TCG even with unrolled qword transfers. No smooth-drag improvement is claimed for the stock release. Screenshots are from VGA scanout, not host UI recreations.
* Each drag releases its temporary surfaces on mouse-up. A 2 MiB PMM reserve protects small machines. Minimize/restore uses a real 160×96 indexed thumbnail of the window (15 KiB per allocated thumbnail), interpolated to its Dock position with smoothstep for approximately 250 ms. Only transit frames use this sampling. At rest the live app is painted at its exact native scale. This is not a GPU animation or a guarantee of tear-free presentation.
* During an active slide the desk continues polling both input queues; no blocking animation loop or sleep is inserted into the input handler. Frame deadlines derive from the latched count and half-period state of the guest 8254, not a per-tick animation counter. The intended ceiling is 60 submitted scene frames/s, not a measured physical refresh rate. Once idle the normal scheduler sleep resumes.
* The original Harbor UI (DejaVu Sans) resource now uses a 12 px design em rather than 10 px; the forced extra pixel of tracking was removed. Glyph outlines, paired kerning and coverage caching still render in guest NASM at the chosen scale. The terminal keeps its fixed-cell metric. No runtime TrueType/OpenType parser, new font family or broad Unicode shaping is claimed.
* The optional desktop settings use a separate six-byte MDK5 record under MyFS3; unrecognized files with the same name are not overwritten. P4 display preferences, mode confirmation, 15-second rollback and low-memory bailout remain in place.

## Reproduction and limits

From a freshly built checkout (NASM, QEMU, Python and Pillow on host):

    python tools/build.py
    python tests/test_fluid_p5.py
    python tests/test_fluid_p5.py --bench p5 --samples 50
    python tests/test_fluid_p5.py --tree /path/to/clean-P4 --bench p4 --samples 50
    python tests/test_desktop_p4.py

The P5 test reads a separately generated NASM symbol map and verifies **byte identity** both with the shipped kernel binary and the kernel payload on the boot image. It checks full-screen and workspace geometry, interruption, intermediate animation frames, reduced motion and preference persistence. It captures full native PNGs plus 1:1 text crops and checks every pixel on all four edges at 1920×1080, 2560×1440, 3440×1440 and 3840×2160. It does not certify Windows host magnification, physical contrast, EDID negotiation, real-monitor black bars, VSync or perceived 60 FPS. The latter two guest sizes support RGB565 in the tested 16 MiB Standard VGA inventory; all 75 previously verified modes are retained. The advertised inventory does not include 32:9.

Latency samples go from the host QMP relative-event submission through guest USB-free PS/2 dispatch, scene recomposition and native damage blit, to a host read observing the incremented guest present counter. Sample results include machine/hypervisor overhead and host contention. Independent host-display capture would be required to measure displayed/dropped frames.

Partial scope: the optional compositor caches active drags, not an always-resident surface for every window. Menu/theme fades, hover magnification, side/autohide/reordering of the Dock, a package-aware Launcher, in-app security approval dialogs, unrestricted cross-application picker, general font parser, VSync/120/144 Hz and per-window transparency are not delivered by this desktop change.
