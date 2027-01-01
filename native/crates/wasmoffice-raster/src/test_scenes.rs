//! Built-in WOSC v2 smoke/probe test scenes extracted from `wasm.rs` to keep modules concise.

#[cfg(feature = "wasm")]
use crate::wosc::*;

#[cfg(feature = "wasm")]
fn test_node(id: u64, region_id: u64, z_order: i32, bounds: Rect, op: DrawOp) -> DrawNode {
    DrawNode {
        id,
        region_id,
        spatial_id: 0,
        clip_id: 0,
        style_id: 0,
        z_order,
        bounds,
        resource_refs: Vec::new(),
        op,
    }
}

#[cfg(feature = "wasm")]
fn build_smoke_ops(with_assets: bool) -> Vec<SceneDeltaOp> {
    let mut ops = Vec::new();
    let mut id = 1u64;
    let mut z = 1i32;
    let mut push = |bounds: Rect, op: DrawOp| {
        ops.push(SceneDeltaOp::InsertNode(test_node(id, 1, z, bounds, op)));
        id += 1;
        z += 1;
    };

    push(
        Rect::new(10.0, 10.0, 50.0, 40.0),
        DrawOp::FillRect {
            rect: Rect::new(10.0, 10.0, 50.0, 40.0),
            color: Rgba8::new(220, 60, 60, 255),
        },
    );
    push(
        Rect::new(70.0, 10.0, 70.0, 40.0),
        DrawOp::GradientRect {
            rect: Rect::new(70.0, 10.0, 70.0, 40.0),
            x0: 80.0,
            y0: 10.0,
            x1: 125.0,
            y1: 50.0,
            has_clip_halfplane: true,
            stops: vec![
                GradientStop {
                    offset: 0.0,
                    color: Rgba8::new(20, 80, 220, 255),
                },
                GradientStop {
                    offset: 1.0,
                    color: Rgba8::new(40, 200, 160, 255),
                },
            ],
        },
    );
    push(
        Rect::new(150.0, 10.0, 60.0, 40.0),
        DrawOp::RadialGradientRect {
            rect: Rect::new(150.0, 10.0, 60.0, 40.0),
            cx0: 180.0,
            cy0: 30.0,
            r0: 2.0,
            cx1: 180.0,
            cy1: 30.0,
            r1: 28.0,
            stops: vec![
                GradientStop {
                    offset: 0.0,
                    color: Rgba8::new(255, 200, 0, 255),
                },
                GradientStop {
                    offset: 1.0,
                    color: Rgba8::new(120, 20, 180, 255),
                },
            ],
        },
    );
    push(
        Rect::new(290.0, 10.0, 60.0, 40.0),
        DrawOp::StrokeRect {
            rect: Rect::new(290.0, 10.0, 60.0, 40.0),
            stroke_w: 1.0,
            color: Rgba8::new(10, 10, 10, 255),
            raster_mode: RasterMode::Integer,
        },
    );
    push(
        Rect::new(70.0, 70.0, 50.0, 48.0),
        DrawOp::Path {
            is_stroke: false,
            even_odd: true,
            stroke_w: 1.0,
            color: Rgba8::new(30, 150, 70, 255),
            segs: vec![
                PathSeg::Move { x: 95.0, y: 70.0 },
                PathSeg::Line { x: 120.0, y: 94.0 },
                PathSeg::Line { x: 95.0, y: 118.0 },
                PathSeg::Line { x: 70.0, y: 94.0 },
                PathSeg::Close,
            ],
        },
    );
    push(
        Rect::new(0.0, 0.0, 0.0, 0.0),
        DrawOp::Transform(Mat2D::translate(370.0, 10.0)),
    );
    push(
        Rect::new(0.0, 0.0, 0.0, 0.0),
        DrawOp::Style {
            fill_alpha: 0.7,
            stroke_alpha: 1.0,
            blend_mode: BlendMode::Multiply,
        },
    );
    push(Rect::new(0.0, 0.0, 0.0, 0.0), DrawOp::PixelCenters(true));
    push(
        Rect::new(0.0, 0.0, 0.0, 0.0),
        DrawOp::IntegerScreenGlyphs(true),
    );
    push(
        Rect::new(0.0, 0.0, 40.0, 40.0),
        DrawOp::ClipRect(Rect::new(0.0, 0.0, 40.0, 40.0)),
    );
    push(
        Rect::new(0.0, 0.0, 60.0, 40.0),
        DrawOp::FillRect {
            rect: Rect::new(0.0, 0.0, 60.0, 40.0),
            color: Rgba8::new(200, 90, 20, 255),
        },
    );
    push(Rect::new(0.0, 0.0, 0.0, 0.0), DrawOp::Restore);
    push(Rect::new(0.0, 0.0, 0.0, 0.0), DrawOp::Restore);

    push(
        Rect::new(430.0, 10.0, 50.0, 40.0),
        DrawOp::ClipPath {
            even_odd: false,
            segs: vec![
                PathSeg::Move { x: 430.0, y: 50.0 },
                PathSeg::Line { x: 455.0, y: 10.0 },
                PathSeg::Line { x: 480.0, y: 50.0 },
                PathSeg::Close,
            ],
        },
    );
    push(
        Rect::new(430.0, 10.0, 50.0, 40.0),
        DrawOp::FillRect {
            rect: Rect::new(430.0, 10.0, 50.0, 40.0),
            color: Rgba8::new(150, 40, 210, 255),
        },
    );
    push(Rect::new(0.0, 0.0, 0.0, 0.0), DrawOp::Restore);

    push(
        Rect::new(490.0, 10.0, 60.0, 40.0),
        DrawOp::Layer {
            opacity: 0.6,
            blend_mode: BlendMode::Multiply,
            clip_bounds: Rect::new(490.0, 10.0, 60.0, 40.0),
        },
    );
    push(
        Rect::new(490.0, 10.0, 60.0, 40.0),
        DrawOp::FillRect {
            rect: Rect::new(490.0, 10.0, 60.0, 40.0),
            color: Rgba8::new(20, 140, 210, 255),
        },
    );
    push(Rect::new(0.0, 0.0, 0.0, 0.0), DrawOp::Restore);

    push(
        Rect::new(10.0, 140.0, 80.0, 60.0),
        DrawOp::Mask {
            mask_kind: MaskKind::Alpha,
            mask_bounds: Rect::new(10.0, 140.0, 80.0, 60.0),
            prims: vec![MaskPrim::Rect {
                rect: Rect::new(20.0, 150.0, 60.0, 40.0),
                color: Rgba8::new(0, 0, 0, 180),
            }],
        },
    );
    push(
        Rect::new(10.0, 140.0, 80.0, 60.0),
        DrawOp::FillRect {
            rect: Rect::new(10.0, 140.0, 80.0, 60.0),
            color: Rgba8::new(230, 50, 100, 255),
        },
    );
    push(Rect::new(0.0, 0.0, 0.0, 0.0), DrawOp::Restore);

    push(
        Rect::new(110.0, 140.0, 80.0, 60.0),
        DrawOp::Mask {
            mask_kind: MaskKind::Luminosity,
            mask_bounds: Rect::new(110.0, 140.0, 80.0, 60.0),
            prims: vec![MaskPrim::Rect {
                rect: Rect::new(120.0, 150.0, 60.0, 40.0),
                color: Rgba8::new(0, 255, 0, 255),
            }],
        },
    );
    push(
        Rect::new(110.0, 140.0, 80.0, 60.0),
        DrawOp::FillRect {
            rect: Rect::new(110.0, 140.0, 80.0, 60.0),
            color: Rgba8::new(20, 90, 240, 255),
        },
    );
    push(Rect::new(0.0, 0.0, 0.0, 0.0), DrawOp::Restore);

    push(
        Rect::new(210.0, 140.0, 60.0, 40.0),
        DrawOp::Tile {
            tile_id: 1,
            rect: Rect::new(210.0, 140.0, 15.0, 15.0),
            rx: 3,
            ry: 2,
            color: Rgba8::new(40, 170, 180, 255),
        },
    );
    push(
        Rect::new(290.0, 140.0, 80.0, 60.0),
        DrawOp::ChartTile {
            chart_id: 1,
            rect: Rect::new(290.0, 140.0, 80.0, 60.0),
            bars: vec![
                ChartBar {
                    rect: Rect::new(300.0, 170.0, 15.0, 28.0),
                    color: Rgba8::new(40, 110, 230, 255),
                },
                ChartBar {
                    rect: Rect::new(325.0, 155.0, 15.0, 43.0),
                    color: Rgba8::new(230, 120, 40, 255),
                },
            ],
        },
    );
    push(
        Rect::new(390.0, 140.0, 60.0, 50.0),
        DrawOp::OutlinedPath {
            stroke_w: 3.0,
            fill: Rgba8::new(250, 210, 60, 255),
            stroke: Rgba8::new(30, 30, 30, 255),
            even_odd: false,
            segs: vec![
                PathSeg::Move { x: 395.0, y: 145.0 },
                PathSeg::Line { x: 445.0, y: 145.0 },
                PathSeg::Line { x: 420.0, y: 185.0 },
                PathSeg::Close,
            ],
        },
    );
    push(
        Rect::new(470.0, 140.0, 80.0, 30.0),
        DrawOp::DashedPath {
            stroke_w: 3.0,
            color: Rgba8::new(200, 30, 30, 255),
            dash_offset: 0.0,
            dashes: vec![8.0, 4.0],
            segs: vec![
                PathSeg::Move { x: 470.0, y: 155.0 },
                PathSeg::Line { x: 550.0, y: 155.0 },
            ],
        },
    );
    push(
        Rect::new(10.0, 230.0, 80.0, 50.0),
        DrawOp::RectangleDashedPath {
            rect: Rect::new(10.0, 230.0, 80.0, 50.0),
            stroke_w: 2.0,
            color: Rgba8::new(30, 60, 190, 255),
            dash_offset: 1.0,
            dashes: vec![6.0, 3.0],
        },
    );
    push(
        Rect::new(110.0, 240.0, 100.0, 6.0),
        DrawOp::TextRule {
            x0: 110.0,
            y0: 242.4,
            x1: 210.0,
            y1: 242.4,
            thickness: 1.0,
            color: Rgba8::new(20, 20, 20, 255),
            integer_snap: true,
        },
    );

    if with_assets {
        push(
            Rect::new(220.0, 10.0, 60.0, 40.0),
            DrawOp::PatternRect {
                rect: Rect::new(220.0, 10.0, 60.0, 40.0),
                img_id: 10,
                img_ver: 1,
                tile_w: 16.0,
                tile_h: 16.0,
                sample_mode: SampleMode::Nearest,
            },
        );
        push(
            Rect::new(240.0, 70.0, 60.0, 40.0),
            DrawOp::Glyphs {
                face_id: 1,
                face_ver: 1,
                font_size: 28.0,
                color: Rgba8::new(20, 20, 20, 255),
                integer_snap: true,
                glyphs: vec![
                    GlyphPos {
                        glyph_id: 1,
                        x: 255.6,
                        y: 100.0,
                    },
                    GlyphPos {
                        glyph_id: 1,
                        x: 274.2,
                        y: 100.0,
                    },
                ],
            },
        );
        push(
            Rect::new(10.0, 70.0, 48.0, 48.0),
            DrawOp::Image {
                rect: Rect::new(10.0, 70.0, 48.0, 48.0),
                img_id: 10,
                img_ver: 1,
                sample_mode: SampleMode::Linear,
            },
        );
        push(
            Rect::new(230.0, 230.0, 110.0, 32.0),
            DrawOp::ImageRow {
                x: 230.0,
                y: 230.0,
                item_w: 28.0,
                item_h: 28.0,
                gap: 8.0,
                images: vec![(10, 1), (10, 1), (10, 1)],
            },
        );
        push(
            Rect::new(360.0, 230.0, 60.0, 50.0),
            DrawOp::ImageFrame {
                x: 360.0,
                y: 230.0,
                w: 60.0,
                h: 50.0,
                border_w: 3.0,
                border_rgba: Rgba8::new(25, 25, 25, 255),
                img_id: 10,
                img_ver: 1,
                sample_mode: SampleMode::Nearest,
            },
        );
        push(
            Rect::new(440.0, 230.0, 32.0, 32.0),
            DrawOp::BitmapGlyph {
                rect: Rect::new(440.0, 230.0, 32.0, 32.0),
                img_id: 10,
                img_ver: 1,
                color: Rgba8::new(190, 40, 120, 255),
                integer_snap: true,
            },
        );
    }

    ops
}

