//! Regression tests for tiled working-set accounting (F11) and z-order cache invalidation (F25).

use std::collections::HashMap;
use std::sync::{Arc, Mutex};

use tiny_skia::{Pixmap, PremultipliedColorU8};

use crate::budget::{RenderBudgetLimits, RenderOutput, WorkingSetTracker};
use crate::cache::{CacheKey, SceneCache};
use crate::cursor::SceneRect;
use crate::error::RasterError;
use crate::executor::{
    ExecuteOptions, encode_tracked_output, execute_flat_scene, execute_flat_scene_rgba,
    png_encode_overhead_bytes,
};
use crate::opcodes::*;
use crate::surface::{RenderBackground, unpremultiply_rgba};

fn fnv1a(bytes: &[u8]) -> u64 {
    let mut h = 14695981039346656037u64;
    for &b in bytes {
        h ^= b as u64;
        h = h.wrapping_mul(1099511628211u64);
    }
    h
}

struct NodeSpec<'a> {
    id: &'a str,
    color: &'a str,
    rect: SceneRect,
}

fn build_nodes_scene(width: f64, height: f64, nodes: &[NodeSpec<'_>]) -> Vec<u8> {
    let mut strings: HashMap<String, i32> = HashMap::new();
    let mut string_list: Vec<String> = Vec::new();
    let mut pool = Vec::new();
    let mut intern = |s: &str| -> i32 {
        if let Some(&id) = strings.get(s) {
            return id;
        }
        let id = string_list.len() as i32;
        strings.insert(s.to_owned(), id);
        string_list.push(s.to_owned());
        pool.extend_from_slice(&(s.len() as i32).to_le_bytes());
        pool.extend_from_slice(s.as_bytes());
        id
    };

    let mut cmds = Vec::new();
    let mut entries = Vec::with_capacity(nodes.len());
    for node in nodes {
        let start = 4 + cmds.len();
        cmds.extend_from_slice(&OP_FILL_RECT.to_le_bytes());
        for v in [node.rect.x, node.rect.y, node.rect.width, node.rect.height] {
            cmds.extend_from_slice(&(v as f32).to_le_bytes());
        }
        let cid = intern(node.color);
        cmds.extend_from_slice(&cid.to_le_bytes());
        cmds.extend_from_slice(&0i32.to_le_bytes());
        let end = 4 + cmds.len();
        entries.push((node.id, start, end, fnv1a(node.color.as_bytes()), node.rect));
    }

    let mut reg = Vec::new();
    reg.extend_from_slice(&width.to_le_bytes());
    reg.extend_from_slice(&height.to_le_bytes());
    reg.extend_from_slice(&RASTER_INTEGER.to_le_bytes());
    reg.extend_from_slice(&RASTER_INTEGER.to_le_bytes());
    reg.extend_from_slice(&0i32.to_le_bytes());
    reg.extend_from_slice(&(nodes.len() as i32).to_le_bytes());
    reg.extend_from_slice(&cmds);

    let mut dir = Vec::new();
    dir.extend_from_slice(&(entries.len() as i32).to_le_bytes());
    for (name, start, end, hash, rect) in entries {
        let sid = intern(name);
        dir.extend_from_slice(&sid.to_le_bytes());
        dir.extend_from_slice(&(start as i32).to_le_bytes());
        dir.extend_from_slice(&(end as i32).to_le_bytes());
        dir.extend_from_slice(&1i32.to_le_bytes());
        dir.extend_from_slice(&hash.to_le_bytes());
        dir.extend_from_slice(&rect.x.to_le_bytes());
        dir.extend_from_slice(&rect.y.to_le_bytes());
        dir.extend_from_slice(&rect.width.to_le_bytes());
        dir.extend_from_slice(&rect.height.to_le_bytes());
    }

    let header_bytes = 32usize;
    let dir_off = header_bytes + reg.len();
    let pool_off = dir_off + dir.len();
    let mut out = Vec::with_capacity(pool_off + pool.len());
    out.extend_from_slice(&ODC2_MAGIC.to_le_bytes());
    out.extend_from_slice(&1i32.to_le_bytes());
    out.extend_from_slice(&(pool_off as i32).to_le_bytes());
    out.extend_from_slice(&(string_list.len() as i32).to_le_bytes());
    out.extend_from_slice(&0i32.to_le_bytes());
    out.extend_from_slice(&(pool_off as i32).to_le_bytes());
    out.extend_from_slice(&(dir_off as i32).to_le_bytes());
    out.extend_from_slice(&(header_bytes as i32).to_le_bytes());
    out.extend_from_slice(&reg);
    out.extend_from_slice(&dir);
    out.extend_from_slice(&pool);
    out
}

fn pixel(rgba: &[u8], w: u32, x: u32, y: u32) -> [u8; 4] {
    let idx = ((y * w + x) * 4) as usize;
    [rgba[idx], rgba[idx + 1], rgba[idx + 2], rgba[idx + 3]]
}

#[test]
fn tiled_render_enforces_full_pixmap_and_output_working_set() {
    // 2048x2048 RGBA canvas = 16 MiB resident full Pixmap.
    let w = 2048u32;
    let h = 2048u32;
    let full_surface_bytes = u64::from(w) * u64::from(h) * 4;
    let scene = build_nodes_scene(
        w as f64,
        h as f64,
        &[NodeSpec {
            id: "bg",
            color: "#1e293b",
            rect: SceneRect {
                x: 0.0,
                y: 0.0,
                width: w as f64,
                height: h as f64,
            },
        }],
    );

    // Tight limit (1 MiB) exceeds the 64x64 (+gutter) tile size, but is far below the 16 MiB full Pixmap.
    let png_too_tight = ExecuteOptions {
        background: RenderBackground::White,
        output: RenderOutput::Png,
        tile_size: Some(64),
        limits: RenderBudgetLimits {
            max_working_set_bytes: 1024 * 1024,
            ..RenderBudgetLimits::default()
        },
        ..ExecuteOptions::default()
    };
    assert!(matches!(
        execute_flat_scene(&scene, &png_too_tight),
        Err(RasterError::LimitExceeded(_))
    ));

    // 16.25 MiB fits full Pixmap + tile, but NOT full Pixmap + PNG row_buf + encoder state.
    let png_overhead_tight = ExecuteOptions {
        background: RenderBackground::White,
        output: RenderOutput::Png,
        tile_size: Some(64),
        limits: RenderBudgetLimits {
            max_working_set_bytes: full_surface_bytes + 256 * 1024,
            ..RenderBudgetLimits::default()
        },
        ..ExecuteOptions::default()
    };
    assert!(matches!(
        execute_flat_scene(&scene, &png_overhead_tight),
        Err(RasterError::LimitExceeded(_))
    ));

    // 17 MiB fits full Pixmap + tile for RGBA, but NOT full Pixmap + concurrent 16 MiB RGBA output.
    let rgba_too_tight = ExecuteOptions {
        background: RenderBackground::White,
        output: RenderOutput::Rgba,
        tile_size: Some(64),
        limits: RenderBudgetLimits {
            max_working_set_bytes: full_surface_bytes + 1024 * 1024,
            ..RenderBudgetLimits::default()
        },
        ..ExecuteOptions::default()
    };
    assert!(matches!(
        execute_flat_scene_rgba(&scene, &rgba_too_tight),
        Err(RasterError::LimitExceeded(_))
    ));

    // 18 MiB succeeds for streaming PNG (no 16 MiB full demultiplied copy) while accounting for
    // resident full Pixmap + row_buf + encoder state + live PNG output capacity.
    let (row_bytes, encoder_state_bytes) = png_encode_overhead_bytes(w).unwrap();
    let png_ok = ExecuteOptions {
        background: RenderBackground::White,
        output: RenderOutput::Png,
        tile_size: Some(64),
        limits: RenderBudgetLimits {
            max_working_set_bytes: full_surface_bytes + 2 * 1024 * 1024,
            ..RenderBudgetLimits::default()
        },
        ..ExecuteOptions::default()
    };
    let png_res = execute_flat_scene(&scene, &png_ok).expect("tiled streaming PNG within budget");
    assert!(
        png_res.peak_working_set_bytes
            >= full_surface_bytes
                + scene.len() as u64
                + row_bytes
                + encoder_state_bytes
                + png_res.bytes.len() as u64
    );
    assert!(png_res.peak_working_set_bytes < full_surface_bytes * 2);
    assert!(png_res.peak_working_set_bytes <= png_ok.limits.max_working_set_bytes);

    // Sufficient RGBA budget succeeds and reports peak >= 2 * full_surface_bytes + scene.len().
    let rgba_ok = ExecuteOptions {
        background: RenderBackground::White,
        output: RenderOutput::Rgba,
        tile_size: Some(64),
        limits: RenderBudgetLimits {
            max_working_set_bytes: full_surface_bytes * 2 + 2 * 1024 * 1024,
            ..RenderBudgetLimits::default()
        },
        ..ExecuteOptions::default()
    };
    let rgba_res = execute_flat_scene_rgba(&scene, &rgba_ok).expect("tiled RGBA within budget");
    assert!(rgba_res.peak_working_set_bytes >= full_surface_bytes * 2 + scene.len() as u64);
    assert!(rgba_res.peak_working_set_bytes <= rgba_ok.limits.max_working_set_bytes);
}

#[test]
fn cache_falls_back_to_full_redraw_on_z_order_swap_with_distant_edit() {
    let rect_a = SceneRect {
        x: 4.0,
        y: 4.0,
        width: 24.0,
        height: 24.0,
    };
    let rect_b = SceneRect {
        x: 12.0,
        y: 12.0,
        width: 24.0,
        height: 24.0,
    };
    let rect_c = SceneRect {
        x: 46.0,
        y: 46.0,
        width: 14.0,
        height: 14.0,
    };

    let scene_v1 = build_nodes_scene(
        64.0,
        64.0,
        &[
            NodeSpec {
                id: "a",
                color: "#ff0000",
                rect: rect_a,
            },
            NodeSpec {
                id: "b",
                color: "#0000ff",
                rect: rect_b,
            },
            NodeSpec {
                id: "c",
                color: "#00ff00",
                rect: rect_c,
            },
        ],
    );
    // Same order, distant node edited -> still eligible for incremental redraw.
    let scene_v2_same_order = build_nodes_scene(
        64.0,
        64.0,
        &[
            NodeSpec {
                id: "a",
                color: "#ff0000",
                rect: rect_a,
            },
            NodeSpec {
                id: "b",
                color: "#0000ff",
                rect: rect_b,
            },
            NodeSpec {
                id: "c",
                color: "#11aa44",
                rect: rect_c,
            },
        ],
    );
    // Swap overlapping nodes a/b while also changing distant node c.
    let scene_v3_swapped = build_nodes_scene(
        64.0,
        64.0,
        &[
            NodeSpec {
                id: "b",
                color: "#0000ff",
                rect: rect_b,
            },
            NodeSpec {
                id: "a",
                color: "#ff0000",
                rect: rect_a,
            },
            NodeSpec {
                id: "c",
                color: "#ffff00",
                rect: rect_c,
            },
        ],
    );

    let opts = ExecuteOptions {
        background: RenderBackground::White,
        output: RenderOutput::Rgba,
        ..ExecuteOptions::default()
    };
    let mut cache = SceneCache::new();

    let r1 = cache
        .render_cached(
            CacheKey::new("s-z", "v1", 1, 1.0, 64, 64, RenderBackground::White),
            &scene_v1,
            &opts,
        )
        .unwrap();
    assert_eq!(pixel(&r1.bytes, 64, 18, 18), [0, 0, 255, 255]); // b on top of a

    let r2 = cache
        .render_cached(
            CacheKey::new("s-z", "v2", 1, 1.0, 64, 64, RenderBackground::White),
            &scene_v2_same_order,
            &opts,
        )
        .unwrap();
    assert!(r2.incremental_dirty_rect.is_some());
    assert_eq!(pixel(&r2.bytes, 64, 18, 18), [0, 0, 255, 255]);

    let r3 = cache
        .render_cached(
            CacheKey::new("s-z", "v3", 1, 1.0, 64, 64, RenderBackground::White),
            &scene_v3_swapped,
            &opts,
        )
        .unwrap();
    assert!(r3.incremental_dirty_rect.is_none());
    let full_v3 = execute_flat_scene_rgba(&scene_v3_swapped, &opts).unwrap();
    assert_eq!(r3.bytes, full_v3.rgba);
    assert_eq!(pixel(&r3.bytes, 64, 18, 18), [255, 0, 0, 255]); // a now on top of b
    assert_eq!(pixel(&r3.bytes, 64, 52, 52), [255, 255, 0, 255]); // c updated
}

#[test]
fn cached_png_render_enforces_streaming_working_set() {
    // 1024x1024 RGBA canvas = 4 MiB resident Pixmap.
    let w = 1024u32;
    let h = 1024u32;
    let full_surface_bytes = u64::from(w) * u64::from(h) * 4;
    let (row_bytes, encoder_state_bytes) = png_encode_overhead_bytes(w).unwrap();
    let scene = build_nodes_scene(
        w as f64,
        h as f64,
        &[NodeSpec {
            id: "bg",
            color: "#334155",
            rect: SceneRect {
                x: 0.0,
                y: 0.0,
                width: w as f64,
                height: h as f64,
            },
        }],
    );
    let scene_v2 = build_nodes_scene(
        w as f64,
        h as f64,
        &[NodeSpec {
            id: "bg",
            color: "#475569",
            rect: SceneRect {
                x: 0.0,
                y: 0.0,
                width: w as f64,
                height: h as f64,
            },
        }],
    );
    let key = CacheKey::new("s-png", "v1", 1, 1.0, w, h, RenderBackground::White);
    let tight_opts = ExecuteOptions {
        background: RenderBackground::White,
        output: RenderOutput::Png,
        limits: RenderBudgetLimits {
            max_working_set_bytes: full_surface_bytes + 256 * 1024,
            ..RenderBudgetLimits::default()
        },
        ..ExecuteOptions::default()
    };
    let hit_ok_opts = ExecuteOptions {
        background: RenderBackground::White,
        output: RenderOutput::Png,
        limits: RenderBudgetLimits {
            // Fits full Pixmap + row_buf + encoder state + compressed solid PNG, NOT 2 * full Pixmap.
            max_working_set_bytes: full_surface_bytes + 2 * 1024 * 1024,
            ..RenderBudgetLimits::default()
        },
        ..ExecuteOptions::default()
    };
    let miss_ok_opts = ExecuteOptions {
        background: RenderBackground::White,
        output: RenderOutput::Png,
        limits: RenderBudgetLimits {
            max_working_set_bytes: full_surface_bytes * 2 + 2 * 1024 * 1024,
            ..RenderBudgetLimits::default()
        },
        ..ExecuteOptions::default()
    };
    let mut cache = SceneCache::new();

    // Cold miss with tight budget is rejected and does not populate cache.
    assert!(matches!(
        cache.render_cached(key.clone(), &scene, &tight_opts),
        Err(RasterError::LimitExceeded(_))
    ));
    assert!(!cache.has_session("s-png"));

    // Sufficient miss budget populates cache and records peak.
    let first = cache
        .render_cached(key.clone(), &scene, &miss_ok_opts)
        .expect("cached PNG miss within budget");
    assert!(!first.reused_full);
    assert!(first.peak_working_set_bytes >= full_surface_bytes * 2 + scene.len() as u64);
    assert!(first.peak_working_set_bytes <= miss_ok_opts.limits.max_working_set_bytes);

    // Full cache hit with tight budget (< full_pixmap + row_buf + encoder_state) is rejected.
    assert!(matches!(
        cache.render_cached(key.clone(), &scene, &tight_opts),
        Err(RasterError::LimitExceeded(_))
    ));
    assert!(cache.has_session("s-png"));

    // Full cache hit succeeds with streaming budget (< 2 * full_pixmap) and reports live peak.
    let hit = cache
        .render_cached(key, &scene, &hit_ok_opts)
        .expect("cached PNG hit within streaming budget");
    assert!(hit.reused_full);
    assert_eq!(hit.bytes, first.bytes);
    assert!(
        hit.peak_working_set_bytes
            >= full_surface_bytes
                + scene.len() as u64
                + row_bytes
                + encoder_state_bytes
                + hit.bytes.len() as u64
    );
    assert!(hit.peak_working_set_bytes <= hit_ok_opts.limits.max_working_set_bytes);

    // Incremental/fallback redraw with tight budget is also rejected without evicting existing entry.
    let key_v2 = CacheKey::new("s-png", "v2", 1, 1.0, w, h, RenderBackground::White);
    assert!(matches!(
        cache.render_cached(key_v2, &scene_v2, &tight_opts),
        Err(RasterError::LimitExceeded(_))
    ));
    assert!(cache.has_session("s-png"));
}

#[test]
fn streaming_png_budgets_live_high_entropy_output_and_releases_temps() {
    let w = 1024u32;
    let h = 1024u32;
    let full_surface_bytes = u64::from(w) * u64::from(h) * 4;
    let (row_bytes, encoder_state_bytes) = png_encode_overhead_bytes(w).unwrap();
    let mut pixmap = Pixmap::new(w, h).expect("pixmap allocation");
    // Deterministic splitmix64-style noisy premultiplied RGBA so compressed PNG is multi-MiB.
    let mut state = 0x9e37_79b9_7f4a_7c15u64;
    for px in pixmap.pixels_mut() {
        state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = state;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        z ^= z >> 31;
        let r = (z & 0xff) as u8;
        let g = ((z >> 8) & 0xff) as u8;
        let b = ((z >> 16) & 0xff) as u8;
        *px = PremultipliedColorU8::from_rgba(r, g, b, 255).unwrap();
    }

    // Generous budget measures the actual high-entropy compressed PNG length and concurrent peak.
    let generous_limits = RenderBudgetLimits {
        max_working_set_bytes: full_surface_bytes * 4,
        max_output_bytes: full_surface_bytes * 2,
        ..RenderBudgetLimits::default()
    };
    let tracker_ok = Arc::new(Mutex::new(
        WorkingSetTracker::new(generous_limits.max_working_set_bytes).unwrap(),
    ));
    tracker_ok
        .lock()
        .unwrap()
        .reserve(full_surface_bytes, "full-pixmap")
        .unwrap();
    let (png_bytes, ok_peak) =
        encode_tracked_output(&pixmap, RenderOutput::Png, generous_limits, &tracker_ok)
            .expect("high-entropy streaming PNG within generous budget");
    let actual_png_len = png_bytes.len() as u64;
    assert!(
        actual_png_len > 2 * 1024 * 1024,
        "expected multi-MiB high-entropy PNG, got {actual_png_len} bytes"
    );
    assert!(ok_peak >= full_surface_bytes + row_bytes + encoder_state_bytes + actual_png_len);
    assert!(ok_peak <= generous_limits.max_working_set_bytes);
    assert_eq!(
        tracker_ok.lock().unwrap().live_bytes(),
        full_surface_bytes + png_bytes.capacity() as u64
    );

    // Budget covering pixmap + row_buf + encoder_state, but NOT the compressed PNG, fails mid-encode.
    let tight_ws_limit = full_surface_bytes + row_bytes + encoder_state_bytes + actual_png_len / 2;
    let tight_limits = RenderBudgetLimits {
        max_working_set_bytes: tight_ws_limit,
        max_output_bytes: full_surface_bytes * 2,
        ..RenderBudgetLimits::default()
    };
    let tracker_tight = Arc::new(Mutex::new(WorkingSetTracker::new(tight_ws_limit).unwrap()));
    tracker_tight
        .lock()
        .unwrap()
        .reserve(full_surface_bytes, "full-pixmap")
        .unwrap();
    assert!(matches!(
        encode_tracked_output(&pixmap, RenderOutput::Png, tight_limits, &tracker_tight),
        Err(RasterError::LimitExceeded(_))
    ));
    assert_eq!(tracker_tight.lock().unwrap().live_bytes(), full_surface_bytes);

    // max_output_bytes breach mid-encode also returns LimitExceeded and releases temp reservations.
    let max_out_limits = RenderBudgetLimits {
        max_working_set_bytes: full_surface_bytes * 4,
        max_output_bytes: actual_png_len / 2,
        ..RenderBudgetLimits::default()
    };
    let tracker_out = Arc::new(Mutex::new(
        WorkingSetTracker::new(max_out_limits.max_working_set_bytes).unwrap(),
    ));
    tracker_out
        .lock()
        .unwrap()
        .reserve(full_surface_bytes, "full-pixmap")
        .unwrap();
    assert!(matches!(
        encode_tracked_output(&pixmap, RenderOutput::Png, max_out_limits, &tracker_out),
        Err(RasterError::LimitExceeded(_))
    ));
    assert_eq!(tracker_out.lock().unwrap().live_bytes(), full_surface_bytes);

    // Tight sufficient budget (clamping Vec doubling near ceiling) succeeds cleanly.
    let exact_ok_limit = full_surface_bytes + row_bytes + encoder_state_bytes + actual_png_len + 64 * 1024;
    let exact_ok_limits = RenderBudgetLimits {
        max_working_set_bytes: exact_ok_limit,
        max_output_bytes: full_surface_bytes * 2,
        ..RenderBudgetLimits::default()
    };
    let tracker_exact = Arc::new(Mutex::new(WorkingSetTracker::new(exact_ok_limit).unwrap()));
    tracker_exact
        .lock()
        .unwrap()
        .reserve(full_surface_bytes, "full-pixmap")
        .unwrap();
    let (png_exact, exact_peak) =
        encode_tracked_output(&pixmap, RenderOutput::Png, exact_ok_limits, &tracker_exact)
            .expect("high-entropy PNG succeeds when growth is clamped to budget");
    assert_eq!(png_exact, png_bytes);
    assert!(exact_peak >= full_surface_bytes + row_bytes + encoder_state_bytes + actual_png_len);
    assert!(exact_peak <= exact_ok_limit);
}

#[test]
fn streaming_png_preserves_demultiplied_rgba_pixel_parity() {
    let samples = [
        // (premul r, g, b, a) -> expected straight RGBA matching tiny-skia & unpremultiply_rgba
        (0u8, 0u8, 0u8, 0u8, [0u8, 0, 0, 0]),
        (2, 3, 5, 40, [13, 19, 32, 40]),
        (64, 32, 96, 128, [128, 64, 191, 128]),
        (153, 99, 54, 180, [217, 140, 77, 180]),
        (10, 20, 30, 255, [10, 20, 30, 255]),
        (255, 0, 127, 255, [255, 0, 127, 255]),
    ];
    let w = samples.len() as u32;
    let h = 2u32;
    let mut pixmap = Pixmap::new(w, h).unwrap();
    for y in 0..h {
        for (x, &(r, g, b, a, _)) in samples.iter().enumerate() {
            let idx = (y * w + x as u32) as usize;
            pixmap.pixels_mut()[idx] = PremultipliedColorU8::from_rgba(r, g, b, a).unwrap();
        }
    }

    let full_surface_bytes = u64::from(w) * u64::from(h) * 4;
    let limits = RenderBudgetLimits::default();
    let tracker = Arc::new(Mutex::new(
        WorkingSetTracker::new(limits.max_working_set_bytes).unwrap(),
    ));
    tracker
        .lock()
        .unwrap()
        .reserve(full_surface_bytes, "full-pixmap")
        .unwrap();
    let (png_bytes, _) = encode_tracked_output(&pixmap, RenderOutput::Png, limits, &tracker)
        .expect("encode parity PNG");

    let decoder = png::Decoder::new(std::io::Cursor::new(&png_bytes));
    let mut reader = decoder.read_info().expect("decode parity PNG header");
    let mut decoded = vec![0u8; reader.output_buffer_size().expect("output buffer size")];
    let info = reader.next_frame(&mut decoded).expect("decode parity PNG frame");
    assert_eq!(info.width, w);
    assert_eq!(info.height, h);
    let decoded_rgba = &decoded[..info.buffer_size()];
    assert_eq!(decoded_rgba, unpremultiply_rgba(pixmap.data()).as_slice());

    for y in 0..h {
        for (x, &(_, _, _, _, expected)) in samples.iter().enumerate() {
            assert_eq!(pixel(decoded_rgba, w, x as u32, y), expected);
        }
    }
}
