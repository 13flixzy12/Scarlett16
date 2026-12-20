//! Starting the game from the app, as the launcher's Invoke-Game (bin\scarlett16.ps1) starts it:
//! the same engine variables, the RTX/GTX choice, the streaming budget and compile workers, the
//! same logs (`logs\play.log`, `logs\old\play-full-<time>.log`, `logs\last-run.txt`) and the live
//! figures (`logs\live.txt`), with no console window. Keep the two in step until the launcher goes.

use crate::ini;
use serde::Serialize;
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::Mutex;

/// The running game, and how the last one ended (its exit code), while the app stays open.
static GAME: Mutex<Option<Child>> = Mutex::new(None);
static LAST_CODE: Mutex<Option<i64>> = Mutex::new(None);

pub fn game_dir(root: &Path) -> Option<PathBuf> {
    let text = std::fs::read_to_string(root.join("game-dir.txt")).ok()?;
    let dir = text.lines().next()?.trim().trim_start_matches('\u{feff}').to_owned();
    let dir = PathBuf::from(dir);
    dir.join("game_scarlett_master.exe").is_file().then_some(dir)
}

/// The ray tracing for this card: options.ini `ray_tracing`, else hardware on an RTX card.
pub fn rt_mode(opts: &BTreeMap<String, String>, gpu: &str) -> &'static str {
    match opts.get("ray_tracing").map(|v| v.to_ascii_lowercase()).as_deref() {
        Some("hardware") => "hardware",
        Some("software") => "software",
        _ if gpu.split(|c: char| !c.is_ascii_alphanumeric()).any(|w| w == "RTX") => "hardware",
        _ => "software",
    }
}

/// On hardware ray tracing, once: presets\rtx\settings.ini over the game's settings while they
/// are still exactly the shipped ones (Install-RtxSettings).
fn install_rtx_settings(root: &Path) {
    let mine = root.join("data").join("7952987A").join("settings.ini");
    let shipped = root.join("defaults").join("data").join("7952987A").join("settings.ini");
    let rtx = root.join("presets").join("rtx").join("settings.ini");
    let norm = |p: &Path| std::fs::read_to_string(p).map(|t| t.replace('\r', "").trim().to_owned());
    if let (Ok(a), Ok(b), Ok(new)) = (norm(&mine), norm(&shipped), std::fs::read_to_string(&rtx)) {
        if a == b {
            let _ = std::fs::write(&mine, new);
        }
    }
}

pub struct Plan {
    pub exe: PathBuf,
    pub args: Vec<String>,
    pub env: Vec<(String, String)>,
    /// The player's own `LARP_*` lines of options.ini, as `KEY=value`.
    pub own: Vec<String>,
}

