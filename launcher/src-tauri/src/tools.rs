//! The tools, run by the app with no console: the game-file check, the driver's shader caches,
//! the NVIDIA shader heap fix, Intel XeSS and the update. Each is the launcher's own way of doing
//! it (bin\scarlett16.ps1), so both give the same answers.

use serde::Serialize;
use std::path::{Path, PathBuf};
use std::process::Command;

fn hidden(cmd: &mut Command) -> &mut Command {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x0800_0000);
    }
    cmd
}

#[derive(Serialize)]
pub struct Damaged {
    pub path: String,
    pub why: String,
}

#[derive(Serialize)]
pub struct FileCheck {
    pub code: i32,
    pub archives: usize,
    pub files: Option<u64>,
    pub gb: Option<f64>,
    pub damaged: Vec<Damaged>,
}

fn count_rpf(dir: &Path) -> usize {
    std::fs::read_dir(dir)
        .map(|it| {
            it.filter_map(Result::ok)
                .map(|e| {
                    let p = e.path();
                    if p.is_dir() {
                        count_rpf(&p)
                    } else {
                        usize::from(p.extension().is_some_and(|x| x.eq_ignore_ascii_case("rpf")))
                    }
                })
                .sum()
        })
        .unwrap_or(0)
}

/// `larp check-archives <game> --deep`: every archive's header, and every file sampled for the
/// zeros an interrupted copy leaves. Exit 0 all good, 79 damaged.
pub fn check_files(root: &Path, game: &Path) -> Result<FileCheck, String> {
    let out = hidden(Command::new(root.join("engine").join("larp.exe")).arg("check-archives").arg(game).arg("--deep"))
        .output()
        .map_err(|e| e.to_string())?;
    let text = String::from_utf8_lossy(&out.stdout);
    let mut check = FileCheck { code: out.status.code().unwrap_or(-1), archives: count_rpf(game), files: None, gb: None, damaged: Vec::new() };
    for line in text.lines() {
        if let Some(rest) = line.strip_prefix("archives").map(str::trim_start).and_then(|r| r.strip_prefix("deep check: ")) {
            let mut it = rest.split(", ");
            check.files = it.next().and_then(|f| f.split(' ').next()?.parse().ok());
            check.gb = it.next().and_then(|g| g.split(' ').next()?.parse().ok());
        } else if let Some(rest) = line.strip_prefix("archive ").map(str::trim_start) {
            if let Some((path, why)) = rest.split_once(": ") {
                check.damaged.push(Damaged { path: path.to_owned(), why: why.to_owned() });
            }
        }
    }
    Ok(check)
}

fn dir_size(p: &Path) -> u64 {
    std::fs::read_dir(p)
        .map(|it| it.filter_map(Result::ok).map(|e| if e.path().is_dir() { dir_size(&e.path()) } else { e.metadata().map(|m| m.len()).unwrap_or(0) }).sum())
        .unwrap_or(0)
}

fn larp_running() -> bool {
    hidden(Command::new("tasklist").args(["/FI", "IMAGENAME eq larp.exe", "/NH"]))
        .output()
        .map(|o| String::from_utf8_lossy(&o.stdout).to_ascii_lowercase().contains("larp.exe"))
        .unwrap_or(false)
}

#[derive(Serialize)]
pub struct Freed {
    pub bytes: u64,
    pub folders: Vec<String>,
}

/// Deletes the video driver's shader caches (bin\clear-shader-cache.ps1); the driver makes them
/// again when it needs them. Files in use stay until a restart.
pub fn clear_shader_cache() -> Result<Freed, String> {
    if larp_running() {
        return Err("Close the game first.".into());
    }
    let local = PathBuf::from(std::env::var_os("LOCALAPPDATA").ok_or("no LOCALAPPDATA")?);
    let mut freed = Freed { bytes: 0, folders: Vec::new() };
    for d in [["NVIDIA", "DXCache"], ["NVIDIA", "GLCache"], ["D3DSCache", ""], ["AMD", "DxCache"], ["AMD", "DxcCache"]] {
        let dir = if d[1].is_empty() { local.join(d[0]) } else { local.join(d[0]).join(d[1]) };
        if !dir.is_dir() {
            continue;
        }
        let before = dir_size(&dir);
        for e in std::fs::read_dir(&dir).map_err(|e| e.to_string())?.filter_map(Result::ok) {
            let p = e.path();
            let _ = if p.is_dir() { std::fs::remove_dir_all(&p) } else { std::fs::remove_file(&p) };
        }
        freed.bytes += before.saturating_sub(dir_size(&dir));
        freed.folders.push(dir.display().to_string());
    }
    Ok(freed)
}

