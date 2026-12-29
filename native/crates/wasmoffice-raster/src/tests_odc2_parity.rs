//! Focused ODC2 parity, hint consumption, chart cache, mask budget, and negative tests.

use std::collections::HashMap;

use crate::budget::{RenderBudgetLimits, RenderOutput};
use crate::cache::{CacheKey, SceneCache};
use crate::chart_cache::ChartTileCache;
use crate::cursor::{SceneRect, decode_scene};
use crate::error::RasterError;
use crate::executor::{ExecuteOptions, execute_flat_scene_rgba, execute_flat_scene_rgba_with_cache};
use crate::opcodes::*;
use crate::raster_hints::js_round;
use crate::surface::{DecodedRasterImage, RenderBackground};

struct ParityBuilder {
    words: Vec<u8>,
    pool: Vec<u8>,
    strings: HashMap<String, i32>,
    count: usize,
}

impl ParityBuilder {
    fn new() -> Self {
        Self {
            words: Vec::new(),
            pool: Vec::new(),
            strings: HashMap::new(),
            count: 0,
        }
    }

    fn i32(&mut self, v: i32) {
        self.words.extend_from_slice(&v.to_le_bytes());
    }

    fn num(&mut self, v: f64) {
        self.words.extend_from_slice(&(v as f32).to_le_bytes());
    }

    fn bool(&mut self, v: bool) {
        self.i32(if v { 1 } else { 0 });
    }

    fn rect(&mut self, x: f64, y: f64, w: f64, h: f64) {
        self.num(x);
        self.num(y);
        self.num(w);
        self.num(h);
    }

    fn matrix(&mut self, a: f64, b: f64, c: f64, d: f64, e: f64, f: f64) {
        for v in [a, b, c, d, e, f] {
            self.num(v);
        }
    }

    fn str_id(&mut self, s: &str) -> i32 {
        if let Some(&id) = self.strings.get(s) {
            return id;
        }
        let id = self.count as i32;
        self.count += 1;
        self.strings.insert(s.to_owned(), id);
        self.pool.extend_from_slice(&(s.len() as i32).to_le_bytes());
        self.pool.extend_from_slice(s.as_bytes());
        id
    }

    fn str(&mut self, s: &str) {
        let id = self.str_id(s);
        self.i32(id);
    }

    fn no_shading(&mut self) {
        self.i32(-1);
    }

    fn nested<F: FnOnce(&mut Self) -> i32>(&mut self, f: F) {
        let saved = std::mem::take(&mut self.words);
        let cmd_count = f(self);
        let body = std::mem::replace(&mut self.words, saved);
        self.i32((body.len() + 4) as i32);
        self.i32(cmd_count);
        self.words.extend_from_slice(&body);
    }

    fn fill_rect(&mut self, x: f64, y: f64, w: f64, h: f64, color: &str, frac: bool) {
        self.i32(OP_FILL_RECT);
        self.rect(x, y, w, h);
        self.str(color);
        self.bool(frac);
    }

    fn stroke_rect(&mut self, x: f64, y: f64, w: f64, h: f64, color: &str, lw: f64, frac: bool) {
        self.i32(OP_STROKE_RECT);
        self.rect(x, y, w, h);
        self.str(color);
        self.num(lw);
        self.bool(frac);
    }

    fn glyphs(&mut self, x: f64, y: f64, color: &str, upem: i32, scale: f64, list: &[(&str, f64, f64)]) {
        self.i32(OP_GLYPHS);
        self.num(x);
        self.num(y);
        self.str(color);
        self.i32(list.len() as i32);
        self.i32(list.len() as i32);
        self.i32(upem);
        self.bool(false);
        self.num(0.0);
        self.num(scale);
        self.num(scale);
        for &(key, gx, gy) in list {
            self.str(key);
            self.num(gx);
            self.num(gy);
        }
    }

    fn clip_rect(&mut self, x: f64, y: f64, w: f64, h: f64) {
        self.i32(OP_CLIP_RECT);
        self.rect(x, y, w, h);
        self.no_shading();
    }

    fn transform(&mut self, a: f64, b: f64, c: f64, d: f64, e: f64, f: f64) {
        self.i32(OP_TRANSFORM);
        self.matrix(a, b, c, d, e, f);
    }