/// What Invoke-Game would run: larp.exe's arguments and its variables.
pub fn plan(root: &Path, intro: bool, gpu: &str, vram_gb: Option<f64>, ram_gb: Option<f64>) -> Result<Plan, String> {
    let engine = root.join("engine");
    let exe = engine.join("larp.exe");
    if !exe.is_file() {
        return Err(format!("The engine is not there: {}", exe.display()));
    }
    let dir = game_dir(root).ok_or("No game folder yet: choose it in Settings first.")?;
    let text = std::fs::read_to_string(root.join("options.ini")).unwrap_or_default();
    let o = ini::parse(&text);
    let get = |k: &str, d: &str| o.get(k).cloned().unwrap_or_else(|| d.to_owned());

    let mut budget = get("stream_budget", "auto").to_ascii_lowercase();
    if budget == "auto" {
        budget = if vram_gb.is_some_and(|v| v <= 6.5) { "1700".into() } else { "default".into() };
    }
    let mut workers = get("pipeline_workers", "auto").to_ascii_lowercase();
    if workers == "auto" {
        let threads = std::thread::available_parallelism().map_or(8, |n| n.get()) as i64;
        let w = if ram_gb.is_some_and(|r| r > 17.0) { 12 } else { 8 };
        workers = w.min((threads - 2).max(2)).to_string();
    }
    let p = |path: PathBuf| path.display().to_string();
    let mut env: Vec<(String, String)> = vec![
        ("LARP_GAME_DIR".into(), p(dir.clone())),
        ("LARP_CACHE_DIR".into(), p(root.join("cache"))),
        ("LARP_DATA_DIR".into(), p(root.join("data"))),
        ("LARP_FRAME_RATE".into(), get("frame_rate", "60")),
        ("LARP_DLSS_PATH".into(), p(engine.join("dlss"))),
        ("LARP_FSR_PATH".into(), p(engine.join("fsr"))),
        ("LARP_XESS_PATH".into(), p(engine.join("xess"))),
        ("LARP_STREAMLINE_DIR".into(), p(engine.join("streamline"))),
        ("LARP_SHADER_REPLACE".into(), p(engine.join("shader-replace"))),
    ];
    let lang = get("game_language", "en-US");
    if !lang.eq_ignore_ascii_case("system") && !lang.is_empty() {
        env.push(("LARP_GAME_LANGUAGE".into(), lang));
    }
    if rt_mode(&o, gpu) == "software" {
        for (k, v) in [
            ("LARP_SOFT_RT", "1"),
            ("LARP_SOFT_RT_MISS", "1"),
            ("LARP_SOFT_RT_PRIMARY_GATHER_NEUTRAL", "1"),
            ("LARP_SOFT_RT_VOXELS", "1"),
            ("LARP_AMBIENT_SPECULAR", "1"),
            ("LARP_AMBIENT_SPECULAR_FILL", "1"),
            ("LARP_AMBIENT_CHROMA_SCRUB", "1"),
            ("LARP_DYN_LOD", "15,19,0.6,0.8"),
        ] {
            env.push((k.into(), v.into()));
        }
    } else {
        install_rtx_settings(root);
        let mfg = engine.join("mfg").join("MFGUnlocker.dll");
        if !mfg.is_file() {
            let _ = crate::powershell_file(&root.join("bin").join("download-mfg.ps1"));
        }
        if mfg.is_file() {
            env.push(("LARP_MFG_UNLOCKER".into(), p(mfg)));
        }
    }
    for (k, v) in [("LARP_STREAM_KEEP_SMALL", "128"), ("LARP_KEPT_MIPS_MB", "64"), ("LARP_COMPILE_RAM_LOW_MB", "1024"), ("LARP_DSTORAGE_CACHE_GB", "20")] {
        env.push((k.into(), v.into()));
    }
    env.push(("LARP_PIPELINE_WORKERS".into(), workers));
    // The player's own engine variables, over the ones above.
    let mut own = Vec::new();
    for line in text.lines() {
        let body = line.split([';', '#']).next().unwrap_or("").trim();
        if let Some((k, v)) = body.split_once('=') {
            let k = k.trim();
            if k.len() > 5 && k[..5].eq_ignore_ascii_case("LARP_") && k.chars().all(|c| c.is_ascii_alphanumeric() || c == '_') {
                let k = k.to_ascii_uppercase();
                env.retain(|(e, _)| *e != k);
                own.push(format!("{k}={}", v.trim()));
                env.push((k, v.trim().to_owned()));
            }
        }
    }
    env.push(("LARP_LIVE_STATS".into(), p(root.join("logs").join("live.txt"))));
    let console = if get("console", "series-s").eq_ignore_ascii_case("series-x") { "series-x" } else { "series-s" };
    let mut args = vec!["run".to_owned(), p(dir.join("game_scarlett_master.exe")), "--execute".into(), "--console".into(), console.into()];
    if budget != "default" {
        args.push("--stream-budget".into());
        args.push(budget);
    }
    args.push("--".into());
    if !intro {
        args.push("-skipToIIS".into());
    }
    Ok(Plan { exe, args, env, own })
}

pub fn running() -> bool {
    let mut g = GAME.lock().unwrap_or_else(|e| e.into_inner());
    match g.as_mut().map(|c| c.try_wait()) {
        Some(Ok(None)) => true,
        _ => false,
    }
}

/// Starts the game with no console; a thread waits for it and saves its logs as the launcher does.
pub fn start(root: &Path, plan: Plan) -> Result<(), String> {
    if running() {
        return Err("The game is already running.".into());
    }
    let logs = root.join("logs");
    std::fs::create_dir_all(logs.join("old")).map_err(|e| e.to_string())?;
    for d in ["cache", "data"] {
        let _ = std::fs::create_dir_all(root.join(d));
    }
    let _ = std::fs::remove_file(logs.join("live.txt"));
    let out = std::fs::File::create(logs.join("play.log")).map_err(|e| e.to_string())?;
    let err = std::fs::File::create(logs.join("play-err.log")).map_err(|e| e.to_string())?;
    let mut cmd = Command::new(&plan.exe);
    cmd.args(&plan.args).current_dir(root.join("engine")).stdin(Stdio::null()).stdout(out).stderr(err);
    for (k, _) in std::env::vars() {
        if k.to_ascii_uppercase().starts_with("LARP_") {
            cmd.env_remove(&k);
        }
    }
    cmd.envs(plan.env.iter().map(|(k, v)| (k, v)));
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        // CREATE_NO_WINDOW | ABOVE_NORMAL_PRIORITY_CLASS, as the launcher raises it.
        cmd.creation_flags(0x0800_0000 | 0x0000_8000);
    }
    let child = cmd.spawn().map_err(|e| format!("The game did not start: {e}"))?;
    *GAME.lock().unwrap_or_else(|e| e.into_inner()) = Some(child);
    *LAST_CODE.lock().unwrap_or_else(|e| e.into_inner()) = None;
    let root = root.to_path_buf();
    let own = plan.own;
    std::thread::spawn(move || {
        let code = loop {
            std::thread::sleep(std::time::Duration::from_millis(500));
            let mut g = GAME.lock().unwrap_or_else(|e| e.into_inner());
            let Some(child) = g.as_mut() else { break None };
            match child.try_wait() {
                Ok(Some(status)) => break status.code().map(i64::from),
                Ok(None) => {}
                Err(_) => break None,
            }
        };
        finish(&root, code.unwrap_or(-1), &own);
    });
    Ok(())
}

