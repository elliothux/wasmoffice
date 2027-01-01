//! Unit & integration tests for WOSC v2 codec, all 26 opcodes, TTF parsing, and masks.

use vello_common::kurbo::BezPath;
use wasmoffice_raster::cpu_ops::compute_mask_alpha;
use wasmoffice_raster::*;

fn make_node(id: u64, z: i32, bounds: Rect, op: DrawOp) -> DrawNode {
    DrawNode {
        id,
        region_id: 1,
        spatial_id: 0,
        clip_id: 0,
        style_id: 0,
        z_order: z,
        bounds,
        resource_refs: Vec::new(),
        op,
    }
}

fn non_white_in_roi(rgba: &[u8], w: u16, roi: PixelRoi) -> u64 {
    let mut c = 0u64;
    let stride = usize::from(w) * 4;
    for y in roi.y..roi.y + roi.h {
        let row = y as usize * stride;
        for x in roi.x..roi.x + roi.w {
            let i = row + x as usize * 4;
            if rgba[i] != 255 || rgba[i + 1] != 255 || rgba[i + 2] != 255 {
                c += 1;
            }
        }
    }
    c
}

fn register_test_assets(assets: &mut AssetStore) {
    let mut bp = BezPath::new();
    bp.move_to((50.0, 0.0));
    bp.line_to((450.0, 0.0));
    bp.line_to((450.0, 700.0));
    bp.line_to((50.0, 700.0));
    bp.close_path();
    assets
        .register_glyph_outline(
            DesignOutlineKey {
                face_id: 1,
                face_version: 1,
                glyph_id: 1,
                var_coords_hash: 0,
            },
            bp,
            1000,
        )
        .unwrap();
    let mut rgba = Vec::with_capacity(2 * 2 * 4);
    rgba.extend_from_slice(&[20, 120, 220, 255]);
    rgba.extend_from_slice(&[220, 60, 40, 255]);
    rgba.extend_from_slice(&[40, 200, 90, 255]);
    rgba.extend_from_slice(&[240, 200, 30, 255]);
    assets.register_image_rgba(7, 1, 2, 2, rgba).unwrap();
}

