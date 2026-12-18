//! Panels of text the layer draws over the frame it presents: the settings
//! menu (`larp_hle::settings`) in the middle, the performance panel
//! ([`perf`]) in the top left corner, and the pipelines' progress
//! (`crate::pipeline`) in the middle of the top, each shown and hidden on
//! its own.
//! Drawn on the host side, at the output size, after the title's frame is
//! copied into the swap chain's buffer.
//!
//! A panel is opaque. It is drawn into pixels on the processor once per
//! change of its content, into an upload buffer of its own, and each
//! present while it shows copies that buffer into the back buffer
//! (`CopyTextureRegion`), on either path a picture reaches the swap chain
//! by (`Host::present`, and frame generation's own presents). With none
//! shown, the present reads one flag and nothing else is done; nothing runs
//! on the recording threads. The performance panel is rasterized and
//! uploaded by its own worker, so a present only records the copy.

mod font;
pub mod perf;

use std::sync::{Mutex, OnceLock};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};

/// The colour of a span of text.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Tone {
    Heading,
    Text,
    Dim,
    /// A value as it stands.
    Value,
    /// A value fixed elsewhere (by the environment).
    Fixed,
    /// "Takes effect at once".
    Now,
    /// "Takes effect at the next start".
    Later,
    /// A colour of its own (the performance panel's memory pools).
    Rgb([u8; 3]),
    /// The theme's gradient across the span, a colour for each character
    /// (the accent in a theme without one).
    Brand,
}

/// What a row is, which sets its height and its background.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Band {
    Plain,
    /// The panel's title row.
    Title,
    /// The row the cursor is on.
    Selected,
    /// A thin row with a line across.
    Rule,
    /// A bar graph across the row, oldest bar first, the newest against
    /// the right margin: each bar's height (255 the row's) and colour.
    /// Its spans are not drawn.
    Bars(Vec<(u8, Tone)>),
    /// A row of two lines' height whose first span is drawn at twice the
    /// size (each of its characters takes two columns); the other spans
    /// stand on its baseline.
    Head,
    /// A thin bar across the row, `thick` pixels high before scaling, a
    /// pixel below the row's top: a dim track, the parts laid on it from
    /// the left (each's length in 65,535ths of the track, and its colour),
    /// and a light mark across the row's height at `mark` (the same
    /// scale). The row is three pixels higher than the bar. Its spans are
    /// not drawn. With `sweep`, the parts are drawn in the theme's gradient
    /// along the track instead of their colours.
    Meter { parts: Vec<(u16, [u8; 3])>, mark: Option<u16>, thick: u8, sweep: bool },
    /// A heading between groups of rows: its spans, then a line in the
    /// theme's gradient from after the last of them to the right margin,
    /// fading as it goes.
    Section,
    /// A progress bar of segments in the theme's gradient, `done` of it
    /// (65,535ths) lit, the lit ones with a light top edge and the one at
    /// the front brighter; the rest dim. Its spans are not drawn.
    Progress { done: u16 },
}

/// Text at a column of the panel's grid.
#[derive(Debug, Clone, PartialEq)]
pub struct Span {
    pub column: u16,
    pub text: String,
    pub tone: Tone,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Row {
    pub band: Band,
    pub spans: Vec<Span>,
}

/// A panel: rows of spans on a grid `columns` characters wide (what is
/// past the edge is cut).
#[derive(Debug, Clone, PartialEq)]
pub struct Panel {
    pub columns: u16,
    pub rows: Vec<Row>,
}

/// A place a panel is drawn at, each with a panel of its own: the middle
/// of the output (the menu's, [`show`]), its top left corner
/// ([`show_in_corner`]) and the middle of its top ([`show_at_top`]).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Place {
    Middle = 0,
    Corner = 1,
    Top = 2,
}

const PLACES: [Place; 3] = [Place::Middle, Place::Corner, Place::Top];

/// A place's panel: whether it shows, and the panel with its number (one
/// more at each show, over all places).
struct Slot {
    shown: AtomicBool,
    panel: Mutex<Option<(u64, Panel)>>,
}

static SLOTS: [Slot; 3] = [const { Slot { shown: AtomicBool::new(false), panel: Mutex::new(None) } }; 3];
/// Whether any panel shows: the one thing the present reads while none does.
static SHOWN: AtomicBool = AtomicBool::new(false);
/// Held while a place's flag and [`SHOWN`] change together, so that one
/// place hiding does not clear [`SHOWN`] while the other is being shown.
static CHANGING: Mutex<()> = Mutex::new(());
static NUMBER: AtomicU64 = AtomicU64::new(0);

fn put(place: Place, panel: Panel) {
    let slot = &SLOTS[place as usize];
    let number = NUMBER.fetch_add(1, Ordering::Relaxed) + 1;
    *slot.panel.lock().unwrap_or_else(|e| e.into_inner()) = Some((number, panel));
    mark_shown(place);
}

fn mark_shown(place: Place) {
    let slot = &SLOTS[place as usize];
    let _changing = CHANGING.lock().unwrap_or_else(|e| e.into_inner());
    slot.shown.store(true, Ordering::Release);
    SHOWN.store(true, Ordering::Release);
}

fn take_away(place: Place) {
    let _changing = CHANGING.lock().unwrap_or_else(|e| e.into_inner());
    SLOTS[place as usize].shown.store(false, Ordering::Release);
    SHOWN.store(SLOTS.iter().any(|s| s.shown.load(Ordering::Acquire)), Ordering::Release);
}

/// Shows `panel` in the middle from the next present on, in place of the
/// one shown there.
pub fn show(panel: Panel) {
    put(Place::Middle, panel);
}

/// Shows no panel in the middle from the next present on.
pub fn hide() {
    take_away(Place::Middle);
}

/// Shows `panel` in the top left corner from the next present on, in place
/// of the one shown there.
pub(crate) fn show_in_corner(panel: Panel) {
    put(Place::Corner, panel);
}

/// Shows no panel in the corner from the next present on.
pub(crate) fn hide_corner() {
    take_away(Place::Corner);
}

/// Shows `panel` in the middle of the top from the next present on, in
/// place of the one shown there.
pub(crate) fn show_at_top(panel: Panel) {
    put(Place::Top, panel);
}

/// Shows no panel at the top from the next present on.
pub(crate) fn hide_top() {
    take_away(Place::Top);
}

/// Whether a panel is to be drawn.
pub(crate) fn shown() -> bool {
    SHOWN.load(Ordering::Acquire)
}

/// A cell of the grid before scaling: the smoothed glyph (10 x 18) and a
/// pixel of space on either side and below it.
const CELL_W: u32 = 12;
const GLYPH_H: u32 = 18;
/// Rows' heights before scaling, and the panel's margin.
const ROW_H: u32 = 26;
const TITLE_H: u32 = 34;
const RULE_H: u32 = 12;
const SECTION_H: u32 = 20;
/// A progress row's segments: their width, the gap after each, their
/// height, and the row's height.
const SEGMENT_W: u32 = 7;
const SEGMENT_GAP: u32 = 2;
const SEGMENT_H: u32 = 10;
const PROGRESS_H: u32 = 16;
const MARGIN: u32 = 20;

