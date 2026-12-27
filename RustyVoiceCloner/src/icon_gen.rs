//! Pure-Rust voice-cloner soundwave icon generator (used by `build.rs` and `src/main.rs`).

pub fn generate_icon_bgra(size: u32, bottom_up: bool) -> Vec<u8> {
    let w = size as usize;
    let h = size as usize;
    let mut bgra = vec![0u8; w * h * 4];

    let cx = (w as f32 - 1.0) * 0.5;
    let cy = (h as f32 - 1.0) * 0.5;
    let half = w as f32 * 0.5;
    let radius = w as f32 * 0.22;
    let bar_heights = [0.26f32, 0.62, 0.84, 0.44, 0.68];

    for row in 0..h {
        let y = if bottom_up { h - 1 - row } else { row };
        for x in 0..w {
            let dx = (x as f32 - cx).abs() - (half - radius - 1.0);
            let dy = (y as f32 - cy).abs() - (half - radius - 1.0);
            let ox = dx.max(0.0);
            let oy = dy.max(0.0);
            let dist = (ox * ox + oy * oy).sqrt() + dx.max(dy).min(0.0) - radius;

            if dist > 0.6 {
                continue;
            }

            let alpha = ((0.6 - dist).clamp(0.0, 1.0) * 255.0) as u8;
            let mut b: u8 = 0x16;
            let mut g: u8 = 0x0B;
            let mut r: u8 = 0x0E;

            if dist > -1.6 {
                // Electric violet border (#B388FF)
                b = 0xFF;
                g = 0x88;
                r = 0xB3;
            } else {
                let nx = x as f32 / w as f32;
                let ny = (y as f32 - cy).abs() / half;
                for (bi, &bh) in bar_heights.iter().enumerate() {
                    let bx = 0.24 + (bi as f32) * 0.13;
                    if (nx - bx).abs() < 0.042 && ny <= bh * 0.72 {
                        if bi % 2 == 0 {
                            // Cyber cyan (#00D4FF)
                            b = 0xFF;
                            g = 0xD4;
                            r = 0x00;
                        } else {
                            // Coral accent (#FF6B9D)
                            b = 0x9D;
                            g = 0x6B;
                            r = 0xFF;
                        }
                    }
                }
            }

            let idx = (row * w + x) * 4;
            bgra[idx] = b;
            bgra[idx + 1] = g;
            bgra[idx + 2] = r;
            bgra[idx + 3] = alpha;
        }
    }

    bgra
}

#[allow(dead_code)]
pub fn generate_icon_rgba(size: u32) -> Vec<u8> {
    let mut px = generate_icon_bgra(size, false);
    for chunk in px.chunks_exact_mut(4) {
        chunk.swap(0, 2);
    }
    px
}
