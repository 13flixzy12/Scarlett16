//! The installer: the same program, started from outside a Scarlett16 folder (as the release's
//! Scarlett16-Setup.exe), downloads the package of its own version from GitHub, checks its SHA-256,
//! unpacks it into the chosen folder, adds what the player does not have yet from defaults\, and
//! puts shortcuts on the desktop and in the Start menu. An install over an older one keeps its
//! cache, data, logs, game folder and options.

use std::path::{Path, PathBuf};
use std::process::Command;

/// The version this program installs: the release it is published with.
pub const VERSION: &str = env!("CARGO_PKG_VERSION");

/// A folder is a Scarlett16 package when it holds the engine and the launcher script.
pub fn is_package(root: &Path) -> bool {
    root.join("engine").join("larp.exe").is_file() && root.join("bin").join("scarlett16.ps1").is_file()
}

pub fn default_dir() -> String {
    let drive = std::env::var("SystemDrive").unwrap_or_else(|_| "C:".into());
    format!("{drive}\\Games\\Scarlett16")
}

pub fn install(dir: &str, desktop: bool) -> Result<String, String> {
    let dir = PathBuf::from(dir.trim());
    if !dir.is_absolute() {
        return Err("Choose a full folder path, like C:\\Games\\Scarlett16.".into());
    }
    let me = std::env::current_exe().map_err(|e| e.to_string())?;
    let q = |s: &str| s.replace('\'', "''");
    let base = format!("https://github.com/13flixzy12/Scarlett16/releases/download/v{VERSION}/Scarlett16-win64.zip");
    let script = format!(
        r#"$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$zip = '{zip}'; $dir = '{dir}'
$wc = New-Object Net.WebClient; $wc.Headers.Add('User-Agent', 'Scarlett16-setup')
$wc.DownloadFile('{base}', $zip)
$want = (($wc.DownloadString('{base}.sha256')).Trim() -split '\s+')[0].ToUpperInvariant()
if ((Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash.ToUpperInvariant() -ne $want) {{ throw "The download's SHA-256 does not match the release's: nothing was installed." }}
$stage = Join-Path ([IO.Path]::GetTempPath()) ('scarlett16-setup-' + [guid]::NewGuid())
try {{
  Expand-Archive -LiteralPath $zip -DestinationPath $stage
  $src = @(Get-ChildItem -LiteralPath $stage -Directory | Where-Object {{ Test-Path -LiteralPath (Join-Path $_.FullName 'scarlett16.cmd') }})[0]
  if (-not $src) {{ throw 'The download is not a Scarlett16 package.' }}
  New-Item -ItemType Directory -Force $dir | Out-Null
  $kept = @('cache', 'data', 'logs', 'game-dir.txt', 'options.ini', 'backups')
  foreach ($item in Get-ChildItem -LiteralPath $src.FullName -Force) {{
    $target = Join-Path $dir $item.Name
    if (($kept -contains $item.Name) -and (Test-Path -LiteralPath $target)) {{ continue }}
    Copy-Item -LiteralPath $item.FullName -Destination $dir -Recurse -Force
  }}
  # What the player does not have yet, as shipped (the launcher's Install-Defaults).
  $defaults = Join-Path $dir 'defaults'
  if (Test-Path -LiteralPath $defaults) {{
    foreach ($f in Get-ChildItem -LiteralPath $defaults -Recurse -File) {{
      $dest = Join-Path $dir $f.FullName.Substring($defaults.Length + 1)
      if (-not (Test-Path -LiteralPath $dest)) {{ New-Item -ItemType Directory -Force (Split-Path -Parent $dest) | Out-Null; Copy-Item -LiteralPath $f.FullName -Destination $dest }}
    }}
  }}
  $app = Join-Path $dir 'Scarlett16.exe'
  if (-not (Test-Path -LiteralPath $app)) {{ Copy-Item -LiteralPath '{me}' -Destination $app }}
  $sh = New-Object -ComObject WScript.Shell
  $places = @([Environment]::GetFolderPath('Programs'))
  if ({desktop}) {{ $places += [Environment]::GetFolderPath('Desktop') }}
  foreach ($p in $places) {{
    $l = $sh.CreateShortcut((Join-Path $p 'Scarlett16.lnk'))
    $l.TargetPath = $app; $l.WorkingDirectory = $dir; $l.IconLocation = "$app,0"; $l.Description = 'Scarlett16'
    $l.Save()
  }}
}} finally {{
  Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $zip -ErrorAction SilentlyContinue
}}
$app"#,
        zip = q(&crate::tools::update_zip().display().to_string()),
        dir = q(&dir.display().to_string()),
        me = q(&me.display().to_string()),
        desktop = if desktop { "$true" } else { "$false" },
    );
    let mut cmd = Command::new("powershell");
    cmd.args(["-NoProfile", "-NonInteractive", "-Command", &script]);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x0800_0000);
    }
    let out = cmd.output().map_err(|e| e.to_string())?;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr);
        return Err(err.lines().find(|l| !l.trim().is_empty()).unwrap_or("The install failed.").to_owned());
    }
    Ok(String::from_utf8_lossy(&out.stdout).trim().lines().last().unwrap_or("").to_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_folder_without_the_engine_is_not_a_package() {
        assert!(!is_package(&std::env::temp_dir().join("s16-not-a-package")));
        assert!(VERSION.split('-').next().unwrap().split('.').count() == 3);
    }
}
