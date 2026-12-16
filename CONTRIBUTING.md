# Contributing to Scarlett16

Thanks for helping. The rules for people and AI agents alike are in [AGENTS.md](AGENTS.md); it links the details
in [docs/agents/](docs/agents/) for unsafe code, hot paths, concurrency, shaders, errors, tests, git and verifying.
This page is the short path through them.

## Before you start

- Build and test on Windows: Rust (pinned in `rust-toolchain.toml`), Visual Studio Build Tools with the C++ x64
  workload and a Windows SDK (its `dxc.exe` compiles the replacement shaders). See the README's
  "Building from source".
- Search the issues first: `gh issue list -R 13flixzy12/Scarlett16 --state all --search "<keywords>"`.

## A pull request

- One purpose per PR; lead with what changed and why. Measured before / after numbers for `perf`, `shader` and
  `gpu` changes, on a GTX 16 card where the change targets one.
- State the shader cache impact (`Cache: NONE`, `PARTIAL` or `FULL`, AGENTS.md "Hard Invariants") in the PR and in
  each commit message.
- A change a player notices adds an entry under `## Unreleased` in [CHANGELOG.md](CHANGELOG.md).
- Run `.\scripts\check.ps1` (cargo check, the tests, and the package scripts parsing in Windows PowerShell 5.1).
  A change to `distro/Scarlett16` is tried from a built package (`.\scripts\build-package.ps1 -Dev`) against a real
  game folder, or the PR says it was not.
- GTX 16 first: never break a GTX 16xx card; a workaround is gated on the property that causes the problem, not on
  a card name (AGENTS.md).
- Ports from LarpCity or other GPL projects name their source commit or PR and add the project to `NOTICE`.

## Never in the repository

Game files, game code or assets, saves, screenshots of the game, binaries (`.exe`, `.dll`, `.pdb`, `.zip`),
proprietary SDKs or trademarked game titles. Runtimes are downloaded from their publishers by
`scripts/get-runtimes.ps1`.

## Bugs and security

Bug reports need the Scarlett16 version or commit, the cache state, GPU + driver, OS, profile (Series S / X),
changed `options.ini` values or `LARP_*` variables, and the files `logs\old\play-*.log` and
`data\7952987A\crashes.log` (AGENTS.md "Issues & Bug Reports"). A crash goes through
[docs/troubleshooting-and-crashes.md](docs/troubleshooting-and-crashes.md) first. Security issues go through
[SECURITY.md](SECURITY.md), not public issues.