#[test]
fn wosc_v2_roundtrip_all_26_opcodes_and_delta_ops() {
    let segs = vec![
        PathSeg::Move { x: 0.0, y: 0.0 },
        PathSeg::Line { x: 10.0, y: 0.0 },
        PathSeg::Cubic {
            x1: 12.0,
            y1: 2.0,
            x2: 14.0,
            y2: 8.0,
            x: 10.0,
            y: 10.0,
        },
        PathSeg::Close,
    ];
    let stops = vec![
        GradientStop {
            offset: 0.0,
            color: Rgba8::new(255, 0, 0, 255),
        },
        GradientStop {
            offset: 1.0,
            color: Rgba8::new(0, 0, 255, 255),
        },
    ];
    let draw_ops = vec![
        DrawOp::FillRect {
            rect: Rect::new(1.0, 2.0, 3.0, 4.0),
            color: Rgba8::new(10, 20, 30, 255),
        },
        DrawOp::GradientRect {
            rect: Rect::new(0.0, 0.0, 20.0, 20.0),
            x0: 0.0,
            y0: 0.0,
            x1: 20.0,
            y1: 20.0,
            has_clip_halfplane: true,
            stops: stops.clone(),
        },
        DrawOp::RadialGradientRect {
            rect: Rect::new(0.0, 0.0, 20.0, 20.0),
            cx0: 10.0,
            cy0: 10.0,
            r0: 1.0,
            cx1: 10.0,
            cy1: 10.0,
            r1: 10.0,
            stops: stops.clone(),
        },
        DrawOp::PatternRect {
            rect: Rect::new(0.0, 0.0, 20.0, 20.0),
            img_id: 7,
            img_ver: 1,
            tile_w: 8.0,
            tile_h: 8.0,
            sample_mode: SampleMode::Nearest,
        },
        DrawOp::StrokeRect {
            rect: Rect::new(1.0, 1.0, 10.0, 10.0),
            stroke_w: 1.0,
            color: Rgba8::new(0, 0, 0, 255),
            raster_mode: RasterMode::Integer,
        },
        DrawOp::Glyphs {
            face_id: 1,
            face_ver: 1,
            font_size: 16.0,
            color: Rgba8::new(0, 0, 0, 255),
            integer_snap: true,
            glyphs: vec![GlyphPos {
                glyph_id: 1,
                x: -0.4,
                y: 12.5,
            }],
        },
        DrawOp::Image {
            rect: Rect::new(0.0, 0.0, 10.0, 10.0),
            img_id: 7,
            img_ver: 1,
            sample_mode: SampleMode::Linear,
        },
        DrawOp::Path {
            is_stroke: false,
            even_odd: true,
            stroke_w: 1.5,
            color: Rgba8::new(1, 2, 3, 255),
            segs: segs.clone(),
        },
        DrawOp::Transform(Mat2D::translate(5.0, -3.0)),
        DrawOp::ClipRect(Rect::new(0.0, 0.0, 50.0, 50.0)),
        DrawOp::Style {
            fill_alpha: 0.5,
            stroke_alpha: 0.8,
            blend_mode: BlendMode::SoftLight,
        },
        DrawOp::PixelCenters(true),
        DrawOp::IntegerScreenGlyphs(true),
        DrawOp::Restore,
        DrawOp::ClipPath {
            even_odd: true,
            segs: segs.clone(),
        },
        DrawOp::Layer {
            opacity: 0.75,
            blend_mode: BlendMode::Overlay,
            clip_bounds: Rect::new(0.0, 0.0, 40.0, 40.0),
        },
        DrawOp::Mask {
            mask_kind: MaskKind::Luminosity,
            mask_bounds: Rect::new(0.0, 0.0, 30.0, 30.0),
            prims: vec![
                MaskPrim::Rect {
                    rect: Rect::new(0.0, 0.0, 10.0, 10.0),
                    color: Rgba8::new(255, 255, 255, 255),
                },
                MaskPrim::Radial {
                    cx0: 5.0,
                    cy0: 5.0,
                    r0: 0.0,
                    cx1: 5.0,
                    cy1: 5.0,
                    r1: 5.0,
                    stops,
                },
                MaskPrim::Path {
                    even_odd: false,
                    color: Rgba8::new(0, 255, 0, 255),
                    segs: segs.clone(),
                },
            ],
        },
        DrawOp::Tile {
            tile_id: 99,
            rect: Rect::new(0.0, 0.0, 8.0, 8.0),
            rx: 2,
            ry: 3,
            color: Rgba8::new(50, 60, 70, 255),
        },
        DrawOp::ChartTile {
            chart_id: 77,
            rect: Rect::new(0.0, 0.0, 40.0, 30.0),
            bars: vec![ChartBar {
                rect: Rect::new(5.0, 10.0, 8.0, 20.0),
                color: Rgba8::new(20, 80, 200, 255),
            }],
        },
        DrawOp::OutlinedPath {
            stroke_w: 2.0,
            fill: Rgba8::new(255, 200, 0, 255),
            stroke: Rgba8::new(0, 0, 0, 255),
            even_odd: false,
            segs: segs.clone(),
        },
        DrawOp::DashedPath {
            stroke_w: 2.0,
            color: Rgba8::new(20, 20, 20, 255),
            dash_offset: 1.0,
            dashes: vec![4.0, 2.0],
            segs,
        },
        DrawOp::RectangleDashedPath {
            rect: Rect::new(0.0, 0.0, 20.0, 10.0),
            stroke_w: 1.5,
            color: Rgba8::new(0, 0, 255, 255),
            dash_offset: 0.5,
            dashes: vec![3.0, 1.5],
        },
        DrawOp::TextRule {
            x0: 0.0,
            y0: 5.0,
            x1: 20.0,
            y1: 5.0,
            thickness: 1.0,
            color: Rgba8::new(0, 0, 0, 255),
            integer_snap: true,
        },
        DrawOp::ImageRow {
            x: 0.0,
            y: 0.0,
            item_w: 10.0,
            item_h: 10.0,
            gap: 2.0,
            images: vec![(7, 1), (7, 1)],
        },
        DrawOp::ImageFrame {
            x: 0.0,
            y: 0.0,
            w: 20.0,
            h: 20.0,
            border_w: 2.0,
            border_rgba: Rgba8::new(0, 0, 0, 255),
            img_id: 7,
            img_ver: 1,
            sample_mode: SampleMode::Auto,
        },
        DrawOp::BitmapGlyph {
            rect: Rect::new(1.0, 2.0, 8.0, 8.0),
            img_id: 7,
            img_ver: 1,
            color: Rgba8::new(200, 0, 100, 255),
            integer_snap: true,
        },
    ];
    assert_eq!(draw_ops.len(), 26);

    let mut ops = vec![
        SceneDeltaOp::SetViewport(ViewportSpec {
            scroll_x: 0.0,
            scroll_y: 0.0,
            width: 800.0,
            height: 600.0,
            zoom: 1.0,
            prefetch_margin: 128.0,
        }),
        SceneDeltaOp::UpsertSpatial {
            spatial_id: 1,
            matrix: Mat2D::scale(2.0, 2.0),
        },
        SceneDeltaOp::UpsertClip {
            clip_id: 1,
            clip: ClipSpec::GradientHalfPlane {
                x0: 0.0,
                y0: 0.0,
                x1: 10.0,
                y1: 0.0,
                keep_positive: true,
            },
        },
        SceneDeltaOp::UpsertStyle {
            style_id: 1,
            style: StyleSpec::default(),
        },
    ];
    for (i, op) in draw_ops.into_iter().enumerate() {
        ops.push(SceneDeltaOp::InsertNode(make_node(
            i as u64 + 1,
            i as i32,
            Rect::new(0.0, 0.0, 20.0, 20.0),
            op,
        )));
    }
    ops.push(SceneDeltaOp::UpdateOverlay(vec![OverlayItem {
        kind: OverlayKind::Caret,
        rect: Rect::new(10.0, 10.0, 2.0, 16.0),
        color: Rgba8::new(0, 0, 0, 255),
    }]));

    let frame = SceneFrame::Reset {
        generation: 1,
        doc_version: 7,
        required_resources: vec![ResourceRef::image(7, 1)],
        ops,
    };
    let wire = encode_wosc_frame(&frame).unwrap();
    assert_eq!(&wire[0..4], b"WOSC");
    assert_eq!(u32::from_le_bytes([wire[4], wire[5], wire[6], wire[7]]), 2);
    let decoded = decode_wosc_frame(&wire).unwrap();
    assert_eq!(decoded, frame);
}

