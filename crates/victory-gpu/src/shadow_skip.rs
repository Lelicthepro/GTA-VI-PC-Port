//! "Sem sombra" (phase 2, change 12, 2026-11-29): draws into a depth target
//! with no colour target, where that depth target was never seen bound with
//! colour targets and is a large one ([`min_size`] texels on a side or more,
//! or an array): shadow maps and the like, left out.
//!
//! On this PC (RX 6600, Ryzen 5 5600G) the frame is the CPU's: each draw
//! costs the title's recording threads ~30 us in `State::bind` and the
//! send thread its share, and the fps falls with the number of draws
//! (2,200 draws 17 fps, 11,000 draws 7 fps). Shadow passes draw the scene
//! again from each light. What a skipped pass leaves in its target is its
//! clear (or what the target held): lit everywhere, or dark, depending on the
//! title's depth convention for it.
//!
//! The picture's own depth target is seen with the G-buffer's colour targets,
//! so its depth-only passes (prepass, stencil marks) are kept; so are small
//! depth-only targets (downsampled depth, made with a draw or two a frame).
//!
//! `VICTORY_SKIP_SHADOWS=1` starts with it on; F6 turns it on and off while
//! playing (with one of our windows in front). In every build the meter's
//! line counts the draws it would leave out (on or off), so a release log
//! tells their share too. `VICTORY_SKIP_SHADOWS_MIN=<texels>` (1024 unless
//! set, 64 at least): the size from which a depth-only target is left out.

use std::cell::Cell;
use std::sync::OnceLock;
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering::Relaxed};

use windows_sys::Win32::UI::Input::KeyboardAndMouse::{GetAsyncKeyState, VK_F6};
use windows_sys::Win32::UI::WindowsAndMessaging::{GetForegroundWindow, GetWindowThreadProcessId};

/// Whether the draws are left out now.
fn on() -> &'static AtomicBool {
    static ON: OnceLock<AtomicBool> = OnceLock::new();
    ON.get_or_init(|| {
        let on = crate::switch::on("VICTORY_SKIP_SHADOWS");
        tracing::info!(
            on,
            min_size = min_size(),
            "sem sombra: depth-only draws into large depth targets never bound with colour targets (shadow maps) \
             are left out while on (VICTORY_SKIP_SHADOWS=1 starts with it on; F6 turns it on and off)"
        );
        AtomicBool::new(on)
    })
}

/// Whether the draws are left out now ([`on`]).
pub(crate) fn skipping() -> bool {
    on().load(Relaxed)
}

/// The least width or height of a depth-only target that is left out.
fn min_size() -> u64 {
    static MIN: OnceLock<u64> = OnceLock::new();
    *MIN.get_or_init(|| {
        std::env::var("VICTORY_SKIP_SHADOWS_MIN")
            .ok()
            .and_then(|v| v.trim().parse::<u64>().ok())
            .map_or(1024, |m| m.max(64))
    })
}

/// Depth targets (the title's resources) seen bound with colour targets: an
/// open table that only grows; past three quarters full every depth target
/// counts as seen (nothing more is left out).
const SLOTS: usize = 4096;
static WITH_COLOUR: [AtomicUsize; SLOTS] = [const { AtomicUsize::new(0) }; SLOTS];
static NOTED: AtomicUsize = AtomicUsize::new(0);

fn first_slot(at: usize) -> usize {
    ((at as u64 >> 4).wrapping_mul(0x9e37_79b9_7f4a_7c15) >> 52) as usize & (SLOTS - 1)
}

fn note_with_colour(at: usize) {
    let mut i = first_slot(at);
    for _ in 0..SLOTS {
        let slot = &WITH_COLOUR[i];
        match slot.load(Relaxed) {
            v if v == at => return,
            0 => match slot.compare_exchange(0, at, Relaxed, Relaxed) {
                Ok(_) => {
                    NOTED.fetch_add(1, Relaxed);
                    return;
                }
                Err(v) if v == at => return,
                Err(_) => {}
            },
            _ => {}
        }
        i = (i + 1) & (SLOTS - 1);
    }
}

fn seen_with_colour(at: usize) -> bool {
    if NOTED.load(Relaxed) > SLOTS / 4 * 3 {
        return true;
    }
    let mut i = first_slot(at);
    for _ in 0..SLOTS {
        match WITH_COLOUR[i].load(Relaxed) {
            v if v == at => return true,
            0 => return false,
            _ => {}
        }
        i = (i + 1) & (SLOTS - 1);
    }
    true
}