/// How a panel is drawn: the scale of its pixels, and its spacing before
/// scaling.
#[derive(Debug, Clone, Copy, PartialEq)]
struct Look {
    /// Pixels of the picture for one before scaling; need not be whole.
    scale: f32,
    /// Around the rows, and between the panel's sides and its text.
    margin: u32,
    /// A plain row's height.
    row: u32,
    /// A line around the panel.
    border: bool,
    /// The in-game look of the corner and top panels ([`OverlayPalette::HUD`]): no line
    /// around, a bar in the gradient down the left edge, and a title row filled with the
    /// gradient, its text dark.
    hud: bool,
}

impl Look {
    /// The settings menu's, at a whole scale.
    fn menu(scale: u32) -> Look {
        Look { scale: scale as f32, margin: MARGIN, row: ROW_H, border: true, hud: false }
    }

    /// The corner and top banner panels (F9 and the pipelines' progress): closer set, in
    /// the in-game look ([`Look::hud`]).
    fn corner(scale: f32) -> Look {
        Look { scale, margin: 12, row: 22, border: false, hud: true }
    }

    /// A length before scaling, in the picture's pixels.
    fn px(&self, v: u32) -> u32 {
        (v as f32 * self.scale).round() as u32
    }
}

/// Theme palette for all in-game overlays (F9 performance HUD, F10 settings
/// menu, and pipeline compilation banner). The default, **Scarlett16**, is the
/// player package's terminal app's (`distro/Scarlett16/bin/ui.ps1`): deep
/// navy with a blue, violet, pink and orange gradient. The older presets
/// and single colours are picked with `LARP_OVERLAY_THEME`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct OverlayPalette {
    bg: [u8; 3],
    bg_elevated: [u8; 3],
    surface: [u8; 3],
    surface_hover: [u8; 3],
    border: [u8; 3],
    border_strong: [u8; 3],
    fg: [u8; 3],
    fg_muted: [u8; 3],
    fg_subtle: [u8; 3],
    accent: [u8; 3],
    ok: [u8; 3],
    warn: [u8; 3],
    danger: [u8; 3],
    /// The gradient's stops, left to right (borders, the selected row,
    /// graphs, bars and [`Tone::Brand`] text); `None` draws those in the
    /// accent and the borders' colour.
    sweep: Option<[[u8; 3]; 4]>,
}

fn blend(a: [u8; 3], b: [u8; 3], t: f32) -> [u8; 3] {
    std::array::from_fn(|i| (f32::from(a[i]) + (f32::from(b[i]) - f32::from(a[i])) * t).round().clamp(0.0, 255.0) as u8)
}

fn parse_hex_rgb(value: &str) -> Option<[u8; 3]> {
    let hex = value.trim().strip_prefix('#').unwrap_or(value.trim());
    if hex.len() != 6 {
        return None;
    }
    let r = u8::from_str_radix(&hex[0..2], 16).ok()?;
    let g = u8::from_str_radix(&hex[2..4], 16).ok()?;
    let b = u8::from_str_radix(&hex[4..6], 16).ok()?;
    Some([r, g, b])
}

impl OverlayPalette {
    /// The default: the terminal app's colours.
    const SCARLETT16: Self = Self {
        bg: [0x0a, 0x0e, 0x22],
        bg_elevated: [0x11, 0x17, 0x35],
        surface: [0x16, 0x1e, 0x44],
        surface_hover: [0x23, 0x30, 0x6a],
        border: [0x23, 0x30, 0x6a],
        border_strong: [0x3a, 0x4a, 0x8f],
        fg: [0xff, 0xff, 0xff],
        fg_muted: [0x8a, 0x93, 0xbe],
        fg_subtle: [0x4a, 0x53, 0x84],
        accent: [0x40, 0xc4, 0xff],
        ok: [0x40, 0xe0, 0xa0],
        warn: [0xff, 0xc4, 0x4d],
        danger: [0xff, 0x4e, 0x70],
        sweep: Some([[0x2f, 0x7d, 0xff], [0x84, 0x54, 0xff], [0xff, 0x42, 0xa0], [0xff, 0x9c, 0x3e]]),
    };

    /// The in-game panels' (F9, the pipelines' progress) when no theme is picked: the
    /// terminal app's colours (`distro/Scarlett16/bin/ui.ps1`), deep plum with violet,
    /// purple, crimson and scarlet. The settings menu keeps [`Self::SCARLETT16`].
    const HUD: Self = Self {
        bg: [0x12, 0x04, 0x0c],
        bg_elevated: [0x1e, 0x07, 0x18],
        surface: [0x2a, 0x0a, 0x22],
        surface_hover: [0x3a, 0x0f, 0x3e],
        border: [0x3a, 0x0f, 0x3e],
        border_strong: [0x5a, 0x34, 0x56],
        fg: [0xff, 0xff, 0xff],
        fg_muted: [0xb0, 0x8a, 0xa8],
        fg_subtle: [0x5a, 0x34, 0x56],
        accent: [0xf6, 0xe8, 0xf0],
        ok: [0x40, 0xe0, 0xa0],
        warn: [0xff, 0xc4, 0x4d],
        danger: [0xff, 0x4e, 0x70],
        sweep: Some([[0x7a, 0x2c, 0xf5], [0xb0, 0x1f, 0xc4], [0xf0, 0x1f, 0x5a], [0xff, 0x3b, 0x2f]]),
    };

    /// The dark text on a [`Look::hud`] title row's gradient.
    const TITLE_INK: [u8; 3] = [0x12, 0x04, 0x0c];

    // Black and green.
    const EMBER: Self = Self {
        bg: [0x0a, 0x0c, 0x0a],
        bg_elevated: [0x10, 0x14, 0x10],
        surface: [0x16, 0x1c, 0x17],
        surface_hover: [0x1e, 0x26, 0x1f],
        border: [0x23, 0x2b, 0x24],
        border_strong: [0x35, 0x44, 0x3a],
        fg: [0xee, 0xf5, 0xf0],
        fg_muted: [0x96, 0xa8, 0x9b],
        fg_subtle: [0x62, 0x73, 0x66],
        accent: [0x22, 0xc5, 0x5e],
        ok: [0x4a, 0xde, 0x80],
        warn: [0xfb, 0xbf, 0x24],
        danger: [0xf8, 0x71, 0x71],
        sweep: None,
    };

