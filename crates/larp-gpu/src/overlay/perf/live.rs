//! The figures the player package's terminal shows while the title runs:
//! the frame rate and frame times, the card's and the processors' load,
//! memory and the pipelines being made. Written twice a second to the file
//! `LARP_LIVE_STATS` names, as `key=value` lines, the whole file replaced
//! at once (written beside it, then renamed over it) so a reader never
//! sees half of one. They are counted whether or not the F9 panel shows.
//! With the variable unset, a present reads one flag here and nothing
//! else runs.

use std::collections::VecDeque;
use std::fmt::Write as _;
use std::path::PathBuf;
use std::sync::atomic::Ordering;
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

/// How often the file is written.
const EVERY: Duration = Duration::from_millis(500);
/// The frames the rate, the frame time and the longest frame are of.
const RATE_OVER: Duration = Duration::from_secs(1);
/// The frames the lows are of.
const LOWS_OVER: Duration = Duration::from_secs(30);
/// Frame times kept between two writes at most: a writer that stopped
/// never makes the present's list grow past this.
const PENDING_MOST: usize = 4096;

/// The present's side: the last frame's time and the frames' times since
/// the last write, in milliseconds. Locked once per frame by the present
/// and twice a second by the writer, which swaps the list out.
struct Frames {
    last: Option<Instant>,
    times: Vec<f32>,
}

static FRAMES: Mutex<Frames> = Mutex::new(Frames { last: None, times: Vec::new() });
/// Whether the figures are written, decided at the first frame: the
/// writer's thread is started then.
static ON: OnceLock<bool> = OnceLock::new();

fn on() -> bool {
    *ON.get_or_init(|| {
        let Some(path) = std::env::var_os("LARP_LIVE_STATS").filter(|v| !v.is_empty()).map(PathBuf::from) else {
            return false;
        };
        match std::thread::Builder::new().name("larp-live-stats".into()).spawn(move || write_loop(path)) {
            Ok(_) => true,
            Err(error) => {
                tracing::warn!(%error, "live stats: could not start the thread that writes them; the launcher shows none (said once)");
                false
            }
        }
    })
}

/// One of the title's frames reached the host's present.
pub(super) fn frame() {
    if !on() {
        return;
    }
    let now = Instant::now();
    let mut frames = FRAMES.lock().unwrap_or_else(|e| e.into_inner());
    if let Some(last) = frames.last.replace(now)
        && frames.times.len() < PENDING_MOST
    {
        frames.times.push(now.duration_since(last).as_secs_f32() * 1000.0);
    }
}

/// The frame figures of one write, from the frames of the last
/// [`LOWS_OVER`] (oldest first, each with when it ended).
#[derive(Debug, Clone, Copy, PartialEq)]
struct FrameFigures {
    /// Frames per second over the last [`RATE_OVER`]; 0 with none.
    fps: f32,
    /// Their mean and longest time, ms.
    mean_ms: f32,
    longest_ms: f32,
    /// The mean time of the slowest hundredth and thousandth over
    /// [`LOWS_OVER`], ms; `None` under 100 frames.
    lows_ms: Option<[f32; 2]>,
}

fn frame_figures(recent: &VecDeque<(Instant, f32)>, now: Instant) -> FrameFigures {
    let since = now.checked_sub(RATE_OVER);
    let (mut n, mut sum, mut longest) = (0u32, 0.0f32, 0.0f32);
    for &(at, ms) in recent.iter().rev() {
        if since.is_some_and(|since| at < since) {
            break;
        }
        (n, sum, longest) = (n + 1, sum + ms, longest.max(ms));
    }
    let lows_ms = super::frame_lows(recent.iter().map(|&(_, ms)| ms)).map(|[one, tenth, _]| [one, tenth]);
    FrameFigures {
        fps: if sum > 0.0 { n as f32 * 1000.0 / sum } else { 0.0 },
        mean_ms: if n > 0 { sum / n as f32 } else { 0.0 },
        longest_ms: longest,
        lows_ms,
    }
}

fn gb(bytes: u64) -> f64 {
    bytes as f64 / f64::from(1u32 << 30)
}

