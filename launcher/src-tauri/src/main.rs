//! Scarlett16's desktop app. The window is the web UI in `../src`; these commands are what it
//! asks of the PC: the package's folder and files, the card, the last session, and starting the
//! game. The game itself still starts through `scarlett16.cmd -Play`, the launcher's tested path
//! (its engine variables, the RTX/GTX choice, the logs), in its own terminal window.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod files;
mod game;
mod ini;
mod session;
mod setup;
mod tools;

use serde::Serialize;
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::OnceLock;

const TITLE_ID: &str = "7952987A";

/// The package's folder: `SCARLETT16_ROOT` when set (development), else the folder of this
/// program, which ships beside `scarlett16.cmd`.
fn root() -> PathBuf {
    if let Some(r) = std::env::var_os("SCARLETT16_ROOT").filter(|v| !v.is_empty()) {
        return PathBuf::from(r);
    }
    std::env::current_exe().ok().and_then(|p| p.parent().map(Path::to_path_buf)).unwrap_or_default()
}

fn settings_path(root: &Path) -> PathBuf {
    root.join("data").join(TITLE_ID).join("settings.ini")
}

#[derive(Serialize)]
struct Info {
    root: String,
    version: String,
    game_dir: Option<String>,
    package_ok: bool,
    /// Started outside a Scarlett16 folder: the installer.
    setup: Option<String>,
}

/// The app version the launcher script carries (`$script:AppVersion = '…'`).
fn app_version(root: &Path) -> String {
    let script = std::fs::read_to_string(root.join("bin").join("scarlett16.ps1")).unwrap_or_default();
    script
        .lines()
        .find_map(|l| l.trim().strip_prefix("$script:AppVersion = '").and_then(|r| r.split('\'').next()))
        .unwrap_or("?")
        .to_owned()
}

#[tauri::command]
fn info() -> Info {
    let r = root();
    let game_dir = std::fs::read_to_string(r.join("game-dir.txt")).ok().map(|s| s.trim().to_owned()).filter(|s| !s.is_empty());
    Info {
        version: app_version(&r),
        package_ok: r.join("scarlett16.cmd").is_file() && r.join("engine").join("larp.exe").is_file(),
        game_dir,
        setup: (!setup::is_package(&r)).then(|| setup::VERSION.to_owned()),
        root: r.display().to_string(),
    }
}

#[tauri::command]
fn setup_default_dir() -> String {
    setup::default_dir()
}

#[tauri::command]
async fn setup_install(dir: String, desktop: bool) -> Result<String, String> {
    setup::install(&dir, desktop)
}

/// Starts the installed app and closes the installer.
#[tauri::command]
fn setup_finish(app: tauri::AppHandle, exe: String) {
    let exe = PathBuf::from(exe);
    if exe.is_file() {
        let _ = Command::new(&exe).current_dir(exe.parent().unwrap_or(Path::new("."))).spawn();
    }
    app.exit(0);
}

#[derive(Serialize, Clone, Default)]
struct Hardware {
    gpu: String,
    vram_gb: Option<f64>,
    driver: Option<String>,
    cpu: String,
    ram_gb: Option<f64>,
}

/// The card, driver, processor and memory, read once as the launcher reads them (the driver's
/// registry key for the real VRAM: Win32_VideoController stops at 4 GB).
#[tauri::command]
fn hardware() -> Hardware {
    static HW: OnceLock<Hardware> = OnceLock::new();
    HW.get_or_init(|| {
        let script = r#"$ErrorActionPreference='SilentlyContinue'
$g = Get-CimInstance Win32_VideoController | Where-Object { $_.Name -match 'NVIDIA|GeForce|Radeon|AMD|Arc' } | Select-Object -First 1
$v = $null; $d = $null
if ($g) {
  if ($g.Name -match 'NVIDIA|GeForce') { $x = ($g.DriverVersion -replace '\.', ''); if ($x.Length -ge 5) { $x = $x.Substring($x.Length - 5); $d = $x.Substring(0,3) + '.' + $x.Substring(3) } }
  foreach ($k in Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}') { $p = Get-ItemProperty $k.PSPath; if ($p -and $p.DriverDesc -eq $g.Name -and $p.'HardwareInformation.qwMemorySize') { $v = [math]::Round([double]$p.'HardwareInformation.qwMemorySize' / 1GB, 1) } }
}
$os = Get-CimInstance Win32_OperatingSystem
$cpu = ((Get-CimInstance Win32_Processor | Select-Object -First 1).Name -replace '\s+', ' ').Trim()
[pscustomobject]@{ gpu = $(if ($g) { $g.Name.Trim() } else { '' }); vram_gb = $v; driver = $d; cpu = $cpu; ram_gb = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1) } | ConvertTo-Json -Compress"#;
        let out = hidden(Command::new("powershell").args(["-NoProfile", "-NonInteractive", "-Command", script])).output();
        let Ok(out) = out else { return Hardware::default() };
        let v: serde_json::Value = serde_json::from_slice(&out.stdout).unwrap_or_default();
        Hardware {
            gpu: v["gpu"].as_str().unwrap_or("").to_owned(),
            vram_gb: v["vram_gb"].as_f64(),
            driver: v["driver"].as_str().map(str::to_owned),
            cpu: v["cpu"].as_str().unwrap_or("").to_owned(),
            ram_gb: v["ram_gb"].as_f64(),
        }
    })
    .clone()
}

