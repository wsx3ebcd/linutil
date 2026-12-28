//! A dim, fixed R logo in the blank space of the command list.
//!
//! The outline uses faint Braille dots, with partial edge coverage faded out. Only blank background
//! cells are used, so it can never hide or break up the text in front of it.

use crate::theme::Theme;
use image::{imageops::FilterType, GrayImage};
use ratatui::{buffer::Buffer, layout::Rect, style::Color};
use unicode_width::UnicodeWidthStr;

/// Size of `assets/r_logo.png`, the same art as the dashboard logo.
const OUTLINE_WIDTH: f64 = 415.0;
const OUTLINE_HEIGHT: f64 = 480.0;
const TINT: [u8; 3] = [161, 167, 178];
const OPACITY: f64 = 0.05;
// Alacritty takes Braille from a font instead of drawing it itself. Its dots are larger and
// soft-edged, which makes the logo about twice as bright for the same color.
const FONT_BRAILLE_OPACITY: f64 = 0.025;
const MAX_WIDTH: u16 = 44;
const MIN_WIDTH: u16 = 14;
const LIST_SHARE: u16 = 50; // Percent of the list's width.
const DOT_BITS: [[u8; 4]; 2] = [[1, 2, 4, 64], [8, 16, 32, 128]];

#[derive(Clone, Copy, Debug, PartialEq)]
struct Glyph {
    symbol: char,
    strength: f64,
}

pub struct Watermark {
    opacity: f64,
    size: Option<(u16, u16)>,
    glyphs: Vec<Glyph>,
    shape: GrayImage,
}

impl Watermark {
    pub fn new() -> Self {
        let term = std::env::var("TERM").unwrap_or_default();
        Self {
            opacity: opacity_for(&term, std::env::var_os("ALACRITTY_WINDOW_ID").is_some()),
            size: None,
            glyphs: Vec::new(),
            shape: shape(),
        }
    }

    /// Size from `list` and center in `panel`, painting only within `clip`.
    /// Keeping the layout separate from clipping anchors the logo across preview mode.
    /// Text must already be drawn. Glyphs are only rebuilt when the size changes.
    pub fn draw(
        &mut self,
        buffer: &mut Buffer,
        panel: Rect,
        list: Rect,
        clip: Rect,
        theme: &Theme,
    ) {
        let background = theme.bg();
        let Color::Rgb(r, g, b) = background else {
            return;
        };
        let Some(stage) = stage(panel, list.intersection(buffer.area)) else {
            return;
        };
        if self.size != Some((stage.width, stage.height)) {
            self.glyphs = braille(&self.shape, stage.width, stage.height);
            self.size = Some((stage.width, stage.height));
        }
        let clip = clip.intersection(buffer.area);
        // Nord's lighter background needs a little more contrast to retain the faint outline.
        let opacity = self.opacity * if *theme == Theme::Nord { 1.4 } else { 1.0 };
        for y in stage.y..stage.bottom() {
            let mut occupied_until = buffer.area.x;
            // Scan from the row's start: a grapheme may begin outside the logo or clip.
            for x in buffer.area.x..stage.right() {
                let cell = &mut buffer[(x, y)];
                let covered = x < occupied_until;
                if !covered {
                    let width = u16::try_from(cell.symbol().width()).unwrap_or(u16::MAX);
                    occupied_until = x.saturating_add(width);
                }
                if covered || x < stage.x || !clip.contains((x, y).into()) {
                    continue;
                }
                let index =
                    usize::from(y - stage.y) * usize::from(stage.width) + usize::from(x - stage.x);
                let glyph = self.glyphs[index];
                if glyph.symbol != ' ' && cell.symbol() == " " && cell.bg == background {
                    cell.set_char(glyph.symbol)
                        .set_fg(tint([r, g, b], opacity * glyph.strength));
                }
            }
        }
    }
}

/// `TERM` is the reliable answer. The window variable only counts inside a multiplexer,
/// which replaces `TERM`: any other terminal started from Alacritty inherits it too.
fn opacity_for(term: &str, alacritty_window: bool) -> f64 {
    let multiplexer = term.starts_with("tmux") || term.starts_with("screen");
    if term.starts_with("alacritty") || (multiplexer && alacritty_window) {
        FONT_BRAILLE_OPACITY
    } else {
        OPACITY
    }
}