    fn build<F: FnOnce(&mut Self) -> i32>(
        &mut self,
        w: f64,
        h: f64,
        stroke_raster: i32,
        glyph_raster: i32,
        backing_clip: bool,
        build_cmds: F,
    ) -> Vec<u8> {
        self.words.clear();
        self.pool.clear();
        self.strings.clear();
        self.count = 0;
        let cmd_count = build_cmds(self);
        let mut reg = Vec::new();
        reg.extend_from_slice(&w.to_le_bytes());
        reg.extend_from_slice(&h.to_le_bytes());
        reg.extend_from_slice(&stroke_raster.to_le_bytes());
        reg.extend_from_slice(&glyph_raster.to_le_bytes());
        reg.extend_from_slice(&(if backing_clip { 1i32 } else { 0i32 }).to_le_bytes());
        reg.extend_from_slice(&cmd_count.to_le_bytes());
        reg.extend_from_slice(&self.words);

        let dir = 0i32.to_le_bytes();
        let header_bytes = 32usize;
        let dir_off = header_bytes + reg.len();
        let pool_off = dir_off + dir.len();
        let mut out = Vec::with_capacity(pool_off + self.pool.len());
        out.extend_from_slice(&ODC2_MAGIC.to_le_bytes());
        out.extend_from_slice(&1i32.to_le_bytes());
        out.extend_from_slice(&(pool_off as i32).to_le_bytes());
        out.extend_from_slice(&(self.count as i32).to_le_bytes());
        out.extend_from_slice(&0i32.to_le_bytes());
        out.extend_from_slice(&(pool_off as i32).to_le_bytes());
        out.extend_from_slice(&(dir_off as i32).to_le_bytes());
        out.extend_from_slice(&(header_bytes as i32).to_le_bytes());
        out.extend_from_slice(&reg);
        out.extend_from_slice(&dir);
        out.extend_from_slice(&self.pool);
        out
    }

    fn build_single_node(
        &mut self,
        w: f64,
        h: f64,
        stroke_raster: i32,
        glyph_raster: i32,
        backing_clip: bool,
        node_id: &str,
        bounds: SceneRect,
        color: &str,
    ) -> Vec<u8> {
        self.words.clear();
        self.pool.clear();
        self.strings.clear();
        self.count = 0;
        self.fill_rect(bounds.x, bounds.y, bounds.width, bounds.height, color, false);
        let cmd_end = 4 + self.words.len();
        let mut reg = Vec::new();
        reg.extend_from_slice(&w.to_le_bytes());
        reg.extend_from_slice(&h.to_le_bytes());
        reg.extend_from_slice(&stroke_raster.to_le_bytes());
        reg.extend_from_slice(&glyph_raster.to_le_bytes());
        reg.extend_from_slice(&(if backing_clip { 1i32 } else { 0i32 }).to_le_bytes());
        reg.extend_from_slice(&1i32.to_le_bytes());
        reg.extend_from_slice(&self.words);

        let nid = self.str_id(node_id);
        let mut dir = Vec::new();
        dir.extend_from_slice(&1i32.to_le_bytes());
        dir.extend_from_slice(&nid.to_le_bytes());
        dir.extend_from_slice(&4i32.to_le_bytes());
        dir.extend_from_slice(&(cmd_end as i32).to_le_bytes());
        dir.extend_from_slice(&1i32.to_le_bytes());
        dir.extend_from_slice(&(stroke_raster as u64 ^ (glyph_raster as u64) << 8).to_le_bytes());
        dir.extend_from_slice(&bounds.x.to_le_bytes());
        dir.extend_from_slice(&bounds.y.to_le_bytes());
        dir.extend_from_slice(&bounds.width.to_le_bytes());
        dir.extend_from_slice(&bounds.height.to_le_bytes());

        let header_bytes = 32usize;
        let dir_off = header_bytes + reg.len();
        let pool_off = dir_off + dir.len();
        let mut out = Vec::with_capacity(pool_off + self.pool.len());
        out.extend_from_slice(&ODC2_MAGIC.to_le_bytes());
        out.extend_from_slice(&1i32.to_le_bytes());
        out.extend_from_slice(&(pool_off as i32).to_le_bytes());
        out.extend_from_slice(&(self.count as i32).to_le_bytes());
        out.extend_from_slice(&0i32.to_le_bytes());
        out.extend_from_slice(&(pool_off as i32).to_le_bytes());
        out.extend_from_slice(&(dir_off as i32).to_le_bytes());
        out.extend_from_slice(&(header_bytes as i32).to_le_bytes());
        out.extend_from_slice(&reg);
        out.extend_from_slice(&dir);
        out.extend_from_slice(&self.pool);
        out
    }
}

