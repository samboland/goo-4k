# Engine notes

Reverse-engineering reference for World of Goo, Steam Win64 build 20824155 (17 Nov 2025),
`WorldOfGoo.exe` 3,653,120 bytes, image base 0x140000000. All addresses are stock virtual
addresses. `FUN_` names are Ghidra's.

## Engine facts

- **Assets.** Manifests reference images without extension. With `use_2x_assets` the loader
  (`FUN_1400bb010`) appends `@2x.png` and falls back to `.png`; only `@2x.png` files ship (2123).
  Image scale is a constant chosen by a flag, not derived from image size: `FUN_1400d7a20` stores
  0.5f (`DAT_1402af500`) for the flagged path, else 1.0f (`DAT_1402aeb40`). Textures are padded to
  a square power of two (`w*w*4` bytes): a 4096x1860 image becomes a 64 MB texture.
- **Main loop.** `FUN_1400ae960` renders whenever at least 1 ms passed; the only limiter is vsync.
  `FUN_1400aeb70` runs simulation ticks at 50 per second (`mov $0x32,%edx` at 0x1400ab236;
  setter `FUN_1400adf90` stores ups at env+0x138 and 1000/ups ms at +0x13c).
- **Simulation.** Physics is ODE. `Scene::tick(scene, float time, float dt, bool)` =
  `FUN_14009af30` steps the world (`World::tick` `FUN_140206400` on `scene+0xe0`, then
  `dWorldQuickStep`) and ticks every scene object. dt is the `Wog` time scale in tick units.
  Per-call controllers (walking goo, camera mover, cursor spring) ignore dt, so raising the tick
  rate with a scaled dt breaks them (tried and abandoned; see below).
- **Wog singleton** (`FUN_14008c9c0`, 0x138 bytes): +0x10 Model, +0x24 clock base, +0x50 time
  scale (1.0; 0 when paused), +0x54 float tick counter. `Wog::time()` = `FUN_14008a920` =
  base + counter / ups * scale. `Wog::tick` = `FUN_14008f3f0` = `Wog::vftable` (0x1402b5af0)
  + 0x30; it bumps the counter by 1.0 and runs the game tick. `WogRenderer::vftable` at
  0x1402b5f38: +8 draw `FUN_1400933c0`, +0x10 effects pass `FUN_140094480`.
- **Model** (Wog+0x10): +0x18 state (1: level at +0xb0, 3: +0xc0, 4/5: +0xb8); scenes +0x90,
  +0xa0, overlay +0x98; cursors +0x2e0 (x4). `Model::getCamera` = `FUN_140057870`,
  `Model::getLevel` = `FUN_140057a30`. Level: scenes +0x178 and +0x140.
- **Bodies.** `PhysBoy::Body` holds a `BoyLib::Positionable` at +0x10: dirty byte +0x18, local
  position +0x28/+0x2c, rotation +0x30, parent +0x38. ODE body pointer at +0x58; the post-step
  copies ODE position into the Positionable. World body list at world+0x10, count at
  world+0x8010. Renderers (goo balls, strands, geometry) read through the Positionable.
- **Camera.** `Boy::Camera` is a Positionable at +0: dirty +8, position +0x18/+0x1c, zoom +0xb8.
- **Cursor.** `GooCursor` keeps 24 trail samples shifted per tick by `FUN_140025fa0`; the head
  sample is at +0x28/+0x2c.
- **Animations.** Clock-driven animations (`SinAnim` etc.) are applied at draw time against
  `Wog::time()` (call sites 0x14001f45b, 0x14001f499 in the scene object draw, 0x14002b1b0 in
  `ImageDrawable`). Keyframe animations go through `FUN_140029e10(anim, float t, float t0,
  graphics)`; callers hold a per-tick progress value (tooltip: +0xb8, 0.01 per tick up to 0.2).
  Particle effects (`SimpleParticleEffect` etc.) are per-tick and read `Wog::time` during draw;
  the effects factory is `FUN_140017690` / `FUN_1400175d0(factory, string* outId, string* name,
  float depth)`, and `EffectLauncher::tick` adds the effect with `FUN_140098870(scene, effect)`.
