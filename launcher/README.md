# Scarlett16 app

The desktop app (Tauri 2: Rust in `src-tauri`, TypeScript and CSS in `src`). Its look follows the
mockup chosen on 2026-12-20: Home with the floating navigation and the Play capsule, Graphics with
preset cards and setting rows.

It reads and writes the package's own files (`options.ini`, `data\7952987A\settings.ini`, the logs
and the pipeline list) and starts the game through `scarlett16.cmd -Play`, so the engine variables
and the RTX/GTX choice stay the launcher's.

```powershell
cd launcher
npm install
$env:SCARLETT16_ROOT = 'C:\path\to\Scarlett16'   # a package folder, while developing
npx tauri dev                                    # or: npx tauri build --no-bundle
```

`cargo test` in `src-tauri` runs the backend's tests. The app is its own Cargo workspace.
