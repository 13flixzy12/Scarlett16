<p align="center">
  <img src="docs/assets/banner.svg" alt="Scarlett16: an Xbox Series compatibility layer for Windows, tuned for GTX 16 cards, with software and hardware ray tracing" width="100%">
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: GPL-3.0-or-later" src="https://img.shields.io/badge/license-GPL--3.0--or--later-7A2CF5?style=for-the-badge"></a>
  <img alt="Windows 10 / 11" src="https://img.shields.io/badge/Windows-10%20%7C%2011-B01FC4?style=for-the-badge&logo=windows&logoColor=white">
  <img alt="GPU: GTX 16 and RTX" src="https://img.shields.io/badge/GPU-GTX%2016%20%C2%B7%20RTX-F01F5A?style=for-the-badge&logo=nvidia&logoColor=white">
  <img alt="English and Polish" src="https://img.shields.io/badge/UI-EN%20%C2%B7%20PL-FF3B2F?style=for-the-badge">
  <a href="https://git.larpcity.xyz/larpcity/larp"><img alt="Based on LarpCity" src="https://img.shields.io/badge/based%20on-LarpCity-C070FF?style=for-the-badge&logo=forgejo&logoColor=white"></a>
</p>

<p align="center"><b>English</b> &nbsp;·&nbsp; <a href="README.pl.md">Polski</a> &nbsp;|&nbsp; <a href="https://github.com/13flixzy12/Scarlett16">GitHub</a> &nbsp;·&nbsp; <a href="https://codeberg.org/13flixzy12/Scarlett16">Codeberg</a> &nbsp;·&nbsp; <a href="https://scarlett16.pages.dev/">Website</a></p>

**Scarlett16** runs the Xbox Series version of a game natively on Windows, from a copy you supply. Developed for **NVIDIA GTX 16** cards: software ray tracing for cards
without RT cores (RTX cards use their own, with DLSS), light indoors without RT, streaming budgets for 6 GB of VRAM and pipeline compilation that fits in
16 GB of RAM. You start it from a full-window terminal app in **English or Polish**, which also sets everything up:
it checks your game files, sets the console profile, resolution, upscaler and frame generation before the game
starts, shows the frame rate and the card's load live while you play, and updates itself without touching your
shader cache, settings or saves.

> [!IMPORTANT]
> This repository contains **no game files, code or assets**. You need your own copy of the game. The project is not
> affiliated with or endorsed by the game's developer or publisher.

## Contents

