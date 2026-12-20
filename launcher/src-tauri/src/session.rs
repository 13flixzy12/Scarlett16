//! The last game session, from the newest saved log (`logs\old\play-full-*.log`): the frame rate
//! in the world, as the engine reports it every 5 seconds (`larp_gpu::host: N fps, ... D
//! draws/frame`). Samples with fewer than [`WORLD_DRAWS`] draws are menus and loading screens.

use serde::Serialize;
use std::path::Path;

const WORLD_DRAWS: u32 = 1000;

#[derive(Serialize, Default, Debug, PartialEq)]
pub struct Session {
    /// The log's start and end, "YYYY-MM-DD HH:MM".
    pub started: String,
    pub ended: String,
    /// Frame-rate samples in the world, and their median and slowest tenth.
    pub samples: usize,
    pub median_fps: Option<f32>,
    pub p10_fps: Option<f32>,
    pub version: String,
}

pub fn parse(text: &str) -> Session {
    let mut s = Session::default();
    let mut fps = Vec::new();
    for line in text.lines() {
        if s.version.is_empty() {
            if let Some(rest) = line.strip_prefix("scarlett16") {
                s.version = rest.split_whitespace().next().unwrap_or("").to_owned();
            }
        }
        let stamp = line.get(..16).filter(|t| t.as_bytes().get(4) == Some(&b'-') && t.as_bytes().get(13) == Some(&b':'));
        if let Some(t) = stamp {
            if s.started.is_empty() {
                s.started = t.to_owned();
            }
            s.ended = t.to_owned();
        }
        let Some(at) = line.find("larp_gpu::host: ") else { continue };
        let rest = &line[at + 16..];
        let Some(f) = rest.split(" fps,").next().and_then(|v| v.trim().parse::<f32>().ok()) else { continue };
        let draws = rest
            .split(" draws/frame")
            .next()
            .and_then(|v| v.rsplit([' ', ',']).next())
            .and_then(|v| v.parse::<u32>().ok())
            .unwrap_or(0);
        if draws >= WORLD_DRAWS && f > 0.0 {
            fps.push(f);
        }
    }
    fps.sort_by(f32::total_cmp);
    s.samples = fps.len();
    if !fps.is_empty() {
        s.median_fps = Some(fps[fps.len() / 2]);
        s.p10_fps = Some(fps[fps.len() / 10]);
    }
    s
}

/// The newest `play-full-*.log` in `logs\old`.
pub fn last(root: &Path) -> Option<Session> {
    let dir = root.join("logs").join("old");
    let newest = std::fs::read_dir(dir)
        .ok()?
        .filter_map(Result::ok)
        .filter(|e| e.file_name().to_string_lossy().starts_with("play-full-"))
        .max_by_key(|e| e.file_name())?;
    let bytes = std::fs::read(newest.path()).ok()?;
    Some(parse(&String::from_utf8_lossy(&bytes)))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn world_samples_only() {
        let log = "scarlett16      0.7.0-test.1 (abc)\n\
2026-12-20 19:25:32  INFO larp_gpu::host: 32.6 fps, 30.7 ms/frame (0.3 ms preparing), 1 draws/frame; dropped\n\
2026-12-20 19:26:40  INFO larp_gpu::host: 16.0 fps, 62.0 ms/frame (11 ms preparing), 4400 draws/frame; dropped\n\
2026-12-20 19:26:45  INFO larp_gpu::host: 18.0 fps, 55.0 ms/frame (11 ms preparing), 4100 draws/frame; dropped\n\
2026-12-20 19:35:25  INFO larp: closed\n";
        let s = parse(log);
        assert_eq!(s.version, "0.7.0-test.1");
        assert_eq!(s.samples, 2);
        assert_eq!(s.median_fps, Some(18.0));
        assert_eq!(s.p10_fps, Some(16.0));
        assert_eq!((s.started.as_str(), s.ended.as_str()), ("2026-12-20 19:25", "2026-12-20 19:35"));
    }
}