#[test]
fn wosc_rejects_bad_opcode_14_crc_magic_version_truncation_trailing_and_nan() {
    let valid = encode_wosc_frame(&SceneFrame::Reset {
        generation: 1,
        doc_version: 1,
        required_resources: vec![],
        ops: vec![SceneDeltaOp::InsertNode(make_node(
            1,
            0,
            Rect::new(0.0, 0.0, 10.0, 10.0),
            DrawOp::Restore,
        ))],
    })
    .unwrap();

    // Bad opcode 14
    let mut bad_op = valid.clone();
    *bad_op.last_mut().unwrap() = 14;
    let crc = crc32_ieee(&bad_op[WOSC_HEADER_LEN..]);
    bad_op[40..44].copy_from_slice(&crc.to_le_bytes());
    assert!(matches!(
        decode_wosc_frame(&bad_op),
        Err(RasterError::InvalidOpcode(14))
    ));

    // Bad CRC32
    let mut bad_crc = valid.clone();
    bad_crc[40] ^= 0x01;
    assert!(matches!(
        decode_wosc_frame(&bad_crc),
        Err(RasterError::InvalidCrc { .. })
    ));

    // Bad magic
    let mut bad_magic = valid.clone();
    bad_magic[0] = b'X';
    assert!(matches!(
        decode_wosc_frame(&bad_magic),
        Err(RasterError::InvalidHeader(_))
    ));

    // Bad version
    let mut bad_ver = valid.clone();
    bad_ver[4] = 3;
    assert!(matches!(
        decode_wosc_frame(&bad_ver),
        Err(RasterError::InvalidHeader(_))
    ));

    // Truncated
    assert!(matches!(
        decode_wosc_frame(&valid[..10]),
        Err(RasterError::Truncated { .. })
    ));

    // Trailing byte
    let mut trailing = valid.clone();
    trailing.push(0);
    assert!(matches!(
        decode_wosc_frame(&trailing),
        Err(RasterError::InvalidLength(_))
    ));

    // NaN on encode
    let nan_frame = SceneFrame::Reset {
        generation: 1,
        doc_version: 1,
        required_resources: vec![],
        ops: vec![SceneDeltaOp::InsertNode(make_node(
            1,
            0,
            Rect::new(f64::NAN, 0.0, 1.0, 1.0),
            DrawOp::Restore,
        ))],
    };
    assert!(matches!(
        encode_wosc_frame(&nan_frame),
        Err(RasterError::InvalidFloat(_))
    ));

    // Known SHA-256 vector ("abc")
    assert_eq!(
        sha256_hex(b"abc"),
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    );
}