- [Preview](#preview)
- [What's in Scarlett16](#whats-in-scarlett16)
- [How it works](#how-it-works)
- [Tuned for GTX 16](#tuned-for-gtx-16)
- [Requirements](#requirements)
- [Performance](#performance)
- [Getting started](#getting-started)
- [The terminal app](#the-terminal-app)
- [Options](#options)
- [Exit codes and crashes](#exit-codes-and-crashes)
- [Building from source](#building-from-source)
- [Repository layout](#repository-layout)
- [Support](#support)
- [Contributing and security](#contributing-and-security)
- [Credits and license](#credits-and-license)

## Preview

<p align="center">
  <img src="docs/assets/screen-menu.png" alt="The Scarlett16 menu: a status card with the game folder, GPU, VRAM, driver and RAM, and the highlighted item's description" width="100%">
</p>

<table>
  <tr>
    <td width="50%"><img src="docs/assets/screen-settings.png" alt="Game settings: console profile, resolution, upscaler and its mode with the render size, frame generation, frame-rate cap"></td>
    <td width="50%"><img src="docs/assets/screen-update.png" alt="Update available at the start: update now or later"></td>
  </tr>
  <tr>
    <td align="center"><sub>Game settings before the game starts, written where F10 writes them</sub></td>
    <td align="center"><sub>A new version is offered at the start; your caches and settings stay</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/screen-setup.png" alt="First setup, step 3 of 4: the game folder"></td>
    <td width="50%"><img src="docs/assets/screen-files.png" alt="Game file check: every file sampled, two damaged ones named"></td>
  </tr>
  <tr>
    <td align="center"><sub>First setup: languages, game folder, this PC</sub></td>
    <td align="center"><sub>The file check finds what an interrupted copy left</sub></td>
  </tr>
</table>

## What's in Scarlett16

<p align="center"><img src="docs/assets/features.svg" alt="What’s in Scarlett16: software and hardware ray tracing (2682 of 2682 compute programs translate; in shaders on GTX 16, on the RT cores of an RTX), light indoors, 6 GB VRAM (1700 MB streaming budget), 16 GB RAM (8 compile workers), game file check (208.6 GB in 5 s), updates that keep it all, 11 game settings, live game screen, English and Polski" width="100%"></p>

## How it works

<p align="center"><img src="docs/assets/pipeline.svg" alt="Your game files, the larp engine, the GTX 16 layer, Windows and D3D12" width="100%"></p>

The engine loads the game's own executable, translates its shaders to DXIL for Direct3D 12 and answers the calls it
makes into the console's system libraries. On a GTX 16 card the ray-traced passes run in shaders instead of RT cores.

## Tuned for GTX 16

<p align="center"><img src="docs/assets/gtx16.svg" alt="Tuned for GTX 16: software ray tracing in shaders (no RT cores), light without RT on a voxel grid, reflections without black tiles, a 1700 MB streaming budget on 6 GB cards, the NVIDIA shader heap fix (no 0x887A0005), detail by frame rate (15–19 fps), 8 compile workers with 16 GB of RAM, mesh shaders at Shader Model 6.6, FSR quality with XeSS frame generation 2x" width="100%"></p>

## Requirements

| | Minimum | Made and tested on |
|---|---|---|
| **GPU** | NVIDIA GTX 16xx or any RTX (mesh shaders, Shader Model 6.6) | GTX 1660 SUPER, 6 GB |
| **Driver** | a current NVIDIA driver | 610.88 |
| **CPU** | x86-64 with AVX2 | AMD Ryzen 5 3600 (6 cores, 12 threads) |
| **Memory** | RAM + page file of 32 GB (40 GB recommended) | 16 GB RAM (2 × 8 GB, 3200 MHz) + 25 GB page file |
| **System** | Windows 10 or 11, 64-bit | Windows 11 Home |
| **Game** | your own copy, build `b99f876b` of `game_scarlett_master.exe` | |

GTX 10xx and older cards have no mesh shaders and cannot start the game (exit 78).

## Performance

<p align="center"><img src="docs/assets/performance.svg" alt="Performance of 0.5.0: median 15.3 fps without frame generation, slowest tenth 12.4, lowest 6.9, over 96 minutes of play; how 1148 five-second samples spread; GTX 1660 SUPER, 1920×1080 with FSR quality" width="100%"></p>

Measured on the PC above, with the settings below unless a row says otherwise. Each new release is compared with the
one before it, on the same PC and with the same settings. The numbers are frames the game renders a second, without
frame generation (it doubles what you see), taken from the 5-second averages in `play.log` while in the world, not
in menus or loading screens.

| Version | Median | Slowest tenth | Lowest | Play | What changed for speed |
|---|---|---|---|---|---|
| 0.5.0 | 15.3 fps | 12.4 fps | 6.9 fps | 96 min in the world, one session of almost two hours; slower in the second hour, when the card's memory runs over its budget | the later light fixes (lamps averaged, mirrors every frame) and the in-game panels' look; no change for speed |
| 0.4.0 | 15.6 fps | 13.7 fps | 9.8 fps | 3.5 min in the world, the first start of the build | the light without ray tracing is new (estimated from the frame, a voxel grid on one CPU thread) |
| 0.2.1 | 18.4 fps | 15.2 fps | 11.8 fps | 75 min in the city, day and night; FSR performance (960×544 rendered) | the lamps' shadow traces run (5 more programs) |

Settings: Series S profile, 1920×1080 output, AMD FSR quality (1280×720 rendered), XeSS frame generation 2x,
frame rate cap 60, low quality settings, software ray tracing. Measurements use FSR quality from 0.4.0 on;
0.2.1 was measured with FSR performance, so its row does not compare with the rows after it.

Earlier versions were not measured this way: their sessions were in different places, so their numbers do not
compare.

## Getting started

1. Download a release from [Releases](https://github.com/13flixzy12/Scarlett16/releases) (or [build the package](#building-from-source))
   and extract it to a folder of your own, outside the game's folder.
2. Run **`scarlett16.cmd`**. The first start opens the setup:
   1. the language of the app (English or Polski),
   2. the game's language (`en-US`, `pl-PL` or the one Windows uses),
   3. the game's folder, whose `.rpf` archives are checked right away,
   4. this PC: GPU, VRAM, driver, RAM and page file, and the NVIDIA shader heap fix for 6–10 GB cards.
3. Pick **Play**. The first start compiles the pipelines for your card, once: a counter shows at the top of the game
   window and input waits until it is done.

`configure.cmd` opens the setup again. `scarlett16.cmd -Play` skips the menu and `-Intro` keeps the opening.
The light mode of 0.1.0 is gone (see the changelog); `-Light` now plays the normal way.

<p align="center"><img src="docs/assets/update.svg" alt="Updates: a new release is offered at the start, its SHA-256 is checked, the program files are replaced; cache, data, logs, options.ini and game-dir.txt are kept" width="100%"></p>

**Updating.** Pick **Update** in the menu: the app asks GitHub for the newest release, downloads it, checks its
SHA-256 and replaces only the program files. When a new version is out, a window at the start asks whether to
update now or later. Your shader cache, settings, saves, logs and game folder stay, so
nothing compiles again and nothing has to be set again. You can also extract a new zip over the old folder: from 0.2.0
on the zip holds none of your files (`options.ini` and the F10 presets ride in `defaults\`, copied only where
you have none). To update by hand, each release also has a small `Scarlett16-update-win64.zip`: only the program,
without the runtimes you already have; copy its `Scarlett16` folder's contents over yours. Coming from 0.1.0, which has
no Update item, do that once.

<p align="center"><img src="docs/assets/versioning.svg" alt="Version numbers: 0.X.0 for something new (and whenever the shaders compile again), 0.X.Y for fixes and improvements, 0.X.Y-test.N for a test release that Update never offers; a test release is played and measured before the release; your version is in the menu, the F9 panel and the log" width="100%"></p>

**Test releases.** A version like `0.3.0-test.1` is a test release: marked *Pre-release* on the Releases page and
never offered by Update. Download it by hand to try what comes next; when `0.3.0` is out, Update offers it. The
version you run is in the menu's corner, on the F9 panel and at the top of each log. How the numbers are chosen:
[docs/releasing.md](docs/releasing.md).

## The terminal app

| Menu | What it does |
|---|---|
| **Play** | Starts the game: software ray tracing on GTX 16 (the right picture, no black and white patches), hardware ray tracing and DLSS on RTX. |
| **Game settings** | Console profile (Series S or X), resolution, upscaler and its mode, frame generation and its generator, frame rate cap, sharpening, texture upgrades a frame, motion blur and the window, before the game starts. They go to the game's own `settings.ini`, the file F10 writes (the console and the frame rate cap to `options.ini`). |
| **Settings** | Message language, game language, streaming budget and compile workers, saved at once. |
| **Update** | Checks GitHub for a newer version and installs it with its SHA-256 checked; the shader cache, settings, saves, logs and game folder stay. |
| **Check game files** | Checks the start of every `.rpf` and samples every game file (the `data\ttdb` streams too) for the zeros an interrupted copy leaves: seconds on an SSD (`larp check-archives <folder> --deep`). |
| **Tools** | NVIDIA shader heap fix, clearing the driver's shader cache (it can pass 50 GB), Intel XeSS 3.0.2, logs, `options.ini`. |
| **Setup again** | The four setup steps. |

The app fills the window and follows its size, draws in 24-bit colour with a blue-to-sunset gradient, and keeps the
last run (time, mode, result) on the menu. Each run's log is saved in `logs\old\`. Consoles without virtual-terminal
support get plain text with numbered answers.

## Options

Everything lives in `options.ini` beside `scarlett16.cmd`; the Settings menu writes the same file.

| Key | Values | Default |
|---|---|---|
| `launcher_language` | `en`, `pl`, `auto` (follows Windows) | `en` |
| `game_language` | `en-US`, `pl-PL`, …, `system` | `en-US` |
| `frame_rate` | `20`, `30`, `40`, `60` | `60` |
| `console` | `series-s` (tested on 6 GB cards), `series-x` (more memory for the game) | `series-s` |
| `stream_budget` | `auto` (1700 MB on cards up to 6 GB), `default`, or MB | `auto` |
| `pipeline_workers` | `auto` (8 with 16 GB RAM, 12 with more), or a number | `auto` |
| `check_updates` | `yes`: at every start, ask GitHub in the background whether a newer version is out and offer it (nothing is downloaded by itself); `no` | `yes` |
| `ray_tracing` | `auto`: hardware ray tracing on an RTX card, software ray tracing (with the light fixes) on GTX 16; `hardware`; `software`. On hardware, the first start writes the RTX game settings (DLSS Quality, DLSS frame generation 2x; on RTX 20/30 through the MFG Unlocker, which the app downloads by itself) over the shipped ones, if they were not changed | `auto` |
| `own_window` | `yes`: open in Scarlett16's own Windows Terminal profile (no margin, no scrollbar); `no`: stay in the window it starts from | `yes` |
| `LARP_...` | An engine variable for testing, one a line (`LARP_ALIAS_SHARE = 0`), over the app's own value. Set in a shell, it does not reach the game. The game screen and the saved log list them. | none |

The main picture settings are also in **Game settings**; every one of them, detail included, is in the game's **F10** menu.

## Exit codes and crashes

| Code | Meaning | What to do |
|---|---|---|
| `0` | The game closed normally. | |
| `79` | A `.rpf` archive is zero-filled, cut short or unreadable; the game was not started. | Copy the named archive again from your own source. |
| `78` | The card lacks mesh shaders or SM 6.6. | A GTX 16xx or RTX card is needed. |
| `-2147483645` `0x80000003` | The game stopped on an assert. The offset in `data\7952987A\crashes.log` says why. | See [the crash guide](docs/troubleshooting-and-crashes.md#3-diagnosing-exit--2147483645-0x80000003-by-exact-crash-offset). |
| `-2005270523` `0x887A0005` | The GPU device was removed. | Tools → NVIDIA shader heap fix. |

After each run the app explains the code it got and, for an assert, the crash offset.

## Building from source

You need Rust (the toolchain is pinned in `rust-toolchain.toml`), Visual Studio Build Tools with the C++ x64 workload
and a Windows SDK; its `dxc.exe` compiles the replacement shaders (`DXC` picks another one).

```powershell
.\scripts\check.ps1                 # cargo check, tests, and the package scripts parse
.\scripts\build-package.ps1 -Dev    # a quick debug package in target\package\Scarlett16
.\scripts\build-package.ps1 -Zip    # the release package (x86-64-v3, fat LTO), its zip and SHA-256
```

`build-package.ps1` downloads D3D12, DLSS, FSR, XeSS, Streamline, MFG and SDL3 from their publishers through
`scripts\get-runtimes.ps1` and checks every file against a pinned SHA-256; `-SkipRuntimes` leaves them out.

## Repository layout

```text
apps/larp/            the larp.exe front end: run, check-archives, translate, nvprofile
crates/               engine: loader, HLE, GPU and D3D12, shader translation, formats, game hooks
shaders/replace/      replacement shaders (HLSL), compiled by apps/larp/build.rs
distro/Scarlett16/     the player package: scarlett16.cmd, the terminal app (bin/), options.ini, F10 presets
scripts/              check.ps1, build-package.ps1, get-runtimes.ps1
docs/                 the crash guide, agent and contributor rules, README graphics
```

## Support

Scarlett16 is made in free time. If it runs your game, you can [buy me a coffee](https://buymeacoffee.com/13flixzy12).

## Contributing and security

Start with [CONTRIBUTING.md](CONTRIBUTING.md), and read [AGENTS.md](AGENTS.md) before changing code: it links the
rules for unsafe code, hot paths, concurrency, shaders and tests. Bug reports need the files `logs\old\play-*.log` and `data\7952987A\crashes.log`; never attach game files
or saves. Security issues go through [SECURITY.md](SECURITY.md), not public issues.

## Credits and license

Scarlett16 is licensed under the [GNU GPL v3.0 or later](LICENSE). It stands on the work of the projects listed in
[NOTICE](NOTICE), first of all [LarpCity](https://git.larpcity.xyz/larpcity/larp) and its contributors, and of the
contributors named in the git history. Third-party libraries keep their own licences.

<p align="center"><img src="docs/assets/logo.svg" alt="Scarlett16" width="420"></p>
