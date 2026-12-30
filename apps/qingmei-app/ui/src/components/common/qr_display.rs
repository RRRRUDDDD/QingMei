//! Pure-Rust QR code SVG encoder (Byte mode, ECC Level L, Versions 1..10)
//! for Zhonghe App scan login without any external JS or extra crates.

use leptos::prelude::*;

/// QR version specification for ECC Level L (single-block or equal-block RS).
struct QrVersionSpec {
    version: u8,
    size: usize,
    data_codewords: usize,
    ec_codewords_per_block: usize,
    blocks: usize,
    alignment_centers: &'static [usize],
}

const SPECS: &[QrVersionSpec] = &[
    QrVersionSpec {
        version: 1,
        size: 21,
        data_codewords: 19,
        ec_codewords_per_block: 7,
        blocks: 1,
        alignment_centers: &[],
    },
    QrVersionSpec {
        version: 2,
        size: 25,
        data_codewords: 34,
        ec_codewords_per_block: 10,
        blocks: 1,
        alignment_centers: &[6, 18],
    },
    QrVersionSpec {
        version: 3,
        size: 29,
        data_codewords: 55,
        ec_codewords_per_block: 15,
        blocks: 1,
        alignment_centers: &[6, 22],
    },
    QrVersionSpec {
        version: 4,
        size: 33,
        data_codewords: 80,
        ec_codewords_per_block: 20,
        blocks: 1,
        alignment_centers: &[6, 26],
    },
    QrVersionSpec {
        version: 5,
        size: 37,
        data_codewords: 108,
        ec_codewords_per_block: 26,
        blocks: 1,
        alignment_centers: &[6, 30],
    },
    QrVersionSpec {
        version: 6,
        size: 41,
        data_codewords: 136,
        ec_codewords_per_block: 18,
        blocks: 2,
        alignment_centers: &[6, 34],
    },
    QrVersionSpec {
        version: 7,
        size: 45,
        data_codewords: 156,
        ec_codewords_per_block: 20,
        blocks: 2,
        alignment_centers: &[6, 22, 38],
    },
    QrVersionSpec {
        version: 8,
        size: 49,
        data_codewords: 194,
        ec_codewords_per_block: 24,
        blocks: 2,
        alignment_centers: &[6, 24, 42],
    },
    QrVersionSpec {
        version: 9,
        size: 53,
        data_codewords: 232,
        ec_codewords_per_block: 30,
        blocks: 2,
        alignment_centers: &[6, 26, 46],
    },
];

fn gf_mul(mut a: u8, mut b: u8) -> u8 {
    let mut res = 0u8;
    for _ in 0..8 {
        if (b & 1) != 0 {
            res ^= a;
        }
        let hi = (a & 0x80) != 0;
        a <<= 1;
        if hi {
            a ^= 0x1d;
        }
        b >>= 1;
    }
    res
}

fn rs_generator(degree: usize) -> Vec<u8> {
    let mut poly = vec![1u8];
    let mut root = 1u8;
    for _ in 0..degree {
        let mut next = vec![0u8; poly.len() + 1];
        for (i, &coef) in poly.iter().enumerate() {
            next[i] ^= coef;
            next[i + 1] ^= gf_mul(coef, root);
        }
        poly = next;
        root = gf_mul(root, 2);
    }
    poly
}

fn rs_remainder(data: &[u8], ec_len: usize) -> Vec<u8> {
    let gen = rs_generator(ec_len);
    let mut rem = vec![0u8; ec_len];
    for &byte in data {
        let factor = byte ^ rem[0];
        rem.rotate_left(1);
        rem[ec_len - 1] = 0;
        for (r, &g) in rem.iter_mut().zip(gen.iter().skip(1)) {
            *r ^= gf_mul(g, factor);
        }
    }
    rem
}

fn push_bits(bits: &mut Vec<bool>, val: u32, len: usize) {
    for i in (0..len).rev() {
        bits.push(((val >> i) & 1) != 0);
    }
}

