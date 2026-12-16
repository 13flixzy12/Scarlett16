//! A look at the title's `.rpf` archives before it starts.
//!
//! An interrupted copy or extraction can leave an archive at its full size
//! with nothing but zeros in it. The title then stops on an assert while it
//! boots (`0x80000003` at `+0x1ce6e13` or `+0x29defb1`) and nothing in the log
//! names the file. Every archive starts with its signature (`RPF` and a
//! version, stored as `9FPR` for version 9), so its first bytes tell a damaged
//! copy apart without reading the gigabytes behind them.
//!
//! A copy can also stop part way and leave zeros behind the bytes it wrote,
//! or zero a file that has no signature to read (the terrain and prop
//! streams under `data\ttdb`). The title then boots, and its reads of those
//! parts fail (`dstorage: request failed`, `0x8007000d`): missing ground,
//! props or sound. The deep check ([`findings_deep`]) samples every file of
//! the game, a few kilobytes every few megabytes, for that.

use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};

/// The exit code of `larp run` when an archive is damaged.
pub const EXIT_DAMAGED: i32 = 79;

/// How many bytes of each archive are read: the signature and the header's
/// first counts.
const HEAD: usize = 16;

/// The deep check's samples: this many bytes every [`STEP`], and the last
/// [`PROBE`] of the file.
const PROBE: usize = 64 << 10;
const STEP: u64 = 8 << 20;
/// Files smaller than this are not sampled: a small file of zeros can be
/// what the game shipped.
const SAMPLED_FROM: u64 = 1 << 20;
/// Zeros at a file's end shorter than this can be padding; longer, they are
/// a copy that stopped.
const TAIL_LEAST: u64 = 32 << 20;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Finding {
    /// Shorter than an archive's header: the copy stopped early.
    Short,
    /// The header is all zeros: the file was made but never written.
    Zeroed,
    /// The file could not be opened or read.
    Unreadable,
    /// Readable and not zeros, but without the signature: worth a line in
    /// the log, not a reason to stop.
    NoSignature,
    /// Every sample of the file is zeros (deep check).
    AllZeros,
    /// Zeros from about this many bytes in to the end (deep check): the
    /// copy stopped there.
    ZerosFrom(u64),
}

impl Finding {
    /// Whether the title would stop on this archive.
    pub fn is_damage(self) -> bool {
        !matches!(self, Finding::NoSignature)
    }

    fn text(self) -> String {
        match self {
            Finding::Short => "shorter than an archive header (copy stopped early)".into(),
            Finding::Zeroed => "header is all zeros (the copy never wrote it)".into(),
            Finding::Unreadable => "cannot be read".into(),
            Finding::NoSignature => "no RPF signature".into(),
            Finding::AllZeros => "all zeros (the copy never wrote it)".into(),
            Finding::ZerosFrom(at) => format!("zeros from {} to the end (the copy stopped there)", size_text(at)),
        }
    }
}

/// GB as Windows counts them (2^30 bytes), so sizes match Explorer.
fn gb(bytes: u64) -> f64 {
    bytes as f64 / (1u64 << 30) as f64
}

/// A size as GB with a decimal from 1 GB on, else whole MB (2^20 bytes).
fn size_text(bytes: u64) -> String {
    if bytes >= 1 << 30 { format!("{:.1} GB", gb(bytes)) } else { format!("{} MB", bytes >> 20) }
}

/// Where the deep check samples a file of `size` bytes: every [`STEP`] from
/// the start, and its last [`PROBE`].
fn sample_offsets(size: u64) -> Vec<u64> {
    if size == 0 {
        return Vec::new();
    }
    let mut at: Vec<u64> = (0..size).step_by(STEP as usize).collect();
    let last = size.saturating_sub(PROBE as u64);
    if at.last().is_none_or(|&a| a < last) {
        at.push(last);
    }
    at
}

/// What the samples of a file say: `zero[i]` whether the sample at
/// `offsets[i]` was all zeros. Zeros inside a file are left alone (a
/// format may pad); all of them, or a run at the end of [`TAIL_LEAST`] or
/// more, is damage.
fn judge_samples(offsets: &[u64], zero: &[bool], size: u64) -> Option<Finding> {
    let last_data = zero.iter().rposition(|&z| !z);
    match last_data {
        None if !zero.is_empty() => Some(Finding::AllZeros),
        None => None,
        Some(i) if i + 1 < offsets.len() => {
            let from = offsets[i + 1];
            (size - from >= TAIL_LEAST).then_some(Finding::ZerosFrom(from))
        }
        Some(_) => None,
    }
}

