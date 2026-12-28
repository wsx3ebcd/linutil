use crate::logo_art::ART;
use crate::theme::Theme;
use image::{imageops::FilterType, RgbaImage};
use ratatui::{prelude::*, widgets::Paragraph};

/// The leg of the R, in every theme.
const LEG: [u8; 3] = [0xb6, 0x48, 0x2b];
const VISIBLE_CUTOFF: u8 = 64;

/// A fitted text logo. Rendering stays in the terminal buffer so its colors and
/// background behave like the rest of the dashboard, without protocol queries.
///
/// The asset is a mask made by `assets/generate-r-logo.py`: red is the body of
/// the R, green is the leg. Colors are applied here, so the body follows the theme.
pub struct Logo {
    mask: RgbaImage,
    cached_key: Option<(u16, u16, Color, Color)>,
    cached_lines: Vec<Line<'static>>,
}

impl Logo {
    pub fn load() -> Option<Self> {
        let mask = image::load_from_memory(include_bytes!("../assets/r_logo.png"))
            .ok()?
            .to_rgba8();
        Some(Self {
            mask,
            cached_key: None,
            cached_lines: Vec::new(),
        })
    }

    pub fn draw(&mut self, frame: &mut Frame, area: Rect, theme: &Theme) {
        let area = area.intersection(frame.area());
        if area.is_empty() {
            return;
        }
        let max_height = area.height.saturating_sub(1);
        let art = art_for(area.width, max_height);
        let (width, height) = match art {
            Some((width, rows, _)) => (*width, rows.len() as u16),
            None => self.draw_size(area.width, max_height),
        };
        if width > 0 && height > 0 {
            let key = (width, height, theme.bg(), theme.cmd_color());
            if self.cached_key != Some(key) {
                self.cached_lines = match (art, theme.bg(), theme.cmd_color()) {
                    (Some((_, glyphs, classes)), Color::Rgb(..), Color::Rgb(..)) => {
                        art_lines(glyphs, classes, theme)
                    }
                    (None, Color::Rgb(r, g, b), Color::Rgb(tr, tg, tb)) => {
                        self.sextant_lines(width, height, [r, g, b], [tr, tg, tb])
                    }
                    _ => self.ascii_lines(width, height, theme),
                };
                self.cached_key = Some(key);
            }
            let image_area = Rect::new(
                area.x + (area.width - width) / 2,
                area.y + area.height - height - 1,
                width,
                height,
            );
            frame.render_widget(
                Paragraph::new(Text::from(self.cached_lines.clone())),
                image_area,
            );
        }
        let caption = format!("Linutil v{}", env!("CARGO_PKG_VERSION"));
        let caption_area = if width as usize >= Line::from(caption.as_str()).width() {
            Rect::new(
                area.x + (area.width - width) / 2,
                area.bottom() - 1,
                width,
                1,
            )
        } else {
            Rect::new(area.x, area.bottom() - 1, area.width, 1)
        };
        frame.render_widget(
            Paragraph::new(Line::styled(
                caption,
                Style::default().fg(theme.tab_color()).bg(theme.bg()).bold(),
            ))
            .alignment(Alignment::Center),
            caption_area,
        );
    }

    // Terminal cells are approximately 8 by 16 pixels. Fit the complete logo
    // above the version caption, keeping its aspect ratio at all sizes.
    fn draw_size(&self, width: u16, max_height: u16) -> (u16, u16) {
        if width == 0 || max_height == 0 {
            return (0, 0);
        }
        let image_width = u64::from(self.mask.width());
        let image_height = u64::from(self.mask.height());
        let height = (image_height * u64::from(width)).div_ceil(image_width * 2);
        if height <= u64::from(max_height) {
            (width, height.max(1) as u16)
        } else {
            let fitted_width = (image_width * u64::from(max_height) * 2).div_ceil(image_height);
            (fitted_width.clamp(1, u64::from(width)) as u16, max_height)
        }
    }