#[cfg(feature = "wasm")]
pub(crate) fn build_test_frame(
    kind: &str,
    generation: u64,
    doc_version: u64,
) -> Result<SceneFrame, String> {
    match kind {
        "smoke" => Ok(SceneFrame::Reset {
            generation,
            doc_version,
            required_resources: vec![],
            ops: build_smoke_ops(false),
        }),
        "smoke_with_assets" | "all_26_ops" => Ok(SceneFrame::Reset {
            generation,
            doc_version,
            required_resources: vec![ResourceRef::image(10, 1), ResourceRef::font_face(1, 1)],
            ops: build_smoke_ops(true),
        }),
        "mask_4k" => Ok(SceneFrame::Reset {
            generation,
            doc_version,
            required_resources: vec![],
            ops: vec![
                SceneDeltaOp::InsertNode(test_node(
                    1,
                    0,
                    1,
                    Rect::new(500.0, 400.0, 200.0, 150.0),
                    DrawOp::Mask {
                        mask_kind: MaskKind::Luminosity,
                        mask_bounds: Rect::new(500.0, 400.0, 200.0, 150.0),
                        prims: vec![MaskPrim::Rect {
                            rect: Rect::new(510.0, 410.0, 180.0, 130.0),
                            color: Rgba8::new(200, 220, 180, 255),
                        }],
                    },
                )),
                SceneDeltaOp::InsertNode(test_node(
                    2,
                    0,
                    2,
                    Rect::new(500.0, 400.0, 200.0, 150.0),
                    DrawOp::FillRect {
                        rect: Rect::new(500.0, 400.0, 200.0, 150.0),
                        color: Rgba8::new(25, 110, 230, 255),
                    },
                )),
                SceneDeltaOp::InsertNode(test_node(
                    3,
                    0,
                    3,
                    Rect::new(0.0, 0.0, 0.0, 0.0),
                    DrawOp::Restore,
                )),
            ],
        }),
        "g06_init" => Ok(SceneFrame::Reset {
            generation,
            doc_version,
            required_resources: vec![],
            ops: vec![
                SceneDeltaOp::InsertNode(test_node(
                    1,
                    0,
                    1,
                    Rect::new(20.0, 20.0, 80.0, 80.0),
                    DrawOp::FillRect {
                        rect: Rect::new(20.0, 20.0, 80.0, 80.0),
                        color: Rgba8::new(220, 40, 40, 255),
                    },
                )),
                SceneDeltaOp::InsertNode(test_node(
                    2,
                    1,
                    2,
                    Rect::new(300.0, 20.0, 80.0, 80.0),
                    DrawOp::FillRect {
                        rect: Rect::new(300.0, 20.0, 80.0, 80.0),
                        color: Rgba8::new(40, 90, 220, 255),
                    },
                )),
            ],
        }),
        "g06_delta" => Ok(SceneFrame::Delta {
            base_generation: generation.saturating_sub(1),
            target_generation: generation,
            doc_version,
            required_resources: vec![],
            ops: vec![
                SceneDeltaOp::RemoveNode(1),
                SceneDeltaOp::InsertNode(test_node(
                    3,
                    1,
                    3,
                    Rect::new(310.0, 30.0, 60.0, 60.0),
                    DrawOp::Path {
                        is_stroke: false,
                        even_odd: false,
                        stroke_w: 1.0,
                        color: Rgba8::new(30, 180, 70, 255),
                        segs: vec![
                            PathSeg::Move { x: 310.0, y: 30.0 },
                            PathSeg::Line { x: 370.0, y: 30.0 },
                            PathSeg::Line { x: 340.0, y: 90.0 },
                            PathSeg::Close,
                        ],
                    },
                )),
            ],
        }),
        "overlay_delta" => Ok(SceneFrame::Delta {
            base_generation: generation.saturating_sub(1),
            target_generation: generation,
            doc_version,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateOverlay(vec![
                OverlayItem {
                    kind: OverlayKind::Selection,
                    rect: Rect::new(30.0, 30.0, 60.0, 24.0),
                    color: Rgba8::new(40, 120, 240, 96),
                },
                OverlayItem {
                    kind: OverlayKind::Caret,
                    rect: Rect::new(90.0, 28.0, 2.0, 28.0),
                    color: Rgba8::new(0, 0, 0, 255),
                },
            ])],
        }),
        "u64_images" => Ok(SceneFrame::Reset {
            generation,
            doc_version,
            required_resources: vec![
                ResourceRef::image(9_007_199_254_740_992, 9_007_199_254_740_992),
                ResourceRef::image(9_007_199_254_740_993, 9_007_199_254_740_993),
            ],
            ops: vec![
                SceneDeltaOp::InsertNode(test_node(
                    1,
                    0,
                    1,
                    Rect::new(10.0, 10.0, 20.0, 20.0),
                    DrawOp::Image {
                        rect: Rect::new(10.0, 10.0, 20.0, 20.0),
                        img_id: 9_007_199_254_740_992,
                        img_ver: 9_007_199_254_740_992,
                        sample_mode: SampleMode::Nearest,
                    },
                )),
                SceneDeltaOp::InsertNode(test_node(
                    2,
                    0,
                    2,
                    Rect::new(40.0, 10.0, 20.0, 20.0),
                    DrawOp::Image {
                        rect: Rect::new(40.0, 10.0, 20.0, 20.0),
                        img_id: 9_007_199_254_740_993,
                        img_ver: 9_007_199_254_740_993,
                        sample_mode: SampleMode::Nearest,
                    },
                )),
            ],
        }),
        "u64_delta_resync" => Ok(SceneFrame::Delta {
            base_generation: 9_007_199_254_740_992,
            target_generation: generation,
            doc_version,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateOverlay(vec![])],
        }),
        "single_image" => Ok(SceneFrame::Reset {
            generation,
            doc_version,
            required_resources: vec![ResourceRef::image(1, 1)],
            ops: vec![SceneDeltaOp::InsertNode(test_node(
                1,
                0,
                1,
                Rect::new(0.0, 0.0, 32.0, 32.0),
                DrawOp::Image {
                    rect: Rect::new(0.0, 0.0, 32.0, 32.0),
                    img_id: 1,
                    img_ver: 1,
                    sample_mode: SampleMode::Nearest,
                },
            ))],
        }),
        "single_image_id" => Ok(SceneFrame::Reset {
            generation,
            doc_version,
            required_resources: vec![ResourceRef::image(doc_version, 1)],
            ops: vec![SceneDeltaOp::InsertNode(test_node(
                1,
                0,
                1,
                Rect::new(0.0, 0.0, 32.0, 32.0),
                DrawOp::Image {
                    rect: Rect::new(0.0, 0.0, 32.0, 32.0),
                    img_id: doc_version,
                    img_ver: 1,
                    sample_mode: SampleMode::Nearest,
                },
            ))],
        }),
        "two_images" => Ok(SceneFrame::Reset {
            generation,
            doc_version,
            required_resources: vec![
                ResourceRef::image(1, 1),
                ResourceRef::image(generation, 1),
            ],
            ops: vec![
                SceneDeltaOp::InsertNode(test_node(
                    1,
                    0,
                    1,
                    Rect::new(0.0, 0.0, 32.0, 32.0),
                    DrawOp::Image {
                        rect: Rect::new(0.0, 0.0, 32.0, 32.0),
                        img_id: 1,
                        img_ver: 1,
                        sample_mode: SampleMode::Nearest,
                    },
                )),
                SceneDeltaOp::InsertNode(test_node(
                    2,
                    0,
                    2,
                    Rect::new(40.0, 0.0, 32.0, 32.0),
                    DrawOp::Image {
                        rect: Rect::new(40.0, 0.0, 32.0, 32.0),
                        img_id: generation,
                        img_ver: 1,
                        sample_mode: SampleMode::Nearest,
                    },
                )),
            ],
        }),
        "reset_empty" => Ok(SceneFrame::Reset {
            generation,
            doc_version,
            required_resources: vec![],
            ops: vec![],
        }),
        other => Err(format!("unknown test scene kind: {other}")),
    }
}