/// Encodes `text` into a square boolean matrix (true = dark module) using QR ECC-L.
pub fn encode_qr_matrix(text: &str) -> Option<Vec<Vec<bool>>> {
    let bytes = text.as_bytes();
    // Byte mode header: 4-bit mode (0100) + 8-bit length (versions 1..9).
    let needed_codewords = (4 + 8 + bytes.len() * 8).div_ceil(8);
    let spec = SPECS
        .iter()
        .find(|s| s.data_codewords >= needed_codewords)?;

    let mut bits = Vec::with_capacity(spec.data_codewords * 8);
    push_bits(&mut bits, 0b0100, 4);
    push_bits(&mut bits, bytes.len() as u32, 8);
    for &b in bytes {
        push_bits(&mut bits, u32::from(b), 8);
    }

    let cap_bits = spec.data_codewords * 8;
    let term_len = (cap_bits - bits.len()).min(4);
    push_bits(&mut bits, 0, term_len);
    while bits.len() % 8 != 0 {
        bits.push(false);
    }

    let mut data_cw = Vec::with_capacity(spec.data_codewords);
    for chunk in bits.chunks(8) {
        let mut byte = 0u8;
        for &b in chunk {
            byte = (byte << 1) | u8::from(b);
        }
        data_cw.push(byte);
    }

    let pad_bytes = [0xec_u8, 0x11_u8];
    let mut pad_idx = 0;
    while data_cw.len() < spec.data_codewords {
        data_cw.push(pad_bytes[pad_idx % 2]);
        pad_idx += 1;
    }

    // Split into blocks and interleave data + RS ECC codewords.
    let block_data_len = spec.data_codewords / spec.blocks;
    let mut data_blocks = Vec::with_capacity(spec.blocks);
    let mut ec_blocks = Vec::with_capacity(spec.blocks);
    for b in 0..spec.blocks {
        let slice = &data_cw[b * block_data_len..(b + 1) * block_data_len];
        data_blocks.push(slice.to_vec());
        ec_blocks.push(rs_remainder(slice, spec.ec_codewords_per_block));
    }

    let mut all_cw =
        Vec::with_capacity(spec.data_codewords + spec.blocks * spec.ec_codewords_per_block);
    for i in 0..block_data_len {
        for block in &data_blocks {
            all_cw.push(block[i]);
        }
    }
    for i in 0..spec.ec_codewords_per_block {
        for block in &ec_blocks {
            all_cw.push(block[i]);
        }
    }

    let size = spec.size;
    let mut modules = vec![vec![false; size]; size];
    let mut is_func = vec![vec![false; size]; size];

    let set_fn =
        |modules: &mut [Vec<bool>], is_func: &mut [Vec<bool>], r: usize, c: usize, dark: bool| {
            modules[r][c] = dark;
            is_func[r][c] = true;
        };

    // Timing patterns
    for i in 0..size {
        set_fn(&mut modules, &mut is_func, 6, i, i % 2 == 0);
        set_fn(&mut modules, &mut is_func, i, 6, i % 2 == 0);
    }

    // Finder patterns + separators
    for &(fr, fc) in &[
        (3isize, 3isize),
        (3, size as isize - 4),
        (size as isize - 4, 3),
    ] {
        for dr in -4..=4 {
            for dc in -4..=4 {
                let r = fr + dr;
                let c = fc + dc;
                if r >= 0 && c >= 0 && (r as usize) < size && (c as usize) < size {
                    let dist = dr.abs().max(dc.abs());
                    let dark = dist != 2 && dist != 4;
                    set_fn(&mut modules, &mut is_func, r as usize, c as usize, dark);
                }
            }
        }
    }

    // Alignment patterns
    for &ar in spec.alignment_centers {
        for &ac in spec.alignment_centers {
            let overlaps_finder =
                (ar < 9 && (ac < 9 || ac > size - 9)) || (ar > size - 9 && ac < 9);
            if overlaps_finder {
                continue;
            }
            for dr in -2isize..=2 {
                for dc in -2isize..=2 {
                    let r = (ar as isize + dr) as usize;
                    let c = (ac as isize + dc) as usize;
                    let dark = dr.abs().max(dc.abs()) != 1;
                    set_fn(&mut modules, &mut is_func, r, c, dark);
                }
            }
        }
    }

    // Reserve format info & dark module
    for i in 0..=8 {
        if i != 6 {
            set_fn(&mut modules, &mut is_func, 8, i, false);
            set_fn(&mut modules, &mut is_func, i, 8, false);
        }
    }
    for i in 0..8 {
        set_fn(&mut modules, &mut is_func, size - 1 - i, 8, false);
        set_fn(&mut modules, &mut is_func, 8, size - 1 - i, false);
    }
    set_fn(&mut modules, &mut is_func, size - 8, 8, true);

    // Version info for versions >= 7
    if spec.version >= 7 {
        let mut rem = u32::from(spec.version);
        for _ in 0..12 {
            rem = (rem << 1) ^ ((rem >> 11) * 0x1f25);
        }
        let bits_v = (u32::from(spec.version) << 12) | rem;
        for i in 0..18 {
            let dark = ((bits_v >> i) & 1) != 0;
            let a = size - 11 + (i % 3);
            let b = i / 3;
            set_fn(&mut modules, &mut is_func, a, b, dark);
            set_fn(&mut modules, &mut is_func, b, a, dark);
        }
    }

    // Place data bits zig-zag with mask 0 ((r + c) % 2 == 0).
    let mut bit_idx = 0usize;
    let total_bits = all_cw.len() * 8;
    let mut col = size as isize - 1;
    let mut upward = true;
    while col >= 1 {
        if col == 6 {
            col -= 1;
        }
        for step in 0..size {
            let r = if upward { size - 1 - step } else { step };
            for dx in 0..2 {
                let c = (col - dx) as usize;
                if !is_func[r][c] {
                    let bit = if bit_idx < total_bits {
                        let cw = all_cw[bit_idx / 8];
                        ((cw >> (7 - (bit_idx % 8))) & 1) != 0
                    } else {
                        false
                    };
                    bit_idx += 1;
                    let mask = (r + c).is_multiple_of(2);
                    modules[r][c] = bit ^ mask;
                }
            }
        }
        upward = !upward;
        col -= 2;
    }

    // Write format info for ECC-L (01) + Mask 0 (000) -> data=0b01000, BCH+XOR mask = 0x77c4.
    let fmt = 0x77c4_u32;
    for (i, cell) in modules[8].iter_mut().enumerate().take(6) {
        *cell = ((fmt >> (14 - i)) & 1) != 0;
    }
    modules[8][7] = ((fmt >> 8) & 1) != 0;
    modules[8][8] = ((fmt >> 7) & 1) != 0;
    modules[7][8] = ((fmt >> 6) & 1) != 0;
    for i in 9..15 {
        modules[14 - i][8] = ((fmt >> (14 - i)) & 1) != 0;
    }
    for i in 0..8 {
        modules[8][size - 1 - i] = ((fmt >> i) & 1) != 0;
    }
    for i in 8..15 {
        modules[size - 15 + i][8] = ((fmt >> i) & 1) != 0;
    }
    modules[size - 8][8] = true;

    Some(modules)
}