    const OBSIDIAN: Self = Self {
        bg: [0x0c, 0x0c, 0x0c],
        bg_elevated: [0x12, 0x12, 0x12],
        surface: [0x18, 0x18, 0x18],
        surface_hover: [0x22, 0x22, 0x22],
        border: [0x26, 0x26, 0x26],
        border_strong: [0x3e, 0x3e, 0x3e],
        fg: [0xf2, 0xf2, 0xf2],
        fg_muted: [0xa3, 0xa3, 0xa3],
        fg_subtle: [0x6e, 0x6e, 0x6e],
        accent: [0xf5, 0xf5, 0xf5],
        ok: [0x7f, 0xa6, 0x8a],
        warn: [0xbf, 0xa0, 0x6c],
        danger: [0xbf, 0x75, 0x75],
        sweep: None,
    };

    const PAPER: Self = Self {
        bg: [0xf7, 0xf6, 0xf3],
        bg_elevated: [0xfd, 0xfd, 0xfc],
        surface: [0xef, 0xed, 0xe8],
        surface_hover: [0xe5, 0xe2, 0xdb],
        border: [0xde, 0xdb, 0xd4],
        border_strong: [0xb5, 0xb0, 0xa6],
        fg: [0x14, 0x14, 0x13],
        fg_muted: [0x52, 0x50, 0x4c],
        fg_subtle: [0x82, 0x7f, 0x78],
        accent: [0x14, 0x14, 0x13],
        ok: [0x3f, 0x6b, 0x4b],
        warn: [0x8f, 0x6c, 0x2e],
        danger: [0x94, 0x3d, 0x3d],
        sweep: None,
    };

    const ZINC: Self = Self {
        bg: [0x18, 0x18, 0x1b],
        bg_elevated: [0x1f, 0x1f, 0x23],
        surface: [0x27, 0x27, 0x2c],
        surface_hover: [0x31, 0x31, 0x38],
        border: [0x32, 0x32, 0x3a],
        border_strong: [0x4d, 0x4d, 0x59],
        fg: [0xf4, 0xf4, 0xf6],
        fg_muted: [0xa1, 0xa1, 0xaa],
        fg_subtle: [0x71, 0x71, 0x7a],
        accent: [0xf4, 0xf4, 0xf6],
        ok: [0x7e, 0xa6, 0x8d],
        warn: [0xc2, 0xa4, 0x6e],
        danger: [0xc2, 0x78, 0x7c],
        sweep: None,
    };

    const CHALK: Self = Self {
        bg: [0xe6, 0xe6, 0xe4],
        bg_elevated: [0xf0, 0xf0, 0xee],
        surface: [0xdc, 0xdc, 0xd9],
        surface_hover: [0xd0, 0xd0, 0xcc],
        border: [0xc4, 0xc4, 0xc0],
        border_strong: [0x92, 0x92, 0x8d],
        fg: [0x17, 0x17, 0x17],
        fg_muted: [0x4a, 0x4a, 0x48],
        fg_subtle: [0x72, 0x72, 0x6f],
        accent: [0x1a, 0x1a, 0x1a],
        ok: [0x38, 0x61, 0x44],
        warn: [0x87, 0x64, 0x28],
        danger: [0x8c, 0x38, 0x38],
        sweep: None,
    };

    const INK: Self = Self {
        bg: [0x00, 0x00, 0x00],
        bg_elevated: [0x08, 0x08, 0x08],
        surface: [0x11, 0x11, 0x11],
        surface_hover: [0x1d, 0x1d, 0x1d],
        border: [0x2c, 0x2c, 0x2c],
        border_strong: [0x68, 0x68, 0x68],
        fg: [0xff, 0xff, 0xff],
        fg_muted: [0xc2, 0xc2, 0xc2],
        fg_subtle: [0x80, 0x80, 0x80],
        accent: [0xff, 0xff, 0xff],
        ok: [0xff, 0xff, 0xff],
        warn: [0xb8, 0xb8, 0xb8],
        danger: [0xff, 0xff, 0xff],
        sweep: None,
    };

    fn from_preset(name: &str) -> Option<Self> {
        match name.trim().to_ascii_lowercase().as_str() {
            "scarlett16" => Some(Self::SCARLETT16),
            "ember" => Some(Self::EMBER),
            "obsidian" => Some(Self::OBSIDIAN),
            "paper" => Some(Self::PAPER),
            "zinc" => Some(Self::ZINC),
            "chalk" => Some(Self::CHALK),
            "ink" => Some(Self::INK),
            _ => None,
        }
    }

    fn parse(spec: &str) -> Self {
        let mut p = Self::SCARLETT16;
        for part in spec.split(';').map(str::trim).filter(|s| !s.is_empty()) {
            if let Some((key, val)) = part.split_once('=') {
                if key.eq_ignore_ascii_case("preset") {
                    if let Some(preset) = Self::from_preset(val) {
                        p = preset;
                    }
                    continue;
                }
                let Some(rgb) = parse_hex_rgb(val) else { continue };
                match key.trim().to_ascii_lowercase().as_str() {
                    "bg" => p.bg = rgb,
                    "bg-elevated" => p.bg_elevated = rgb,
                    "surface" => p.surface = rgb,
                    "surface-hover" => p.surface_hover = rgb,
                    "border" => p.border = rgb,
                    "border-strong" => p.border_strong = rgb,
                    "fg" => p.fg = rgb,
                    "fg-muted" => p.fg_muted = rgb,
                    "fg-subtle" => p.fg_subtle = rgb,
                    "accent" => p.accent = rgb,
                    "ok" => p.ok = rgb,
                    "warn" => p.warn = rgb,
                    "danger" => p.danger = rgb,
                    _ => {}
                }
            } else if let Some(preset) = Self::from_preset(part) {
                p = preset;
            }
        }
        p
    }

    fn selected_band(&self) -> [u8; 3] {
        blend(self.surface, self.accent, 0.20)
    }

    /// The gradient at `t` (0 its left end, 1 its right); the accent in a
    /// theme without one.
    fn sweep_at(&self, t: f32) -> [u8; 3] {
        let Some(stops) = self.sweep else { return self.accent };
        let at = t.clamp(0.0, 1.0) * (stops.len() - 1) as f32;
        let i = (at as usize).min(stops.len() - 2);
        blend(stops[i], stops[i + 1], at - i as f32)
    }

    /// A line's colour at `t` along it: the gradient, or the strong
    /// border colour in a theme without one.
    fn line_at(&self, t: f32) -> [u8; 3] {
        if self.sweep.is_some() { self.sweep_at(t) } else { self.border_strong }
    }

    fn text(&self) -> [u8; 3] {
        blend(self.fg, self.fg_muted, 0.12)
    }
}

fn palette() -> &'static OverlayPalette {
    palettes().0
}

