# Changelog

## Unreleased

### Added
- The app's graphics presets set what other LarpCity-based apps set with them: Max FPS also draw distance 50%,
  crowds and traffic 40% and textures one level down; RTX Balanced 80%, 75% and full textures; RTX Quality 100%. A
  new RTX Ultra adds the full detail set of tequila v0.3.0 (49973e7, GPL-3.0), as VODKA's console profile sets it:
  high shadows, light, reflections and water, ultra BVH, ray reconstruction, Reflex Boost and the Series X profile.
  GTX 16 tuned is unchanged. Choosing another preset first puts back what the last one changed, except what the
  player changed since. The Graphics page lists all 111 settings of the engine's table (30 were left out: their
  choices are written in place). `Cache: NONE`.
- A new app, `Scarlett16.exe`, in place of the terminal menu: Play with the live FPS, frame time and VRAM while the
  game runs, every graphics setting with presets for GTX 16 and RTX cards, the controls, saves with backups, the logs
  with the meaning of the last exit code, and a Settings page for the game folder, the file check, the NVIDIA fix,
  the driver shader cache, Intel XeSS and the update. It starts the game itself, with the same engine variables and
  logs as `scarlett16.cmd`, which stays. The same program as `Scarlett16-Setup.exe` installs the release of its
  version: it downloads the zip, checks its SHA-256, and adds shortcuts on the desktop and in the Start menu.
  `Cache: NONE`.
- RTX cards play with hardware ray tracing: `ray_tracing = auto` in `options.ini` (the default) runs the engine's own
  ray tracing on an RTX card and the software path with its light fixes on GTX 16 (`hardware` and `software` choose
  one). On hardware, the first start writes RTX game settings (1920x1080, DLSS Quality, DLSS frame generation 2x) over
  the shipped GTX ones, only if the player has not changed them (`presets\rtx\settings.ini`), and the MFG Unlocker
  1.7.3 (DLSS frame generation on RTX 20/30) is downloaded from its author's GitHub the first time, SHA-256 checked
  (`bin\download-mfg.ps1`), and loaded. `Cache: FULL` on RTX cards (the shaders translate without `LARP_SOFT_RT`);
  none on GTX 16.

### Changed
- The D3D12 runtime's background compile threads ("D3D Background Thread", where the card driver compiles shaders
  again for minutes after pipelines were made or loaded) run at idle priority, so on a busy processor they take no
  time from the game's and the frame's threads. The Agility SDK runtime the package ships (1.620) already starts them
  at idle, so this matters where a runtime starts them higher. `LARP_D3D_BG_IDLE=0` leaves them at their priority.
  Ported from Darner (TrustNo1). `Cache: NONE`.
- The ray-tracing shaders' counters are kept in the card's memory instead of the PC's: only a diagnostics build reads
  them, and in the PC's memory every count crossed the bus (Darner measured 1.6 ms of the card's time a frame at
  2560x1440). Only where the card runs ray tracing itself (ray-tracing tier 1.1, not GTX 16). `LARP_RT_COUNTS=host`
  puts them back, to compare. Ported from Darner (TrustNo1). `Cache: NONE`.
- The audio DSP's reverb (convolution) runs with AVX2 and FMA where the processor has them: 1.5-1.7x faster a
  block on a Ryzen 5 3600 (32 partitions 30.6 to 18.1 us, 64 partitions 42.2 to 27.4 us), the same sound as the plain
  code. `LARP_DSP_SIMD=0` keeps the plain code. Ported from VODKA. `Cache: NONE`.
- XMA audio is turned into sound (the inverse transform and the overlap of blocks) with AVX2 and FMA where the
  processor has them: 1.23-1.33x faster a block on a Ryzen 5 3600, the same samples to the bit as the plain code, also
  for real XMA2 packets checked against FFmpeg. `LARP_XMA_SIMD=0` keeps the plain code. Ported from VODKA.
  `Cache: NONE`.
- XMA audio decodes about 1.5x faster on a Ryzen 5 3600 (real mono and stereo XMA2 frames: 352/323 to 207/232 ms and
  647/625 to 412/412 ms for 20,000 rounds), with the same samples: the decoder reads its bits 64 at a time instead of
  five bytes for every read, and turns samples to 16 bits eight at a time. Ported from VODKA. `Cache: NONE`.
