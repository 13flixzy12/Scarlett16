//! Saves and their backups, the saved logs and the last exit: what the Saves and Logs pages show.
//! A backup is a copy of `data\7952987A\saves` in `backups\saves-<stamp>`; restoring one first
//! backs up the saves it replaces, so nothing is lost by a restore.

use serde::Serialize;
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

#[derive(Serialize)]
pub struct Entry {
    pub name: String,
    pub bytes: u64,
    /// Seconds since 1970 (UTC); the page shows it in local time.
    pub modified: u64,
}

fn size_of(path: &Path) -> u64 {
    if path.is_file() {
        return std::fs::metadata(path).map(|m| m.len()).unwrap_or(0);
    }
    std::fs::read_dir(path).map(|it| it.filter_map(Result::ok).map(|e| size_of(&e.path())).sum()).unwrap_or(0)
}

/// When a file last changed, or for a folder the newest file in it (a folder's own time moves only
/// when an entry is added or removed, not when a save is written again).
fn modified(path: &Path) -> u64 {
    if path.is_dir() {
        return std::fs::read_dir(path).map(|it| it.filter_map(Result::ok).map(|e| modified(&e.path())).max().unwrap_or(0)).unwrap_or(0);
    }
    std::fs::metadata(path).and_then(|m| m.modified()).ok().and_then(|t| t.duration_since(UNIX_EPOCH).ok()).map_or(0, |d| d.as_secs())
}

fn entries(dir: &Path, keep: impl Fn(&str) -> bool) -> Vec<Entry> {
    let mut v: Vec<Entry> = std::fs::read_dir(dir)
        .map(|it| {
            it.filter_map(Result::ok)
                .filter(|e| keep(&e.file_name().to_string_lossy()))
                .map(|e| Entry { name: e.file_name().to_string_lossy().into_owned(), bytes: size_of(&e.path()), modified: modified(&e.path()) })
                .collect()
        })
        .unwrap_or_default();
    v.sort_by(|a, b| b.modified.cmp(&a.modified).then_with(|| b.name.cmp(&a.name)));
    v
}

pub fn saves_dir(root: &Path) -> PathBuf {
    root.join("data").join("7952987A").join("saves")
}

pub fn saves(root: &Path) -> Vec<Entry> {
    entries(&saves_dir(root), |_| true)
}

pub fn backups(root: &Path) -> Vec<Entry> {
    entries(&root.join("backups"), |n| n.starts_with("saves-"))
}

fn copy_dir(from: &Path, to: &Path) -> std::io::Result<()> {
    std::fs::create_dir_all(to)?;
    for e in std::fs::read_dir(from)? {
        let e = e?;
        let target = to.join(e.file_name());
        if e.file_type()?.is_dir() {
            copy_dir(&e.path(), &target)?;
        } else {
            std::fs::copy(e.path(), target)?;
        }
    }
    Ok(())
}

/// A stamp the page sends (its local time, `20261220-213000`): digits and `-` only.
fn clean_stamp(stamp: &str) -> Result<&str, String> {
    if !stamp.is_empty() && stamp.len() <= 32 && stamp.chars().all(|c| c.is_ascii_digit() || c == '-') {
        Ok(stamp)
    } else {
        Err("bad backup name".to_owned())
    }
}

pub fn backup(root: &Path, stamp: &str) -> Result<String, String> {
    backup_as(root, format!("saves-{}", clean_stamp(stamp)?))
}

fn backup_as(root: &Path, name: String) -> Result<String, String> {
    let from = saves_dir(root);
    if !from.is_dir() {
        return Err("No saves yet.".to_owned());
    }
    copy_dir(&from, &root.join("backups").join(&name)).map_err(|e| e.to_string())?;
    Ok(name)
}

/// Puts the backup `name` in place of the saves, after backing up the saves as `saves-<stamp>-before-restore`.
pub fn restore(root: &Path, name: &str, stamp: &str) -> Result<String, String> {
    if !name.starts_with("saves-") || name.contains(['/', '\\']) || name.contains("..") {
        return Err("bad backup name".to_owned());
    }
    let from = root.join("backups").join(name);
    if !from.is_dir() {
        return Err(format!("{name} is not there"));
    }
    let saves = saves_dir(root);
    let mut kept = String::new();
    if saves.is_dir() {
        kept = backup_as(root, format!("saves-{}-before-restore", clean_stamp(stamp)?))?;
        std::fs::remove_dir_all(&saves).map_err(|e| e.to_string())?;
    }
    copy_dir(&from, &saves).map_err(|e| e.to_string())?;
    Ok(kept)
}