/// The settings menu's palette and the in-game panels': `LARP_OVERLAY_THEME` for both
/// when it is set, else [`OverlayPalette::SCARLETT16`] and [`OverlayPalette::HUD`].
fn palettes() -> (&'static OverlayPalette, &'static OverlayPalette) {
    static PALETTES: OnceLock<(OverlayPalette, OverlayPalette)> = OnceLock::new();
    let (menu, hud) = PALETTES.get_or_init(|| {
        match std::env::var("LARP_OVERLAY_THEME").ok().filter(|s| !s.trim().is_empty()) {
            Some(s) => {
                let theme = OverlayPalette::parse(&s);
                (theme, theme)
            }
            None => (OverlayPalette::SCARLETT16, OverlayPalette::HUD),
        }
    });
    (menu, hud)
}

/// The palette `look` draws with.
fn palette_of(look: &Look) -> &'static OverlayPalette {
    let (menu, hud) = palettes();
    if look.hud { hud } else { menu }
}

pub(crate) fn ok_rgb() -> [u8; 3] {
    palette().ok
}

pub(crate) fn free_rgb() -> [u8; 3] {
    palette().border_strong
}

pub(crate) fn other_rgb() -> [u8; 3] {
    palette().fg_subtle
}

pub(crate) fn unnamed_rgb() -> [u8; 3] {
    palette().surface_hover
}

fn tone(p: &OverlayPalette, t: Tone) -> [u8; 3] {
    match t {
        Tone::Heading => p.fg,
        Tone::Text => p.text(),
        Tone::Dim => p.fg_muted,
        Tone::Value => p.accent,
        Tone::Fixed => p.warn,
        Tone::Now => p.ok,
        Tone::Later => p.warn,
        Tone::Rgb(colour) => colour,
        Tone::Brand => p.accent,
    }
}

fn row_height(band: &Band, look: &Look) -> u32 {
    match band {
        // As high as the menu's always was (34), closer in the corner's.
        Band::Title => look.row + TITLE_H - ROW_H,
        Band::Rule => RULE_H,
        Band::Section => SECTION_H,
        Band::Progress { .. } => PROGRESS_H,
        Band::Bars(_) | Band::Head => 2 * look.row,
        Band::Meter { thick, .. } => u32::from(*thick) + 3,
        Band::Plain | Band::Selected => look.row,
    }
}

/// Where the first row starts before scaling: a title row against the
/// border (against the top edge in the in-game look), any other a margin below it.
fn top(panel: &Panel, look: &Look) -> u32 {
    match panel.rows.first() {
        Some(r) if r.band == Band::Title => u32::from(!look.hud),
        _ => look.margin,
    }
}

/// The panel's size in pixels before scaling.
fn size(panel: &Panel, look: &Look) -> (u32, u32) {
    let width = 2 * look.margin + u32::from(panel.columns) * CELL_W;
    let height = top(panel, look) + look.margin + panel.rows.iter().map(|r| row_height(&r.band, look)).sum::<u32>();
    (width, height)
}

/// The largest whole scale at which the menu's panel fits the output, from
/// one for each 1080 rows of it; 0 if it does not fit at 1.
fn scale(panel: &Panel, width: u32, height: u32) -> u32 {
    let (w, h) = size(panel, &Look::menu(1));
    let mut s = (height / 1080).max(1);
    while s > 0 && (w * s > width || h * s > height) {
        s -= 1;
    }
    s
}

/// A panel drawn: `width` x `height` pixels, RGB, rows top to bottom.
pub(crate) struct Picture {
    pub(crate) width: u32,
    pub(crate) height: u32,
    pub(crate) pixels: Vec<[u8; 3]>,
}