- Frames are no longer held for an even pace below the frame-rate cap: the hold made each frame wait for the
  typical length of the ones before it, and on a GTX 1660 SUPER at about 17 FPS the game ran smoother without it,
  as VODKA paces. `LARP_EVEN_PACE=1` turns the hold back on. `Cache: NONE`.
- Frame pacing as in VODKA: each frame event (frame start, vertical blank, flip) keeps a clock of its own, and
  after a late frame its clock starts again from then, so the next frame is a whole interval away. On the fixed grid
  before, the next tick could come at once, a short frame right after a long one. Waits end at a set time with the
  sleep's overshoot measured. `LARP_FLIP_REBASE=0` keeps the fixed grid. Ported from VODKA (adapted from
  recompdev/tequila). `Cache: NONE`.

### Fixed
- One NaN or infinite sample sent to the audio DSP's reverb no longer leaves the reverb silent or broken for the rest
  of its response: such a sample counts as silence. Ported from VODKA (LarpCity #5132). `Cache: NONE`.
- Mouse aiming (`NativeAim = 1`) works at a low frame rate: at about 10 FPS a frame took as long as the 100 ms after
  which mouse movement counted as old, so most of it was dropped and the camera barely turned, and a hitch over 250 ms
  handed the mouse to the right stick as in a minigame. Both limits now grow with the typical frame (three and four
  frames, up to 0.5 s and 1 s); at 30 FPS and above they stay as they were. Scarlett16 #1. `Cache: NONE`.
- `LARP_EVEN_PACE` no longer changes the shaders' cache key: it only paces frames, and setting it made the game
  prepare its pipelines again. `Cache: NONE`.

## 0.5.0 — 2026-12-18

### Changed
- The F9 panel and the pipelines' progress have a look of their own, in the terminal app's colours: no line around,
  a bar in the violet-to-scarlet gradient down the left edge, a title row filled with that gradient and its text
  dark, the large frame rate in a smooth gradient, labels dimmed and values light, on deep plum. The progress panel's
  share and count moved into its title row. What both show is unchanged; the settings menu (F10) keeps its look,
  and `LARP_OVERLAY_THEME` still themes all three. The version on F9 no longer runs into the name. `Cache: NONE`.
- The pipelines' progress panel shows how many are still waiting (`1234 left`) instead of a time left. The time was
  guessed from the pace of the last 15 seconds, which swings with what is being made, so it was often far off.
  `Cache: NONE`.

### Fixed
- Light without ray tracing, later fixes from Darner (TrustNo1): street lamps no longer make the ground and cars
  around them pump at night (the light estimate averages every texel of a cell and keeps half of the frame before);
  people and cars leave no dark or bright trails at dusk (the title's leftover light is held to the estimate,
  `LARP_AMBIENT_MOST`, `LARP_AMBIENT_HOLD`) and no stale colour where the estimate is the light; mirrors get the
  room's light on every frame instead of almost never; reflections without the scene's depth are bounded by default
  (`LARP_AMBIENT_SPECULAR_BOUND=0` turns it off), and the alpha layer's sky reflections are guarded as the opaque
  one's. `Cache: NONE`.

## 0.4.0 — 2026-12-18

### Added
- Engine variables in `options.ini`: a `LARP_...` line (`LARP_ALIAS_SHARE = 0`) reaches the game over the app's
  own value, and the game screen and the saved log list it. Variables set in a shell never did, as the app clears
  them before it starts the game, so the troubleshooting guide's tests had no place to go. `Cache: NONE` (a variable
  can change the cache's key itself, as it does from any other place).
- The version in the game: the F9 panel's title shows it beside the name, and each log starts with it and the
  build (`scarlett16      0.3.0 (...)`), so a bug report names the exact build. `Cache: NONE`.
- Test releases (`0.3.0-test.1`): published on GitHub as pre-releases, which Update in the app never offers, so
  only the players who download one get it. A test version is offered the release that follows it. The rules for
  the numbers are in `docs/releasing.md`. `Cache: NONE`.

### Changed
- Light without ray tracing, new: the indirect light is estimated from the frame itself (the light the visible
  surfaces send out, averaged around each point), so it follows the hour, the room and its lamps; mirrors get the
  room's light; and a voxel grid of the scene, made on the CPU from the structures the game describes (one
  below-normal thread, a grid every 500 ms), stops the sun and its haze at walls and gives the shade of streets
  the sky's light. It replaces the RDNA 1 ambient stand-in (`LARP_RDNA1_AMBIENT*`); the app turns on
  `LARP_SOFT_RT_VOXELS`, the reflection stand-in with its fill (`LARP_AMBIENT_SPECULAR`,
  `LARP_AMBIENT_SPECULAR_FILL`: rays that find nothing reflect the light around) and the scrub of stale probe
  colours on plants near water (`LARP_AMBIENT_CHROMA_SCRUB`); the rest keeps its defaults (`LARP_AMBIENT` 0.8,
  `LARP_AMBIENT_SKY` 0.8). Ported from
  Darner (TrustNo1), with the fixes since for dark streets, glowing characters and CPUs of up to 12 threads,
  and a later Darner fix for red, green and yellow specks on floors, counters and car paint: the reflections'
  miss image is cleared where its program is left out (`LARP_RAYMISS_CLEAR=0` turns it off).
  `Cache: FULL`: the shader translator changed, so the first start translates every shader again.