- **Fonts.** FreeType + HarfBuzz, statically linked. `resources.xml` `<font>` entries carry
  `pointSize` (raster size) and `scale` (draw scale); each glyph is its own square power-of-two
  `SDL2Image` (RGBA, colour and outline composited on the CPU), uploaded lazily by
  `FUN_1400c6520` with linear filtering and `GL_TEXTURE_MAX_LEVEL` 0. There are two texture
  upload paths in the whole engine (`FUN_1400c12f0` for file images, `FUN_1400c6520` for
  buffers); neither uses mipmaps. `tools/font_scale.py` multiplies `pointSize` and the pixel
  attributes by a factor and divides `scale` by it (marker comment `<!-- goo4k:F -->`).
- **Window.** Fullscreen already uses `SDL_WINDOW_FULLSCREEN_DESKTOP` (0x1001); the toggle
  persists `fullscreen,true|false` into `pers3.dat`. The game sets system DPI awareness. The
  bundled SDL2.dll is 2.0.9, which minimizes fullscreen windows on focus loss by default.
- **Config.** `%LOCALAPPDATA%\2DBoy\WorldOfGoo\config.ini`: `vsync` (-1/0/1), `use_fbo`,
  `fbo_width`, `fbo_height`, `screen_width`, `screen_height`. Undocumented keys read by the exe:
  `max_aspect_ratio`, `fullscreen`.

## Terrain shadows

Add `--soft-shadows` to the build to fade shadows and glows with terrain opacity.
This option works independently of supersampling. It uses one extra byte per scene pixel.
The default build still uses the 25% cutoff.

The renderer loads the fragment shader at 0x1400bcd88. The alpha uniform at
0x1400c0c1d brackets terrain draws. The depth test ends at 0x1400c0ea2.
In the recorded level frame these correspond to GL calls 7044869, 7044886 and 7045035.
The first hook adds an R8 attachment for coverage. The shader writes white with the
terrain alpha, so ordinary alpha blending accumulates coverage. The second transition
detaches the mask before sampling it on texture unit 1. Depth still rejects shadows
outside the terrain. Disabling depth testing also disables mask sampling.
Without a usable scene framebuffer the shader falls back to the 25% cutoff.

Run `python tools/interp/test_shadows.py PATH_TO_PATCHED_EXE` with ModernGL to test
the embedded shader against all 256 opacity values offscreen.

## Supersampling

Add `--supersample` to the `tools/interp/build.py` command for four samples per pixel.
At 3840×2160 this renders 7680×4320. The extra GPU work can reduce the frame rate.
The default build keeps the original render size.

Only the GL arguments for scene color (0x1400c14be), depth (0x1400c1515) and the scene
viewport (0x1400bd1d9, 0x1400be58a) double. The input conversion at 0x1400a98e0 reads
the original aspect-corrected bounds at renderer+0x11c/+0x120 to remove letterboxing.
Doubling those fields maps the mouse to the central half of each axis. Supersampled
builds declare system DPI awareness in the manifest before SDL initializes.
The final draw uses linear filtering
(0x1400c141a) at the window resolution. At an exact 2:1 ratio this averages four samples,
including separate depth tests at the cliff edge and coverage at rotated sprite boundaries.
Run `python tools/interp/test_supersample.py PATH_TO_PATCHED_EXE` with Unicorn 2
to check the input bounds and GL arguments across repeated resizes.

## Debug startup

For a sandbox build, append `--debug-level EconomicDivide` to the usual
`tools/interp/build.py` command. Use the folder name under `game/res/levels`.
This build reads `goo4kd.ini` in the normal config directory. It still shares the game profile.
Omit the option for the normal startup and config.
With Unicorn 2, run `python tools/interp/test_boot.py normal.exe debug.exe EconomicDivide`
to check the debug patches at two load addresses.