fn tint(background: [u8; 3], opacity: f64) -> Color {
    let mix = |index: usize| {
        let (front, back) = (f64::from(TINT[index]), f64::from(background[index]));
        (back + (front - back) * opacity).round() as u8
    };
    Color::Rgb(mix(0), mix(1), mix(2))
}

/// The logo's cells: centered in `panel` and kept inside `list`. Each cell is 2 by 4
/// dots, and the dots are taken as square.
fn stage(panel: Rect, list: Rect) -> Option<Rect> {
    let rows_for =
        |width: u16| (f64::from(width) * OUTLINE_HEIGHT / OUTLINE_WIDTH / 2.0).ceil() as u16;
    let mut width = (list.width.saturating_mul(LIST_SHARE) / 100).min(MAX_WIDTH);
    if rows_for(width) > list.height {
        width = (f64::from(list.height) * 2.0 * OUTLINE_WIDTH / OUTLINE_HEIGHT) as u16;
    }
    // A width with the panel's parity centers exactly.
    width = width.saturating_sub(panel.width.abs_diff(width) % 2);
    if width < MIN_WIDTH {
        return None;
    }
    let height = rows_for(width);
    let x = panel.x + (panel.width - width) / 2;
    let y = panel.y + (panel.height - height) / 2;
    Some(Rect::new(
        x,
        y.clamp(list.y, list.bottom() - height),
        width,
        height,
    ))
}

/// Sample four scanlines per dot and integrate horizontal coverage. Majority-covered
/// dots form the silhouette. Feather the inner two dots of the boundary so the fade
/// survives the very low opacity and terminal color rounding.
/// Braille has one foreground per cell, so average only the dots that are actually drawn.
/// This is deterministic and cached on resize: no random sparkle or animation.
fn braille(shape: &GrayImage, width: u16, height: u16) -> Vec<Glyph> {
    let (columns, rows) = (usize::from(width) * 2, usize::from(height) * 4);
    let scale = columns as f64 / OUTLINE_WIDTH;
    let image_rows = ((OUTLINE_HEIGHT * scale).round() as usize).clamp(1, rows);
    let top = (rows - image_rows) / 2;
    let cells = usize::from(width) * usize::from(height);
    let mut dots = vec![0u8; cells];
    let mut strengths = vec![0.0; cells];
    let mut coverage = vec![0.0_f64; columns * rows];
    let resized = image::imageops::resize(
        shape,
        columns as u32,
        image_rows as u32,
        FilterType::Triangle,
    );
    for (y, row) in resized.rows().enumerate() {
        for (x, pixel) in row.enumerate() {
            coverage[(y + top) * columns + x] = f64::from(pixel.0[0]) / 255.0;
        }
    }
    for row in 0..rows {
        for column in 0..columns {
            let covered = coverage[row * columns + column];
            if covered < 0.5 {
                continue;
            }
            let cell = row / 4 * usize::from(width) + column / 2;
            dots[cell] |= DOT_BITS[column % 2][row % 4];
            // Distance to the nearest outside dot, including outside the stage.
            // A two-dot inward fade leaves the silhouette and its gaps intact.
            let mut distance = 2.5_f64;
            for dy in -2_isize..=2 {
                for dx in -2_isize..=2 {
                    let x = column as isize + dx;
                    let y = row as isize + dy;
                    let outside = x < 0
                        || y < 0
                        || x >= columns as isize
                        || y >= rows as isize
                        || coverage[y as usize * columns + x as usize] < 0.5;
                    if outside {
                        distance = distance.min((dx as f64).hypot(dy as f64));
                    }
                }
            }
            let feather = ((distance - 0.5) / 2.0).clamp(0.0, 1.0);
            strengths[cell] += covered.min(1.0) * feather;
        }
    }
    dots.into_iter()
        .zip(strengths)
        .map(|(dots, strength)| Glyph {
            symbol: if dots == 0 {
                ' '
            } else {
                char::from_u32(0x2800 + u32::from(dots)).unwrap_or(' ')
            },
            strength: if dots == 0 {
                0.0
            } else {
                strength / f64::from(dots.count_ones())
            },
        })
        .collect()
}

