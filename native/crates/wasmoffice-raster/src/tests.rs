use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};

use crate::budget::{RenderBudgetLimits, RenderOutput, WorkingSetTracker};
use crate::cache::{CacheKey, SceneCache};
use crate::color::parse_css_color;
use crate::cursor::{SceneRect, decode_scene};
use crate::error::RasterError;
use crate::executor::{ExecuteOptions, encode_png_rgba, execute_flat_scene, execute_flat_scene_rgba};
use crate::opcodes::*;
use crate::path::parse_svg_path;
use crate::surface::{DecodedRasterImage, RenderBackground};

struct SceneBuilder {
    words: Vec<u8>,
    pool: Vec<u8>,
    strings: HashMap<String, i32>,
    string_list: Vec<String>,
    wide: bool,
}

impl SceneBuilder {
    fn new(wide: bool) -> Self {
        Self {
            words: Vec::new(),
            pool: Vec::new(),
            strings: HashMap::new(),
            string_list: Vec::new(),
            wide,
        }
    }

    fn i32(&mut self, v: i32) {
        self.words.extend_from_slice(&v.to_le_bytes());
    }

    fn bool(&mut self, v: bool) {
        self.i32(if v { 1 } else { 0 });
    }

    fn num(&mut self, v: f64) {
        if self.wide {
            self.words.extend_from_slice(&v.to_le_bytes());
        } else {
            self.words.extend_from_slice(&(v as f32).to_le_bytes());
        }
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

    fn string_id(&mut self, s: &str) -> i32 {
        if let Some(&id) = self.strings.get(s) {
            return id;
        }
        let id = self.string_list.len() as i32;
        self.strings.insert(s.to_owned(), id);
        self.string_list.push(s.to_owned());
        self.pool.extend_from_slice(&(s.len() as i32).to_le_bytes());
        self.pool.extend_from_slice(s.as_bytes());
        id
    }

    fn str(&mut self, s: &str) {
        let id = self.string_id(s);
        self.i32(id);
    }

    fn no_shading(&mut self) {
        self.i32(-1);
    }

    fn nested<F: FnOnce(&mut Self)>(&mut self, f: F) {
        let parent = std::mem::take(&mut self.words);
        f(self);
        let body = std::mem::replace(&mut self.words, parent);
        self.i32(body.len() as i32);
        self.words.extend_from_slice(&body);
    }

    fn build_single_region<F: FnOnce(&mut Self) -> i32>(
        &mut self,
        w: f64,
        h: f64,
        build_cmds: F,
    ) -> Vec<u8> {
        let nodes_meta: Vec<(String, usize, usize, i32, u64, SceneRect)> = Vec::new();
        self.build_single_region_with_nodes(w, h, nodes_meta, build_cmds)
    }

    fn build_single_region_with_nodes<F: FnOnce(&mut Self) -> i32>(
        &mut self,
        w: f64,
        h: f64,
        nodes_meta: Vec<(String, usize, usize, i32, u64, SceneRect)>,
        build_cmds: F,
    ) -> Vec<u8> {
        self.words.clear();
        self.words.extend_from_slice(&w.to_le_bytes());
        self.words.extend_from_slice(&h.to_le_bytes());
        self.i32(RASTER_INTEGER);
        self.i32(RASTER_INTEGER);
        self.bool(false);
        let count_pos = self.words.len();
        self.i32(0);
        let count = build_cmds(self);
        self.words[count_pos..count_pos + 4].copy_from_slice(&count.to_le_bytes());

        let mut dir = Vec::new();
        dir.extend_from_slice(&(nodes_meta.len() as i32).to_le_bytes());
        for (id, start, end, cmd_count, hash, bounds) in nodes_meta {
            let sid = self.string_id(&id);
            dir.extend_from_slice(&sid.to_le_bytes());
            dir.extend_from_slice(&(start as i32).to_le_bytes());
            dir.extend_from_slice(&(end as i32).to_le_bytes());
            dir.extend_from_slice(&cmd_count.to_le_bytes());
            dir.extend_from_slice(&hash.to_le_bytes());
            dir.extend_from_slice(&bounds.x.to_le_bytes());
            dir.extend_from_slice(&bounds.y.to_le_bytes());
            dir.extend_from_slice(&bounds.width.to_le_bytes());
            dir.extend_from_slice(&bounds.height.to_le_bytes());
        }

        let header_bytes = (7 + 1) * 4;
        let dir_off = header_bytes + self.words.len();
        let geo_off = dir_off + dir.len();
        let pool_off = geo_off;

        let mut out = Vec::with_capacity(pool_off + self.pool.len());
        out.extend_from_slice(&ODC2_MAGIC.to_le_bytes());
        out.extend_from_slice(&1i32.to_le_bytes());
        out.extend_from_slice(&(pool_off as i32).to_le_bytes());
        out.extend_from_slice(&(self.string_list.len() as i32).to_le_bytes());
        out.extend_from_slice(&(if self.wide { 1i32 } else { 0i32 }).to_le_bytes());
        out.extend_from_slice(&(geo_off as i32).to_le_bytes());
        out.extend_from_slice(&(dir_off as i32).to_le_bytes());
        out.extend_from_slice(&(header_bytes as i32).to_le_bytes());
        out.extend_from_slice(&self.words);
        out.extend_from_slice(&dir);
        out.extend_from_slice(&self.pool);
        out
    }

    fn emit_fill_rect(&mut self, x: f64, y: f64, w: f64, h: f64, color: &str) {
        self.i32(OP_FILL_RECT);
        self.rect(x, y, w, h);
        self.str(color);
        self.bool(false);
    }

    fn emit_style(&mut self, fill_alpha: f64, stroke_alpha: f64, even_odd: bool, cap: i32, join: i32, miter: f64, dash: &[f64], dash_offset: f64, blend: i32) {
        self.i32(OP_STYLE);
        self.num(fill_alpha);
        self.num(stroke_alpha);
        self.bool(even_odd);
        self.i32(cap);
        self.i32(join);
        self.num(miter);
        self.i32(dash.len() as i32);
        for &d in dash {
            self.num(d);
        }
        self.num(dash_offset);
        self.i32(blend);
    }

    fn emit_rect_path_segs(&mut self, x: f64, y: f64, w: f64, h: f64) {
        self.i32(5);
        self.i32(PATH_MOVE);
        self.num(x);
        self.num(y);
        self.i32(PATH_LINE);
        self.num(x + w);
        self.num(y);
        self.i32(PATH_LINE);
        self.num(x + w);
        self.num(y + h);
        self.i32(PATH_LINE);
        self.num(x);
        self.num(y + h);
        self.i32(PATH_CLOSE);
    }
}

fn build_multi_node_scene(node1_color: &str, node2_color: &str) -> Vec<u8> {
    let mut b = SceneBuilder::new(false);
    // Compute byte offsets manually relative to command stream start (after 28-byte region header).
    let mut cmds = Vec::new();
    let mut write_node = |color: &str, x: f64, y: f64, w: f64, h: f64| -> (usize, usize) {
        let start = 4 + cmds.len();
        cmds.extend_from_slice(&OP_FILL_RECT.to_le_bytes());
        for v in [x, y, w, h] {
            cmds.extend_from_slice(&(v as f32).to_le_bytes());
        }
        let sid = b.string_id(color);
        cmds.extend_from_slice(&sid.to_le_bytes());
        cmds.extend_from_slice(&0i32.to_le_bytes());
        let end = 4 + cmds.len();
        (start, end)
    };
    let (s1, e1) = write_node(node1_color, 4.0, 4.0, 20.0, 20.0);
    let (s2, e2) = write_node(node2_color, 40.0, 30.0, 16.0, 18.0);
    let h1 = fnv1a(node1_color.as_bytes());
    let h2 = fnv1a(node2_color.as_bytes());

    let mut reg = Vec::new();
    reg.extend_from_slice(&64.0f64.to_le_bytes());
    reg.extend_from_slice(&64.0f64.to_le_bytes());
    reg.extend_from_slice(&RASTER_INTEGER.to_le_bytes());
    reg.extend_from_slice(&RASTER_INTEGER.to_le_bytes());
    reg.extend_from_slice(&0i32.to_le_bytes());
    reg.extend_from_slice(&2i32.to_le_bytes());
    reg.extend_from_slice(&cmds);

    let mut dir = Vec::new();
    dir.extend_from_slice(&2i32.to_le_bytes());
    for (name, start, end, hash, rect) in [
        (
            "n1",
            s1,
            e1,
            h1,
            SceneRect {
                x: 4.0,
                y: 4.0,
                width: 20.0,
                height: 20.0,
            },
        ),
        (
            "n2",
            s2,
            e2,
            h2,
            SceneRect {
                x: 40.0,
                y: 30.0,
                width: 16.0,
                height: 18.0,
            },
        ),
    ] {
        let sid = b.string_id(name);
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
    let mut out = Vec::with_capacity(pool_off + b.pool.len());
    out.extend_from_slice(&ODC2_MAGIC.to_le_bytes());
    out.extend_from_slice(&1i32.to_le_bytes());
    out.extend_from_slice(&(pool_off as i32).to_le_bytes());
    out.extend_from_slice(&(b.string_list.len() as i32).to_le_bytes());
    out.extend_from_slice(&0i32.to_le_bytes());
    out.extend_from_slice(&(pool_off as i32).to_le_bytes());
    out.extend_from_slice(&(dir_off as i32).to_le_bytes());
    out.extend_from_slice(&(header_bytes as i32).to_le_bytes());
    out.extend_from_slice(&reg);
    out.extend_from_slice(&dir);
    out.extend_from_slice(&b.pool);
    out
}

fn fnv1a(bytes: &[u8]) -> u64 {
    let mut h = 14695981039346656037u64;
    for &b in bytes {
        h ^= b as u64;
        h = h.wrapping_mul(1099511628211u64);
    }
    h
}

fn pixel(rgba: &[u8], w: u32, x: u32, y: u32) -> [u8; 4] {
    let idx = ((y * w + x) * 4) as usize;
    [rgba[idx], rgba[idx + 1], rgba[idx + 2], rgba[idx + 3]]
}

#[test]
fn validates_header_and_rejects_truncation_and_bad_strings() {
    assert!(matches!(
        decode_scene(&[0; 12], "t"),
        Err(RasterError::InvalidScene { offset: 0, .. })
    ));

    let mut bad_magic = vec![0u8; 32];
    bad_magic[0..4].copy_from_slice(&0x12345678i32.to_le_bytes());
    assert!(matches!(
        decode_scene(&bad_magic, "t"),
        Err(RasterError::InvalidScene { offset: 0, .. })
    ));

    // Truncated valid scene.
    let mut b = SceneBuilder::new(false);
    let scene = b.build_single_region(32.0, 32.0, |b| {
        b.emit_fill_rect(0.0, 0.0, 10.0, 10.0, "#ff0000");
        1
    });
    assert!(decode_scene(&scene[..scene.len() - 3], "t").is_err());

    // Negative retained string reference rejected without retained pool.
    let mut retained = Vec::new();
    retained.extend_from_slice(&ODC2_MAGIC.to_le_bytes());
    retained.extend_from_slice(&0i32.to_le_bytes()); // 0 regions
    retained.extend_from_slice(&28i32.to_le_bytes()); // pool
    retained.extend_from_slice(&1i32.to_le_bytes()); // 1 string
    retained.extend_from_slice(&0i32.to_le_bytes()); // narrow
    retained.extend_from_slice(&28i32.to_le_bytes()); // geo
    retained.extend_from_slice(&28i32.to_le_bytes()); // dir
    retained.extend_from_slice(&(-1i32).to_le_bytes()); // retained ref
    assert!(matches!(
        decode_scene(&retained, "t"),
        Err(RasterError::InvalidScene { .. })
    ));

    // Invalid UTF-8 in string pool.
    let mut bad_utf8 = Vec::new();
    bad_utf8.extend_from_slice(&ODC2_MAGIC.to_le_bytes());
    bad_utf8.extend_from_slice(&0i32.to_le_bytes());
    bad_utf8.extend_from_slice(&28i32.to_le_bytes());
    bad_utf8.extend_from_slice(&1i32.to_le_bytes());
    bad_utf8.extend_from_slice(&0i32.to_le_bytes());
    bad_utf8.extend_from_slice(&28i32.to_le_bytes());
    bad_utf8.extend_from_slice(&28i32.to_le_bytes());
    bad_utf8.extend_from_slice(&2i32.to_le_bytes());
    bad_utf8.extend_from_slice(&[0xff, 0xfe]);
    assert!(matches!(
        decode_scene(&bad_utf8, "t"),
        Err(RasterError::InvalidScene { .. })
    ));

    // Huge array count rejected without OOM.
    let mut b2 = SceneBuilder::new(false);
    let huge = b2.build_single_region(16.0, 16.0, |b| {
        b.i32(OP_PATH);
        b.i32(100_000_000);
        1
    });
    assert!(matches!(
        decode_scene(&huge, "t"),
        Err(RasterError::InvalidScene { .. })
    ));
}

#[test]
fn reports_unknown_opcode_with_exact_byte_offset() {
    let mut b = SceneBuilder::new(false);
    let scene = b.build_single_region(32.0, 32.0, |b| {
        b.emit_fill_rect(0.0, 0.0, 4.0, 4.0, "#112233");
        b.i32(99);
        2
    });
    // Header(32) + RegionHeader(28) + CmdCount(4) + FillRect(4+16+4+4=28) = 92
    let expected_offset = 92isize;
    match decode_scene(&scene, "page:1") {
        Err(RasterError::UnsupportedOpcode {
            target,
            opcode,
            offset,
        }) => {
            assert_eq!(target, "page:1");
            assert_eq!(opcode, 99);
            assert_eq!(offset, expected_offset);
        }
        other => panic!("expected UnsupportedOpcode, got {other:?}"),
    }
}

#[test]
fn rejects_stack_underflow_and_unclosed_state() {
    let mut b = SceneBuilder::new(false);
    let underflow = b.build_single_region(16.0, 16.0, |b| {
        b.i32(OP_RESTORE);
        1
    });
    assert!(matches!(
        execute_flat_scene_rgba(&underflow, &ExecuteOptions::default()),
        Err(RasterError::InvalidScene { .. })
    ));

    let mut b2 = SceneBuilder::new(false);
    let unclosed = b2.build_single_region(16.0, 16.0, |b| {
        b.i32(OP_CLIP_RECT);
        b.rect(0.0, 0.0, 8.0, 8.0);
        b.no_shading();
        1
    });
    assert!(matches!(
        execute_flat_scene_rgba(&unclosed, &ExecuteOptions::default()),
        Err(RasterError::InvalidScene { .. })
    ));
}

#[test]
fn executes_all_25_opcodes_and_produces_expected_pixels() {
    let mut outlines = HashMap::new();
    outlines.insert("g1".to_owned(), "M 0 0 L 10 0 L 10 10 L 0 10 Z".to_owned());

    let mut images = HashMap::new();
    images.insert(
        "img1".to_owned(),
        DecodedRasterImage {
            width: 2,
            height: 1,
            rgba: vec![255, 0, 0, 255, 0, 255, 0, 255],
            colors: None,
        },
    );

    let mut b = SceneBuilder::new(true);
    let scene = b.build_single_region(128.0, 128.0, |b| {
        // 0: FillRect
        b.emit_fill_rect(0.0, 0.0, 16.0, 16.0, "#ff0000");

        // 1: GradientRect
        b.i32(OP_GRADIENT_RECT);
        b.rect(16.0, 0.0, 16.0, 16.0);
        b.i32(2);
        b.num(0.0);
        b.str("#0000ff");
        b.num(1.0);
        b.num(1.0);
        b.str("#00ff00");
        b.num(1.0);

        // 2: RadialGradientRect
        b.i32(OP_RADIAL_GRADIENT_RECT);
        b.rect(32.0, 0.0, 16.0, 16.0);
        b.i32(2);
        b.num(0.0);
        b.str("#ffffff");
        b.num(1.0);
        b.num(1.0);
        b.str("#000000");
        b.num(1.0);
        for v in [40.0, 8.0, 0.0, 40.0, 8.0, 8.0] {
            b.num(v);
        }

        // 3: PatternRect
        b.i32(OP_PATTERN_RECT);
        b.rect(48.0, 0.0, 16.0, 16.0);
        b.num(8.0);
        let mask = [0xaa, 0x55, 0xaa, 0x55, 0xaa, 0x55, 0xaa, 0x55];
        b.i32(mask.len() as i32);
        b.words.extend_from_slice(&mask);
        b.str("#ffffff");
        b.str("#000000");
        b.bool(true);

        // 4: StrokeRect
        b.i32(OP_STROKE_RECT);
        b.rect(66.0, 2.0, 12.0, 12.0);
        b.str("#00ff00");
        b.num(2.0);
        b.bool(false);

        // 5: Glyphs
        b.i32(OP_GLYPHS);
        b.num(82.0);
        b.num(2.0);
        b.str("#0000ff");
        b.i32(1);
        b.i32(1);
        b.i32(1000);
        b.bool(false);
        b.num(0.0);
        b.num(1.0);
        b.num(1.0);
        b.str("g1");
        b.num(0.0);
        b.num(0.0);

        // 6: Image (with crop)
        b.i32(OP_IMAGE);
        b.rect(0.0, 20.0, 16.0, 8.0);
        b.str("img1");
        b.i32(SAMPLE_NEAREST);
        b.bool(false);
        b.bool(true);
        b.rect(0.0, 20.0, 16.0, 8.0);
        b.rect(0.0, 20.0, 16.0, 8.0);

        // 24: ImageRow (counts as 2 commands!)
        b.i32(OP_IMAGE_ROW);
        b.i32(2);
        b.str("missing_img");
        b.i32(SAMPLE_AUTO);
        b.bool(false);
        b.num(20.0);
        b.num(8.0);
        b.num(8.0);
        b.num(20.0);
        b.num(30.0);

        // 7: Path
        b.i32(OP_PATH);
        b.emit_rect_path_segs(0.0, 40.0, 10.0, 10.0);
        b.str("#112233");
        b.str("");
        b.num(0.0);
        b.str("");
        b.bool(false);

        // 20: OutlinedPath
        b.i32(OP_OUTLINED_PATH);
        b.emit_rect_path_segs(12.0, 40.0, 10.0, 10.0);
        b.str("#445566");
        b.str("#000000");
        b.num(1.0);
        b.str("rectangles");
        b.bool(false);
        b.emit_rect_path_segs(12.0, 40.0, 10.0, 10.0);
        b.bool(true);
        for v in [12.0, 40.0, 22.0, 50.0] {
            b.num(v);
        }

        // 21: DashedPath
        b.i32(OP_DASHED_PATH);
        b.emit_rect_path_segs(24.0, 40.0, 10.0, 10.0);
        b.str("");
        b.str("#ff00ff");
        b.num(2.0);
        b.str("segments");
        b.bool(false);
        b.i32(1);
        b.i32(2);
        b.num(24.0);
        b.num(45.0);
        b.num(34.0);
        b.num(45.0);

        // 22: RectangleDashedPath
        b.i32(OP_RECTANGLE_DASHED_PATH);
        b.emit_rect_path_segs(36.0, 40.0, 10.0, 10.0);
        b.str("");
        b.str("#00ffff");
        b.num(1.0);
        b.str("rectangles");
        b.bool(false);
        b.i32(1);
        b.i32(0);
        b.num(10.0);
        b.num(0.0);
        b.num(5.0);
        b.bool(false);

        // 23: TextRule
        b.i32(OP_TEXT_RULE);
        b.emit_rect_path_segs(48.0, 44.0, 10.0, 1.0);
        b.str("");
        b.str("#000000");
        b.num(1.0);
        b.str("segments");
        b.bool(false);

        // 8 + 11 + 12 + 0 + 13: Transform, PixelCenters, IntegerScreenGlyphs, FillRect, Restore
        b.i32(OP_TRANSFORM);
        b.matrix(1.0, 0.0, 0.0, 1.0, 60.0, 40.0);
        b.i32(OP_PIXEL_CENTERS);
        b.i32(OP_INTEGER_SCREEN_GLYPHS);
        b.emit_fill_rect(0.0, 0.0, 10.0, 10.0, "#102030");
        b.i32(OP_RESTORE);

        // 9 + 10 + 0 + 13: ClipRect with axial shading, Style (Multiply), FillRect, Restore
        b.i32(OP_CLIP_RECT);
        b.rect(0.0, 60.0, 20.0, 20.0);
        b.i32(0);
        b.num(0.0);
        b.num(10.0);
        b.num(60.0);
        b.bool(true);
        b.bool(true);
        b.emit_style(0.5, 1.0, false, 0, 0, 10.0, &[], 0.0, BLEND_MULTIPLY);
        b.emit_fill_rect(0.0, 60.0, 20.0, 20.0, "#ff0000");
        b.i32(OP_RESTORE);

        // 15 + 0 + 13: ClipPath (path + evenOdd)
        b.i32(OP_CLIP_PATH);
        b.bool(true);
        b.bool(false);
        b.emit_rect_path_segs(24.0, 60.0, 10.0, 10.0);
        b.no_shading();
        b.emit_fill_rect(24.0, 60.0, 20.0, 20.0, "#00aa00");
        b.i32(OP_RESTORE);

        // 25 + 0 + 13: ImageFrame
        b.i32(OP_IMAGE_FRAME);
        b.rect(48.0, 60.0, 10.0, 10.0);
        b.emit_fill_rect(48.0, 60.0, 20.0, 20.0, "#aa00aa");
        b.i32(OP_RESTORE);

        // 16: Layer
        b.i32(OP_LAYER);
        b.num(0.5);
        b.nested(|b| {
            b.i32(1);
            b.emit_fill_rect(64.0, 60.0, 10.0, 10.0, "#0000ff");
        });

        // 17: Mask (with luminosity + backdrop + transfer)
        b.i32(OP_MASK);
        b.bool(true);
        b.str("000000");
        b.str("");
        b.nested(|b| {
            b.i32(1);
            b.emit_fill_rect(80.0, 60.0, 10.0, 10.0, "#808080");
        });
        b.nested(|b| {
            b.i32(1);
            b.emit_fill_rect(80.0, 60.0, 10.0, 10.0, "#ff0000");
        });

        // 18: Tile (direct replay)
        b.i32(OP_TILE);
        b.num(8.0);
        b.num(8.0);
        b.i32(2);
        b.i32(1);
        b.matrix(1.0, 0.0, 0.0, 1.0, 0.0, 90.0);
        b.num(1.0);
        b.num(1.0);
        b.bool(true);
        b.nested(|b| {
            b.i32(1);
            b.emit_fill_rect(0.0, 0.0, 4.0, 4.0, "#ff8800");
        });

        // 19: ChartTile
        b.i32(OP_CHART_TILE);
        b.str("chart-1");
        b.nested(|b| {
            b.i32(1);
            b.emit_fill_rect(20.0, 90.0, 8.0, 8.0, "#0088ff");
        });

        // Reset blend and test Color blend mode
        b.emit_style(1.0, 1.0, false, 0, 0, 10.0, &[], 0.0, BLEND_COLOR);
        b.emit_fill_rect(40.0, 90.0, 8.0, 8.0, "#00ff00");

        // Logical command count (ImageRow counts as 2!)
        35
    });

    let opts = ExecuteOptions {
        outlines: Some(&outlines),
        images: Some(&images),
        background: RenderBackground::White,
        ..ExecuteOptions::default()
    };
    let res = execute_flat_scene_rgba(&scene, &opts).expect("all 25 opcodes should execute");
    assert_eq!(res.width, 128);
    assert_eq!(res.height, 128);
    // Spot-check outputs
    assert_eq!(pixel(&res.rgba, 128, 2, 2), [255, 0, 0, 255]); // FillRect
    assert_eq!(pixel(&res.rgba, 128, 85, 5), [0, 0, 255, 255]); // Glyph
    assert_eq!(pixel(&res.rgba, 128, 2, 22), [255, 0, 0, 255]); // Image left pixel
    assert_eq!(pixel(&res.rgba, 128, 14, 22), [0, 255, 0, 255]); // Image right pixel
    assert_eq!(pixel(&res.rgba, 128, 22, 24), [241, 245, 249, 255]); // Missing image placeholder background
    let cross_px = pixel(&res.rgba, 128, 24, 24);
    assert!(cross_px[0] < 241 && cross_px[1] < 245 && cross_px[2] < 249); // Diagonal X cross
    assert_eq!(pixel(&res.rgba, 128, 5, 45), [0x11, 0x22, 0x33, 255]); // Path
    assert_eq!(pixel(&res.rgba, 128, 65, 45), [0x10, 0x20, 0x30, 255]); // Transform + FillRect
    let mul_px = pixel(&res.rgba, 128, 5, 70); // ClipRect(0..10) + 0.5 alpha red on white
    assert!(mul_px[0] == 255 && mul_px[1].abs_diff(128) <= 1 && mul_px[2].abs_diff(128) <= 1 && mul_px[3] == 255);
    assert_eq!(pixel(&res.rgba, 128, 15, 70), [255, 255, 255, 255]); // Clipped out by axial shading
    assert_eq!(pixel(&res.rgba, 128, 52, 65), [0xaa, 0x00, 0xaa, 255]); // ImageFrame inside
    assert_eq!(pixel(&res.rgba, 128, 62, 65), [255, 255, 255, 255]); // ImageFrame outside
    assert_eq!(pixel(&res.rgba, 128, 2, 92), [255, 136, 0, 255]); // Tile col 0
    assert_eq!(pixel(&res.rgba, 128, 10, 92), [255, 136, 0, 255]); // Tile col 1
    assert_eq!(pixel(&res.rgba, 128, 24, 94), [0, 136, 255, 255]); // ChartTile
    // Luminosity mask: gray 128 on red leaves white blended with ~50% red.
    let mp = pixel(&res.rgba, 128, 84, 64);
    assert!(mp[0] == 255 && mp[1] > 100 && mp[1] < 160);
    // Color blend of pure green on white preserves luminance 1.0 -> stays white.
    assert_eq!(pixel(&res.rgba, 128, 44, 94), [255, 255, 255, 255]);
}

#[test]
fn cached_tile_and_layer_depth_and_blend_modes() {
    // Non-replay cached tile (replay = false)
    let mut b = SceneBuilder::new(false);
    let tile_scene = b.build_single_region(32.0, 16.0, |b| {
        b.i32(OP_TILE);
        b.num(8.0);
        b.num(8.0);
        b.i32(4);
        b.i32(2);
        b.matrix(1.0, 0.0, 0.0, 1.0, 0.0, 0.0);
        b.num(1.0);
        b.num(1.0);
        b.bool(false);
        b.nested(|b| {
            b.i32(1);
            b.emit_fill_rect(0.0, 0.0, 4.0, 4.0, "#ff0000");
        });
        1
    });
    let res = execute_flat_scene_rgba(&tile_scene, &ExecuteOptions::default()).unwrap();
    assert_eq!(pixel(&res.rgba, 32, 1, 1), [255, 0, 0, 255]);
    assert_eq!(pixel(&res.rgba, 32, 6, 1), [255, 255, 255, 255]);
    assert_eq!(pixel(&res.rgba, 32, 25, 9), [255, 0, 0, 255]);

    // Deeply nested layers beyond MAX_LAYER_DEPTH (8) rejected cleanly
    let mut b2 = SceneBuilder::new(false);
    let deep = b2.build_single_region(16.0, 16.0, |b| {
        fn emit_nested(b: &mut SceneBuilder, depth: usize) {
            b.i32(OP_LAYER);
            b.num(1.0);
            b.nested(|b| {
                b.i32(1);
                if depth == 0 {
                    b.emit_fill_rect(0.0, 0.0, 4.0, 4.0, "#000000");
                } else {
                    emit_nested(b, depth - 1);
                }
            });
        }
        emit_nested(b, MAX_LAYER_DEPTH);
        1
    });
    assert!(matches!(
        execute_flat_scene_rgba(&deep, &ExecuteOptions::default()),
        Err(RasterError::LimitExceeded(_))
    ));
}

#[test]
fn png_and_straight_rgba_parity_and_chunked_tile_parity() {
    let mut b = SceneBuilder::new(false);
    let scene = b.build_single_region(64.0, 64.0, |b| {
        b.emit_style(0.5, 1.0, false, 0, 0, 10.0, &[], 0.0, BLEND_NORMAL);
        b.emit_fill_rect(10.0, 10.0, 30.0, 30.0, "#ff0000");
        b.emit_style(1.0, 1.0, false, 0, 0, 10.0, &[], 0.0, BLEND_NORMAL);
        b.emit_fill_rect(25.0, 25.0, 20.0, 20.0, "#0080ff80");
        4
    });

    let rgba_res = execute_flat_scene(
        &scene,
        &ExecuteOptions {
            background: RenderBackground::Transparent,
            output: RenderOutput::Rgba,
            ..ExecuteOptions::default()
        },
    )
    .unwrap();
    let png_res = execute_flat_scene(
        &scene,
        &ExecuteOptions {
            background: RenderBackground::Transparent,
            output: RenderOutput::Png,
            ..ExecuteOptions::default()
        },
    )
    .unwrap();

    // Decode PNG and compare straight-alpha RGBA pixel-for-pixel.
    let decoder = png::Decoder::new(std::io::Cursor::new(&png_res.bytes));
    let mut reader = decoder.read_info().unwrap();
    let mut buf = vec![0u8; reader.output_buffer_size().unwrap()];
    let info = reader.next_frame(&mut buf).unwrap();
    assert_eq!(info.width, 64);
    assert_eq!(info.height, 64);
    assert_eq!(&buf[..info.buffer_size()], rgba_res.bytes.as_slice());

    // Chunked tile rendering matches untiled rendering byte-for-byte.
    let tiled_res = execute_flat_scene_rgba(
        &scene,
        &ExecuteOptions {
            background: RenderBackground::Transparent,
            tile_size: Some(24),
            ..ExecuteOptions::default()
        },
    )
    .unwrap();
    assert_eq!(tiled_res.rgba, rgba_res.bytes);

    // Custom PNG encoder also produces valid identical PNG pixels.
    let custom_png = encode_png_rgba(64, 64, &rgba_res.bytes).unwrap();
    let dec2 = png::Decoder::new(std::io::Cursor::new(&custom_png));
    let mut r2 = dec2.read_info().unwrap();
    let mut b2 = vec![0u8; r2.output_buffer_size().unwrap()];
    let info2 = r2.next_frame(&mut b2).unwrap();
    assert_eq!(&b2[..info2.buffer_size()], rgba_res.bytes.as_slice());
}

#[test]
fn cache_full_hit_incremental_bit_identical_and_error_isolation() {
    let scene_a = build_multi_node_scene("#ff0000", "#0000ff");
    let scene_b = build_multi_node_scene("#ff0000", "#00ff00");
    let opts = ExecuteOptions {
        background: RenderBackground::White,
        output: RenderOutput::Rgba,
        ..ExecuteOptions::default()
    };

    let mut cache = SceneCache::new();
    let key_a = CacheKey::new("s1", "doc-v1", 1, 1.0, 64, 64, RenderBackground::White);
    let r1 = cache.render_cached(key_a.clone(), &scene_a, &opts).unwrap();
    assert!(!r1.reused_full);
    assert!(r1.incremental_dirty_rect.is_none());

    // Exact cache hit.
    let r2 = cache.render_cached(key_a.clone(), &scene_a, &opts).unwrap();
    assert!(r2.reused_full);
    assert_eq!(r1.bytes, r2.bytes);

    // Budget rejection must NOT pollute or erase existing cache entry.
    let tight_opts = ExecuteOptions {
        limits: RenderBudgetLimits {
            max_edge: 32,
            ..RenderBudgetLimits::default()
        },
        output: RenderOutput::Rgba,
        ..ExecuteOptions::default()
    };
    assert!(matches!(
        cache.render_cached(key_a.clone(), &scene_b, &tight_opts),
        Err(RasterError::LimitExceeded(_))
    ));
    let r_after_err = cache.render_cached(key_a.clone(), &scene_a, &opts).unwrap();
    assert!(r_after_err.reused_full);
    assert_eq!(r_after_err.bytes, r1.bytes);

    // Dirty-rect incremental redraw MUST be bit-identical to full redraw.
    let key_b = CacheKey::new("s1", "doc-v2", 1, 1.0, 64, 64, RenderBackground::White);
    let inc = cache.render_cached(key_b, &scene_b, &opts).unwrap();
    assert!(!inc.reused_full);
    assert!(inc.incremental_dirty_rect.is_some());

    let full = execute_flat_scene_rgba(&scene_b, &opts).unwrap();
    assert_eq!(inc.bytes, full.rgba);

    // Resource generation change invalidates cache reuse.
    let key_gen2 = CacheKey::new("s1", "doc-v2", 2, 1.0, 64, 64, RenderBackground::White);
    let r_gen2 = cache.render_cached(key_gen2, &scene_b, &opts).unwrap();
    assert!(!r_gen2.reused_full);
    assert!(r_gen2.incremental_dirty_rect.is_none());
}

#[test]
fn cancellation_colors_svg_paths_and_working_set_tracker() {
    let mut b = SceneBuilder::new(false);
    let scene = b.build_single_region(16.0, 16.0, |b| {
        b.emit_fill_rect(0.0, 0.0, 16.0, 16.0, "#ff0000");
        1
    });
    let flag = AtomicBool::new(true);
    let opts = ExecuteOptions {
        cancel: Some(&flag),
        ..ExecuteOptions::default()
    };
    assert!(matches!(
        execute_flat_scene_rgba(&scene, &opts),
        Err(RasterError::Aborted)
    ));
    flag.store(false, Ordering::Relaxed);
    assert!(execute_flat_scene_rgba(&scene, &opts).is_ok());

    assert_eq!(parse_css_color("#f0a").unwrap(), [255, 0, 170, 255]);
    assert_eq!(parse_css_color("#f0a8").unwrap(), [255, 0, 170, 136]);
    assert_eq!(parse_css_color("rgba(255, 128, 0, 0.5)").unwrap(), [255, 128, 0, 128]);
    assert_eq!(parse_css_color("rgb(100% 0% 50% / 50%)").unwrap(), [255, 0, 128, 128]);
    assert_eq!(parse_css_color("transparent").unwrap(), [0, 0, 0, 0]);
    assert!(parse_css_color("not-a-color").is_err());

    let p = parse_svg_path("M0 0 h10 v10 H0 C0 10 0 5 0 0 S2 2 5 5 Q6 6 8 8 T10 10 z").unwrap();
    assert!(p.is_some());

    let mut tracker = WorkingSetTracker::new(1024).unwrap();
    tracker.reserve(600, "a").unwrap();
    assert!(tracker.reserve(500, "b").is_err());
    assert!(tracker.reserve(u64::MAX, "overflow").is_err());
    assert_eq!(tracker.live_bytes(), 600);
    tracker.release(600);
    assert_eq!(tracker.live_bytes(), 0);
    assert_eq!(tracker.peak_bytes(), 600);
}