- The terminal app is scarlet and violet (its gradients, logo and Windows Terminal profile) with a more technical
  frame: corner brackets on the cards, a ruler under the logo and a readout line. `Cache: NONE`.

### Fixed
- The game closed a few seconds after it opened, with `0x80000003` at `+0x31f50` (a breakpoint of the game's own):
  the loading picture bound its constants from a frame heap another thread had not laid out yet, which a start kept
  busy by the pipelines lets happen. The bind now waits for the heap, 10 seconds at the longest. Seen 3 times on a
  GTX 1660 SUPER. `Cache: NONE`.
- White grain on windows, window frames, doors, beds and furniture, and a haze inside houses and the bar: without
  ray tracing hardware every ray of the game's primary light gather missed, and a miss wrote the sky's full white
  light. The app turns on `LARP_SOFT_RT_PRIMARY_GATHER_NEUTRAL`, which writes "no surface" there instead.
  By KevinVenancio (Blinqdoo), tested on a GTX 1660 SUPER. Bright halos around windows are a separate issue and
  stay. `Cache: PARTIAL`: one compute pipeline is made again, and the pipeline list refreshes at the first start.
- Update in the menu, while GitHub has only test releases, showed "GitHub did not answer: ... 404": it now says
  there is no release yet and links the releases page, where test versions are downloaded. `Cache: NONE`.
- Native mode with FSR or XeSS rendered 1920x1072 and stretched it to 1080 lines (the render size kept to
  16-line steps, which only scaled modes need): it now renders the output's own size, as native DLSS does.
  `Cache: NONE`.
- Particles and decals on GTX 16 and other NVIDIA cards: 15 of the game's compute programs (particle emission
  and visibility, projected decals and their trails, the indirect light probes' irradiance) ran each console wave
  of 64 lanes as two host waves of 32 that could take their particle counters in a different order (blinking or
  wrong-textured particles, such as flashing smoke) or wait for each other forever in a loop (a GPU hang). 14 of
  them now run two console lanes on each host thread, in the console's order; the decal resolve that cannot is
  left to its replacement shader, with its own interface. From VODKA 0.7.1, after LarpCity #6131 and #6509.
  `Cache: FULL`: the first start translates every shader again.
- Streaming stalls on 6-core / 12-thread CPUs (Ryzen 5 3600 and 5500, i7-10750H and the like):
  the engine unpacked the game's data with only 2 threads on CPUs with 9 to 12 logical processors, so a burst of
  1500-3700 requests waited in the queue (70 ms at the median, up to 1.6 s). They now get 4, as builds before the
  move to this engine had: 18 ms at the median and 0.9 s at worst on a Ryzen 5 3600 with a GTX 1660 SUPER, the
  frame rate in the same scenes unchanged. CPUs with up to 8 logical processors keep 2, larger ones keep their
  count; `LARP_DSTORAGE_WORKERS` still sets it by hand. `Cache: NONE`.

## 0.2.2 — 2026-12-15

### Fixed
- White specks in the air indoors in daylight: the app turned off the light cap of transparent surfaces and
  particles (`LARP_RDNA1_AMBIENT_ALPHA=0`). Without ray tracing the volume they take their light from holds the
  sky's light indoors too, so dust and smoke glowed white in every room. The line is gone and the engine's cap
  (once the room's light) applies. Tested in the same sunlit house: the specks are gone.
  `Cache: NONE`.
- A pad resting off centre (a worn stick, a trigger that does not come back to 0) no longer counts as pressed at
  every poll: the button prompts stop jumping between PlayStation's and the keyboard's, and after the F10 menu
  closes the game gets the input back at once (it waited for the window to lose the focus). A pad's buttons that
  Windows reports as keys are no longer taken as the keyboard's. A sprint tap lasts as long as the game's frame, so
  it is not missed at low frame rates. **Shift is Sprint by default**, in a new sprint mode `SprintMode = auto`
  (F10 > Controls too): a short press jogs until you stop or press it again, holding it sprints in full, as the
  pad does with A in the game's Standard layout (set that layout in the game's controls: the Standard FPS one puts
  sprint on the left stick and jump on A). A is Enter. Only a new controls file takes the new defaults: an
  existing one keeps its keys. `LARP_INPUT_TRACE=1` writes the keys held to the log. `Cache: NONE`.
- Frosted white grain on glossy floors indoors (wood in sunlit rooms): without ray tracing almost every reflection
  ray misses and the game gives it the sky's light, held only to the light around it, so a floor beside a window
  turned white where rays hit and missed in turn. Every reflection is now also held to half the scene's
  log-average brightness (as exposure takes it: a bright window in view barely moves it); outdoors, where the
  scene is bright, that bound sits far higher. Reflections of opaque and transparent surfaces take
  the light the room sends along the reflected direction where the scene's depth is there (a quarter of the sky's
  light kept), and are bounded the same way where it is not. `LARP_RDNA1_AMBIENT_SPECULAR`
  (`<share>,<sky>,<bound>`, `0.6,0.25,0.5`; `0` turns the directional part off). The directional reflections and
  their shader are from MiniXS (`reflect_light`, GPL-3.0). Tested in the same sunlit house: the floor is clean.
  `Cache: NONE`.