/// No console window for a helper process.
fn hidden(cmd: &mut Command) -> &mut Command {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x0800_0000);
    }
    cmd
}

#[tauri::command]
fn options() -> BTreeMap<String, String> {
    ini::read(&root().join("options.ini"))
}

#[tauri::command]
fn set_options(changes: BTreeMap<String, String>) -> Result<(), String> {
    ini::write(&root().join("options.ini"), &changes)
}

#[tauri::command]
fn game_settings() -> BTreeMap<String, String> {
    ini::read(&settings_path(&root()))
}

#[tauri::command]
fn set_game_settings(changes: BTreeMap<String, String>) -> Result<(), String> {
    let path = settings_path(&root());
    if !path.is_file() {
        return Err("No game settings yet: run the setup first.".to_owned());
    }
    ini::write(&path, &changes)
}

#[tauri::command]
fn last_session() -> Option<session::Session> {
    session::last(&root())
}

/// Pipelines in the warm list (`cache\pipelines\blobs\warm-manifest-v1.bin`: a 40-byte header,
/// then 32 bytes each): the ones the game does not wait for at the next start.
#[tauri::command]
fn pipelines() -> Option<u64> {
    let p = root().join("cache").join("pipelines").join("blobs").join("warm-manifest-v1.bin");
    std::fs::metadata(p).ok().map(|m| m.len().saturating_sub(40) / 32)
}

/// Opens one of the package's folders or files in Windows.
#[tauri::command]
fn open(what: String) -> Result<(), String> {
    let r = root();
    let target = match what.as_str() {
        "logs" => r.join("logs").join("old"),
        "options" => r.join("options.ini"),
        "folder" => r.clone(),
        "saves" => files::saves_dir(&r),
        "backups" => r.join("backups"),
        "bindings" => r.join("engine").join("bindings.ini"),
        // The project's Buy Me a Coffee page, in the default browser.
        "support" => PathBuf::from("https://buymeacoffee.com/13flixzy12"),
        _ => return Err(format!("nothing to open as {what}")),
    };
    Command::new("explorer").arg(target).spawn().map(|_| ()).map_err(|e| e.to_string())
}

/// A PowerShell script file run with no window (the package's own download scripts).
pub fn powershell_file(path: &Path) -> Result<String, String> {
    let out = hidden(Command::new("powershell").args(["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File"]).arg(path))
        .output()
        .map_err(|e| e.to_string())?;
    let text = String::from_utf8_lossy(&out.stdout).into_owned();
    if out.status.success() {
        Ok(text)
    } else {
        Err(String::from_utf8_lossy(&out.stderr).lines().chain(text.lines()).find(|l| !l.trim().is_empty()).unwrap_or("failed").to_owned())
    }
}

/// Starts the game from the app (game.rs), with no console.
#[tauri::command]
async fn play_game(intro: bool) -> Result<(), String> {
    let r = root();
    let hw = hardware();
    let plan = game::plan(&r, intro, &hw.gpu, hw.vram_gb, hw.ram_gb)?;
    game::start(&r, plan)
}

#[tauri::command]
fn game_state() -> game::State {
    game::state(&root())
}

#[tauri::command]
fn stop_game() {
    game::stop()
}

#[tauri::command]
async fn check_files() -> Result<tools::FileCheck, String> {
    let r = root();
    let dir = game::game_dir(&r).ok_or("No game folder yet: choose it in Settings first.")?;
    tools::check_files(&r, &dir)
}

#[tauri::command]
async fn clear_shader_cache() -> Result<tools::Freed, String> {
    tools::clear_shader_cache()
}

#[tauri::command]
async fn nvidia_fix() -> Result<i32, String> {
    tools::nvidia_fix(&root())
}

#[tauri::command]
async fn install_xess() -> Result<String, String> {
    powershell_file(&root().join("bin").join("download-xess.ps1"))
}

#[derive(Serialize)]
struct ToolStatus {
    xess: bool,
    mfg: bool,
    game_dir: Option<String>,
}

#[tauri::command]
fn tool_status() -> ToolStatus {
    let r = root();
    ToolStatus { xess: tools::xess_installed(&r), mfg: tools::mfg_installed(&r), game_dir: game::game_dir(&r).map(|d| d.display().to_string()) }
}

/// Sets the game folder (game-dir.txt) when it holds game_scarlett_master.exe.
#[tauri::command]
fn set_game_dir(path: String) -> Result<String, String> {
    let dir = PathBuf::from(path.trim());
    if !dir.join("game_scarlett_master.exe").is_file() {
        return Err("That folder has no game_scarlett_master.exe.".into());
    }
    std::fs::write(root().join("game-dir.txt"), dir.display().to_string()).map_err(|e| e.to_string())?;
    Ok(dir.display().to_string())
}

#[tauri::command]
async fn update_check() -> Result<tools::Release, String> {
    tools::latest(&app_version(&root()))
}