#[test]
fn every_leaf_opcode_renders_expected_roi_pixels() {
    let cases: Vec<(&str, DrawOp, PixelRoi)> = vec![
        (
            "FillRect",
            DrawOp::FillRect {
                rect: Rect::new(10.0, 10.0, 30.0, 30.0),
                color: Rgba8::new(200, 30, 30, 255),
            },
            PixelRoi { x: 10, y: 10, w: 30, h: 30 },
        ),
        (
            "GradientRect",
            DrawOp::GradientRect {
                rect: Rect::new(10.0, 10.0, 40.0, 30.0),
                x0: 15.0,
                y0: 10.0,
                x1: 45.0,
                y1: 40.0,
                has_clip_halfplane: true,
                stops: vec![
                    GradientStop { offset: 0.0, color: Rgba8::new(0, 0, 255, 255) },
                    GradientStop { offset: 1.0, color: Rgba8::new(0, 255, 0, 255) },
                ],
            },
            PixelRoi { x: 10, y: 10, w: 40, h: 30 },
        ),
        (
            "RadialGradientRect",
            DrawOp::RadialGradientRect {
                rect: Rect::new(10.0, 10.0, 40.0, 40.0),
                cx0: 30.0,
                cy0: 30.0,
                r0: 1.0,
                cx1: 30.0,
                cy1: 30.0,
                r1: 20.0,
                stops: vec![
                    GradientStop { offset: 0.0, color: Rgba8::new(255, 0, 0, 255) },
                    GradientStop { offset: 1.0, color: Rgba8::new(0, 0, 255, 255) },
                ],
            },
            PixelRoi { x: 10, y: 10, w: 40, h: 40 },
        ),
        (
            "PatternRect",
            DrawOp::PatternRect {
                rect: Rect::new(10.0, 10.0, 40.0, 40.0),
                img_id: 7,
                img_ver: 1,
                tile_w: 8.0,
                tile_h: 8.0,
                sample_mode: SampleMode::Nearest,
            },
            PixelRoi { x: 10, y: 10, w: 40, h: 40 },
        ),
        (
            "StrokeRect",
            DrawOp::StrokeRect {
                rect: Rect::new(10.0, 10.0, 40.0, 40.0),
                stroke_w: 1.0,
                color: Rgba8::new(0, 0, 0, 255),
                raster_mode: RasterMode::Integer,
            },
            PixelRoi { x: 8, y: 8, w: 44, h: 44 },
        ),
        (
            "Glyphs",
            DrawOp::Glyphs {
                face_id: 1,
                face_ver: 1,
                font_size: 32.0,
                color: Rgba8::new(0, 0, 0, 255),
                integer_snap: true,
                glyphs: vec![GlyphPos { glyph_id: 1, x: 12.6, y: 40.0 }],
            },
            PixelRoi { x: 10, y: 15, w: 24, h: 28 },
        ),
        (
            "Image",
            DrawOp::Image {
                rect: Rect::new(10.0, 10.0, 32.0, 32.0),
                img_id: 7,
                img_ver: 1,
                sample_mode: SampleMode::Linear,
            },
            PixelRoi { x: 10, y: 10, w: 32, h: 32 },
        ),
        (
            "Path",
            DrawOp::Path {
                is_stroke: false,
                even_odd: false,
                stroke_w: 1.0,
                color: Rgba8::new(0, 140, 0, 255),
                segs: vec![
                    PathSeg::Move { x: 10.0, y: 10.0 },
                    PathSeg::Line { x: 50.0, y: 10.0 },
                    PathSeg::Line { x: 30.0, y: 45.0 },
                    PathSeg::Close,
                ],
            },
            PixelRoi { x: 10, y: 10, w: 40, h: 35 },
        ),
        (
            "Tile",
            DrawOp::Tile {
                tile_id: 1,
                rect: Rect::new(10.0, 10.0, 10.0, 10.0),
                rx: 3,
                ry: 2,
                color: Rgba8::new(20, 160, 180, 255),
            },
            PixelRoi { x: 10, y: 10, w: 30, h: 20 },
        ),
        (
            "ChartTile",
            DrawOp::ChartTile {
                chart_id: 1,
                rect: Rect::new(10.0, 10.0, 40.0, 40.0),
                bars: vec![ChartBar {
                    rect: Rect::new(15.0, 25.0, 12.0, 25.0),
                    color: Rgba8::new(30, 80, 220, 255),
                }],
            },
            PixelRoi { x: 10, y: 10, w: 40, h: 40 },
        ),
        (
            "OutlinedPath",
            DrawOp::OutlinedPath {
                stroke_w: 2.0,
                fill: Rgba8::new(250, 220, 50, 255),
                stroke: Rgba8::new(0, 0, 0, 255),
                even_odd: false,
                segs: vec![
                    PathSeg::Move { x: 10.0, y: 10.0 },
                    PathSeg::Line { x: 40.0, y: 10.0 },
                    PathSeg::Line { x: 40.0, y: 40.0 },
                    PathSeg::Close,
                ],
            },
            PixelRoi { x: 8, y: 8, w: 36, h: 36 },
        ),
        (
            "DashedPath",
            DrawOp::DashedPath {
                stroke_w: 3.0,
                color: Rgba8::new(180, 20, 20, 255),
                dash_offset: 0.0,
                dashes: vec![6.0, 3.0],
                segs: vec![
                    PathSeg::Move { x: 10.0, y: 20.0 },
                    PathSeg::Line { x: 60.0, y: 20.0 },
                ],
            },
            PixelRoi { x: 10, y: 16, w: 50, h: 8 },
        ),
        (
            "RectangleDashedPath",
            DrawOp::RectangleDashedPath {
                rect: Rect::new(10.0, 10.0, 40.0, 40.0),
                stroke_w: 2.0,
                color: Rgba8::new(20, 40, 200, 255),
                dash_offset: 0.0,
                dashes: vec![5.0, 3.0],
            },
            PixelRoi { x: 8, y: 8, w: 44, h: 44 },
        ),
        (
            "TextRule",
            DrawOp::TextRule {
                x0: 10.0,
                y0: 20.3,
                x1: 60.0,
                y1: 20.3,
                thickness: 1.0,
                color: Rgba8::new(0, 0, 0, 255),
                integer_snap: true,
            },
            PixelRoi { x: 10, y: 19, w: 50, h: 4 },
        ),
        (
            "ImageRow",
            DrawOp::ImageRow {
                x: 10.0,
                y: 10.0,
                item_w: 16.0,
                item_h: 16.0,
                gap: 4.0,
                images: vec![(7, 1), (7, 1)],
            },
            PixelRoi { x: 10, y: 10, w: 36, h: 16 },
        ),
        (
            "ImageFrame",
            DrawOp::ImageFrame {
                x: 10.0,
                y: 10.0,
                w: 36.0,
                h: 36.0,
                border_w: 2.0,
                border_rgba: Rgba8::new(0, 0, 0, 255),
                img_id: 7,
                img_ver: 1,
                sample_mode: SampleMode::Nearest,
            },
            PixelRoi { x: 10, y: 10, w: 36, h: 36 },
        ),
        (
            "BitmapGlyph",
            DrawOp::BitmapGlyph {
                rect: Rect::new(10.0, 10.0, 24.0, 24.0),
                img_id: 7,
                img_ver: 1,
                color: Rgba8::new(180, 0, 120, 255),
                integer_snap: true,
            },
            PixelRoi { x: 10, y: 10, w: 24, h: 24 },
        ),
    ];

    for (name, op, roi) in cases {
        let mut player = WindowedPlayer::new(96, 64);
        register_test_assets(&mut player.assets);
        let frame = SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::InsertNode(make_node(
                1,
                0,
                Rect::new(0.0, 0.0, 96.0, 64.0),
                op,
            ))],
        };
        let res = player.apply_frame(&frame).unwrap();
        assert!(matches!(res, ApplyOutcome::Applied { .. }), "{name}: {res:?}");
        let cov = non_white_in_roi(player.presented_rgba(), 96, roi);
        assert!(cov > 0, "{name} produced 0 covered pixels");
    }
}

