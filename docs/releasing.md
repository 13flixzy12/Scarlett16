# Releasing

<p align="center"><img src="assets/versioning.svg" alt="Version numbers: 0.X.0, 0.X.Y and 0.X.Y-test.N" width="100%"></p>

How Scarlett16 is numbered and released. `scripts/release.ps1` does the steps and refuses a number that does not
follow these rules.

## The number

Scarlett16 is before 1.0, so the first number stays 0.

| Number | When | Example |
|---|---|---|
| `0.X.0` | Something new: a feature, a new `options.ini` key or F10 setting, a change to what the package holds, and every `Cache: FULL` change; the changelog has a section other than `### Changed` and `### Fixed` (such as `### Added`). Any release may take a new `0.X` when the change is larger | 0.2.2 → 0.3.0 |
| `0.X.Y` | Fixes and improvements: a fix, more speed, a changed default or behaviour, with no new setting; the changelog has only `### Changed` and `### Fixed`, and no `Cache: FULL` | 0.3.0 → 0.3.1 |
| `0.X.Y-test.N` | A test release of what will become `0.X.Y`. Each round of changes under test takes the next number (0.6.0-test.1, then 0.6.1-test.1); `N` counts the builds of one round | 0.3.0-test.1, 0.3.1-test.1 |

A `Cache: FULL` change always takes a new `0.X`, so a player knows from the number that the first start after
updating compiles the shaders again.

## Test releases

A test release is a GitHub pre-release. The app's Update asks GitHub for its latest release, which is never a
pre-release, so a test release reaches only the players who download it themselves. A player on a test version is
offered the release that follows it (0.3.0-test.2 → 0.3.0).

A test release is built from the current commit with its number written into the package only: nothing is
committed, and `$script:AppVersion` in the repository stays the last release's.

## Releases

A release comes after a test release was played and measured:

1. Make one or more test releases (`.\scripts\release.ps1 -Version 0.X.Y-test.N`) and play them.
2. Measure the frame rate as the README's Performance section describes and add the version's row to its table
   (README.md and README.pl.md). A release without a measurement needs `-Unmeasured` and says so in its notes.
3. Run `.\scripts\release.ps1 -Version 0.X.Y -Summary '<what it brings>'`. It turns the changelog's
   `## Unreleased` into `## 0.X.Y — <date>`, sets `$script:AppVersion`, commits both as `Version 0.X.Y: …`, builds
   the package from that commit and checks both zips: the number, the commit, the shipped `options.ini`, and
   nothing of the building PC's (`cache\`, `data\`, `logs\`, `game-dir.txt`, `options.ini`, `engine\mfg\`).
4. Write the release notes for players ("Release notes" below) and pass them with `-NotesFile`: the notes the
   script writes from the changelog (`target\package\release-notes-0.X.Y.md`) are only a starting point. A test
   release gets the same notes.
5. Run it again with `-Publish`: it pushes `main` and the tag and creates the GitHub release with both zips and
   their SHA-256 files.

## Release notes

The notes are for players, not a copy of the changelog, whose entries are for contributors. In this order:

1. The banner: `docs/assets/banner.svg` from `main`
   (`https://raw.githubusercontent.com/13flixzy12/Scarlett16/main/docs/assets/banner.svg`), so every release shows the
   project's current look.
2. For a test release, that Update in the app does not offer it and how to get it.
3. One sentence on what the release brings.
4. An `[!IMPORTANT]` note: no game files are included, and the game build it needs.
5. **What's new**: each change in a player's words, with a bold lead and what it fixes or brings. A `Cache: FULL`
   change says that the first start translates every shader again.
6. **Performance**: the measured row and the comparison with the previous release, or that a test release was not
   measured and which figures are the latest.
7. **Install**: a new install step by step, and updating by hand with the update zip.
8. **Tested on**: the test PC, and for each change how it was checked; what was not checked yet, including whether
   the package itself was started.
9. **PL**: the notes in Polish, written as a Polish speaker would say them, never word for word. The summary and
   **Co nowego** are complete: every change of What's new with its bold lead and the same detail (what was wrong, what
   it does now). Performance, install and tests may be shorter, with the same figures.
10. **SHA-256** of both zips.

The notes of 0.3.0-test.4 on GitHub follow this order.

## The changelog

Every change a player notices adds an entry under `## Unreleased` in `CHANGELOG.md`, in a section `### Added`,
`### Changed`, `### Fixed` or `### Removed`, with its `Cache:` line. The release notes are made from that section.

## The version a player sees

The package's number is in the app's menu, in the F9 panel's title and in the first line of each log
(`scarlett16      0.3.0 (<commit>-<build time>)`), so a bug report can name the exact build. A build made outside
`scripts/build-package.ps1` says `dev`.