/// `larp nvprofile` as administrator (Windows asks): 0 set, 3 not an NVIDIA card, 2 no rights.
pub fn nvidia_fix(root: &Path) -> Result<i32, String> {
    let exe = root.join("engine").join("larp.exe").display().to_string().replace('\'', "''");
    let script = format!("try {{ $p = Start-Process -FilePath '{exe}' -ArgumentList 'nvprofile' -Verb RunAs -WindowStyle Hidden -Wait -PassThru; exit $p.ExitCode }} catch {{ exit 1223 }}");
    let st = hidden(Command::new("powershell").args(["-NoProfile", "-NonInteractive", "-Command", &script])).status().map_err(|e| e.to_string())?;
    Ok(st.code().unwrap_or(-1))
}

pub fn xess_installed(root: &Path) -> bool {
    let x = root.join("engine").join("xess");
    ["libxess.dll", "libxess_fg.dll", "libxell.dll"].iter().all(|f| x.join(f).is_file())
}

pub fn mfg_installed(root: &Path) -> bool {
    root.join("engine").join("mfg").join("MFGUnlocker.dll").is_file()
}

#[derive(Serialize)]
pub struct Release {
    pub tag: String,
    pub version: String,
    pub newer: bool,
    pub zip_url: String,
    pub sha_url: String,
    pub size: u64,
    pub notes_url: String,
}

/// The version's order: 0.3.0-test.2 after 0.3.0-test.1 and before 0.3.0 (Get-VersionKey).
fn key(v: &str) -> Option<(Vec<u64>, u64)> {
    let v = v.trim().trim_start_matches('v');
    let (core, test) = match v.split_once("-test.") {
        Some((c, t)) => (c, t.parse().ok()?),
        None => (v, u64::MAX),
    };
    let parts: Vec<u64> = core.split('.').map(|p| p.parse().ok()).collect::<Option<_>>()?;
    (parts.len() == 3).then_some((parts, test))
}

pub fn newer(candidate: &str, mine: &str) -> bool {
    matches!((key(candidate), key(mine)), (Some(a), Some(b)) if a > b)
}

/// GitHub's latest release (never a test release unless one is marked latest).
pub fn latest(mine: &str) -> Result<Release, String> {
    let script = r#"[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$r = Invoke-RestMethod -UseBasicParsing -TimeoutSec 20 -Uri 'https://api.github.com/repos/13flixzy12/Scarlett16/releases/latest' -Headers @{ 'User-Agent' = 'Scarlett16-app'; Accept = 'application/vnd.github+json' }
$z = @($r.assets | Where-Object { $_.name -eq 'Scarlett16-win64.zip' })[0]
$s = @($r.assets | Where-Object { $_.name -eq 'Scarlett16-win64.zip.sha256' })[0]
[pscustomobject]@{ tag = [string]$r.tag_name; zip = [string]$z.browser_download_url; sha = [string]$s.browser_download_url; size = [long]$z.size; html = [string]$r.html_url } | ConvertTo-Json -Compress"#;
    let out = hidden(Command::new("powershell").args(["-NoProfile", "-NonInteractive", "-Command", script])).output().map_err(|e| e.to_string())?;
    if !out.status.success() {
        return Err(format!("GitHub did not answer: {}", String::from_utf8_lossy(&out.stderr).lines().next().unwrap_or("")));
    }
    let v: serde_json::Value = serde_json::from_slice(&out.stdout).map_err(|e| e.to_string())?;
    let tag = v["tag"].as_str().unwrap_or("").to_owned();
    let version = tag.trim_start_matches('v').to_owned();
    Ok(Release {
        newer: newer(&version, mine),
        version,
        tag,
        zip_url: v["zip"].as_str().unwrap_or("").to_owned(),
        sha_url: v["sha"].as_str().unwrap_or("").to_owned(),
        size: v["size"].as_u64().unwrap_or(0),
        notes_url: v["html"].as_str().unwrap_or("").to_owned(),
    })
}