/// Draws `panel` as `look` has it. An edge is its place before scaling
/// times the look's scale, rounded to a pixel. A glyph's pixels are laid
/// over the picture by how much of each of the picture's they cover, so
/// text keeps its shape at a scale that is not whole; at a whole scale
/// every pixel is covered wholly or not at all.
fn raster(panel: &Panel, look: Look) -> Picture {
    let p = palette_of(&look);
    let (w, h) = size(panel, &look);
    let px = |v: u32| look.px(v);
    let (width, height) = (px(w).max(1), px(h).max(1));
    let one = px(1).max(1);
    // The background warms from the top towards the bottom, as the
    // terminal app's does.
    let bottom = match p.sweep {
        Some(stops) => blend(p.bg, stops[2], 0.07),
        None => p.bg,
    };
    let mut pixels = Vec::with_capacity((width * height) as usize);
    for y in 0..height {
        pixels.extend(std::iter::repeat_n(blend(p.bg, bottom, y as f32 / height as f32), width as usize));
    }
    let mut fill = |x0: u32, y0: u32, x1: u32, y1: u32, colour: [u8; 3]| {
        let (x0, x1) = (x0.min(width), x1.min(width));
        for y in y0..y1.min(height) {
            let row = (y * width) as usize;
            if x0 < x1 {
                pixels[row + x0 as usize..row + x1 as usize].fill(colour);
            }
        }
    };
    if look.border {
        // The gradient runs left to right, leaning with the height.
        let along = |x: u32, y: u32| p.line_at(0.8 * x as f32 / width as f32 + 0.2 * y as f32 / height as f32);
        for x in 0..width {
            fill(x, 0, x + 1, one, along(x, 0));
            fill(x, height - one, x + 1, height, along(x, height));
        }
        for y in 0..height {
            fill(0, y, one, y + 1, along(0, y));
            fill(width - one, y, width, y + 1, along(width, y));
        }
    }
    let mut y = top(panel, &look);
    // Text, drawn once the bands are down: column, top before scaling, the
    // glyphs' size (1, or 2 for a head row's first span), text, colour.
    let mut texts: Vec<(u32, u32, u32, &str, Tone, bool)> = Vec::new();
    for row in &panel.rows {
        let rh = row_height(&row.band, &look);
        let (y0, y1) = (px(y), px(y + rh));
        match &row.band {
            Band::Title if look.hud => {
                // The gradient across, dimmed a little at the bottom edge.
                for x in 0..width {
                    let colour = p.sweep_at(x as f32 / width as f32);
                    fill(x, y0, x + 1, y1, colour);
                    fill(x, y1.saturating_sub(one), x + 1, y1, blend(colour, p.bg, 0.35));
                }
            }
            Band::Title => {
                fill(one, y0, width - one, y1, p.bg_elevated);
                for x in one..width - one {
                    fill(x, y1.saturating_sub(one), x + 1, y1, blend(p.border, p.line_at(x as f32 / width as f32), 0.7));
                }
            }
            Band::Selected => {
                // As the terminal app's menu: the gradient under the row,
                // dimmed so its text reads, and a bright edge at its left.
                let left = px(look.margin / 2);
                let right = width.saturating_sub(left);
                for x in left..right {
                    let t = (x - left) as f32 / (right - left).max(1) as f32;
                    let colour = if p.sweep.is_some() { blend(p.surface, p.sweep_at(t * 0.67), 0.55) } else { p.selected_band() };
                    fill(x, y0, x + 1, y1, colour);
                }
                let edge = match p.sweep {
                    Some(stops) => stops[3],
                    None => p.accent,
                };
                fill(left, y0, left + px(3).max(1), y1, edge);
            }
            Band::Rule => {
                let line = px(y + rh / 2);
                let (left, right) = (px(look.margin), width - px(look.margin));
                for x in left..right {
                    // Strongest in the middle, fading into the border's
                    // colour at the ends.
                    let t = (x - left) as f32 / (right - left).max(1) as f32;
                    let strength = if p.sweep.is_some() { 0.6 * (1.0 - (2.0 * t - 1.0).powi(2)) } else { 0.0 };
                    fill(x, line, x + 1, line + one, blend(p.border, p.sweep_at(t), strength));
                }
            }
            Band::Bars(bars) => {
                // A baseline, and the bars standing on it in slots of three
                // (two of bar, one of gap) before scaling.
                let (left, right) = (look.margin, w - look.margin);
                let base = y + rh - 1;
                fill(px(left), px(base), px(right), y1, p.border);
                let shown = bars.len().min(((right - left) / 3) as usize);
                let mut x = right - shown as u32 * 3;
                for &(tall, tone_of) in &bars[bars.len() - shown..] {
                    let bar = (u32::from(tall) * (rh - 2) / 255).max(u32::from(tall > 0));
                    match tone_of {
                        // Bars of the value tone are lit in the gradient up
                        // their height, blue at the baseline, warmer towards
                        // the top of the row.
                        Tone::Value if p.sweep.is_some() => {
                            for at in px(base - bar)..px(base) {
                                let up = (px(base) - at) as f32 / px(rh - 2).max(1) as f32;
                                fill(px(x), at, px(x + 2), at + 1, p.sweep_at(up * 0.9));
                            }
                        }
                        other => fill(px(x), px(base - bar), px(x + 2), px(base), tone(p, other)),
                    }
                    x += 3;
                }
                y += rh;
                continue;
            }
            Band::Meter { parts, mark, thick, sweep } => {
                let (left, right) = (px(look.margin), px(w - look.margin));
                let (top, bottom) = (px(y + 1), px(y + 1 + u32::from(*thick)));
                let bottom = bottom.max(top + 1);
                fill(left, top, right, bottom, p.surface);
                let along = |at: u64| left + (at * u64::from(right - left) / u64::from(u16::MAX)) as u32;
                let mut at = 0u64;
                for &(len, colour) in parts {
                    let next = (at + u64::from(len)).min(u64::from(u16::MAX));
                    if *sweep {
                        for x in along(at)..along(next) {
                            fill(x, top, x + 1, bottom, p.sweep_at((x - left) as f32 / (right - left).max(1) as f32));
                        }
                    } else {
                        fill(along(at), top, along(next), bottom, colour);
                    }
                    at = next;
                }
                if let Some(mark) = mark {
                    let x = along(u64::from(*mark)).min(right - one);
                    fill(x, y0, x + one, y1, p.fg);
                }
                y += rh;
                continue;
            }
            Band::Section => {
                let end = row.spans.iter().map(|s| u32::from(s.column) + s.text.chars().count() as u32).max().unwrap_or(0);
                let (left, right) = (px(look.margin + (end + 1) * CELL_W), px(w - look.margin));
                let line = px(y + rh / 2 + 1);
                for x in left..right {
                    let t = (x - left) as f32 / (right - left).max(1) as f32;
                    let colour = if p.sweep.is_some() { blend(p.sweep_at(t * 0.6), p.bg, t * 0.85) } else { p.border };
                    fill(x, line, x + 1, line + one, colour);
                }
            }
            Band::Progress { done } => {
                let (left, right) = (look.margin, w - look.margin);
                let slot = SEGMENT_W + SEGMENT_GAP;
                let count = ((right - left + SEGMENT_GAP) / slot).max(1);
                // The segments share the track evenly; what is left over
                // goes to the gaps' ends at the right.
                let lit = f64::from(*done) / f64::from(u16::MAX) * f64::from(count);
                let (top, bottom) = (y + (PROGRESS_H - SEGMENT_H) / 2, y + (PROGRESS_H + SEGMENT_H) / 2);
                let dim = blend(p.surface, p.border, 0.5);
                for n in 0..count {
                    let x0 = left + n * slot;
                    let x1 = x0 + SEGMENT_W;
                    let colour = p.sweep_at((n as f32 + 0.5) / count as f32);
                    let part = (lit - f64::from(n)).clamp(0.0, 1.0);
                    fill(px(x0), px(top), px(x1), px(bottom), dim);
                    if part > 0.0 {
                        let front = part < 1.0 || (f64::from(n + 1) >= lit && lit < f64::from(count));
                        let body = if front { blend(colour, [0xff; 3], 0.3) } else { colour };
                        let x_end = px(x0) + ((px(x1) - px(x0)) as f64 * part).round() as u32;
                        fill(px(x0), px(top), x_end, px(bottom), body);
                        fill(px(x0), px(top), x_end, px(top) + one, blend(body, [0xff; 3], 0.45));
                    }
                }
                y += rh;
                continue;
            }
            Band::Plain | Band::Head => {}
        }
        // Glyphs sit in the middle of their row. In a head row the first
        // span's are twice the size and the others stand on its baseline (a
        // glyph's is 14 of its 18 rows down).
        let head = row.band == Band::Head;
        let first = y + rh.saturating_sub(GLYPH_H * if head { 2 } else { 1 }) / 2;
        for (n, span) in row.spans.iter().enumerate() {
            let (big, at) = match (head, n) {
                (true, 0) => (2, first),
                (true, _) => (1, first + 14),
                (false, _) => (1, first),
            };
            texts.push((u32::from(span.column), at, big, span.text.as_str(), span.tone, look.hud && row.band == Band::Title));
        }
        y += rh;
    }
    if look.hud {
        // The bar down the left edge, in the gradient from the top.
        let bar = px(3).max(1);
        for y in 0..height {
            fill(0, y, bar, y + 1, p.sweep_at(y as f32 / height.max(1) as f32));
        }
    }
    if look.border {
        let stripe = px(2).max(1);
        for x in one..width.saturating_sub(one) {
            fill(x, one, x + 1, (one + stripe).min(height), p.sweep_at(x as f32 / width as f32));
        }
    }
    for (column, top, big, text, tone_of, on_title) in texts {
        let last = text.chars().count().saturating_sub(1).max(1) as f32;
        let span_column = column;
        for (i, c) in text.chars().enumerate() {
            let colour = match tone_of {
                _ if on_title => OverlayPalette::TITLE_INK,
                Tone::Brand => p.sweep_at(i as f32 / last),
                other => tone(p, other),
            };
            // In the in-game look a gradient span runs smoothly across its glyphs, not a
            // colour a character: the span's extent in pixels.
            let smooth = (look.hud && tone_of == Tone::Brand && !on_title).then(|| {
                let start = px(look.margin + span_column * CELL_W);
                let end = px(look.margin + (span_column + (last as u32 + 1) * big) * CELL_W);
                (start, end.saturating_sub(start).max(1))
            });
            let column = column + i as u32 * big;
            if column + big > u32::from(panel.columns) {
                break;
            }
            if c == ' ' {
                continue;
            }
            let glyph = font::glyph(c);
            let left = look.margin + column * CELL_W + big;
            // The picture's pixels for one of the glyph's.
            let k = look.scale * big as f32;
            let (x0, y0) = (px(left), px(top));
            let x1 = px(left + glyph[0].len() as u32 * big).min(width);
            let y1 = px(top + GLYPH_H * big).min(height);
            for y in y0..y1 {
                let (v0, v1) = ((y - y0) as f32 / k, (y + 1 - y0) as f32 / k);
                for x in x0..x1 {
                    let (u0, u1) = ((x - x0) as f32 / k, (x + 1 - x0) as f32 / k);
                    let mut cover = 0.0f32;
                    for gy in (v0 as usize)..glyph.len().min(v1.ceil() as usize) {
                        let tall = v1.min(gy as f32 + 1.0) - v0.max(gy as f32);
                        for gx in (u0 as usize)..glyph[gy].len().min(u1.ceil() as usize) {
                            if glyph[gy][gx] {
                                cover += tall * (u1.min(gx as f32 + 1.0) - u0.max(gx as f32));
                            }
                        }
                    }
                    let cover = (cover / ((u1 - u0) * (v1 - v0))).clamp(0.0, 1.0);
                    let colour = match smooth {
                        Some((start, span)) => p.sweep_at(x.saturating_sub(start) as f32 / span as f32),
                        None => colour,
                    };
                    if cover > 0.0 {
                        let at = (y * width + x) as usize;
                        let under = pixels[at];
                        pixels[at] = std::array::from_fn(|n| {
                            (f32::from(under[n]) + (f32::from(colour[n]) - f32::from(under[n])) * cover).round() as u8
                        });
                    }
                }
            }
        }
    }
    Picture {
        width,
        height,
        pixels,
    }
}