pub fn logs(root: &Path) -> Vec<Entry> {
    entries(&root.join("logs").join("old"), |n| n.starts_with("play-full-") && n.ends_with(".log"))
}

#[derive(Serialize)]
pub struct LogView {
    pub lines: Vec<String>,
    pub warnings: usize,
    pub errors: usize,
}

/// The log `name`: its last `tail` lines, or only its warnings and errors.
pub fn read_log(root: &Path, name: &str, tail: usize, problems_only: bool) -> Result<LogView, String> {
    if !name.starts_with("play-full-") || name.contains(['/', '\\']) || name.contains("..") {
        return Err("bad log name".to_owned());
    }
    let bytes = std::fs::read(root.join("logs").join("old").join(name)).map_err(|e| e.to_string())?;
    let text = String::from_utf8_lossy(&bytes);
    let is_warn = |l: &str| l.contains(" WARN ");
    let is_err = |l: &str| l.contains(" ERROR ");
    let all: Vec<&str> = text.lines().collect();
    let warnings = all.iter().filter(|l| is_warn(l)).count();
    let errors = all.iter().filter(|l| is_err(l)).count();
    let picked: Vec<&str> = if problems_only { all.into_iter().filter(|l| is_warn(l) || is_err(l)).collect() } else { all };
    let start = picked.len().saturating_sub(tail);
    Ok(LogView { lines: picked[start..].iter().map(|l| (*l).to_owned()).collect(), warnings, errors })
}

#[derive(Serialize)]
pub struct Exit {
    pub when: String,
    pub code: i64,
    pub hex: String,
    pub offset: Option<String>,
}

/// `logs\last-run.txt` (`time|code|mode`) and, for an assert, the last offset in crashes.log.
pub fn last_exit(root: &Path) -> Option<Exit> {
    let text = std::fs::read_to_string(root.join("logs").join("last-run.txt")).ok()?;
    let mut parts = text.trim().split('|');
    let when = parts.next()?.get(..16)?.replace('T', " ");
    let code: i64 = parts.next()?.trim().parse().ok()?;
    let hex = format!("0x{:08X}", code as i32 as u32);
    let offset = (hex == "0x80000003")
        .then(|| std::fs::read_to_string(root.join("data").join("7952987A").join("crashes.log")).ok())
        .flatten()
        .and_then(|log| {
            log.lines().rev().find_map(|l| {
                let at = l.find("unhandled exception 0x80000003 at ")?;
                let rest = &l[at..];
                let plus = rest.find('+')?;
                Some(rest[plus + 1..].split_whitespace().next()?.to_owned())
            })
        });
    Some(Exit { when, code, hex, offset })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stamps_and_names_cannot_leave_their_folders() {
        assert!(clean_stamp("20261220-213000").is_ok());
        assert!(clean_stamp("..\\x").is_err());
        let root = std::env::temp_dir();
        assert!(restore(&root, "..\\saves-1", "1").is_err());
        assert!(read_log(&root, "play-full-..\\..\\x", 10, false).is_err());
    }

    #[test]
    fn backup_and_restore_keep_the_replaced_saves() {
        let root = std::env::temp_dir().join(format!("s16-test-{}", std::process::id()));
        let saves = saves_dir(&root);
        std::fs::create_dir_all(saves.join("slot")).unwrap();
        std::fs::write(saves.join("slot").join("a.sav"), b"one").unwrap();
        let first = backup(&root, "1").unwrap();
        std::fs::write(saves.join("slot").join("a.sav"), b"two").unwrap();
        let kept = restore(&root, &first, "2").unwrap();
        assert_eq!(std::fs::read(saves.join("slot").join("a.sav")).unwrap(), b"one");
        assert_eq!(std::fs::read(root.join("backups").join(kept).join("slot").join("a.sav")).unwrap(), b"two");
        std::fs::remove_dir_all(&root).unwrap();
    }
}