fn region_diff(a: &[u8], b: &[u8], w: usize, x0: usize, x1: usize, h: usize) -> usize {
    let mut count = 0usize;
    for y in 0..h {
        for x in x0..x1 {
            let idx = (y * w + x) * 4;
            if a[idx..idx + 4] != b[idx..idx + 4] {
                count += 1;
            }
        }
    }
    count
}

#[test]
fn integer_screen_glyphs_and_pixel_centers_toggle_and_restore() {
    let mut outlines = HashMap::new();
    outlines.insert("box".to_owned(), "M 0 0 L 10 0 L 10 10 L 0 10 Z".to_owned());
    let opts = ExecuteOptions {
        outlines: Some(&outlines),
        ..ExecuteOptions::default()
    };
    let build_scene = |mode: &str| {
        let mut b = ParityBuilder::new();
        b.build(64.0, 64.0, RASTER_INTEGER, RASTER_FRACTIONAL, false, |b| {
            b.clip_rect(0.0, 0.0, 64.0, 64.0);
            match mode {
                "toggled" => {
                    b.clip_rect(0.0, 0.0, 64.0, 64.0);
                    b.i32(OP_INTEGER_SCREEN_GLYPHS);
                    b.glyphs(0.0, 0.0, "000000", 10, 1.0, &[("box", 10.75, 10.75)]);
                    b.i32(OP_RESTORE);
                    b.glyphs(0.0, 0.0, "ff0000", 10, 1.0, &[("box", 30.75, 10.75)]);
                }
                "pixel_centers" => {
                    b.clip_rect(0.0, 0.0, 64.0, 64.0);
                    b.i32(OP_INTEGER_SCREEN_GLYPHS);
                    b.i32(OP_PIXEL_CENTERS);
                    b.glyphs(0.0, 0.0, "000000", 10, 1.0, &[("box", 10.75, 10.75)]);
                    b.i32(OP_RESTORE);
                    b.glyphs(0.0, 0.0, "ff0000", 10, 1.0, &[("box", 30.75, 10.75)]);
                }
                _ => {
                    b.glyphs(0.0, 0.0, "000000", 10, 1.0, &[("box", 10.75, 10.75)]);
                    b.glyphs(0.0, 0.0, "ff0000", 10, 1.0, &[("box", 30.75, 10.75)]);
                }
            }
            b.i32(OP_RESTORE);
            match mode {
                "toggled" => 7,
                "pixel_centers" => 8,
                _ => 4,
            }
        })
    };
    let base = execute_flat_scene_rgba(&build_scene("baseline"), &opts).unwrap();
    let tog = execute_flat_scene_rgba(&build_scene("toggled"), &opts).unwrap();
    let pc = execute_flat_scene_rgba(&build_scene("pixel_centers"), &opts).unwrap();
    assert!(region_diff(&base.rgba, &tog.rgba, 64, 8, 24, 64) > 0);
    assert_eq!(region_diff(&base.rgba, &tog.rgba, 64, 28, 44, 64), 0);
    assert!(region_diff(&tog.rgba, &pc.rgba, 64, 8, 24, 64) > 0);
    assert_eq!(region_diff(&base.rgba, &pc.rgba, 64, 28, 44, 64), 0);
}

