//! Frame pacing: the title sets a frame interval and waits for each frame
//! to begin. Ours are clocks, one for each event kind, started together by
//! the first interval set and ticking once per interval; a missed blocking
//! wait starts its own kind's clock again from then (see
//! [`Clock::plan_with_rebase`]). The token is the frame number. Each event kind
//! (origin, vblank, flip) happens once per tick, so two waits for the same
//! kind never end on the same tick: the title polls the origin
//! with "token on time-out" (starting its next frame at once) and is paced
//! by a blocking wait for the flip before each present.
//!
//! shortcut: event offsets are ignored (every event is at the tick); tie
//! the clock to presentation if a title paces by them.
#![allow(clippy::not_unsafe_ptr_arg_deref)]

use std::sync::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};

use crate::object::{HRESULT, S_FALSE, S_OK, This};

/// What a wait returns when its time is up first.
const TIMEOUT: HRESULT = S_FALSE;
/// The frame-origin event: the one that starts frames and makes tokens.
const ORIGIN: u32 = 0;
/// Make the frame's token even if the wait times out (the title starts the
/// frame early).
const TOKEN_ON_TIMEOUT: u32 = 2;
const SIXTIETH: Duration = Duration::from_micros(16_667);
/// Final spin-wait margin before a frame-wait deadline (`1.5 ms`), absorbing
/// Windows `sleep()` timer overshoot (~0.5–1.5 ms) for smooth 30/40/60 FPS cap
/// frame pacing.
const SPIN_MARGIN: Duration = Duration::from_micros(1500);

/// Splits a wait duration into `(coarse_sleep, spin_tail)`: sleeps up to
/// [`SPIN_MARGIN`] before the deadline and spins the remaining tail.
fn sleep_spin_split(wait: Duration) -> (Duration, Duration) {
    if wait.is_zero() {
        return (Duration::ZERO, Duration::ZERO);
    }
    if wait > SPIN_MARGIN {
        (wait - SPIN_MARGIN, SPIN_MARGIN)
    } else {
        (Duration::ZERO, wait)
    }
}

/// Sleeps, then spins the last [`SPIN_MARGIN`], until `deadline`: how long
/// it blocked and how late it ended, measured against the deadline itself,
/// so a coarse sleep's overshoot is seen. Ported from VODKA (d6d5bbf).
fn wait_until(deadline: Instant, mut now: impl FnMut() -> Instant, sleep: impl FnOnce(Duration)) -> (Duration, Duration) {
    let began = now();
    let (coarse, _) = sleep_spin_split(deadline.saturating_duration_since(began));
    if !coarse.is_zero() {
        sleep(coarse);
    }
    let mut end = began;
    if end < deadline {
        end = now();
        while end < deadline {
            std::hint::spin_loop();
            end = now();
        }
    }
    (end.saturating_duration_since(began), end.saturating_duration_since(deadline))
}

/// The event kinds with a clock of their own (origin, vblank, flip; later
/// kinds share the last).
const KINDS: usize = 3;

/// One event kind's clock.
#[derive(Clone, Copy, Debug, PartialEq)]
struct Clock {
    start: Instant,
    /// The tick number at `start` (ticks go on across interval changes).
    first: u64,
}

/// The event clocks: they start together and share the interval.
struct Timer {
    interval: Duration,
    clocks: [Clock; KINDS],
}

impl Timer {
    fn new(start: Instant, interval: Duration, first: u64) -> Self {
        Self { interval, clocks: [Clock { start, first }; KINDS] }
    }
}

static CLOCK: Mutex<Option<Timer>> = Mutex::new(None);
static FRAME: AtomicU64 = AtomicU64::new(0);
/// Live `frame_rate` override from F10 (`larp_hle::settings::asking`, issue #219):
/// `(interval_us, until_frame)`. When the title commits a live `frame_rate` change,
/// its `frame_settings_apply_display_q` reads the previous value and calls
/// `SetFrameIntervalX` with the stale interval right before committing the new
/// block. Applying the new interval immediately and correcting any stale
/// `SetFrameIntervalX` during that commit window eliminates the 1-change lag.
static LIVE_OVERRIDE_US: AtomicU64 = AtomicU64::new(0);
static LIVE_OVERRIDE_UNTIL: AtomicU64 = AtomicU64::new(0);