/// Samples one file (deep check).
fn sample(path: &Path, size: u64, buf: &mut [u8]) -> Option<Finding> {
    if size < SAMPLED_FROM {
        return None;
    }
    let offsets = sample_offsets(size);
    let mut zero = Vec::with_capacity(offsets.len());
    let read = (|| -> std::io::Result<()> {
        let mut file = File::open(path)?;
        for &at in &offsets {
            file.seek(SeekFrom::Start(at))?;
            let want = buf.len().min((size - at) as usize);
            file.read_exact(&mut buf[..want])?;
            zero.push(buf[..want].iter().all(|&b| b == 0));
        }
        Ok(())
    })();
    match read {
        Ok(()) => judge_samples(&offsets, &zero, size),
        Err(_) => Some(Finding::Unreadable),
    }
}

/// What the first bytes of one archive say.
fn judge(head: &[u8]) -> Option<Finding> {
    if head.len() < HEAD {
        return Some(Finding::Short);
    }
    if head.iter().all(|&b| b == 0) {
        return Some(Finding::Zeroed);
    }
    let sig = &head[..4];
    // Version first on disk (`9FPR`), or the name first in older archives (`RPF7`).
    let signed = sig[1..] == *b"FPR" || sig[..3] == *b"RPF";
    (!signed).then_some(Finding::NoSignature)
}

fn look(path: &Path) -> Option<Finding> {
    let mut head = Vec::with_capacity(HEAD);
    match File::open(path).and_then(|f| f.take(HEAD as u64).read_to_end(&mut head)) {
        Ok(_) => judge(&head),
        Err(_) => Some(Finding::Unreadable),
    }
}

/// Every `.rpf` under `dir` (its folders included) that is damaged or has no
/// signature, with what is wrong with it, in path order.
pub fn findings(dir: &Path) -> Vec<(PathBuf, Finding)> {
    let mut out: Vec<(PathBuf, Finding)> = walkdir::WalkDir::new(dir)
        .into_iter()
        .filter_map(|entry| entry.ok())
        .filter(|entry| entry.file_type().is_file())
        .filter(|entry| entry.path().extension().is_some_and(|ext| ext.eq_ignore_ascii_case("rpf")))
        .filter_map(|entry| look(entry.path()).map(|finding| (entry.into_path(), finding)))
        .collect();
    out.sort_by(|a, b| a.0.cmp(&b.0));
    out
}

/// The deep check: [`findings`] for the archives' headers, and every file
/// of the game (archives and the rest) sampled for zeros ([`sample`]), in
/// path order; also the files and bytes looked at.
pub fn findings_deep(dir: &Path) -> (Vec<(PathBuf, Finding)>, u64, u64) {
    let mut buf = vec![0u8; PROBE];
    let (mut files, mut bytes) = (0u64, 0u64);
    let mut out = Vec::new();
    for entry in walkdir::WalkDir::new(dir).into_iter().filter_map(|entry| entry.ok()).filter(|e| e.file_type().is_file()) {
        let path = entry.path();
        let size = entry.metadata().map(|m| m.len()).unwrap_or(0);
        files += 1;
        bytes += size;
        let header = path.extension().is_some_and(|ext| ext.eq_ignore_ascii_case("rpf")).then(|| look(path)).flatten();
        let finding = match header {
            Some(f) if f.is_damage() => Some(f),
            // A header without the signature is still sampled: zeros behind
            // it are the damage that counts.
            other => sample(path, size, &mut buf).or(other),
        };
        if let Some(finding) = finding {
            out.push((entry.into_path(), finding));
        }
    }
    out.sort_by(|a, b| a.0.cmp(&b.0));
    (out, files, bytes)
}