In Steam build 20824155, the constructor at 0x14008908d clears Wog+0x88.
The debug hook sets it to the level name. The game skips intro loading at 0x14008ccd3
and selects the level at 0x14008d6eb. Null movie names at 0x140058b15 and 0x140058bb1
keep the state changes and the main loader at 0x14003d743. The camera loop at
0x1400393f2 takes the last waypoint without scheduling moves or pauses.
These sites were checked with GNU objdump against the stock executable (SHA-256
`c99a90a5ee66cc82b3caf4ac60eb49bab4937cfadfdb26677b065089a9fbb379`).

## Patches (tools/interp/build.py, applied by the installer)

In place, 123 bytes:

| Site | Change |
| --- | --- |
| PE header | section count 7 -> 8, `.goo` section header (RVA 0x398000, 0x4000, RWX), SizeOfImage |
| 0x1400d7c6d+4 | flagged scale reads 0.25f (`DAT_1402b0ba8`) instead of 0.5f |
| 0x1400d7c77+4 | fallback scale reads 0.5f (`DAT_1402af500`) instead of 1.0f |
| 0x1402b8370 | string `@2x.png` -> `@4x.png` |
| 0x1400bb34b, 0x1400bb79a, 0x1400bb97d | fallback suffix pointer `.png` -> `@2x.png` in `.goo`; lengths at 0x1400bb342/0x1400bb791 and 0x1400bb355/0x1400bb7a4 go 4 -> 7 |
| 0x14004ea6e, 0x14004ea9f, 0x140061597, 0x1400615cf, 0x140061d9a | `call Scene::tick` -> `tramp` |
| Wog::vftable+0x30, WogRenderer::vftable+8, +0x10 | `tick_hook`, `draw_hook`, `fx_hook` |
| 0x14008a920 | `Wog::time` entry -> `jmp time_hook` (function fully replaced) |
| 0x140029e10 | keyframe evaluator entry -> `jmp anim_hook` (11-byte prologue relocated) |
| 0x1400b109d | after the glyph rasteriser's `createImage` call -> `jmp glyph_hook` (8 bytes relocated) |
| 0x1400c6520 | `SDL2Image` upload entry -> `jmp upload_hook` (10-byte prologue relocated) |
| 0x1400b0674 | face setup: glyph bitmap margin stores -> `jmp margin_hook` (11 bytes relocated) |
| 0x1400b0ade | glyph rasteriser: `bitmap_left` read -> `jmp bearing_hook` (11 bytes relocated) |
| 0x1400a1170, 0x1400a13b0 | `Font::Font`, `Font::~Font` prologues -> `fontctor_hook`, `fontdtor_hook` (10 bytes relocated) |
| 0x1400b15bc, 0x1400b08ea | `call` glyph rasteriser -> `raster_wrap` (timing) |
| shader text in `.rdata` | fragment shader `outColor.a < (1.0 / 255.0)` -> `(0.25)`: the depth outline of the level's terrain layers (uniform `alpha` = 1) that goo ball shadows and glows are depth-tested against follows the art's 25% alpha contour instead of its alpha>0 extent, which with upscaled art is the model's haze |
| 0x1400c65d3+1 | `SDL2Image` upload: `GL_TEXTURE_MAX_LEVEL` clamp turned into a redundant `GL_TEXTURE_BASE_LEVEL` store (0x813d -> 0x813c) |

Appended: the `.goo` section (about 11 KB) from `cave.s`:

- `tramp`: records the scene's world for this tick and copies every body's position and
  rotation into a 1 MB buffer (8 worlds x 4096 bodies x 32 bytes, allocated with the game's
  `operator new` on first use). Per-world snapshot counts limit later interpolation to bodies that
  existed at snapshot time.
- `tick_hook`: clears the world list, bumps a tick counter, stores `QueryPerformanceCounter`,
  snapshots the camera position, and runs the F5 debug spawn when requested.