### Added
- **Export settings** and **Import settings** at the end of the F10 menu's Picture page. Export writes the menu's
  settings that are not the default and the controls (`bindings.ini`) to `larp-settings-export.ini` beside
  `settings.ini`; Import reads that file back (each setting through the menu's own change, the controls in one write
  that must parse; unknown keys and values are left out). `Cache: NONE`.

### Changed
- On Series S the native mode (render at the output's size, the upscaler only smooths edges) is offered with FSR
  and XeSS too, not only with DLSS, at the same output sizes (up to 1440p) and memory checks. `Cache: NONE`.

## 0.2.1 — 2026-12-14

### Fixed
- The local lights' shadow traces (`CS_TraceShadowRays_Full`, `_FullAdaptive`, `_Half`, `_Quarter`, `_Eighth`)
  translate under software ray tracing; until now they did not ("a descriptor read only as data") and their
  dispatches were dropped, so the lamps' shadow mask was never written. A light takes its structure from the view
  heap at a slot it computes: the host now keeps the title address of each heap slot's structure view (in the
  stride table, 8 MB more under `LARP_SOFT_RT`), and the translation reads it there. FullAdaptive also has two
  owner-match branches the translator refuses; under `LARP_SOFT_RT_MISS` no walk reaches them, and there they are
  `s_nop`. All 2,682 compute programs of the title translate and validate on a GTX 16 host profile (2,677 before);
  nothing else changed. `Cache: FULL` for translations (the translator's code changed): the first start translates
  the shaders again; the compiled pipelines stay.

## 0.2.0 — 2026-12-13

### Added
- **Update** in the terminal app's menu: it asks GitHub for the newest release, downloads its zip with a progress
  bar, checks it against the release's SHA-256 and replaces only the program files. `cache\` (the translated
  shaders and pipelines), `data\` (the game's settings and saves), `logs\`, `game-dir.txt` and `options.ini` stay;
  `bin\`, `engine\shader-replace\` and the other folders the zip has become its own (a replacement a new version
  drops is removed), and a runtime it does not ship (`engine\mfg\`) and `engine\bindings.ini` stay. It refuses while
  the game runs, and the app then starts again. `scarlett16.cmd -UpdateFrom <zip>` installs a zip already on disk.
  At every start the app asks GitHub in the background whether a newer version is out, and says so above the menu's
  last-run line and beside Update. When the answer is in within 2.5 s of the start (with no network, the last
  answer, kept in `cache\update-check.txt`), a window asks first: update now, or later (the menu;
  asked again at the next start). `-Play` starts skip it. `check_updates = no` in
  `options.ini` (or Settings) turns that off. Nothing is downloaded until the player picks Update.
- The package keeps `options.ini` and the F10 presets in `defaults\`; the app copies from there only what the player
  does not have. The release zip no longer holds `options.ini` or `data\`, so extracting it over an older folder
  overwrites nothing of the player's. `Cache: NONE`.
- `build-package.ps1 -Zip` also writes `Scarlett16-update-win64.zip` (17 MB against 185 MB): the same program without
  the third-party runtimes an installed copy already has, with an `UPDATE.txt` (EN/PL), for updating by hand.
- **Game settings** in the terminal app's menu: the console profile (`console = series-s | series-x` in
  `options.ini`, passed as `--console`; it was always Series S), the resolution, upscaler and its mode (with the render
  size it gives), frame generation and its generator, the frame rate cap (20 added), sharpening, texture upgrades a
  frame, motion blur and the window, set before the game starts. The picture options are written to the game's own
  `settings.ini`, line by line as the engine's settings file does, so F10 shows the same values. Choices a GTX 16
  card cannot use (DLSS, 3x and 4x, frame generation without an upscaler) say so. `Cache: NONE`.
- `larp check-archives <folder> --deep` (the app's **Check game files**, and the setup) also samples every
  file of the game, 64 KB every 8 MB and its end, for the zeros an interrupted copy leaves: a file of zeros,
  or zeros from a point to the end (32 MB or more). It finds what the header check cannot, a copy that stopped
  part way or a zeroed `data\ttdb` stream, whose reads then fail in play (`dstorage: request failed`,
  `0x8007000d`). 177 GB in about 2 s on an SSD. After a run with 10 or more such reads, the app suggests the
  check. `Cache: NONE`.
- The terminal app's game screen is live while the title runs: the frame rate in big digits with its graph,
  the frame time, 1% and 0.1% lows and the longest frame; the card's load, temperature, power and clock
  (`nvidia-smi`), VRAM against its budget, the game's and the PC's processor load, the busiest thread, RAM,
  the pipelines made and being made, the render size; and the game's log as it is written, by level.
  The engine writes the figures twice a second to the file `LARP_LIVE_STATS` names (the package sets it to
  `logs\live.txt`); unset, a present reads one flag. `LARP_LIVE_STATS` stays as the hand-off between the
  engine and the launcher, a path rather than a behaviour switch. `Cache: NONE`.

### Changed
- The requirements table lists the PC this version is made and tested on (Ryzen 5 3600, GTX 1660 SUPER 6 GB,
  16 GB RAM, Windows 11, driver 610.88) in place of the base's Xeon E5-2640 v3; the app's "older than tested"
  driver note follows the same 610.88.
- On a card without inline ray queries (below DXR tier 1.1, GTX 16xx) the shader replacements that trace host
  structures are not used, as under `LARP_SOFT_RT`: each such pipeline was refused (`E_INVALIDARG`) and made
  again from the translation, 64 times a run without `LARP_SOFT_RT` on a GTX 1660 SUPER. Gated on the device's tier,
  not on a card name. `Cache: NONE`.
- Settings keys spell their F10 labels, from LarpCity (`d1c94601`, #2309): `lod_scale` is
  `object_detail_distance`, the `tex_lod_scale_*` keys are `texture_distance_*`, `max_tex_upgrades_per_frame` is
  `texture_upgrades_a_frame`, and five more. An old key still loads and is saved under the new one. The F10
  preset already used the new names, which this version did not know: its object detail distance (0.5) and
  texture upgrades a frame (20) now apply; the frame-rate detail distance (`LARP_DYN_LOD`) follows the new key.
- The in-game panels (F9 performance, F10 settings, the pipelines' progress) take the terminal app's look:
  the **Scarlett16** palette is the default (navy, with a blue, violet, pink and orange gradient on the borders,
  the top stripe, the selected row, the frame-time graph, the pipelines' bar and the SCARLETT16 mark).
  `LARP_OVERLAY_THEME=ember` (or `obsidian`, `paper`, `zinc`, `chalk`, `ink`) brings the old palettes back.
  Looks only; the panels show the same figures and settings. `Cache: NONE`.
- The pipelines' progress is a new panel: the share made in large digits, the count beside it, a bar of
  segments in the gradient, and the time left with the pace (pipelines a second over the last 15 s,
  shown once 3 s of it are seen; rounded coarser as it grows so it does not flicker).
- The F9 panel has a title bar and headed groups (frames, load, memory, pipelines), and its frame-time
  graph is lit in the gradient up each bar; every figure and the F9 cycle are as they were.
- The terminal app's message marks are plain glyphs (`√`, `!`, `×`) instead of the dingbats some terminals
  draw as colour emoji.

### Removed
- **Play light** (`-Light`) is gone from the terminal app: every start is the software ray
  tracing one (`LARP_SOFT_RT`). Without it, on a card with no inline ray queries (DXR tier 1.0, GTX 16xx), the
  driver refuses seven ray-tracing programs (`E_INVALIDARG`), the sun's visibility for the indirect light
  (`f607780aa8e502d0`, `IrradianceCache_ShadowTrace_WithFar`) among them, and the light they feed reads what is left
  in memory: white and green specks wherever the sun or a lamp shines, whole sunlit rooms blown out after the game's
  sunrise. On a GTX 1660 SUPER, in a short, quick test at night by neon signs, the software ray tracing mode had none, with 0 programs
  refused and a median of 30 fps (the cap); the light mode showed 23 to 28 fps the same evening. `-Light` is still
  taken and plays the normal way. `Cache: NONE`.

## 0.1.0 — 2026-12-13

The first Scarlett16 version: the GTX 16 engine (software ray tracing, interior light without RT, a detail
distance that follows the frame rate, 6 GB streaming budgets, RAM-aware pipeline compilation) as a fork of
LarpCity. Earlier history is in `git log`; the projects it comes from are in `NOTICE`.

### Added
- `larp run` checks the game's `.rpf` archives before the title starts. A zero-filled, truncated or unreadable
  archive (an interrupted copy) ends the run with exit code 79 and its name in the log, instead of the
  `0x80000003` assert at `+0x1ce6e13` during boot. `Cache: NONE`.
- A full-window terminal app for the player package (`scarlett16.cmd`, `bin/scarlett16.ps1`, `bin/ui.ps1`): a truecolor
  canvas (a small C# class compiled once into `cache\`) on the alternate screen, a blue-to-sunset background with a
  low glow and twinkling stars, the shadowed block logo with a moving gradient and a shine, glass cards with
  flowing borders, an arrow-key menu with a status card (pills, VRAM / RAM meters, the highlighted item's
  description) and the last run, a four-step setup with a stepper and a text field, settings, tools, and the
  running game's pulse with the exit explained afterwards. Without virtual-terminal support it falls back to
  plain text.
- Scarlett16's own Windows Terminal profile, written as a settings fragment (settings.json itself is untouched):
  no padding, no scrollbar, the app's colours, font and icon. `scarlett16.cmd` opens the app in a new 120×34 window
  with it (`own_window = no` in `options.ini` turns that off; Tools removes or restores the profile).
- `larp check-archives <dir>`: the archive check on its own (exit 0 or 79), used by the setup and the menu.
- Player package `distro/Scarlett16` in English and Polish (English by default): `launcher_language` and
  `game_language` in `options.ini`, `stream_budget = auto` and `pipeline_workers = auto` picked from the card's
  VRAM and the machine's RAM, a hardware line and driver warning at start, and an explanation of the exit code
  and crash offset after the game closes.
- `scripts/build-package.ps1` builds the engine and the package; `scripts/check.ps1` also parses the package's scripts.
- `AGENTS.md`, `SECURITY.md`, `docs/agents/` and `docs/troubleshooting-and-crashes.md`, adapted from LarpCity.

### Changed
- The program is `larp.exe` again and shows `Scarlett16` in its banner and log; the build ID marker is
  `SCARLETT16-BUILD-ID`.
- The launch script no longer appends to `play.log` after a run: it reads the logs (with retries) and writes a
  merged copy to `logs\old\`, so a log briefly held by another process no longer stops the script.

### Removed
- The Tauri launcher, its self-updater, the NSIS installer and the mirror publishing script: the player package
  starts the game from `scarlett16.cmd`.