#[test]
fn stroke_raster_modes_and_js_round_parity() {
    assert_eq!(js_round(0.49999999999999994), 0.0);
    assert_eq!(js_round(0.5), 1.0);
    assert_eq!(js_round(-0.5), 0.0);
    assert_eq!(js_round(-1.5), -1.0);

    let build_stroke = |stroke_mode: i32, frac: bool| {
        let mut b = ParityBuilder::new();
        b.build(32.0, 32.0, stroke_mode, RASTER_INTEGER, false, |b| {
            // Center 4.8 with lw=0.4 gives [4.6, 5.0]: integer -> [4,5], coverage -> [5,6], fractional -> AA.
            b.stroke_rect(4.8, 4.8, 10.0, 10.0, "ff0000", 0.4, frac);
            1
        })
    };
    let opts = ExecuteOptions::default();
    let int_res = execute_flat_scene_rgba(&build_stroke(RASTER_INTEGER, false), &opts).unwrap();
    let frac_res = execute_flat_scene_rgba(&build_stroke(RASTER_FRACTIONAL, true), &opts).unwrap();
    let cov_res = execute_flat_scene_rgba(&build_stroke(RASTER_COVERAGE, true), &opts).unwrap();
    assert_ne!(int_res.rgba, frac_res.rgba);
    assert_ne!(int_res.rgba, cov_res.rgba);
    assert_ne!(frac_res.rgba, cov_res.rgba);
}

#[test]
fn chart_tile_cache_hit_invalidation_and_nesting_limit() {
    let build_chart = |key: &str, color: &str, glyph_mode: i32| {
        let mut b = ParityBuilder::new();
        b.build(32.0, 32.0, RASTER_INTEGER, glyph_mode, false, |b| {
            b.clip_rect(0.0, 0.0, 32.0, 32.0);
            b.clip_rect(0.0, 0.0, 32.0, 32.0);
            b.clip_rect(4.0, 4.0, 16.0, 16.0);
            b.transform(1.0, 0.0, 0.0, 1.0, 0.0, 0.0);
            b.i32(OP_CHART_TILE);
            b.str(key);
            b.nested(|cb| {
                cb.fill_rect(4.0, 4.0, 16.0, 16.0, color, false);
                1
            });
            for _ in 0..4 {
                b.i32(OP_RESTORE);
            }
            9
        })
    };
    let opts = ExecuteOptions::default();
    let mut cache = ChartTileCache::new();
    let r1 = execute_flat_scene_rgba_with_cache(
        &build_chart("k1", "ff0000", RASTER_INTEGER),
        &opts,
        &mut cache,
    )
    .unwrap();
    assert_eq!(cache.misses(), 1);
    assert_eq!(cache.hits(), 0);
    assert_eq!(cache.len(), 1);

    let r2 = execute_flat_scene_rgba_with_cache(
        &build_chart("k1", "00ff00", RASTER_INTEGER),
        &opts,
        &mut cache,
    )
    .unwrap();
    assert_eq!(cache.hits(), 1);
    assert_eq!(r1.rgba, r2.rgba);

    let r3 = execute_flat_scene_rgba_with_cache(
        &build_chart("k2", "0000ff", RASTER_INTEGER),
        &opts,
        &mut cache,
    )
    .unwrap();
    assert_eq!(cache.misses(), 2);
    assert_ne!(r1.rgba, r3.rgba);

    let _r4 = execute_flat_scene_rgba_with_cache(
        &build_chart("k1", "00ff00", RASTER_FRACTIONAL),
        &opts,
        &mut cache,
    )
    .unwrap();
    assert_eq!(cache.misses(), 3);
    assert_eq!(cache.len(), 3);

    // Nesting > 32 rejected.
    fn wrap_chart(b: &mut ParityBuilder, depth: usize) -> i32 {
        if depth == 0 {
            b.fill_rect(0.0, 0.0, 4.0, 4.0, "000000", false);
            return 1;
        }
        b.i32(OP_CHART_TILE);
        b.str(&format!("c{depth}"));
        b.nested(|nb| wrap_chart(nb, depth - 1));
        1
    }
    let mut b = ParityBuilder::new();
    let deep_chart = b.build(16.0, 16.0, RASTER_INTEGER, RASTER_INTEGER, false, |b| {
        wrap_chart(b, MAX_CHART_NESTING_DEPTH + 1)
    });
    assert!(matches!(
        execute_flat_scene_rgba(&deep_chart, &opts),
        Err(RasterError::LimitExceeded(_))
    ));
}