- `draw_hook`: alpha = clamp((now - tick) * 50 / freq, 0, 1). Writes prev + (cur - prev) *
  alpha into ordinary bodies still at their snapshot slots (skipped when a body moved more than 200 px or
  rotated more than 3 rad in one tick, which means slot reuse or an angle wrap), the camera, and
  the live mouse position into each cursor head; sets dirty bytes; calls the stock draw; restores.
  For a freely dragged ball, XY uses `cur + velocity * timeScale * alpha`. This removes one
  tick of visual delay. A sharp reversal can cause a correction at the next tick.
  The player slots at Level+0x1a8..0x1c0 identify held balls (grab 0x1400413d0, release
  0x1400499d6). Require state 3 at body+0x1a0, no parent and a positive time scale.
  Read XY velocity from ODE+0x108 (0x140209a00) to avoid the cache write in 0x140202d60.
  Run `python tools/interp/test_drag.py PATH_TO_PATCHED_EXE` with Unicorn 2 to test the
  assembled hook against mock objects and verify that it restores both positions.
- `time_hook`: stock formula, plus alpha ticks only while inside draw and only for the three
  animation call sites. Every other reader sees tick-exact time.
- `anim_hook`: per animation object (table of 1024; when full, a slot not drawn for more than
  two ticks is reused), remembers the last two tick values and the tick they
  changed; while drawing, interpolates `t = last - (1 - alpha) * rate`. Holds when the rate jumps
  more than 0.15 per tick (restart or loop wrap), when the value changes within a tick
  (clock-driven, already smooth), when the entry was not drawn for two ticks (object went away),
  and for the particle-effect call site (0x140003762).
- `fx_hook`, `pdraw_hook`, `pdraw_sh_hook`: the effects draw runs with the clock frozen; each
  particle's draw position gets velocity x alpha added for the draw call and restored after
  (`Particle`, `SuckEffectParticle`, `ShatterParticle` vtable slot +0x58).
- `glyph_hook`: after `Font` rasterises a glyph into an `SDL2Image` (`FUN_1400b0960`, call at
  0x1400b109a into `SDL2ResourceLoader` slot +0x28), writes a marker into the unused padding at
  image+0x5c. The rasteriser keeps writing into the pixel buffer after that call, so the upload
  cannot be forced early (that gave use-after-free garbage).
- `upload_hook`: on the lazy upload (`FUN_1400c6520`) of a marked image with no texture yet,
  runs the stock upload, then sets `GL_TEXTURE_MAX_LEVEL` back to 1000 (the engine clamps
  every texture to 0), calls `glGenerateMipmap` and sets `GL_LINEAR_MIPMAP_LINEAR`. Needed
  because the font entries are rasterised at 4x `pointSize` and drawn at a quarter scale;
  without mipmaps bilinear sampling skips texels and rotated text looks jagged. Flag 64.
- `margin_hook` / `bearing_hook`: the face setup (`FUN_1400b0110`) sets the glyph bitmap margin
  to max(outlineSize, glowSize) + 1 and the outline stroke has radius outlineSize, so the outline's
  outer boundary ends one texel from the bitmap edge, which is also the textured quad's edge. A
  quad edge is geometry without multisampling: on rotated text it is a one-pixel staircase that no
  texture filtering can reach (confirmed with an apitrace dump: alpha 0, 67, 255 in columns 0, 1, 2
  and UVs ending at the bitmap size). `margin_hook` adds `font_pad` texels (`GOO4KPAD` marker +12,
  default 8) to the margin and to face+0x5c (the vertical bearing compensation), `bearing_hook`
  subtracts it from `bitmap_left` so glyph ink stays put. Bitmaps grow by 2 x pad per axis.
- `glyph_soften` (soften.c, C compiled freestanding into the section): before a glyph's upload,
  widens the bitmap's outer alpha edge by a box blur of `font_soften` texels (`GOO4KSOFT` marker
  +12, default 1) and extends the edge colour into the newly covered texels; RGB inside the opaque
  area is untouched, so the fill/outline boundary stays as FreeType drew it. Needs the pad above
  for room. Without it the outline's outer ramp is one texel (0.3 px at 4K) and straight stems on
  rotated text still show the one-pixel staircase of the mipmap filter alone.