/// Prints what [`findings`] (or, `deep`, [`findings_deep`]) found to the log;
/// with a damaged file, ends the process with [`EXIT_DAMAGED`] before the
/// title starts.
pub fn check_or_exit(dir: &Path, deep: bool) {
    let started = std::time::Instant::now();
    let found = if deep {
        let (found, files, bytes) = findings_deep(dir);
        println!(
            "archives       deep check: {files} files, {:.1} GB, sampled in {:.0} s",
            gb(bytes),
            started.elapsed().as_secs_f64()
        );
        found
    } else {
        findings(dir)
    };
    for (path, finding) in &found {
        let size = std::fs::metadata(path).map(|m| m.len()).unwrap_or(0);
        println!("archive        {}: {} ({})", path.display(), finding.text(), size_text(size));
    }
    if found.iter().any(|(_, finding)| finding.is_damage()) {
        println!(
            "archives       damaged game files: copy the files named above again from your own source; \
             with them the game stops while it boots (0x80000003) or loses ground, props or sound"
        );
        eprintln!("larp: damaged game archives, see the log (exit {EXIT_DAMAGED})");
        std::process::exit(EXIT_DAMAGED);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn head(first: &[u8]) -> Vec<u8> {
        let mut bytes = first.to_vec();
        bytes.resize(HEAD, 0x11);
        bytes
    }

    #[test]
    fn signed_archives_pass() {
        assert_eq!(judge(&head(b"9FPR")), None);
        assert_eq!(judge(&head(b"8FPR")), None);
        assert_eq!(judge(&head(b"RPF7")), None);
    }

    #[test]
    fn zeros_and_short_files_are_damage() {
        assert_eq!(judge(&[0; HEAD]), Some(Finding::Zeroed));
        assert_eq!(judge(b"9FPR"), Some(Finding::Short));
        assert_eq!(judge(&[]), Some(Finding::Short));
        assert!(Finding::Zeroed.is_damage() && Finding::Short.is_damage() && Finding::Unreadable.is_damage());
    }

    #[test]
    fn an_unknown_signature_is_only_noted() {
        assert_eq!(judge(&head(b"ABCD")), Some(Finding::NoSignature));
        assert!(!Finding::NoSignature.is_damage());
    }

    #[test]
    fn samples_cover_the_file_and_its_end() {
        assert_eq!(sample_offsets(0), Vec::<u64>::new());
        assert_eq!(sample_offsets(100), vec![0]);
        assert_eq!(sample_offsets(STEP), vec![0, STEP - PROBE as u64]);
        assert_eq!(sample_offsets(2 * STEP + 5), vec![0, STEP, 2 * STEP]);
        assert_eq!(sample_offsets(3 * STEP), vec![0, STEP, 2 * STEP, 3 * STEP - PROBE as u64]);
    }

    #[test]
    fn a_zero_tail_is_damage_and_zeros_inside_are_not() {
        let size = 20 * STEP;
        let offsets = sample_offsets(size);
        let n = offsets.len();
        let mut zero = vec![false; n];
        assert_eq!(judge_samples(&offsets, &zero, size), None);
        // Zeros in the middle: padding a format may have.
        zero[5..9].fill(true);
        assert_eq!(judge_samples(&offsets, &zero, size), None);
        // The last 8 samples (64 MB) zeros: the copy stopped at the first.
        zero[n - 8..].fill(true);
        assert_eq!(judge_samples(&offsets, &zero, size), Some(Finding::ZerosFrom(offsets[n - 8])));
        // A short zero tail (under TAIL_LEAST) can be padding.
        let mut zero = vec![false; n];
        zero[n - 2..].fill(true);
        assert_eq!(judge_samples(&offsets, &zero, size), None);
        assert_eq!(judge_samples(&offsets, &vec![true; n], size), Some(Finding::AllZeros));
        assert!(Finding::AllZeros.is_damage() && Finding::ZerosFrom(1).is_damage());
    }

    #[test]
    fn the_deep_check_finds_zeroed_files_of_any_kind() {
        let root = std::env::temp_dir().join(format!("larp-archives-deep-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        std::fs::create_dir_all(root.join("data/ttdb")).unwrap();
        let mut good = head(b"9FPR");
        good.resize((SAMPLED_FROM * 2) as usize, 0x22);
        std::fs::write(root.join("good.rpf"), &good).unwrap();
        // A stream without a signature, made but never written.
        std::fs::write(root.join("data/ttdb/terrain.ttpf"), vec![0u8; (SAMPLED_FROM * 2) as usize]).unwrap();
        // An archive whose copy stopped after its first 8 MB.
        let mut cut = head(b"9FPR");
        cut.resize(STEP as usize, 0x33);
        cut.resize((STEP + TAIL_LEAST + STEP) as usize, 0);
        std::fs::write(root.join("audio.rpf"), &cut).unwrap();
        // A small file of zeros is left alone.
        std::fs::write(root.join("small.bin"), [0u8; 4096]).unwrap();
        let (found, files, _) = findings_deep(&root);
        std::fs::remove_dir_all(&root).unwrap();
        assert_eq!(files, 4);
        let names: Vec<_> = found.iter().map(|(p, f)| (p.file_name().unwrap().to_string_lossy().into_owned(), *f)).collect();
        assert_eq!(names, vec![("audio.rpf".into(), Finding::ZerosFrom(STEP)), ("terrain.ttpf".into(), Finding::AllZeros)]);
    }

    #[test]
    fn findings_walk_folders_and_skip_other_files() {
        let root = std::env::temp_dir().join(format!("larp-archives-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        std::fs::create_dir_all(root.join("pack/story")).unwrap();
        std::fs::write(root.join("good.rpf"), head(b"9FPR")).unwrap();
        std::fs::write(root.join("pack/story/zeroed.RPF"), [0u8; 4096]).unwrap();
        std::fs::write(root.join("notes.txt"), [0u8; 4096]).unwrap();
        let found = findings(&root);
        std::fs::remove_dir_all(&root).unwrap();
        assert_eq!(found.len(), 1);
        assert!(found[0].0.ends_with("zeroed.RPF"));
        assert_eq!(found[0].1, Finding::Zeroed);
    }
}