/// Applies a live `frame_rate` cap from the layer's F10 settings menu immediately
/// and shields the clock against the title's stale `SetFrameIntervalX` calls
/// emitted during the same settings commit (#219).
pub fn apply_live_fps(fps: Option<u32>) {
    let Some(fps) = fps.filter(|&f| f > 0) else {
        LIVE_OVERRIDE_US.store(0, Ordering::Relaxed);
        LIVE_OVERRIDE_UNTIL.store(0, Ordering::Relaxed);
        return;
    };
    let interval = interval_of(fps);
    let until = FRAME.load(Ordering::Relaxed).saturating_add(4);
    LIVE_OVERRIDE_US.store(interval.as_micros() as u64, Ordering::Relaxed);
    LIVE_OVERRIDE_UNTIL.store(until, Ordering::Release);
    tracing::info!(fps, ?interval, "frame interval: applied live frame_rate setting");
    set_clock_interval(interval);
}

/// The interval of a cap of `fps` frames a second (> 0), rounded to the
/// nearest microsecond.
fn interval_of(fps: u32) -> Duration {
    Duration::from_micros((1_000_000u64 + u64::from(fps) / 2) / u64::from(fps))
}

fn set_clock_interval(interval: Duration) {
    // A new interval starts from now, after the last tick handed out.
    let first = LAST
        .iter()
        .map(|t| t.load(Ordering::Relaxed))
        .max()
        .unwrap_or(0);
    *clock() = Some(Timer::new(Instant::now(), interval, first));
}

fn effective_interval_us(asked_us: u32) -> Duration {
    let override_us = LIVE_OVERRIDE_US.load(Ordering::Relaxed);
    if override_us != 0 && FRAME.load(Ordering::Relaxed) <= LIVE_OVERRIDE_UNTIL.load(Ordering::Acquire) {
        return Duration::from_micros(override_us);
    }
    if override_us != 0 {
        LIVE_OVERRIDE_US.store(0, Ordering::Relaxed);
    }
    match asked_us {
        0 => SIXTIETH,
        us => Duration::from_micros(u64::from(us)),
    }
}

fn clock() -> std::sync::MutexGuard<'static, Option<Timer>> {
    CLOCK.lock().unwrap_or_else(|e| e.into_inner())
}

/// Device method: a frame every `length` microseconds. The period is how
/// many intervals a frame may take to reach the display (pipeline depth),
/// not part of the rate.
pub(crate) extern "system" fn set_interval(
    _: This,
    _output: This,
    length: u32,
    _period: u32,
    _flags: u32,
) -> HRESULT {
    let interval = effective_interval_us(length);
    tracing::info!(?interval, asked_us = length, "frame interval: asked by the title");
    set_clock_interval(interval);
    S_OK
}

/// Device method: events are scheduled at every tick.
pub(crate) extern "system" fn schedule(
    _: This,
    _kind: u32,
    _offset: u32,
    _list: *const u8,
    _flags: u32,
) -> HRESULT {
    S_OK
}

/// Frames begun so far (frame waits that ended).
pub fn current() -> u64 {
    FRAME.load(Ordering::Relaxed)
}

/// Per event kind (origin, vblank, flip and later kinds): the last tick a
/// wait for it ended on.
static LAST: [AtomicU64; KINDS] = [const { AtomicU64::new(0) }; KINDS];

/// Whether a missed blocking wait starts its kind's clock again
/// (`LARP_FLIP_REBASE`, on; `0` keeps the fixed grid). Ported from VODKA;
/// the switch is to be removed once the rebased clock has had a release.
fn flip_rebase() -> bool {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ON.get_or_init(|| larp_core::switch::default_on("LARP_FLIP_REBASE"))
}

/// One wait's answer: the tick it ends on, whether it is a poll (its time
/// is up before a tick can come), what it returns, when it ends (from its
/// clock's start) and how long it waits for that.
#[derive(Debug)]
struct Plan {
    tick: u64,
    poll: bool,
    hr: HRESULT,
    target: Duration,
    planned: Duration,
}