#[test]
fn cache_invalidates_on_raster_hints_and_tracks_clip_mask_bytes() {
    let rect = SceneRect {
        x: 2.0,
        y: 2.0,
        width: 10.0,
        height: 10.0,
    };
    let s_int = ParityBuilder::new().build_single_node(
        32.0,
        32.0,
        RASTER_INTEGER,
        RASTER_INTEGER,
        false,
        "n1",
        rect,
        "ff0000",
    );
    let s_frac = ParityBuilder::new().build_single_node(
        32.0,
        32.0,
        RASTER_FRACTIONAL,
        RASTER_INTEGER,
        false,
        "n1",
        rect,
        "ff0000",
    );
    let s_clip = ParityBuilder::new().build_single_node(
        32.0,
        32.0,
        RASTER_FRACTIONAL,
        RASTER_INTEGER,
        true,
        "n1",
        rect,
        "ff0000",
    );
    let opts = ExecuteOptions {
        output: RenderOutput::Rgba,
        background: RenderBackground::White,
        ..ExecuteOptions::default()
    };
    let mut cache = SceneCache::new();
    let key = CacheKey::new("s", "v1", 1, 1.0, 32, 32, RenderBackground::White);
    let a = cache.render_cached(key.clone(), &s_int, &opts).unwrap();
    assert!(!a.reused_full);
    let b = cache.render_cached(key.clone(), &s_frac, &opts).unwrap();
    assert!(!b.reused_full);
    assert!(b.incremental_dirty_rect.is_none());
    let c = cache.render_cached(key, &s_clip, &opts).unwrap();
    assert!(!c.reused_full);
    assert!(c.incremental_dirty_rect.is_none());

    // Non-axis-aligned clip path reserves clip-mask bytes (256B) alongside an inner layer (1024B).
    let mut cb = ParityBuilder::new();
    let clip_scene = cb.build(16.0, 16.0, RASTER_INTEGER, RASTER_INTEGER, false, |b| {
        b.i32(OP_CLIP_PATH);
        b.bool(false);
        b.bool(false);
        b.i32(3);
        b.i32(PATH_MOVE);
        b.num(0.0);
        b.num(0.0);
        b.i32(PATH_LINE);
        b.num(16.0);
        b.num(8.0);
        b.i32(PATH_CLOSE);
        b.no_shading();
        b.i32(OP_LAYER);
        b.num(1.0);
        b.nested(|lb| {
            lb.fill_rect(0.0, 0.0, 16.0, 16.0, "ff0000", false);
            1
        });
        b.i32(OP_RESTORE);
        3
    });
    // Base surface 1024 + layer 1024 + scene = 2048 + scene; allow +128B so 256B clip-mask overflows.
    let tight = ExecuteOptions {
        limits: RenderBudgetLimits {
            max_working_set_bytes: clip_scene.len() as u64 + 1024 * 2 + 128,
            ..RenderBudgetLimits::default()
        },
        ..ExecuteOptions::default()
    };
    assert!(matches!(
        execute_flat_scene_rgba(&clip_scene, &tight),
        Err(RasterError::LimitExceeded(_))
    ));
    // With room for clip-mask + effective-mask clones, execution succeeds.
    let roomy = ExecuteOptions {
        limits: RenderBudgetLimits {
            max_working_set_bytes: clip_scene.len() as u64 + 1024 * 4,
            ..RenderBudgetLimits::default()
        },
        ..ExecuteOptions::default()
    };
    assert!(execute_flat_scene_rgba(&clip_scene, &roomy).is_ok());
}