- `warm_step` (from `draw_hook`), `fontctor_hook`, `fontdtor_hook`, `raster_wrap`: every `Font`
  created (`Font::Font` 0x1400a1170) is queued; every third frame one printable ASCII character of a
  queued font is rasterised through the engine's own `Font::measure` (0x1400a1780, text object with
  data pointer at +8 and length at +0x10) and the new glyph images are uploaded at once. Fonts above
  400 pt get letters, digits and basic punctuation only; above 700 pt none. A dying `Font`
  (0x1400a13b0) leaves the queue. Measured cost of a cold hover before this: 42 ms rasterising 16
  glyphs, 27 ms uploading them, at 4x. `raster_wrap` replaces the two calls to the rasteriser from
  the layout (0x1400b15bc, 0x1400b08ea) to time it for the debug log.
- Art mipmaps (flag 128): every texture upload gets `glGenerateMipmap` and `GL_LINEAR_MIPMAP_LINEAR`.
  The 4x art is drawn at about 0.6 texels per pixel, so plain bilinear sampling skipped texels and
  every edge aliased slightly. The pack bleeds edge colours into transparent texels
  (`alpha_mask.bleed_rgb`) so the averaging does not produce fringes.
- Data markers read or written by the shim: `GOO4K:` build stamp, `GOO4KFLAGS` (+12: feature
  mask), `GOO4KDEBUG` (+12: command/status word).

SDL2.dll (`tools/sdl2_patch.py --no-minimize`): one byte at 0x6c7f58a1, the default of
`SDL_VIDEO_MINIMIZE_ON_FOCUS_LOSS`, 1 -> 0. The `--short` option (fullscreen window one row
shorter than the display via a cave at 0x6c839358) is kept but unused.

## Presentation shim (tools/present)

Proxy `SDL2.dll`; 653 exports forward to `SDL2_real.dll`; `SDL_GL_SwapWindow`,
`SDL_GL_SetSwapInterval`, `SDL_GL_GetSwapInterval` are intercepted. First swap: D3D11 device with
BGRA support, `CreateSwapChainForHwnd` on the GL window (BGRA8, 3 buffers, FLIP_DISCARD,
ALLOW_TEARING when supported, NO_ALT_ENTER), `wglDXOpenDeviceNV`, a shared D3D11 texture
registered to a GL texture. Per frame: lock, `glBlitFramebuffer` from the window back buffer
(Y flipped) into the shared texture, unlock, optional Direct2D overlay, `CopyResource` to buffer
0, `Present(interval == 0 ? 0 : 1, tearing flag when 0)`. Client size changes call
`ResizeBuffers`. Env `GOO_PRESENT_OFF=1` falls back to the GL swap. PresentMon reports
"Hardware: Independent Flip" for both synced and unsynced modes.

## Findings from comparing with stock

- Eruption particle flashes came from the advanced clock pushing particles past their lifetime
  for one frame; fixed by the call-site whitelist in `time_hook`.
- Intro hands flash came from a restarted keyframe animation producing a negative time; fixed by
  the rate guard, the zero clamp, and the continuous-value detection in `anim_hook`.
- The held goo ball spin on the title screen exists in stock.
- Special K attaches to the shim's swapchain; its HDR retrofit works.

## Abandoned: high tick rate

Running the simulation at 100 or 250 ticks with dt scaled by 50/ups kept gravity and collisions
correct but ran every per-call controller at the tick multiple (walking goo, camera panning,
cursor spring), and timers converted from seconds to ticks ran slow. A physics-only intermediate
tick variant fixed some and not others. Interpolation replaced it; the code was removed.

## Asset batch

Chain: [2x StarSample V2 HQ](https://openmodeldb.info/models/2x-StarSample-V2-HQ) by .derpy with median and curvature blur, alpha carried through the model, forced 2x
(`tools/run_chain_batch.py --scale 2`, final node the last blur). Inputs are staged flat with path
segments joined by `__` and the `@2x` suffix stripped; `report.json` in the output folder is the
resumable progress record; `tools/install_4x.py` copies results into a `res` tree as `@4x.png`
and duplicates tile sidecars. The stock 2x set is 481 megapixels; the model runs at roughly 51
seconds per megapixel on an RTX 4080, about 7 hours in total. Auto tile size; 1024 px tiles
overflow 16 GB of VRAM with this model.
