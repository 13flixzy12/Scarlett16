# AGENTS.md — Contributor & AI Agent Rules for Scarlett16

Scarlett16 is a standalone repo, tuned for NVIDIA GTX 16 cards (software ray tracing, 6 GB VRAM
budgets, 16 GB RAM machines), with hardware ray tracing and DLSS on RTX cards and an English and Polish player
package. Keep work focused, verified and lightweight. These rules apply to every contributor and AI agent before
changing code, opening a PR or filing an issue.

## Read Before You Act
- Before writing or changing code, or preparing a PR, read `docs/agents/coding.md` and follow it.
- Before writing, changing or running a test, read `docs/agents/testing.md` and follow it.
- Before writing error handling, a panic path (`unwrap`, `expect`), arithmetic or an `as` cast that sizes or addresses memory, a log line or a message a player may see, read `docs/agents/errors.md` and follow it.
- Before writing or changing `unsafe`, an `extern "C"` / `extern "system"` function or hook, a `repr(C)` type, or code that drops or frees a resource a GPU submission may still use, read `docs/agents/unsafe.md` and follow it.
- Before touching a per-draw, per-dispatch, per-descriptor or per-copy path, or changing a hasher or a build profile setting, read `docs/agents/hot-paths.md` and follow it.
- Before adding or changing a thread, lock, atomic, or a wait on the GPU or a fence, read `docs/agents/concurrency.md` and follow it.
- Before changing shader translation (`crates/larp-shader/`, `shaders/`), a shader replacement, the shader cache or its keys, or code that reproduces console behaviour (an HLE function, a format decoder), read `docs/agents/shaders.md` and follow it.
- Before a commit, merge, rebase, cherry-pick, force-push, or removing a branch, read `docs/agents/git.md` and follow it.
- Before choosing a version number or making a release, read `docs/releasing.md` and follow it.
- Before stating that something works, writing a PR description or report, or writing a claim about the code, read `docs/agents/verifying.md` and follow it.
- Before working on NVIDIA Reflex 2 Frame Warp (`crates/larp-gpu/src/framewarp.rs`), read `docs/agents/reflex2-framewarp.md` and follow it.

## 1. Hard Invariants (Never Violate)
- **GTX 16 first:** never break Windows NVIDIA GTX 16xx (DXR tier 1.0, 6 GB VRAM, software ray tracing via `LARP_SOFT_RT`). A change that is correct and no slower everywhere ships everywhere; a workaround is gated on the property that causes the problem (a driver behaviour, a device feature), not on a card name.
- **One product name:** the name a player sees comes from the build's own strings (`apps/larp` `about`, the `Scarlett16 build` log line, `distro/Scarlett16`). Program, folder and `LARP_*` names stay `larp` so LarpCity fixes port cleanly.
- **No binaries, game data or copyrighted assets:** never commit `.exe`, `.dll`, `.pdb`, `.zip`, compiled shaders taken from the game, game dumps, saves, screenshots of the game, proprietary SDKs or trademarked game titles. Runtimes are downloaded from their publishers by `scripts/get-runtimes.ps1`.
- **No game-derived data in the tree:** `larp_core::policy` refuses to write it there; never weaken that check.
- **Shader cache impact:** classify a change as `Cache: NONE` when it does not touch `crates/larp-shader/`, `shaders/`, `crates/larp-gpu/src/shader_cache.rs` or blob keys, and as `Cache: PARTIAL` / `Cache: FULL` when it does. Players recompile every pipeline after a `FULL` change; say so in the PR and the changelog.
- **Line endings:** `distro/**/*.cmd` and `*.ps1` are CRLF (cmd.exe misreads LF batch files); shader sources hashed by the cache are LF (`.gitattributes`).

## 2. Issues & Bug Reports
- **Search first:** `gh issue list -R 13flixzy12/Scarlett16 --state all --search "<keywords>"` before filing. Append to a matching issue instead of opening a duplicate.
- **Required fields:** Scarlett16 version or commit, cache state (fresh or from which version), GPU + driver, OS, profile (Series S / Series X), changed `options.ini` values or `LARP_*` variables, and the files `logs\old\play-*.log` and `data\7952987A\crashes.log`.
- **Diagnostics are the player's to publish:** an agent posts a log or settings file only with the player's explicit approval for that file and that issue; redact paths and names first.
- **A crash first goes through `docs/troubleshooting-and-crashes.md`:** the offsets there depend on the game build, not on the project that runs it.

## 3. Pull Requests
- **One purpose per PR:** every file and line serves the stated fix or feature; one focused change keeps `git bisect` clean.
- **Lead with what changed and why**, under about 200 words; evidence and long logs go in attachments.
- **State net cost:** approximate lines added/removed, any new `LARP_*` switch, any new hot-path work, and the cache impact.
- **No env-var sprawl:** a new `LARP_*` variable or `options.ini` key comes with a plan to make it the default or remove it.
- **Before / after evidence for `perf`, `shader` and `gpu` changes:** measured numbers on the same scene and cache state, on a GTX 16 card where the change targets one.
- **Ports from LarpCity or other GPL forks:** name the source commit or PR in the commit message, keep the original's behaviour unless a deviation is stated in a comment, and add the project to `NOTICE` if it is not there yet.
- **Game mods and DMCA risk:** this repository is a compatibility layer only. Content mods, copyrighted assets, trademarked icons and repacks are out of scope.

## 4. Checks
- `cargo check --workspace` and `cargo test --workspace` on Windows before a PR (`scripts/check.ps1` runs both).
- A change to `distro/Scarlett16` is tried from a built package (`scripts/build-package.ps1`) against a real game folder, or the PR says it was not.