/// After the game: logs\old\play-full-<time>.log (stdout, then stderr without colour codes) and
/// logs\last-run.txt, as the launcher writes them.
fn finish(root: &Path, code: i64, own: &[String]) {
    let logs = root.join("logs");
    let read = |p: PathBuf| std::fs::read(p).map(|b| String::from_utf8_lossy(&b).into_owned()).unwrap_or_default();
    let out = read(logs.join("play.log"));
    let err = strip_ansi(&read(logs.join("play-err.log")));
    let now = chrono::Local::now();
    let head = if own.is_empty() { String::new() } else { format!("options.ini engine variables: {}\r\n", own.join(" ")) };
    let saved = logs.join("old").join(format!("play-full-{}.log", now.format("%Y%m%d-%H%M%S")));
    if std::fs::write(&saved, format!("{head}{out}\r\n===== stderr =====\r\n{err}")).is_ok() {
        let _ = std::fs::remove_file(logs.join("play-err.log"));
    }
    let _ = std::fs::write(logs.join("last-run.txt"), format!("{}|{code}|full", now.to_rfc3339()));
    *LAST_CODE.lock().unwrap_or_else(|e| e.into_inner()) = Some(code);
}

fn strip_ansi(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut chars = s.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '\u{1b}' && chars.peek() == Some(&'[') {
            chars.next();
            for d in chars.by_ref() {
                if d.is_ascii_alphabetic() {
                    break;
                }
            }
        } else {
            out.push(c);
        }
    }
    out
}

#[derive(Serialize)]
pub struct State {
    pub running: bool,
    /// The exit code of a game this app started and that has ended.
    pub ended: Option<i64>,
    /// logs\live.txt while it runs.
    pub live: BTreeMap<String, String>,
}

pub fn state(root: &Path) -> State {
    let running = running();
    let live = if running { ini::read(&root.join("logs").join("live.txt")) } else { BTreeMap::new() };
    State { running, ended: if running { None } else { *LAST_CODE.lock().unwrap_or_else(|e| e.into_inner()) }, live }
}

/// Ends the game (the app's Stop button).
pub fn stop() {
    if let Some(child) = GAME.lock().unwrap_or_else(|e| e.into_inner()).as_mut() {
        let _ = child.kill();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ansi_codes_are_dropped() {
        assert_eq!(strip_ansi("\u{1b}[2m2026\u{1b}[0m WARN x"), "2026 WARN x");
    }

    #[test]
    fn rtx_cards_get_hardware_unless_told() {
        let mut o = BTreeMap::new();
        assert_eq!(rt_mode(&o, "NVIDIA GeForce RTX 3060"), "hardware");
        assert_eq!(rt_mode(&o, "NVIDIA GeForce GTX 1660 SUPER"), "software");
        o.insert("ray_tracing".into(), "software".into());
        assert_eq!(rt_mode(&o, "NVIDIA GeForce RTX 4090"), "software");
    }

    #[test]
    fn the_plan_is_the_launchers() {
        let root = std::env::temp_dir().join(format!("s16-plan-{}", std::process::id()));
        let game = root.join("game");
        std::fs::create_dir_all(root.join("engine")).unwrap();
        std::fs::create_dir_all(&game).unwrap();
        std::fs::write(root.join("engine").join("larp.exe"), b"").unwrap();
        std::fs::write(game.join("game_scarlett_master.exe"), b"").unwrap();
        std::fs::write(root.join("game-dir.txt"), game.display().to_string()).unwrap();
        std::fs::write(root.join("options.ini"), "frame_rate = 40\r\nconsole = series-x\r\nLARP_EVEN_PACE = 1\r\n").unwrap();
        let p = plan(&root, false, "NVIDIA GeForce GTX 1660 SUPER", Some(6.0), Some(16.0)).unwrap();
        let env: BTreeMap<_, _> = p.env.iter().cloned().collect();
        assert_eq!(env["LARP_FRAME_RATE"], "40");
        assert_eq!(env["LARP_SOFT_RT"], "1");
        assert_eq!(env["LARP_EVEN_PACE"], "1");
        assert_eq!(p.own, ["LARP_EVEN_PACE=1"]);
        assert_eq!(&p.args[2..], ["--execute", "--console", "series-x", "--stream-budget", "1700", "--", "-skipToIIS"]);
        std::fs::remove_dir_all(&root).unwrap();
    }
}