/// The wait `elapsed` after a clock's start (tick `first`), every
/// `interval`, the last wait for the kind having ended on `last`, with the
/// time-out `limit`. An event that has happened since the last wait ended
/// (a frame took longer than a tick) ends a wait that may block that long at
/// once, on the tick that passed: sleeping on to the next one cost 17 ms of
/// every 730 ms frame (one run: "2.0 frame waits sleeping 16.8 ms"). Polls
/// (a time-out shorter than a tick) answer as before. `None` on overflow.
/// Ported from VODKA (d6d5bbf), without its replay and catch-up switches.
fn plan(elapsed: Duration, interval: Duration, first: u64, last: u64, limit: Duration) -> Option<Plan> {
    let period = interval.as_nanos().max(1);
    let poll = limit < interval;
    let after = last.checked_add(1)?;
    let next = first.checked_add(u64::try_from(elapsed.as_nanos() / period).ok()?)?.checked_add(1)?.max(after);
    let at = u128::from(next - first).checked_mul(period)?;
    let remaining = at.saturating_sub(elapsed.as_nanos());
    let (tick, hr, planned) = if next > after && limit.as_nanos() >= remaining {
        (next - 1, S_OK, Duration::ZERO)
    } else if remaining > limit.as_nanos() {
        (next, TIMEOUT, limit)
    } else {
        (next, S_OK, Duration::from_nanos(u64::try_from(remaining).ok()?))
    };
    Some(Plan { tick, poll, hr, target: elapsed.checked_add(planned)?, planned })
}

impl Clock {
    /// [`plan`] on this clock at `now`. With `rebase`, a missed blocking wait
    /// (it ends at once on the tick that passed) starts the clock again from
    /// now, so the next tick is a whole interval away: on the fixed grid it
    /// could come at once, a short frame after the long one. Polls and
    /// time-outs never move it. Adapted from `recompdev/tequila` cbae3eddce
    /// (GPL-3.0) by VODKA (d6d5bbf).
    fn plan_with_rebase(&mut self, now: Instant, interval: Duration, last: u64, limit: Duration, rebase: bool) -> Plan {
        let elapsed = now.saturating_duration_since(self.start);
        let Some(p) = plan(elapsed, interval, self.first, last, limit) else {
            return Plan { tick: last, poll: limit < interval, hr: TIMEOUT, target: elapsed, planned: Duration::ZERO };
        };
        if rebase && !p.poll && p.hr == S_OK && p.planned.is_zero() {
            self.start = now;
            self.first = p.tick;
        }
        p
    }
}

/// Even pacing (`LARP_EVEN_PACE`, off; `1` turns it on). Below the cap a frame
/// begins as soon as the last ends, so its length is the work's: on a GTX 1660 at about 25
/// fps one frame took 25 ms and the next 45 (the change from one to the next: 95th
/// percentile 26-35 ms), which shows as judder at any rate. A frame that would begin sooner
/// than the steady length of the frames before it waits to it: the 45th percentile of the
/// last [`PACE_FRAMES`] frames' lengths, never under the clock's interval nor over
/// [`PACE_MOST`] (a slow scene is not held further). Long frames (a hitch) are above the
/// percentile and change nothing.
const PACE_FRAMES: usize = 32;
const PACE_MOST: Duration = Duration::from_micros(66_667);

struct Pace {
    last: Option<Instant>,
    lengths: [u32; PACE_FRAMES],
    n: usize,
    at: usize,
}

static PACE: Mutex<Pace> = Mutex::new(Pace { last: None, lengths: [0; PACE_FRAMES], n: 0, at: 0 });

fn even_pace_on() -> bool {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    // Off since 2026-12-20: on a GTX 1660 SUPER at about 17 FPS the game ran
    // smoother without the hold (as VODKA paces). Kept as a switch to compare;
    // to be removed with the next change of the frame clock.
    *ON.get_or_init(|| larp_core::switch::on("LARP_EVEN_PACE"))
}

/// The steady length of `lengths` (microseconds): its 45th percentile, a little under the
/// median, so the rate stays near what the card makes while the short frames are evened.
fn steady_length(lengths: &[u32]) -> u32 {
    let mut sorted = lengths.to_vec();
    sorted.sort_unstable();
    sorted[(sorted.len() * 45 / 100).min(sorted.len() - 1)]
}

/// How long the frame about to begin is held for an even pace (see [`PACE_FRAMES`]).
fn even_hold(interval: Duration) -> Duration {
    if !even_pace_on() {
        return Duration::ZERO;
    }
    let pace = PACE.lock().unwrap_or_else(|e| e.into_inner());
    let Some(last) = pace.last else { return Duration::ZERO };
    if pace.n < PACE_FRAMES / 2 {
        return Duration::ZERO;
    }
    let steady = Duration::from_micros(u64::from(steady_length(&pace.lengths[..pace.n])));
    let target = steady.clamp(interval, PACE_MOST.max(interval));
    target.saturating_sub(last.elapsed())
}