/// The R's silhouette: body and leg together.
fn shape() -> GrayImage {
    let mask = image::load_from_memory(include_bytes!("../assets/r_logo.png"))
        .map(|image| image.to_rgba8())
        .unwrap_or_default();
    GrayImage::from_fn(mask.width(), mask.height(), |x, y| {
        let [body, leg, ..] = mask.get_pixel(x, y).0;
        image::Luma([body.max(leg)])
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn smoothing_keeps_full_interior_and_fades_edges_without_flicker() {
        for width in [14, 33, 44] {
            let height = (f64::from(width) * OUTLINE_HEIGHT / OUTLINE_WIDTH / 2.0).ceil() as u16;
            let shape = shape();
            assert_eq!(
                (f64::from(shape.width()), f64::from(shape.height())),
                (OUTLINE_WIDTH, OUTLINE_HEIGHT)
            );
            let glyphs = braille(&shape, width, height);
            assert_eq!(glyphs, braille(&shape, width, height));
            if width == 44 {
                assert!(glyphs.iter().any(|g| g.strength == 1.0));
            }
            assert!(glyphs.iter().any(|g| g.strength > 0.0 && g.strength < 0.5));
            assert!(glyphs.iter().all(|g| (0.0..=1.0).contains(&g.strength)));
        }
    }

    #[test]
    fn smoothing_preserves_text_and_selection_backgrounds() {
        let area = Rect::new(0, 0, 100, 40);
        let theme = Theme::Default;
        let mut buffer = Buffer::empty(area);
        for cell in &mut buffer.content {
            cell.set_bg(theme.bg());
        }
        let mut watermark = Watermark::new();
        let original = buffer.clone();
        watermark.draw(&mut buffer, area, area, area, &theme);
        if !matches!(theme.bg(), Color::Rgb(..)) {
            assert_eq!(buffer, original);
            return;
        }
        let painted: Vec<_> = buffer
            .content
            .iter()
            .enumerate()
            .filter_map(|(i, cell)| (cell.symbol() != " ").then_some(i))
            .collect();
        assert!(painted.len() > 2);
        let text = painted[0];
        let selection = painted[1];
        buffer.content[text].set_char('X').set_fg(Color::Red);
        buffer.content[selection].set_char(' ').set_bg(Color::Blue);
        let before = buffer.clone();
        watermark.draw(&mut buffer, area, area, area, &theme);
        assert_eq!(buffer, before);
    }

    #[test]
    fn wide_grapheme_trailing_columns_never_emit_watermark_cells() {
        use ratatui::widgets::{Paragraph, Widget};

        let area = Rect::new(3, 2, 100, 40);
        let theme = Theme::Default;
        if !matches!(theme.bg(), Color::Rgb(..)) {
            return; // Exercise this rendering path with TERM/COLORTERM set to truecolor.
        }
        let mut blank = Buffer::empty(area);
        for cell in &mut blank.content {
            cell.set_bg(theme.bg());
        }
        let mut watermark = Watermark::new();
        let mut painted = blank.clone();
        watermark.draw(&mut painted, area, area, area, &theme);
        let (x, y) = (area.y..area.bottom())
            .flat_map(|y| (area.x + 1..area.right()).map(move |x| (x, y)))
            .find(|&position| painted[position].symbol() != " ")
            .expect("logo contains a painted cell");

        for text in ["⚠️", "界", "👩‍💻"] {
            let mut previous = blank.clone();
            previous[(x, y)].set_char('X');
            let mut next = blank.clone();
            Paragraph::new(text).render(Rect::new(x - 1, y, 2, 1), &mut next);
            assert_eq!(next[(x - 1, y)].symbol(), text);
            assert_eq!(next[(x, y)].symbol(), " ");
            let expected = previous
                .diff(&next)
                .into_iter()
                .filter(|&(cx, cy, _)| cy == y && (cx == x - 1 || cx == x))
                .map(|(cx, cy, cell)| (cx, cy, cell.clone()))
                .collect::<Vec<_>>();
            // The leading grapheme is outside the clip, but still covers its next column.
            watermark.draw(&mut next, area, area, Rect::new(x, y, 1, 1), &theme);
            assert_eq!(next[(x, y)].symbol(), " ");
            let emitted = previous
                .diff(&next)
                .into_iter()
                .filter(|&(cx, cy, _)| cy == y && (cx == x - 1 || cx == x))
                .map(|(cx, cy, cell)| (cx, cy, cell.clone()))
                .collect::<Vec<_>>();
            assert_eq!(emitted, expected, "watermark changed updates for {text}");
        }
    }

    #[test]
    fn logo_is_the_r_and_keeps_its_counter() {
        let (width, height) = (33, 20);
        let glyphs = braille(&shape(), width, height);
        let width = usize::from(width);
        let painted = |row: usize, column: usize| glyphs[row * width + column].symbol != ' ';
        // The stem of the R is on the left and the counter inside its bowl is open.
        assert!((0..20).all(|row| (0..width / 4).any(|column| painted(row, column))));
        assert!(glyphs.iter().any(|g| g.symbol != ' '));
        assert!((0..20).any(|row| (width / 2..width).any(|column| !painted(row, column))));
    }

    #[test]
    fn stage_is_centered_in_the_panel_and_stays_in_the_list() {
        for (width, height) in [(42, 22), (52, 33), (104, 47), (105, 47), (200, 80)] {
            let panel = Rect::new(3, 2, width, height);
            let list = Rect::new(panel.x + 2, panel.y + 4, width - 4, height - 6);
            let stage = stage(panel, list).unwrap();
            assert_eq!(list.intersection(stage), stage);
            assert_eq!(
                stage.x * 2 + stage.width,
                panel.x * 2 + panel.width,
                "horizontal center of {width}x{height}"
            );
            let middle = i32::from(stage.y * 2 + stage.height);
            let target = i32::from(panel.y * 2 + panel.height);
            assert!(
                (middle - target).abs() <= 1,
                "vertical center of {width}x{height}"
            );
            assert!(stage.width <= MAX_WIDTH);
        }
        // A list too short to center in still keeps the logo inside it.
        let (panel, list) = (Rect::new(0, 0, 64, 18), Rect::new(2, 4, 60, 12));
        let short = stage(panel, list).unwrap();
        assert_eq!(list.intersection(short), short);

        let panel = Rect::new(0, 0, 200, 40);
        assert_eq!(stage(panel, Rect::new(2, 4, 20, 30)), None);
        assert_eq!(stage(panel, Rect::new(2, 4, 196, 5)), None);
        // A preview's code viewport may collapse on a tiny terminal.
        for width in 0..MIN_WIDTH {
            let code = Rect::new(8, 4, width, 3);
            assert_eq!(stage(code, code), None);
        }
    }

    #[test]
    fn color_is_a_faint_blend_into_the_background() {
        assert_eq!(tint([22, 22, 22], OPACITY), Color::Rgb(29, 29, 30));
        assert_eq!(
            tint([22, 22, 22], FONT_BRAILLE_OPACITY),
            Color::Rgb(25, 26, 26)
        );
    }

    #[test]
    fn alacritty_gets_a_lower_opacity_wherever_it_runs() {
        assert_eq!(opacity_for("xterm-256color", false), OPACITY);
        assert_eq!(opacity_for("xterm-kitty", false), OPACITY);
        assert_eq!(opacity_for("xterm-ghostty", false), OPACITY);
        assert_eq!(opacity_for("alacritty", false), FONT_BRAILLE_OPACITY);
        assert_eq!(opacity_for("alacritty-direct", false), FONT_BRAILLE_OPACITY);
        assert_eq!(opacity_for("tmux-256color", true), FONT_BRAILLE_OPACITY);
        assert_eq!(opacity_for("screen-256color", true), FONT_BRAILLE_OPACITY);
        assert_eq!(opacity_for("tmux-256color", false), OPACITY);
        // Started from Alacritty, so the variable is inherited.
        assert_eq!(opacity_for("xterm-kitty", true), OPACITY);
        assert_eq!(opacity_for("xterm-ghostty", true), OPACITY);
    }
}