#[component]
pub fn QrDisplay(
    #[prop(into)] content: Signal<String>,
    #[prop(into)] countdown_secs: Signal<u64>,
    #[prop(into)] status_text: Signal<String>,
) -> impl IntoView {
    let copied = RwSignal::new(false);

    let matrix = Memo::new(move |_| {
        let text = content.get();
        if text.is_empty() {
            None
        } else {
            encode_qr_matrix(&text)
        }
    });

    let svg_markup = move || {
        matrix.get().map(|grid| {
            let n = grid.len();
            let quiet = 4usize;
            let total = n + quiet * 2;
            let mut path = String::with_capacity(n * n * 8);
            for (r, row) in grid.iter().enumerate() {
                for (c, &dark) in row.iter().enumerate() {
                    if dark {
                        let x = c + quiet;
                        let y = r + quiet;
                        path.push_str(&format!("M{x},{y}h1v1h-1z"));
                    }
                }
            }
            format!(
                r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {total} {total}" shape-rendering="crispEdges" class="qingmei-qr-svg"><rect width="{total}" height="{total}" fill="#ffffff"/><path d="{path}" fill="#0f172a"/></svg>"##
            )
        })
    };

    view! {
        <div class="qingmei-qr-box">
            <div class="qingmei-qr-frame">
                {move || {
                    if let Some(svg) = svg_markup() {
                        view! { <div inner_html=svg></div> }.into_any()
                    } else {
                        view! {
                            <div style="width:204px;height:204px;display:flex;align-items:center;justify-content:center;color:var(--text-muted);font-size:13px;text-align:center;">
                                "正在获取二维码..."
                            </div>
                        }.into_any()
                    }
                }}
            </div>

            <div class="qingmei-row" style="justify-content:center;">
                <span class="qingmei-badge qingmei-badge--accent">{move || status_text.get()}</span>
                <Show when=move || { countdown_secs.get() > 0 }>
                    <span class="qingmei-badge">
                        {move || format!("有效倒计时 {}s", countdown_secs.get())}
                    </span>
                </Show>
            </div>

            <Show when=move || !content.get().is_empty()>
                <div class="qingmei-stack" style="width:100%; gap:6px;">
                    <div class="qingmei-qr-content-raw">{move || content.get()}</div>
                    <div class="qingmei-row" style="justify-content:center;">
                        <button
                            type="button"
                            class="qingmei-btn qingmei-btn--sm"
                            on:click=move |_| {
                                copied.set(true);
                            }
                        >
                            {move || if copied.get() { "已展示二维码链接（可长按/复制）" } else { "显示扫码原始链接" }}
                        </button>
                    </div>
                </div>
            </Show>
        </div>
    }
}

#[cfg(test)]
mod tests {
    use super::encode_qr_matrix;

    #[test]
    fn encodes_standard_qr_url() {
        let matrix = encode_qr_matrix("https://www.zhumavip.com/login?qrKey=abc123456").unwrap();
        assert_eq!(matrix.len(), matrix[0].len());
        assert!(matrix.len() >= 25);
        // Top-left finder pattern center (3, 3) must be dark.
        assert!(matrix[3][3]);
    }
}