#[tauri::command]
async fn update_install(zip_url: String, sha_url: String) -> Result<String, String> {
    tools::install(&root(), &zip_url, &sha_url)
}

/// Bytes of the update downloaded so far.
#[tauri::command]
fn update_progress() -> u64 {
    std::fs::metadata(tools::update_zip()).map(|m| m.len()).unwrap_or(0)
}

/// Starts the new version and closes this one, after an update.
#[tauri::command]
fn restart_app(app: tauri::AppHandle) {
    let me = root().join("Scarlett16.exe");
    if me.is_file() {
        let _ = Command::new(me).current_dir(root()).spawn();
    }
    app.exit(0);
}

#[tauri::command]
fn bindings() -> BTreeMap<String, String> {
    ini::read(&root().join("engine").join("bindings.ini"))
}

#[tauri::command]
fn set_bindings(changes: BTreeMap<String, String>) -> Result<(), String> {
    let path = root().join("engine").join("bindings.ini");
    if !path.is_file() {
        return Err("engine\\bindings.ini is not there".to_owned());
    }
    ini::write(&path, &changes)
}

#[derive(Serialize)]
struct Saves {
    saves: Vec<files::Entry>,
    backups: Vec<files::Entry>,
}

#[tauri::command]
fn saves() -> Saves {
    let r = root();
    Saves { saves: files::saves(&r), backups: files::backups(&r) }
}

#[tauri::command]
fn backup_saves(stamp: String) -> Result<String, String> {
    files::backup(&root(), &stamp)
}

#[tauri::command]
fn restore_saves(name: String, stamp: String) -> Result<String, String> {
    files::restore(&root(), &name, &stamp)
}

#[tauri::command]
fn logs() -> Vec<files::Entry> {
    files::logs(&root())
}

#[tauri::command]
fn read_log(name: String, problems: bool) -> Result<files::LogView, String> {
    files::read_log(&root(), &name, 400, problems)
}

#[tauri::command]
fn last_exit() -> Option<files::Exit> {
    files::last_exit(&root())
}

#[derive(Serialize, Default, Clone)]
struct PcCheck {
    pagefile_auto: Option<bool>,
    pagefile_mb: Option<u64>,
    package_free_gb: Option<f64>,
    game_free_gb: Option<f64>,
}

/// The page file and the free space where the package and the game are, read with Windows' own
/// tools.
#[tauri::command]
fn pc_check() -> PcCheck {
    let r = root();
    let game = std::fs::read_to_string(r.join("game-dir.txt")).unwrap_or_default().trim().to_owned();
    let script = format!(
        r#"$ErrorActionPreference='SilentlyContinue'
$cs = Get-CimInstance Win32_ComputerSystem
$pf = (Get-CimInstance Win32_PageFileUsage | Measure-Object AllocatedBaseSize -Sum).Sum
function Free($p) {{ if ($p) {{ $q = [IO.Path]::GetPathRoot($p); if ($q) {{ [math]::Round(([IO.DriveInfo]::new($q)).AvailableFreeSpace / 1GB, 1) }} }} }}
[pscustomobject]@{{ auto = $cs.AutomaticManagedPagefile; mb = $pf; pkg = (Free '{pkg}'); game = (Free '{game}') }} | ConvertTo-Json -Compress"#,
        pkg = r.display().to_string().replace('\'', "''"),
        game = game.replace('\'', "''")
    );
    let Ok(out) = hidden(Command::new("powershell").args(["-NoProfile", "-NonInteractive", "-Command", &script])).output() else {
        return PcCheck::default();
    };
    let v: serde_json::Value = serde_json::from_slice(&out.stdout).unwrap_or_default();
    PcCheck {
        pagefile_auto: v["auto"].as_bool(),
        pagefile_mb: v["mb"].as_u64(),
        package_free_gb: v["pkg"].as_f64(),
        game_free_gb: v["game"].as_f64(),
    }
}

/// The page to open first: `SCARLETT16_VIEW` (play, graphics, controls, saves, logs), for
/// screenshots and checks; none opens Play.
#[tauri::command]
fn first_view() -> Option<String> {
    std::env::var("SCARLETT16_VIEW").ok().filter(|v| ["play", "graphics", "controls", "saves", "logs", "settings"].contains(&v.as_str()))
}

fn main() {
    tools::clean_after_update();
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .invoke_handler(tauri::generate_handler![
            info,
            hardware,
            options,
            set_options,
            game_settings,
            set_game_settings,
            last_session,
            pipelines,
            play_game,
            game_state,
            stop_game,
            check_files,
            clear_shader_cache,
            nvidia_fix,
            install_xess,
            tool_status,
            set_game_dir,
            update_check,
            update_install,
            update_progress,
            restart_app,
            setup_default_dir,
            setup_install,
            setup_finish,
            open,
            bindings,
            set_bindings,
            saves,
            backup_saves,
            restore_saves,
            logs,
            read_log,
            last_exit,
            pc_check,
            first_view
        ])
        .run(tauri::generate_context!())
        .expect("the Scarlett16 window could not start");
}