/// Whether `depth` (a title resource) is large enough to be left out.
fn large(depth: usize) -> bool {
    let Some(texture) = crate::resource::host_resource(depth as crate::object::This) else {
        return false;
    };
    // SAFETY: a live resource of ours.
    let d = unsafe { texture.GetDesc() };
    let min = min_size();
    d.Width >= min || u64::from(d.Height) >= min || d.DepthOrArraySize > 1
}

/// For `State::set_targets`: whether draws with these targets are ones this
/// leaves out (whether or not it is on now). `colour`: some colour target is
/// bound; `depth`: the depth target (0: none). `last`: the state's own
/// remembered (depth, large) pair, so the size is asked once per target.
pub(crate) fn candidate(colour: bool, depth: usize, last: &mut (usize, bool)) -> bool {
    if depth == 0 {
        return false;
    }
    if colour {
        note_with_colour(depth);
        return false;
    }
    if seen_with_colour(depth) {
        return false;
    }
    if last.0 != depth {
        *last = (depth, large(depth));
    }
    last.1
}

/// Draws that are candidates, and of them left out, since the meter's last
/// line; kept per thread and handed over every 256.
static COUNTS: [AtomicU64; 2] = [const { AtomicU64::new(0) }; 2];

thread_local! {
    static MINE: Cell<[u32; 2]> = const { Cell::new([0; 2]) };
}

/// A candidate draw; true if it is to be left out.
pub(crate) fn draw() -> bool {
    let skip = skipping();
    MINE.with(|m| {
        let mut n = m.get();
        n[0] += 1;
        n[1] += u32::from(skip);
        if n[0] >= 256 {
            COUNTS[0].fetch_add(u64::from(n[0]), Relaxed);
            COUNTS[1].fetch_add(u64::from(n[1]), Relaxed);
            n = [0; 2];
        }
        m.set(n);
    });
    skip
}

/// F6 pressed since the last call, with one of our windows in front: turns
/// it on or off. Once a frame, from the present.
pub(crate) fn key() {
    static DOWN: AtomicBool = AtomicBool::new(false);
    // SAFETY: a plain query.
    let down = unsafe { GetAsyncKeyState(i32::from(VK_F6)) } < 0;
    if DOWN.swap(down, Relaxed) || !down {
        return;
    }
    let mut process = 0;
    // SAFETY: plain queries; room for the answer.
    unsafe { GetWindowThreadProcessId(GetForegroundWindow(), &mut process) };
    if process != std::process::id() {
        return;
    }
    let now = !on().fetch_xor(true, Relaxed);
    tracing::info!(on = now, frame = crate::frame::current(), "sem sombra turned {} with F6", if now { "on" } else { "off" });
}

/// The meter's line: candidate draws per frame and how many of them were left
/// out, over the frames since its last line (it comes every few of the
/// meter's seconds, so its own count: run 022454 divided by one second's).
pub(crate) fn line(_meter_frames: f64) {
    static LAST: AtomicU64 = AtomicU64::new(0);
    let now = crate::frame::current();
    let frames = now.saturating_sub(LAST.swap(now, Relaxed)) as f64;
    let [all, skipped] = [0, 1].map(|i| COUNTS[i].swap(0, Relaxed));
    tracing::info!(
        "sem sombra ({}): {:.0} depth-only draws a frame into large targets never bound with colour (shadow maps), {:.0} of them left out; {} depth targets seen with colour",
        if skipping() { "on" } else { "off" },
        all as f64 / frames.max(1.0),
        skipped as f64 / frames.max(1.0),
        NOTED.load(Relaxed)
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A depth target seen with colour stays seen; others are not.
    #[test]
    fn seen_once_seen_always() {
        let a = 0x7ff0_1234_5670;
        let b = 0x7ff0_1234_5680;
        assert!(!seen_with_colour(a));
        note_with_colour(a);
        note_with_colour(a);
        assert!(seen_with_colour(a));
        assert!(!seen_with_colour(b));
        let mut last = (0, false);
        assert!(!candidate(true, b, &mut last));
        assert!(seen_with_colour(b));
        assert!(!candidate(false, b, &mut last));
        assert!(!candidate(false, 0, &mut last));
    }
}