#[test]
fn mask_nesting_depth_and_malformed_negative_inputs() {
    fn wrap_layers(b: &mut ParityBuilder, depth: usize, inner_mask: bool) -> i32 {
        if depth == 0 {
            if inner_mask {
                b.i32(OP_MASK);
                b.bool(false);
                b.str("");
                b.str("");
                b.nested(|mb| {
                    mb.fill_rect(0.0, 0.0, 4.0, 4.0, "ffffff", false);
                    1
                });
                b.nested(|cb| {
                    cb.fill_rect(0.0, 0.0, 4.0, 4.0, "ff0000", false);
                    1
                });
            } else {
                b.fill_rect(0.0, 0.0, 4.0, 4.0, "ff0000", false);
            }
            return 1;
        }
        b.i32(OP_LAYER);
        b.num(1.0);
        b.nested(|nb| wrap_layers(nb, depth - 1, inner_mask));
        1
    }

    // OP_MASK at layer depth 7 nests its mask child at depth 9 (> 8) -> rejected at decode!
    let mask_too_deep = ParityBuilder::new().build(
        16.0,
        16.0,
        RASTER_INTEGER,
        RASTER_INTEGER,
        false,
        |b| wrap_layers(b, MAX_LAYER_DEPTH - 1, true),
    );
    assert!(matches!(
        decode_scene(&mask_too_deep, "mask"),
        Err(RasterError::LimitExceeded(_))
    ));

    // OP_LAYER depth 9 -> rejected.
    let layer_too_deep = ParityBuilder::new().build(
        16.0,
        16.0,
        RASTER_INTEGER,
        RASTER_INTEGER,
        false,
        |b| wrap_layers(b, MAX_LAYER_DEPTH + 1, false),
    );
    assert!(matches!(
        decode_scene(&layer_too_deep, "layer"),
        Err(RasterError::LimitExceeded(_))
    ));

    // State stack > 128 -> rejected.
    let stack_deep = ParityBuilder::new().build(16.0, 16.0, RASTER_INTEGER, RASTER_INTEGER, false, |b| {
        for _ in 0..=MAX_STATE_STACK_DEPTH {
            b.transform(1.0, 0.0, 0.0, 1.0, 0.0, 0.0);
        }
        for _ in 0..=MAX_STATE_STACK_DEPTH {
            b.i32(OP_RESTORE);
        }
        ((MAX_STATE_STACK_DEPTH + 1) * 2) as i32
    });
    assert!(matches!(
        execute_flat_scene_rgba(&stack_deep, &ExecuteOptions::default()),
        Err(RasterError::LimitExceeded(_))
    ));

    // Missing image placeholder + invalid string index.
    let bad_str = ParityBuilder::new().build(16.0, 16.0, RASTER_INTEGER, RASTER_INTEGER, false, |b| {
        b.i32(OP_FILL_RECT);
        b.rect(0.0, 0.0, 4.0, 4.0);
        b.i32(999);
        b.bool(false);
        1
    });
    assert!(execute_flat_scene_rgba(&bad_str, &ExecuteOptions::default()).is_err());

    // Image placeholder renders cleanly with tracked clip/rect.
    let img_scene = ParityBuilder::new().build(16.0, 16.0, RASTER_INTEGER, RASTER_INTEGER, false, |b| {
        b.i32(OP_IMAGE);
        b.rect(0.0, 0.0, 8.0, 8.0);
        b.str("sample");
        b.i32(SAMPLE_LINEAR);
        b.bool(false);
        b.bool(false);
        1
    });
    let mut images = HashMap::new();
    images.insert(
        "sample".to_owned(),
        DecodedRasterImage {
            width: 1,
            height: 1,
            rgba: vec![10, 20, 30, 255],
            colors: None,
        },
    );
    let ok = execute_flat_scene_rgba(
        &img_scene,
        &ExecuteOptions {
            images: Some(&images),
            ..ExecuteOptions::default()
        },
    )
    .unwrap();
    assert_eq!(&ok.rgba[0..4], &[10, 20, 30, 255]);
}

#[test]
fn subpixel_hollow_stroke_rect_preserves_transparent_interior() {
    let scene = ParityBuilder::new().build(
        48.0,
        15.0,
        RASTER_COVERAGE,
        RASTER_INTEGER,
        false,
        |b| {
            b.stroke_rect(0.0, 0.0, 48.0, 15.0, "d9dce1", 0.5, false);
            1
        },
    );
    let out = execute_flat_scene_rgba(
        &scene,
        &ExecuteOptions {
            scale: Some(1.0 / 12.0),
            background: RenderBackground::Transparent,
            ..ExecuteOptions::default()
        },
    )
    .unwrap();
    let zero_alpha = out.rgba.chunks_exact(4).filter(|p| p[3] == 0).count();
    assert!(
        zero_alpha > 0,
        "expected transparent interior pixels, got 0 in {}x{}",
        out.width,
        out.height
    );
}