/// A frame began now: its predecessor's length joins the record.
fn frame_began() {
    let now = Instant::now();
    let mut pace = PACE.lock().unwrap_or_else(|e| e.into_inner());
    if let Some(last) = pace.last {
        let us = now.duration_since(last).as_micros().min(u128::from(u32::MAX)) as u32;
        // A pause (a load, the menu) is no frame of the scene's.
        if us < 1_000_000 {
            let at = pace.at;
            pace.lengths[at] = us;
            pace.at = (at + 1) % PACE_FRAMES;
            pace.n = (pace.n + 1).min(PACE_FRAMES);
        }
    }
    pace.last = Some(now);
}

/// Device method: blocks until the next tick (or the time-out); an origin
/// wait then hands out the new frame's token. Other events keep the token
/// the title passes. Ticks are absolute (start plus whole intervals), so
/// lateness never accumulates.
pub(crate) extern "system" fn wait(
    _: This,
    kind: u32,
    timeout_ms: u32,
    _list: *const u8,
    flags: u32,
    token: *mut u64,
) -> HRESULT {
    larp_tracy::title_thread_name("title: waits for frame events");
    let _zones = crate::submitzones::enter(crate::submitzones::Place::FrameWait);
    let origin = kind == ORIGIN;
    let limit = Duration::from_millis(u64::from(timeout_ms));
    let index = (kind as usize).min(KINDS - 1);
    let rebase = flip_rebase();
    let (start, interval, plan) = {
        let mut clock = clock();
        let now = Instant::now();
        let timer = clock.get_or_insert_with(|| Timer::new(now, SIXTIETH, 0));
        let interval = timer.interval;
        let previous = LAST[index].load(Ordering::Relaxed);
        let c = &mut timer.clocks[index];
        // The start before a rebase: `target` is measured from it.
        (c.start, interval, c.plan_with_rebase(now, interval, previous, limit, rebase))
    };
    let Plan { tick, poll, mut hr, mut target, planned } = plan;
    let _timed = crate::framewaits::call(if poll {
        crate::framewaits::Call::EventPoll
    } else {
        crate::framewaits::Call::EventWait
    });
    // An even pace (`even_hold`, off by default): a blocking origin wait holds a
    // frame that would begin sooner than the frames before it.
    let mut wait = planned;
    if origin && !poll && hr == S_OK {
        let hold = even_hold(interval);
        if hold > wait && hold <= limit {
            target += hold - wait;
            wait = hold;
        }
    }
    let blocked = if wait.is_zero() {
        Duration::ZERO
    } else if let Some(deadline) = start.checked_add(target) {
        wait_until(deadline, Instant::now, std::thread::sleep).0
    } else {
        hr = TIMEOUT;
        Duration::ZERO
    };
    if hr == S_OK {
        LAST[index].fetch_max(tick, Ordering::Relaxed);
    }
    let wait_us = blocked.as_micros() as u64;
    crate::framewaits::slept(wait_us);
    crate::host::note_hitch_us(crate::host::HITCH_FRAME_WAIT, wait_us);
    #[cfg(feature = "diagnostics")]
    {
        use crate::copystat::{C, add};
        add(C::PaceWaits, 1);
        add(C::PaceUs, wait_us);
    }
    // A frame begun on a time-out takes no tick: its flip still does.
    if origin && (hr == S_OK || flags & TOKEN_ON_TIMEOUT != 0) {
        if hr == S_OK {
            frame_began();
        }
        // Tokens count frames (consecutive), not ticks.
        let frame = FRAME.fetch_add(1, Ordering::Relaxed) + 1;
        // The title's frame as it begins one: the origin event's new token.
        larp_tracy::frame_mark_named!("title frame (origin event)");
        crate::host::tick();
        crate::cardmem::pressure_tick(frame);
        crate::stall::start();
        crate::reflex::submit_begin();
        if !token.is_null() {
            // SAFETY: checked non-null; the title passes its token.
            unsafe { token.write(frame) };
        }
    }
    #[cfg(feature = "diagnostics")]
    tracing::trace!(
        kind,
        timeout_ms,
        flags,
        hr,
        tick,
        planned_us = planned.as_micros() as u64,
        blocked_us = wait_us,
        frame = current(),
        "frame wait: returned"
    );
    hr
}