/// How a back buffer's texel is laid out.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Texel {
    Rgba8,
    Bgra8,
    Rgb10a2,
    /// Four half floats; the colours are made linear.
    Rgba16f,
}

impl Texel {
    pub(crate) fn bytes(self) -> usize {
        if self == Texel::Rgba16f { 8 } else { 4 }
    }
}

/// An f32 in [0, 1] as an IEEE half (normal values and zero only).
fn half(v: f32) -> u16 {
    if v <= 0.0 {
        return 0;
    }
    let bits = v.to_bits();
    let exp = ((bits >> 23) & 0xFF) as i32 - 127 + 15;
    if exp <= 0 {
        return 0;
    }
    ((exp as u16) << 10) | ((bits >> 13) & 0x3FF) as u16
}

/// Writes `picture` into `to`, rows `pitch` bytes apart, as `texel`s.
/// The colours are display values: stored as they are in the eight- and
/// ten-bit formats (which the title's frame fills with display values),
/// made linear for the float one.
///
/// # Safety
/// `to` must be writable for `pitch * picture.height` bytes, and `pitch`
/// at least `picture.width * texel.bytes()`.
pub(crate) unsafe fn encode(picture: &Picture, texel: Texel, to: *mut u8, pitch: usize) {
    let pq = (texel == Texel::Rgb10a2 && crate::hdr::hdr_active()).then(crate::hdr::paper_white);
    let mut pq_cache: std::collections::HashMap<[u8; 3], u32> = std::collections::HashMap::new();
    let linear = |v: u8| {
        let c = f32::from(v) / 255.0;
        if c <= 0.04045 {
            c / 12.92
        } else {
            ((c + 0.055) / 1.055).powf(2.4)
        }
    };
    for y in 0..picture.height as usize {
        let row = &picture.pixels[y * picture.width as usize..(y + 1) * picture.width as usize];
        // SAFETY: inside the caller's rows.
        let out = unsafe { to.add(y * pitch) };
        for (x, &[r, g, b]) in row.iter().enumerate() {
            // SAFETY: as above; `x` is below the width.
            unsafe {
                match texel {
                    Texel::Rgba8 => out
                        .add(4 * x)
                        .cast::<[u8; 4]>()
                        .write_unaligned([r, g, b, 255]),
                    Texel::Bgra8 => out
                        .add(4 * x)
                        .cast::<[u8; 4]>()
                        .write_unaligned([b, g, r, 255]),
                    Texel::Rgb10a2 => {
                        let ten = |v: u8| u32::from(v) * 1023 / 255;
                        let v = match pq {
                            Some(white) => *pq_cache
                                .entry([r, g, b])
                                .or_insert_with(|| crate::hdr::pq_word([r, g, b], white)),
                            None => ten(r) | ten(g) << 10 | ten(b) << 20 | 3 << 30,
                        };
                        out.add(4 * x).cast::<u32>().write_unaligned(v);
                    }
                    Texel::Rgba16f => {
                        let v = [half(linear(r)), half(linear(g)), half(linear(b)), half(1.0)];
                        out.add(8 * x).cast::<[u16; 4]>().write_unaligned(v);
                    }
                }
            }
        }
    }
}

/// The panel to draw at `place`: its number, its picture and the look it
/// was drawn with (`look_of` gives it, or none if the panel does not fit),
/// unless it is the one numbered `drawn`. Drawn outside the place's lock,
/// which [`show`] takes.
fn picture(place: Place, drawn: u64, look_of: impl FnOnce(&Panel) -> Option<Look>) -> Option<(u64, Picture, Look)> {
    let (number, panel) = {
        let panel = SLOTS[place as usize].panel.lock().unwrap_or_else(|e| e.into_inner());
        let (number, panel) = panel.as_ref()?;
        if *number == drawn {
            return None;
        }
        (*number, panel.clone())
    };
    let look = look_of(&panel)?;
    Some((number, raster(&panel, look), look))
}

pub(crate) use copy::record;
use copy::{CornerOutput, Prepared, prepare_corner};

/// The copy of the drawn panel into the back buffer (D3D12).
mod copy {
    use std::sync::Mutex;

    use windows::Win32::Graphics::Direct3D12::*;
    use windows::Win32::Graphics::Dxgi::Common::*;

    use super::{Look, PLACES, Panel, Picture, Place, SLOTS, Texel, encode, perf, picture, raster, scale, size};

    /// A place's drawn panel: an upload buffer laid out as a texture of the
    /// back buffer's format, for one output, and the number of the panel in
    /// it. A changed panel is drawn into a new buffer; the one before lives
    /// on with the lists that copy from it.
    struct Drawn {
        output: (u32, u32, i32),
        panel: Option<Prepared>,
        number: u64,
    }

    pub(super) type CornerOutput = (u32, u32, DXGI_FORMAT);