#[test]
fn rec601_luminosity_mask_weights_match_spec() {
    let red = compute_mask_alpha(&[255, 0, 0, 255], true);
    let green = compute_mask_alpha(&[0, 255, 0, 255], true);
    let blue = compute_mask_alpha(&[0, 0, 255, 255], true);
    assert_eq!(red, vec![76]); // round(0.299 * 255) = 76
    assert_eq!(green, vec![150]); // round(0.587 * 255) = 150
    assert_eq!(blue, vec![29]); // round(0.114 * 255) = 29
    // Alpha mask ignores RGB luminance and keeps raw alpha channel.
    assert_eq!(compute_mask_alpha(&[0, 0, 255, 128], false), vec![128]);
}

/// Build a minimal valid TrueType font bytes buffer with simple glyph gid=1 and composite glyph gid=2.
fn build_minimal_ttf() -> Vec<u8> {
    fn put_u16(buf: &mut Vec<u8>, v: u16) {
        buf.extend_from_slice(&v.to_be_bytes());
    }
    fn put_i16(buf: &mut Vec<u8>, v: i16) {
        buf.extend_from_slice(&v.to_be_bytes());
    }
    fn put_u32(buf: &mut Vec<u8>, v: u32) {
        buf.extend_from_slice(&v.to_be_bytes());
    }

    // head (54 bytes): unitsPerEm=1000 at 18, indexToLocFormat=0 (short) at 50
    let mut head = vec![0u8; 54];
    head[18..20].copy_from_slice(&1000u16.to_be_bytes());
    head[50..52].copy_from_slice(&0i16.to_be_bytes());

    // maxp (6 bytes): numGlyphs=3 (0=notdef, 1=simple square, 2=composite shifted square)
    let mut maxp = Vec::new();
    put_u32(&mut maxp, 0x0001_0000);
    put_u16(&mut maxp, 3);

    // glyf: gid 0 empty, gid 1 simple 4-point square (0,0)-(400,0)-(400,600)-(0,600), gid 2 composite referencing gid 1 shifted (+100, +50)
    let mut g1 = Vec::new();
    put_i16(&mut g1, 1); // numContours
    put_i16(&mut g1, 0);
    put_i16(&mut g1, 0);
    put_i16(&mut g1, 400);
    put_i16(&mut g1, 600);
    put_u16(&mut g1, 3); // endPts[0] = 3
    put_u16(&mut g1, 0); // instructionLength = 0
    g1.extend_from_slice(&[0x31, 0x01, 0x01, 0x01]); // all on-curve; pt0 dx=0, dy=0
    put_i16(&mut g1, 400); // dx1 = +400
    put_i16(&mut g1, 0); // dx2 = 0
    put_i16(&mut g1, -400); // dx3 = -400
    put_i16(&mut g1, 0); // dy1 = 0
    put_i16(&mut g1, 600); // dy2 = +600
    put_i16(&mut g1, 0); // dy3 = 0
    if g1.len() % 2 == 1 {
        g1.push(0);
    }

    let mut g2 = Vec::new();
    put_i16(&mut g2, -1); // composite
    put_i16(&mut g2, 100);
    put_i16(&mut g2, 50);
    put_i16(&mut g2, 500);
    put_i16(&mut g2, 650);
    // flags = ARGS_ARE_XY_VALUES (0x0002) | ARG_1_AND_2_ARE_WORDS (0x0001)
    put_u16(&mut g2, 0x0003);
    put_u16(&mut g2, 1); // comp gid = 1
    put_i16(&mut g2, 100); // dx = +100
    put_i16(&mut g2, 50); // dy = +50
    if g2.len() % 2 == 1 {
        g2.push(0);
    }

    let mut glyf = Vec::new();
    let o0 = 0usize;
    let o1 = 0usize;
    glyf.extend_from_slice(&g1);
    let o2 = glyf.len();
    glyf.extend_from_slice(&g2);
    let o3 = glyf.len();

    // loca (short format: offsets / 2)
    let mut loca = Vec::new();
    for o in [o0, o1, o2, o3] {
        put_u16(&mut loca, (o / 2) as u16);
    }

    // cmap format 4 mapping 'A' (65) -> gid 1, 'B' (66) -> gid 2
    let mut cmap_sub = Vec::new();
    put_u16(&mut cmap_sub, 4); // format
    put_u16(&mut cmap_sub, 32); // length placeholder
    put_u16(&mut cmap_sub, 0); // language
    put_u16(&mut cmap_sub, 4); // segCountX2 (2 segs: [65..66], [0xFFFF..0xFFFF])
    put_u16(&mut cmap_sub, 4); // searchRange
    put_u16(&mut cmap_sub, 1); // entrySelector
    put_u16(&mut cmap_sub, 0); // rangeShift
    put_u16(&mut cmap_sub, 66); // endCode[0]
    put_u16(&mut cmap_sub, 0xFFFF); // endCode[1]
    put_u16(&mut cmap_sub, 0); // reservedPad
    put_u16(&mut cmap_sub, 65); // startCode[0]
    put_u16(&mut cmap_sub, 0xFFFF); // startCode[1]
    put_i16(&mut cmap_sub, -64); // idDelta[0]: 65 + (-64) = 1
    put_i16(&mut cmap_sub, 1); // idDelta[1]
    put_u16(&mut cmap_sub, 0); // idRangeOffset[0]
    put_u16(&mut cmap_sub, 0); // idRangeOffset[1]
    let sub_len = cmap_sub.len() as u16;
    cmap_sub[2..4].copy_from_slice(&sub_len.to_be_bytes());

    let mut cmap = Vec::new();
    put_u16(&mut cmap, 0); // version
    put_u16(&mut cmap, 1); // numTables
    put_u16(&mut cmap, 3); // platformID = Windows
    put_u16(&mut cmap, 1); // encodingID = Unicode BMP
    put_u32(&mut cmap, 12); // offset
    cmap.extend_from_slice(&cmap_sub);

    let tables: Vec<([u8; 4], Vec<u8>)> = vec![
        (*b"cmap", cmap),
        (*b"glyf", glyf),
        (*b"head", head),
        (*b"loca", loca),
        (*b"maxp", maxp),
    ];
    let mut out = Vec::new();
    put_u32(&mut out, 0x0001_0000);
    put_u16(&mut out, tables.len() as u16);
    put_u16(&mut out, 64);
    put_u16(&mut out, 2);
    put_u16(&mut out, 16);

    let mut data_off = 12 + tables.len() * 16;
    let mut body = Vec::new();
    for (tag, data) in &tables {
        out.extend_from_slice(tag);
        put_u32(&mut out, 0); // checksum (unused)
        put_u32(&mut out, data_off as u32);
        put_u32(&mut out, data.len() as u32);
        body.extend_from_slice(data);
        data_off += data.len();
    }
    out.extend_from_slice(&body);
    out
}