pub fn update_zip() -> PathBuf {
    std::env::temp_dir().join("Scarlett16-update.zip")
}

/// Downloads the release zip, checks its SHA-256 against the release's, and installs it with the
/// launcher's own Install-Update (bin\scarlett16.ps1, loaded without running its menu): program
/// files only; cache, data, logs, game-dir.txt and options.ini stay. This program renames itself
/// first, as Windows lets a running program be renamed but not replaced.
pub fn install(root: &Path, zip_url: &str, sha_url: &str) -> Result<String, String> {
    let zip = update_zip();
    let _ = std::fs::remove_file(&zip);
    let q = |s: &str| s.replace('\'', "''");
    let script = format!(
        r#"$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$wc = New-Object Net.WebClient; $wc.Headers.Add('User-Agent', 'Scarlett16-app')
$wc.DownloadFile('{zip_url}', '{zip}')
$want = (($wc.DownloadString('{sha_url}')).Trim() -split '\s+')[0].ToUpperInvariant()
$have = (Get-FileHash -Algorithm SHA256 -LiteralPath '{zip}').Hash.ToUpperInvariant()
if ($want -ne $have) {{ throw "The download's SHA-256 does not match the release's: nothing was changed." }}
$here = '{root}'
$script:Lang = 'en'
$script:Kept = @('cache', 'data', 'logs', 'game-dir.txt', 'options.ini', 'backups')
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $here 'bin\scarlett16.ps1'), [ref]$null, [ref]$null)
foreach ($n in 'T', 'Sync-Folder', 'Install-Defaults', 'Install-Update') {{
  $f = $ast.FindAll({{ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }}, $true)[0]
  . ([scriptblock]::Create($f.Extent.Text))
}}
$v = Install-Update '{zip}'
Remove-Item -LiteralPath '{zip}' -ErrorAction SilentlyContinue
$v"#,
        zip_url = q(zip_url),
        sha_url = q(sha_url),
        zip = q(&zip.display().to_string()),
        root = q(&root.display().to_string()),
    );
    // A running program can be renamed, not replaced: move this one aside for the new one.
    let me = std::env::current_exe().map_err(|e| e.to_string())?;
    let aside = me.with_extension("exe.old");
    let moved = me.parent() == Some(root) && std::fs::rename(&me, &aside).is_ok();
    let out = hidden(Command::new("powershell").args(["-NoProfile", "-NonInteractive", "-Command", &script])).output().map_err(|e| e.to_string())?;
    if !out.status.success() {
        if moved && !me.exists() {
            let _ = std::fs::rename(&aside, &me);
        }
        let err = String::from_utf8_lossy(&out.stderr);
        return Err(err.lines().find(|l| !l.trim().is_empty()).unwrap_or("The update failed.").to_owned());
    }
    if moved && !me.exists() {
        // The release had no app: keep this one.
        let _ = std::fs::rename(&aside, &me);
    }
    Ok(String::from_utf8_lossy(&out.stdout).trim().lines().last().unwrap_or("").to_owned())
}

/// The old program a past update moved aside.
pub fn clean_after_update() {
    if let Ok(me) = std::env::current_exe() {
        let _ = std::fs::remove_file(me.with_extension("exe.old"));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn versions_order_as_the_launcher_orders_them() {
        assert!(newer("0.7.0", "0.7.0-test.1"));
        assert!(newer("0.7.0-test.2", "0.7.0-test.1"));
        assert!(!newer("0.6.2", "0.7.0-test.1"));
        assert!(!newer("0.7.0-test.1", "0.7.0-test.1"));
        assert!(newer("v0.10.0", "0.9.9"));
        assert!(!newer("bad", "0.1.0"));
    }
}