    #[derive(Clone)]
    pub(super) struct Prepared {
        buffer: ID3D12Resource,
        footprint: D3D12_PLACED_SUBRESOURCE_FOOTPRINT,
        inset: u32,
    }

    /// Between the corner's panel and the output's edges, before scaling.
    const CORNER_INSET: u32 = 16;

    /// The scale the corner's panel is drawn at: the monitor's scale for
    /// text (its DPI over 96) times how much the picture is stretched into
    /// the window, so that the panel is as large on the screen as the
    /// system's setting asks of text. At 96 DPI it is 3/4: the font's lines
    /// are 18 pixels, a little above the system's own text. In eighths, so
    /// that the panel's edges fall the same from one drawing to the next.
    fn corner_scale(back_height: u32) -> f32 {
        const AT_96_DPI: f32 = 0.75;
        let (dpi, client_height) = crate::host::shown_dpi().unwrap_or((96, back_height));
        let stretch = if client_height > 0 { back_height as f32 / client_height as f32 } else { 1.0 };
        ((dpi as f32 / 96.0 * AT_96_DPI * stretch * 8.0).round() / 8.0).clamp(0.5, 4.0)
    }

    static DRAWN: [Mutex<Option<Drawn>>; 3] = [const { Mutex::new(None) }; 3];

    fn texel(format: DXGI_FORMAT) -> Option<Texel> {
        Some(match format {
            DXGI_FORMAT_R8G8B8A8_UNORM => Texel::Rgba8,
            DXGI_FORMAT_B8G8R8A8_UNORM => Texel::Bgra8,
            DXGI_FORMAT_R10G10B10A2_UNORM => Texel::Rgb10a2,
            DXGI_FORMAT_R16G16B16A16_FLOAT => Texel::Rgba16f,
            _ => return None,
        })
    }

    fn corner_look(panel: &Panel, width: u32, height: u32) -> Option<Look> {
        let look = Look::corner(corner_scale(height));
        let (w, h) = size(panel, &look);
        (look.px(w + 2 * CORNER_INSET) <= width && look.px(h + 2 * CORNER_INSET) <= height).then_some(look)
    }

    fn prepare(
        host: &crate::host::Host,
        picture: &Picture,
        format: DXGI_FORMAT,
        texel: Texel,
        inset: u32,
    ) -> Option<Prepared> {
        let pitch = (u64::from(picture.width) * texel.bytes() as u64)
            .next_multiple_of(u64::from(D3D12_TEXTURE_DATA_PITCH_ALIGNMENT));
        let (buffer, data) = host.upload_buffer(crate::hostmem::Pool::Upload, pitch * u64::from(picture.height))?;
        let footprint = D3D12_PLACED_SUBRESOURCE_FOOTPRINT {
            Offset: 0,
            Footprint: D3D12_SUBRESOURCE_FOOTPRINT {
                Format: format,
                Width: picture.width,
                Height: picture.height,
                Depth: 1,
                RowPitch: pitch as u32,
            },
        };
        // SAFETY: the new mapped buffer holds pitch bytes for each row.
        unsafe { encode(picture, texel, data, pitch as usize) };
        Some(Prepared { buffer, footprint, inset })
    }

    pub(super) fn prepare_corner(panel: &Panel, (width, height, format): CornerOutput) -> Option<Prepared> {
        let host = crate::host::host()?;
        let look = corner_look(panel, width, height)?;
        let picture = raster(panel, look);
        prepare(host, &picture, format, texel(format)?, look.px(CORNER_INSET))
    }

    /// Records into `list` the copies of the panels shown into `back` (in
    /// the copy-destination state, `width` x `height` of `format`), drawing
    /// a panel first if it changed. Returns the buffers copied from, which
    /// the caller keeps until the list has run; `None` if nothing was
    /// recorded.
    pub(crate) fn record(
        host: &crate::host::Host,
        list: &ID3D12GraphicsCommandList,
        back: &ID3D12Resource,
        format: DXGI_FORMAT,
        width: u32,
        height: u32,
    ) -> Option<Vec<ID3D12Resource>> {
        let texel = texel(format)?;
        let buffers: Vec<ID3D12Resource> = PLACES
            .iter()
            .filter(|&&place| SLOTS[place as usize].shown.load(std::sync::atomic::Ordering::Acquire))
            .filter_map(|&place| record_one(host, list, back, format, texel, width, height, place))
            .collect();
        (!buffers.is_empty()).then_some(buffers)
    }

    /// [`record`] for the panel at `place`.
    #[allow(clippy::too_many_arguments)]
    fn record_one(
        host: &crate::host::Host,
        list: &ID3D12GraphicsCommandList,
        back: &ID3D12Resource,
        format: DXGI_FORMAT,
        texel: Texel,
        width: u32,
        height: u32,
        place: Place,
    ) -> Option<ID3D12Resource> {
        if place == Place::Corner && perf::off_present() {
            let ready = perf::drawn((width, height, format))?;
            return record_prepared(list, back, width, height, place, &ready);
        }
        let mut drawn = DRAWN[place as usize].lock().unwrap_or_else(|e| e.into_inner());
        let output = (width, height, format.0);
        if drawn.as_ref().is_some_and(|d| d.output != output) {
            *drawn = None;
        }
        let d = drawn.get_or_insert_with(|| Drawn { output, panel: None, number: 0 });
        let look_of = |panel: &Panel| match place {
            Place::Middle => {
                let s = scale(panel, width, height);
                (s > 0).then(|| Look::menu(s))
            }
            Place::Corner | Place::Top => corner_look(panel, width, height),
        };
        if let Some((number, picture, look)) = picture(place, d.number, look_of) {
            let inset = if place == Place::Middle { 0 } else { look.px(CORNER_INSET) };
            d.panel = Some(prepare(host, &picture, format, texel, inset)?);
            d.number = number;
        }
        record_prepared(list, back, width, height, place, d.panel.as_ref()?)
    }

    fn record_prepared(
        list: &ID3D12GraphicsCommandList,
        back: &ID3D12Resource,
        width: u32,
        height: u32,
        place: Place,
        panel: &Prepared,
    ) -> Option<ID3D12Resource> {
        let Prepared { buffer, footprint, inset } = panel;
        let inset = *inset;
        let f = footprint.Footprint;
        if f.Width + inset > width || f.Height + inset > height {
            return None;
        }
        let (x, y) = match place {
            Place::Middle => ((width - f.Width) / 2, (height - f.Height) / 2),
            Place::Corner => (inset, inset),
            Place::Top => ((width - f.Width) / 2, inset),
        };
        let from = D3D12_TEXTURE_COPY_LOCATION {
            // SAFETY: a borrowed pointer the location never releases.
            pResource: unsafe { std::mem::transmute_copy(buffer) },
            Type: D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT,
            Anonymous: D3D12_TEXTURE_COPY_LOCATION_0 { PlacedFootprint: *footprint },
        };
        let to = D3D12_TEXTURE_COPY_LOCATION {
            // SAFETY: as above.
            pResource: unsafe { std::mem::transmute_copy(back) },
            Type: D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX,
            Anonymous: D3D12_TEXTURE_COPY_LOCATION_0 { SubresourceIndex: 0 },
        };
        // SAFETY: an open list; the back buffer is a copy destination and
        // holds the footprint at (x, y); the caller keeps the buffer until
        // the list has run.
        unsafe { list.CopyTextureRegion(&to, x, y, 0, &from, None) };
        Some(buffer.clone())
    }
}