/// The file's text: the frame figures, then whatever of the rest can be
/// read now. A figure that cannot be read is left out, never written as 0.
fn write_text(text: &mut String, frames: &FrameFigures, shown_fps: Option<f64>, running: Duration) {
    text.clear();
    let _ = writeln!(text, "running_s={}", running.as_secs());
    let _ = writeln!(text, "fps={:.1}", frames.fps);
    let _ = writeln!(text, "frame_ms={:.2}", frames.mean_ms);
    let _ = writeln!(text, "longest_ms={:.1}", frames.longest_ms);
    if let Some([one, tenth]) = frames.lows_ms {
        let _ = writeln!(text, "low1_ms={one:.1}");
        let _ = writeln!(text, "low01_ms={tenth:.1}");
    }
    if let Some(shown) = shown_fps {
        let _ = writeln!(text, "shown_fps={shown:.1}");
    }
    let [busy, copied] = [&super::BUSY, &super::COPIED].map(|v| f32::from_bits(v.load(Ordering::Relaxed)));
    if !busy.is_nan() {
        let _ = writeln!(text, "gpu_busy={busy:.0}");
        let _ = writeln!(text, "copied_mb={copied:.0}");
    }
    if let Some((own, pc, busiest)) = super::cpu_percent() {
        let _ = writeln!(text, "cpu={own:.0}");
        let _ = writeln!(text, "cpu_pc={pc:.0}");
        if let Some(busiest) = busiest {
            let _ = writeln!(text, "cpu_thread={busiest:.0}");
        }
    }
    let _ = writeln!(text, "ram_gb={:.2}", gb(crate::host::private_resident()));
    if let Some(g) = crate::host::host().and_then(|h| h.video_memory_groups()) {
        let _ = writeln!(text, "vram_used_gb={:.2}", gb(g[0][1]));
        let _ = writeln!(text, "vram_budget_gb={:.2}", gb(g[0][0]));
        if let Some(target) = crate::cardmem::figures().map(|f| f.target()) {
            let _ = writeln!(text, "vram_target_gb={:.2}", gb(target));
        }
        let _ = writeln!(text, "shared_gb={:.2}", gb(g[1][1]));
    }
    let [made, loaded, making, waiting] = crate::pipeline::host_counts();
    let _ = writeln!(text, "pipelines={}", made + loaded);
    let _ = writeln!(text, "compiling={making}");
    let _ = writeln!(text, "queued={}", waiting.saturating_sub(making));
    if let Some([rw, rh, ow, oh]) = crate::dlss::dispatch_sizes() {
        let _ = writeln!(text, "render={rw}x{rh}");
        let _ = writeln!(text, "output={ow}x{oh}");
    }
}

fn write_loop(path: PathBuf) {
    let beside = path.with_extension("tmp");
    let started = Instant::now();
    let mut recent: VecDeque<(Instant, f32)> = VecDeque::new();
    let mut taken = Vec::new();
    let mut presents = (started, super::PRESENTS.load(Ordering::Relaxed));
    let mut text = String::new();
    let mut warned = false;
    loop {
        std::thread::sleep(EVERY);
        let now = Instant::now();
        {
            let mut frames = FRAMES.lock().unwrap_or_else(|e| e.into_inner());
            std::mem::swap(&mut frames.times, &mut taken);
        }
        // The frames came in over the last write's span; each is given the
        // time it ended by counting back from now.
        let mut at = now;
        let start = recent.len();
        for &ms in taken.iter().rev() {
            recent.push_back((at, ms));
            at = at.checked_sub(Duration::from_secs_f32(ms / 1000.0)).unwrap_or(at);
        }
        recent.make_contiguous()[start..].reverse();
        taken.clear();
        if let Some(since) = now.checked_sub(LOWS_OVER) {
            while recent.front().is_some_and(|&(at, _)| at < since) {
                recent.pop_front();
            }
        }
        let frames = frame_figures(&recent, now);
        // What the swap chain showed, frame generation's frames with the
        // title's, when it shows more than the title makes.
        let count = super::PRESENTS.load(Ordering::Relaxed);
        let span = now.duration_since(presents.0).as_secs_f64();
        let shown = (span > 0.0).then(|| (count - presents.1) as f64 / span).filter(|&s| s > f64::from(frames.fps) * 1.2);
        presents = (now, count);
        write_text(&mut text, &frames, shown, now.duration_since(started));
        let written = std::fs::write(&beside, text.as_bytes()).and_then(|()| std::fs::rename(&beside, &path));
        if let Err(error) = written
            && !warned
        {
            // The launcher may be reading the file at that moment; the next
            // write replaces it, so this is only said once.
            warned = true;
            tracing::warn!(%error, "live stats: could not write the file LARP_LIVE_STATS names; the launcher's figures may lag (said once)");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rate_and_times_come_from_the_last_second_and_lows_from_all() {
        let now = Instant::now() + Duration::from_secs(60);
        // 40 frames of 20 ms two seconds ago, then 50 frames of 10 ms and
        // 10 of 50 ms in the last second.
        let mut recent = VecDeque::new();
        let mut at = now - Duration::from_secs(3);
        for _ in 0..40 {
            at += Duration::from_millis(20);
            recent.push_back((at, 20.0));
        }
        at = now - Duration::from_millis(999);
        for i in 0..60 {
            let ms = if i % 6 == 5 { 50.0 } else { 10.0 };
            recent.push_back((at, ms));
            at += Duration::from_millis(16);
        }
        let f = frame_figures(&recent, now);
        assert_eq!(f.longest_ms, 50.0);
        assert!((f.mean_ms - (50.0 * 10.0 + 10.0 * 50.0) / 60.0).abs() < 1e-3, "{f:?}");
        assert!((f.fps - 60.0 * 1000.0 / 1000.0).abs() < 1e-3, "{f:?}");
        // 100 frames: the slowest hundredth is one frame, the longest.
        assert_eq!(f.lows_ms, Some([50.0, 50.0]));
    }

    #[test]
    fn no_frames_reads_as_zero_not_as_a_rate() {
        let f = frame_figures(&VecDeque::new(), Instant::now());
        assert_eq!((f.fps, f.mean_ms, f.longest_ms, f.lows_ms), (0.0, 0.0, 0.0, None));
    }
}