    fn ascii_lines(&self, width: u16, height: u16, theme: &Theme) -> Vec<Line<'static>> {
        let image = image::imageops::resize(
            &self.mask,
            u32::from(width),
            u32::from(height),
            FilterType::Triangle,
        );
        (0..height)
            .map(|y| {
                Line::from(
                    (0..width)
                        .map(|x| {
                            let [body, leg, ..] = image.get_pixel(u32::from(x), u32::from(y)).0;
                            let color = if leg >= VISIBLE_CUTOFF {
                                Color::Red
                            } else {
                                theme.cmd_color()
                            };
                            Span::styled(
                                if body.max(leg) >= VISIBLE_CUTOFF {
                                    "#"
                                } else {
                                    " "
                                },
                                Style::default().fg(color).bg(theme.bg()),
                            )
                        })
                        .collect::<Vec<_>>(),
                )
            })
            .collect()
    }

    fn sextant_lines(
        &self,
        width: u16,
        height: u16,
        bg: [u8; 3],
        text: [u8; 3],
    ) -> Vec<Line<'static>> {
        let scaled = image::imageops::resize(
            &self.mask,
            u32::from(width) * 2,
            u32::from(height) * 3,
            FilterType::CatmullRom,
        );
        let sample = |x: u16, y: u16| -> [[u8; 3]; 6] {
            std::array::from_fn(|i| {
                let sub_x = u32::from(x) * 2 + (i % 2) as u32;
                let sub_y = u32::from(y) * 3 + (i / 2) as u32;
                let [body, leg, ..] = scaled.get_pixel(sub_x, sub_y).0;
                std::array::from_fn(|channel| {
                    // The leg is drawn over the body, then both over the background.
                    let (body, leg) = (u32::from(body), u32::from(leg));
                    let under = (u32::from(text[channel]) * body
                        + u32::from(bg[channel]) * (255 - body)
                        + 127)
                        / 255;
                    ((u32::from(LEG[channel]) * leg + under * (255 - leg) + 127) / 255) as u8
                })
            })
        };
        (0..height)
            .map(|y| {
                Line::from(
                    (0..width)
                        .map(|x| {
                            let points = sample(x, y);
                            let (mask, foreground, background) = best_partition(&points, bg);
                            sextant_span(mask, foreground, background)
                        })
                        .collect::<Vec<_>>(),
                )
            })
            .collect()
    }
}

type Art = (u16, &'static [&'static str], &'static [&'static str]);

/// The largest pre-drawn R (see `assets/generate-r-art.py`) that fits.
fn art_for(width: u16, max_height: u16) -> Option<&'static Art> {
    ART.iter()
        .rev()
        .find(|(w, rows, _)| *w <= width && rows.len() <= usize::from(max_height))
}

/// Solid glyphs only: body in the theme text color, leg in terracotta, no blending.
fn art_lines(glyphs: &[&str], classes: &[&str], theme: &Theme) -> Vec<Line<'static>> {
    glyphs
        .iter()
        .zip(classes)
        .map(|(glyphs, classes)| {
            Line::from(
                glyphs
                    .chars()
                    .zip(classes.chars())
                    .map(|(glyph, class)| {
                        let fg = if class == 'l' {
                            Color::Rgb(LEG[0], LEG[1], LEG[2])
                        } else {
                            theme.cmd_color()
                        };
                        Span::styled(glyph.to_string(), Style::default().fg(fg).bg(theme.bg()))
                    })
                    .collect::<Vec<_>>(),
            )
        })
        .collect()
}

fn mean(points: &[[u8; 3]; 6], mask: u8, selected: bool, bg: [u8; 3]) -> [u8; 3] {
    let count = (0..6)
        .filter(|i| (mask & (1 << i) != 0) == selected)
        .count() as u32;
    if count == 0 {
        return bg;
    }
    std::array::from_fn(|channel| {
        let total: u32 = points
            .iter()
            .enumerate()
            .filter(|(i, _)| (mask & (1 << i) != 0) == selected)
            .map(|(_, point)| u32::from(point[channel]))
            .sum();
        ((total + count / 2) / count) as u8
    })
}

fn best_partition(points: &[[u8; 3]; 6], bg: [u8; 3]) -> (u8, [u8; 3], [u8; 3]) {
    let low_contrast = (0..3).all(|channel| {
        let min = points.iter().map(|p| p[channel]).min().unwrap_or(0);
        let max = points.iter().map(|p| p[channel]).max().unwrap_or(0);
        max - min <= 18
    });
    if low_contrast {
        let average = mean(points, 63, true, bg);
        if average.iter().zip(bg).all(|(a, b)| a.abs_diff(b) <= 3) {
            return (0, bg, bg);
        }
        return (63, average, bg);
    }
    let mut best = (u64::MAX, 0, bg, bg);
    for mask in 1..32 {
        let foreground = mean(points, mask, true, bg);
        let background = mean(points, mask, false, bg);
        let error = points
            .iter()
            .enumerate()
            .map(|(i, point)| {
                let color = if mask & (1 << i) != 0 {
                    foreground
                } else {
                    background
                };
                point
                    .iter()
                    .zip(color)
                    .map(|(a, b)| i64::from(*a).abs_diff(i64::from(b)).pow(2))
                    .sum::<u64>()
            })
            .sum();
        if error < best.0 {
            best = (error, mask, foreground, background);
        }
    }
    let (_, mut mask, mut foreground, mut background) = best;
    if background.iter().map(|c| u16::from(*c)).sum::<u16>()
        > foreground.iter().map(|c| u16::from(*c)).sum::<u16>()
    {
        mask = !mask & 63;
        std::mem::swap(&mut foreground, &mut background);
    }
    (mask, foreground, background)
}