/// Device method: no statistics are kept, so none are returned.
pub(crate) extern "system" fn statistics(
    _: This,
    _token: u64,
    _kinds: u32,
    count: *mut u32,
    _out: *mut u8,
) -> HRESULT {
    if !count.is_null() {
        // SAFETY: checked non-null.
        unsafe { count.write(0) };
    }
    S_OK
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sleep_spin_split_keeps_zero_overhead_and_caps_spin_tail_at_1500us() {
        assert_eq!(sleep_spin_split(Duration::ZERO), (Duration::ZERO, Duration::ZERO));
        assert_eq!(
            sleep_spin_split(Duration::from_micros(500)),
            (Duration::ZERO, Duration::from_micros(500))
        );
        assert_eq!(
            sleep_spin_split(Duration::from_micros(1500)),
            (Duration::ZERO, Duration::from_micros(1500))
        );
        assert_eq!(
            sleep_spin_split(Duration::from_micros(1501)),
            (Duration::from_micros(1), Duration::from_micros(1500))
        );
        assert_eq!(
            sleep_spin_split(SIXTIETH),
            (Duration::from_micros(16_667 - 1500), Duration::from_micros(1500))
        );

    }

    // Ported from VODKA (d6d5bbf), without its replay and catch-up cases.
    #[test]
    fn deadlines_survive_preemption_and_coarse_overshoot() {
        let epoch = Instant::now();
        let us = Duration::from_micros;
        for (limit, delay, blocked, hr) in [
            (16000, 0, 8000, S_OK), (16000, 2000, 6000, S_OK), (16000, 6900, 1100, S_OK),
            (16000, 10000, 0, S_OK), (3000, 1000, 2000, TIMEOUT), (3000, 9000, 0, TIMEOUT),
            (8000, 0, 8000, S_OK),
        ] {
            let p = plan(us(8000), us(16000), 0, 0, us(limit)).unwrap();
            assert_eq!(p.hr, hr);
            let now = std::cell::Cell::new(epoch + us(8000 + delay));
            let (actual, late) = wait_until(epoch + p.target, || {
                let t = now.get();
                now.set(t + us(1));
                t
            }, |d| now.set(now.get() + d));
            assert_eq!(actual, us(blocked));
            assert_eq!(late, us(delay).saturating_sub(p.planned));
        }
        let time = std::cell::Cell::new(epoch);
        assert_eq!(wait_until(epoch + us(8000), || time.get(), |d| time.set(epoch + d + us(2000))), (us(8500), us(500)));
    }

    #[test]
    fn polls_and_missed_ticks() {
        let ms = Duration::from_millis;
        let check = |t, last, limit| {
            let p = plan(ms(t), ms(10), 0, last, ms(limit)).unwrap();
            (p.tick, p.hr, p.poll, p.planned)
        };
        assert_eq!(check(19, 0, 0), (2, TIMEOUT, true, ms(0)));
        assert_eq!(check(19, 0, 1), (1, S_OK, true, ms(0)));
        assert_eq!(check(97, 0, 10), (9, S_OK, false, ms(0)));
        assert_eq!(check(1, 2, 10), (3, TIMEOUT, false, ms(10)));
        assert_eq!(check(1, 2, 29), (3, S_OK, false, ms(29)));
        assert!(plan(ms(1), ms(1), u64::MAX, 0, ms(1)).is_none());
        assert!(plan(ms(1), ms(1), 0, u64::MAX, ms(1)).is_none());
    }

    #[test]
    fn missed_blocking_wait_rebases_clock_without_short_catchup_frame() {
        let start = Instant::now();
        let interval = interval_of(30);
        let mut c = Clock { start, first: 0 };
        let late = start + Duration::from_millis(77);
        let p = c.plan_with_rebase(late, interval, 0, interval, true);
        assert_eq!((p.tick, p.hr, p.planned), (2, S_OK, Duration::ZERO));
        assert_eq!((c.start, c.first), (late, 2));
        let p = c.plan_with_rebase(late + Duration::from_millis(10), interval, p.tick, interval, true);
        assert_eq!((p.tick, p.hr, p.planned), (3, S_OK, Duration::from_micros(23_333)));
        assert_eq!(c.start + p.target, late + interval);
    }

    #[test]
    fn below_cap_every_late_frame_still_returns_immediately() {
        let start = Instant::now();
        let interval = interval_of(30);
        let mut c = Clock { start, first: 0 };
        for tick in 1..=100 {
            let now = start + Duration::from_millis(40 * tick);
            let p = c.plan_with_rebase(now, interval, tick - 1, interval, true);
            assert_eq!((p.tick, p.hr, p.planned), (tick, S_OK, Duration::ZERO));
            assert_eq!((c.start, c.first), (now, tick));
        }
    }

    #[test]
    fn poll_and_timeout_never_rebase_clock() {
        let start = Instant::now();
        let ms = Duration::from_millis;
        let mut c = Clock { start, first: 5 };
        for (elapsed, last, limit, expected) in [
            (19, 5, 1, (6, S_OK, true, ms(0))),
            (19, 5, 0, (7, TIMEOUT, true, ms(0))),
            (1, 7, 10, (8, TIMEOUT, false, ms(10))),
        ] {
            let p = c.plan_with_rebase(start + ms(elapsed), ms(10), last, ms(limit), true);
            assert_eq!((p.tick, p.hr, p.poll, p.planned), expected);
            assert_eq!((c.start, c.first), (start, 5));
        }
    }

    #[test]
    fn rebase_disabled_preserves_fixed_grid_catchup() {
        let start = Instant::now();
        let interval = interval_of(30);
        let mut c = Clock { start, first: 0 };
        let p = c.plan_with_rebase(start + Duration::from_millis(77), interval, 0, interval, false);
        assert_eq!((p.tick, p.hr, p.planned), (2, S_OK, Duration::ZERO));
        let p = c.plan_with_rebase(start + Duration::from_millis(87), interval, p.tick, interval, false);
        assert_eq!((p.tick, p.hr, p.planned), (3, S_OK, Duration::from_micros(12_999)));
        assert_eq!(p.target, interval * 3);
        assert_eq!((c.start, c.first), (start, 0));
    }

    #[test]
    fn rebasing_flip_does_not_shift_the_other_clocks() {
        let start = Instant::now();
        let late = start + Duration::from_millis(20);
        let mut timer = Timer::new(start, SIXTIETH, 0);
        let p = timer.clocks[2].plan_with_rebase(late, SIXTIETH, 0, SIXTIETH, true);
        assert_eq!((p.tick, timer.clocks[2].start, timer.clocks[2].first), (1, late, 1));
        for kind in [ORIGIN as usize, 1] {
            let other = &mut timer.clocks[kind];
            assert_eq!((other.start, other.first), (start, 0));
            let p = other.plan_with_rebase(late, SIXTIETH, 1, SIXTIETH, true);
            assert_eq!(other.start + p.target, start + SIXTIETH * 2);
        }
        assert_eq!(timer.clocks[2].start, late);
    }

    #[test]
    fn caps_stay_on_the_original_phase() {
        for hz in [30, 40, 60, 120, 240] {
            let interval = interval_of(hz);
            for i in 0..500 {
                let p = plan(interval * i + Duration::from_micros(300), interval, 12, 12 + u64::from(i), interval).unwrap();
                assert_eq!((p.hr, p.target, p.tick), (S_OK, interval * (i + 1), 13 + u64::from(i)));
            }
        }
    }

    #[test]
    fn live_fps_override_absorbs_stale_title_set_interval_during_commit() {
        let saved_frame = FRAME.load(Ordering::Relaxed);
        FRAME.store(100, Ordering::Relaxed);

        // Live 30 -> 60 change: stale 33.333ms from the title during commit is overridden to 16.667ms.
        apply_live_fps(Some(60));
        assert_eq!(effective_interval_us(33_333), Duration::from_micros(16_667));
        // Live 60 -> 30 change: stale 16.667ms is overridden to 33.333ms.
        apply_live_fps(Some(30));
        assert_eq!(effective_interval_us(16_667), Duration::from_micros(33_333));
        // Once the commit window passes, the title's own SetFrameIntervalX takes effect normally.
        FRAME.store(105, Ordering::Relaxed);
        assert_eq!(effective_interval_us(25_000), Duration::from_micros(25_000));

        apply_live_fps(None);
        FRAME.store(saved_frame, Ordering::Relaxed);
    }
}

#[cfg(test)]
mod even_pace_tests {
    #[test]
    fn the_steady_length_sits_under_the_median_and_ignores_a_hitch() {
        let v: Vec<u32> = (0..32).map(|i| 20_000 + i * 1_000).collect();
        assert_eq!(super::steady_length(&v), 34_000);
        let hitch: Vec<u32> = (0..32).map(|i| if i == 5 { 900_000 } else { 35_000 }).collect();
        assert_eq!(super::steady_length(&hitch), 35_000);
    }
}