#[test]
fn ttf_parser_extracts_simple_and_composite_glyphs_and_populates_3_tier_cache() {
    let ttf = build_minimal_ttf();
    let mut player = WindowedPlayer::new(128, 64);
    player.assets.register_font_ttf(42, 1, ttf).unwrap();
    let font = player.assets.glyphs.font(42, 1).unwrap();
    assert_eq!(font.glyph_id_for_char('A'), 1);
    assert_eq!(font.glyph_id_for_char('B'), 2);

    let frame = SceneFrame::Reset {
        generation: 1,
        doc_version: 1,
        required_resources: vec![ResourceRef::font_face(42, 1)],
        ops: vec![SceneDeltaOp::InsertNode(make_node(
            1,
            0,
            Rect::new(0.0, 0.0, 128.0, 64.0),
            DrawOp::Glyphs {
                face_id: 42,
                face_ver: 1,
                font_size: 40.0,
                color: Rgba8::new(0, 0, 0, 255),
                integer_snap: true,
                glyphs: vec![
                    GlyphPos { glyph_id: 1, x: 10.0, y: 50.0 },
                    GlyphPos { glyph_id: 2, x: 50.0, y: 50.0 },
                    GlyphPos { glyph_id: 1, x: 10.0, y: 50.0 }, // cache hit
                ],
            },
        ))],
    };
    let res = player.apply_frame(&frame).unwrap();
    assert!(matches!(res, ApplyOutcome::Applied { .. }));
    assert!(non_white_in_roi(player.presented_rgba(), 128, PixelRoi { x: 10, y: 24, w: 20, h: 28 }) > 0);
    assert!(non_white_in_roi(player.presented_rgba(), 128, PixelRoi { x: 52, y: 22, w: 24, h: 28 }) > 0);
    let gc = player.stats().glyph_cache;
    assert_eq!(gc.design_entries, 2);
    assert_eq!(gc.hinted_entries, 2);
    assert_eq!(gc.raster_entries, 2);
    assert_eq!(gc.design_hits, 1);
    assert_eq!(gc.hinted_hits, 1);
    assert_eq!(gc.raster_hits, 1);
}