#[cfg(test)]
mod theme_tests {
    use super::OverlayPalette;

    #[test]
    fn overlay_palette_parses_presets_and_token_overrides() {
        assert_eq!(OverlayPalette::parse("ember"), OverlayPalette::EMBER);
        assert_eq!(OverlayPalette::parse("paper"), OverlayPalette::PAPER);
        assert_eq!(OverlayPalette::parse("ink"), OverlayPalette::INK);
        assert_eq!(OverlayPalette::parse("unknown"), OverlayPalette::SCARLETT16);
        assert_eq!(OverlayPalette::parse("scarlett16"), OverlayPalette::SCARLETT16);

        let custom = OverlayPalette::parse("obsidian;accent=#ff5500;bg=#101010;ok=#00ff88");
        assert_eq!(custom.bg, [0x10, 0x10, 0x10]);
        assert_eq!(custom.accent, [0xff, 0x55, 0x00]);
        assert_eq!(custom.ok, [0x00, 0xff, 0x88]);
        assert_eq!(custom.fg, OverlayPalette::OBSIDIAN.fg);
    }

    #[test]
    fn the_gradient_runs_through_its_stops_and_falls_back_to_the_accent() {
        let p = OverlayPalette::SCARLETT16;
        let stops = p.sweep.unwrap();
        assert_eq!(p.sweep_at(0.0), stops[0]);
        assert_eq!(p.sweep_at(1.0 / 3.0), stops[1]);
        assert_eq!(p.sweep_at(1.0), stops[3]);
        assert_eq!(p.sweep_at(-1.0), stops[0]);
        assert_eq!(p.sweep_at(2.0), stops[3]);
        assert_eq!(OverlayPalette::EMBER.sweep_at(0.5), OverlayPalette::EMBER.accent);
        assert_eq!(OverlayPalette::EMBER.line_at(0.5), OverlayPalette::EMBER.border_strong);
    }
}

#[cfg(test)]
mod hud_preview {
    use super::{Band, Look, Panel, Picture, Row, Span, Tone, raster};

    fn span(column: u16, text: &str, tone: Tone) -> Span {
        Span { column, text: text.into(), tone }
    }

    /// The F9 panel in its short form and the pipelines' progress, as the game shows them.
    fn panels() -> [Panel; 2] {
        let line = |label: &str, value: &str| Row {
            band: Band::Plain,
            spans: vec![span(0, label, Tone::Dim), span(30 - value.chars().count() as u16, value, Tone::Value)],
        };
        let f9 = Panel {
            columns: 30,
            rows: vec![
                Row { band: Band::Title, spans: vec![span(0, "\u{25c6}", Tone::Rgb([0xff, 0x42, 0xa0])), span(2, "SCARLETT16", Tone::Brand), span(13, "0.4.0", Tone::Dim), span(28, "F9", Tone::Dim)] },
                Row { band: Band::Head, spans: vec![span(0, "17", Tone::Brand), span(5, "(35)", Tone::Rgb([0x40, 0xe0, 0xa0])), span(10, "fps", Tone::Dim), span(23, "57.2 ms", Tone::Value)] },
                line("Time", "2026-12-18 00:57:20"),
                line("Render", "1280x720 > 1920x1080"),
                line("1% low", "13 fps  78.1 ms"),
            ],
        };
        let progress = Panel {
            columns: 44,
            rows: vec![
                Row { band: Band::Title, spans: vec![span(0, "42%", Tone::Brand), span(5, "compiling pipelines", Tone::Text), span(33, "1829 / 4410", Tone::Value)] },
                Row { band: Band::Progress { done: 27_525 }, spans: Vec::new() },
                Row { band: Band::Plain, spans: vec![span(0, "2581 left", Tone::Value), span(37, "120 / s", Tone::Dim)] },
            ],
        };
        [f9, progress]
    }

    fn bmp(picture: &Picture) -> Vec<u8> {
        let (w, h) = (picture.width as usize, picture.height as usize);
        let stride = (w * 3).next_multiple_of(4);
        let size = 54 + stride * h;
        let mut out = Vec::with_capacity(size);
        out.extend_from_slice(b"BM");
        out.extend_from_slice(&(size as u32).to_le_bytes());
        out.extend_from_slice(&[0; 4]);
        out.extend_from_slice(&54u32.to_le_bytes());
        out.extend_from_slice(&40u32.to_le_bytes());
        out.extend_from_slice(&(w as i32).to_le_bytes());
        out.extend_from_slice(&(h as i32).to_le_bytes());
        out.extend_from_slice(&1u16.to_le_bytes());
        out.extend_from_slice(&24u16.to_le_bytes());
        out.extend_from_slice(&[0; 24]);
        for y in (0..h).rev() {
            for x in 0..w {
                let [r, g, b] = picture.pixels[y * w + x];
                out.extend_from_slice(&[b, g, r]);
            }
            out.resize(out.len() + stride - w * 3, 0);
        }
        out
    }

    /// Writes the panels in the in-game look to `LARP_HUD_PREVIEW_DIR` (f9.bmp,
    /// pipelines.bmp), to see a change of the look without the game:
    /// `cargo test -p larp-gpu --lib hud_preview -- --ignored`.
    #[test]
    #[ignore = "writes pictures for a person to look at"]
    fn write_hud_preview() {
        let dir = std::path::PathBuf::from(std::env::var("LARP_HUD_PREVIEW_DIR").expect("LARP_HUD_PREVIEW_DIR"));
        for (name, panel) in ["f9", "pipelines"].into_iter().zip(panels()) {
            let picture = raster(&panel, Look::corner(1.5));
            std::fs::write(dir.join(format!("{name}.bmp")), bmp(&picture)).unwrap();
        }
    }

    #[test]
    fn hud_title_row_is_filled_and_has_no_frame_line() {
        let [f9, _] = panels();
        let picture = raster(&f9, Look::corner(1.0));
        // The title row's gradient reaches the top edge, and the left edge is the bar.
        let first = picture.pixels[picture.width as usize / 2];
        assert!(first[0] > 0x40 || first[2] > 0x40, "{first:?}");
        let left = picture.pixels[(picture.height as usize - 1) * picture.width as usize];
        assert_ne!(left, picture.pixels[(picture.height as usize - 1) * picture.width as usize + 8]);
    }
}