fn sextant_span(mask: u8, foreground: [u8; 3], background: [u8; 3]) -> Span<'static> {
    let symbol = match mask {
        0 => ' ',
        21 => '▌',
        42 => '▐',
        63 => '█',
        _ => char::from_u32(
            0x1fb00 + u32::from(mask - 1 - u8::from(mask > 21) - u8::from(mask > 42)),
        )
        .unwrap_or(' '),
    };
    Span::styled(
        symbol.to_string(),
        Style::default()
            .fg(Color::Rgb(foreground[0], foreground[1], foreground[2]))
            .bg(Color::Rgb(background[0], background[1], background[2])),
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use ratatui::{backend::TestBackend, Terminal};

    #[test]
    fn fits_odd_even_and_tiny_areas_without_overwriting_neighbors() {
        let mut logo = Logo::load().unwrap();
        for (width, height) in [(29, 11), (28, 10), (3, 2), (1, 1), (0, 0)] {
            let mut terminal = Terminal::new(TestBackend::new(40, 16)).unwrap();
            let area = Rect::new(2, 2, width, height);
            terminal
                .draw(|frame| logo.draw(frame, area, &Theme::Compatible))
                .unwrap();
            let buffer = terminal.backend().buffer();
            for y in 0..16 {
                for x in 0..40 {
                    if !area.contains(Position::new(x, y)) {
                        assert_eq!(buffer[(x, y)].symbol(), " ");
                    }
                }
            }
            if width > 0 && height > 1 {
                assert!(logo
                    .cached_lines
                    .iter()
                    .all(|line| line.width() <= usize::from(width)));
            }
        }
    }

    #[test]
    fn logo_blends_into_the_theme_background() {
        let logo = Logo::load().unwrap();
        let lines = logo.sextant_lines(28, 14, [0x2e, 0x34, 0x40], [0xec, 0xef, 0xf4]);
        let spans = || lines.iter().flat_map(|line| &line.spans);
        assert!(spans().any(|span| span.style.bg == Some(Color::Rgb(0x2e, 0x34, 0x40))));
    }

    #[test]
    fn body_follows_the_text_color_and_leg_stays_terracotta() {
        let logo = Logo::load().unwrap();
        let text = [0xec, 0xef, 0xf4];
        let lines = logo.sextant_lines(28, 14, [0x16, 0x16, 0x16], text);
        let colors: Vec<_> = lines
            .iter()
            .flat_map(|line| &line.spans)
            .filter_map(|span| span.style.fg)
            .collect();
        let near = |color: &Color, target: [u8; 3]| {
            matches!(color, Color::Rgb(r, g, b)
                if [*r, *g, *b].iter().zip(target).all(|(a, b)| a.abs_diff(b) <= 4))
        };
        assert!(colors.iter().any(|c| near(c, text)));
        assert!(colors.iter().any(|c| near(c, LEG)));
        // Dark text on a light background keeps the body readable.
        let light = logo.sextant_lines(28, 14, [0xf5, 0xf5, 0xf5], [0x20, 0x20, 0x20]);
        assert!(light
            .iter()
            .flat_map(|line| &line.spans)
            .filter_map(|span| span.style.fg)
            .any(|c| near(&c, [0x20, 0x20, 0x20])));
    }

    #[test]
    fn art_is_solid_two_tone_and_keeps_the_counter() {
        let theme = Theme::Compatible;
        for (width, glyphs, classes) in ART {
            assert!(glyphs
                .iter()
                .all(|r| r.chars().count() == usize::from(*width)));
            assert!(classes
                .iter()
                .all(|r| r.chars().count() == usize::from(*width)));
        }
        let (width, glyphs, classes) = art_for(28, 16).unwrap();
        assert_eq!(*width, 28);
        let lines = art_lines(glyphs, classes, &theme);
        assert_eq!(lines.len(), glyphs.len());
        // Leg sits bottom right; the counter is an empty cell inside the bowl.
        assert!(classes.last().unwrap().ends_with('l'));
        assert!(classes.last().unwrap().starts_with('b'));
        assert!(glyphs
            .iter()
            .any(|row| row.starts_with('█') && row.contains("   ") && row.ends_with('█')));
        // Nothing fits in a 5-wide area: the scaled fallback takes over.
        assert!(art_for(5, 16).is_none());
        assert!(art_for(28, 2).is_none());
    }
}
