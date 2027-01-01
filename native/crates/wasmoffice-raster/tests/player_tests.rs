//! Integration tests for G06 atomicity, tile-boundary `floor()` glyph snap, 4K tight-BBox masks,
//! overlay-only zero redraw, 4 negative-control visual mutations, and non-silent guards.

use vello_common::kurbo::BezPath;
use wasmoffice_raster::*;

fn node(id: u64, region_id: u64, z: i32, bounds: Rect, op: DrawOp) -> DrawNode {
    DrawNode {
        id,
        region_id,
        spatial_id: 0,
        clip_id: 0,
        style_id: 0,
        z_order: z,
        bounds,
        resource_refs: Vec::new(),
        op,
    }
}

fn register_glyph(player: &mut WindowedPlayer, face_id: u64, face_ver: u64, gid: u32) {
    let mut bp = BezPath::new();
    bp.move_to((0.0, 0.0));
    bp.line_to((400.0, 0.0));
    bp.line_to((400.0, 700.0));
    bp.line_to((0.0, 700.0));
    bp.close_path();
    player
        .assets
        .register_glyph_outline(
            DesignOutlineKey {
                face_id,
                face_version: face_ver,
                glyph_id: gid,
                var_coords_hash: 0,
            },
            bp,
            1000,
        )
        .unwrap();
}

#[test]
fn floor_glyph_snap_has_zero_seam_across_256px_tile_boundary_and_negative_coords() {
    assert_eq!(snap_glyph_xy(-0.4, -1.1, true), (-1.0, -2.0));
    assert_eq!(snap_glyph_xy(255.6, 50.9, true), (255.0, 50.0));

    let mut player = WindowedPlayer::new(512, 128);
    register_glyph(&mut player, 1, 1, 1);
    let frame = SceneFrame::Reset {
        generation: 1,
        doc_version: 1,
        required_resources: vec![],
        ops: vec![SceneDeltaOp::InsertNode(node(
            1,
            0,
            1,
            Rect::new(240.0, 10.0, 40.0, 60.0),
            DrawOp::Glyphs {
                face_id: 1,
                face_ver: 1,
                font_size: 40.0,
                color: Rgba8::new(15, 15, 15, 255),
                integer_snap: true,
                glyphs: vec![
                    GlyphPos { glyph_id: 1, x: 255.6, y: 60.0 },
                    GlyphPos { glyph_id: 1, x: -0.4, y: 60.0 },
                ],
            },
        ))],
    };
    player.apply_frame(&frame).unwrap();
    let (cold, _) = player.render_full_cold().unwrap();
    let diff = compare_rgba_roi(player.presented_rgba(), &cold, 512, 128, None).unwrap();
    assert_eq!(diff.diff_pixels, 0, "tile boundary glyph seam detected!");
}

#[test]
fn tight_bbox_mask_on_4k_canvas_is_far_below_5_percent_of_full_4k_mask() {
    let mut player = WindowedPlayer::new(3840, 2160);
    let frame = SceneFrame::Reset {
        generation: 1,
        doc_version: 1,
        required_resources: vec![],
        ops: vec![
            SceneDeltaOp::InsertNode(node(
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
            SceneDeltaOp::InsertNode(node(
                2,
                0,
                2,
                Rect::new(500.0, 400.0, 200.0, 150.0),
                DrawOp::FillRect {
                    rect: Rect::new(500.0, 400.0, 200.0, 150.0),
                    color: Rgba8::new(25, 110, 230, 255),
                },
            )),
            SceneDeltaOp::InsertNode(node(
                3,
                0,
                3,
                Rect::new(0.0, 0.0, 0.0, 0.0),
                DrawOp::Restore,
            )),
        ],
    };
    let outcome = player.apply_frame(&frame).unwrap();
    let full_4k_rgba_mask = 3840u64 * 2160u64 * 4u64;
    match outcome {
        ApplyOutcome::Applied { peak_mask_bytes, .. } => {
            assert!(peak_mask_bytes > 0);
            assert!(
                peak_mask_bytes < full_4k_rgba_mask / 20,
                "tight-BBox mask too large: {peak_mask_bytes} vs 5%={}",
                full_4k_rgba_mask / 20
            );
        }
        other => panic!("expected Applied, got {other:?}"),
    }
}

#[test]
fn g06_atomic_commit_region0_delete_region1_fault_and_retry_parity() {
    let mut player = WindowedPlayer::new(512, 256);
    let init = SceneFrame::Reset {
        generation: 1,
        doc_version: 1,
        required_resources: vec![],
        ops: vec![
            SceneDeltaOp::InsertNode(node(
                1,
                0,
                1,
                Rect::new(20.0, 20.0, 80.0, 80.0),
                DrawOp::FillRect {
                    rect: Rect::new(20.0, 20.0, 80.0, 80.0),
                    color: Rgba8::new(220, 40, 40, 255),
                },
            )),
            SceneDeltaOp::InsertNode(node(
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
    };
    player.apply_frame(&init).unwrap();
    let before = player.presented_rgba().to_vec();

    let delta = SceneFrame::Delta {
        base_generation: 1,
        target_generation: 2,
        doc_version: 2,
        required_resources: vec![],
        ops: vec![
            SceneDeltaOp::RemoveNode(1),
            SceneDeltaOp::InsertNode(node(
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
    };

    // FailOnRegionDraw
    player.fault_hook = FaultHook::FailOnRegionDraw(1);
    assert!(player.apply_frame(&delta).is_err());
    assert_eq!(player.presented_generation(), 1);
    assert_eq!(player.presented_rgba(), before.as_slice());

    // FailOnAlloc
    player.fault_hook = FaultHook::FailOnAlloc;
    assert!(player.apply_frame(&delta).is_err());
    assert_eq!(player.presented_generation(), 1);
    assert_eq!(player.presented_rgba(), before.as_slice());

    // FailOnCommit
    player.fault_hook = FaultHook::FailOnCommit;
    assert!(player.apply_frame(&delta).is_err());
    assert_eq!(player.presented_generation(), 1);
    assert_eq!(player.presented_rgba(), before.as_slice());

    // Clear fault & retry -> exact match vs full cold redraw
    player.fault_hook = FaultHook::None;
    let res = player.apply_frame(&delta).unwrap();
    assert!(matches!(res, ApplyOutcome::Applied { generation: 2, .. }));
    let (cold, _) = player.render_full_cold().unwrap();
    let diff = compare_rgba_roi(player.presented_rgba(), &cold, 512, 256, None).unwrap();
    assert_eq!(diff.diff_pixels, 0);
}

#[test]
fn overlay_only_update_redraws_zero_content_pixels() {
    let mut player = WindowedPlayer::new(256, 256);
    player
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::InsertNode(node(
                1,
                0,
                1,
                Rect::new(20.0, 20.0, 100.0, 40.0),
                DrawOp::FillRect {
                    rect: Rect::new(20.0, 20.0, 100.0, 40.0),
                    color: Rgba8::new(20, 80, 200, 255),
                },
            ))],
        })
        .unwrap();
    let content_before = player.presented_content_rgba().to_vec();
    let outcome = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 1,
            target_generation: 2,
            doc_version: 1,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateOverlay(vec![OverlayItem {
                kind: OverlayKind::Caret,
                rect: Rect::new(40.0, 22.0, 2.0, 30.0),
                color: Rgba8::new(0, 0, 0, 255),
            }])],
        })
        .unwrap();
    assert!(matches!(
        outcome,
        ApplyOutcome::Applied {
            redrawn_pixels: 0,
            dirty_tiles: 0,
            overlay_only: true,
            ..
        }
    ));
    assert_eq!(player.presented_content_rgba(), content_before.as_slice());
    assert_ne!(player.presented_rgba(), content_before.as_slice());
}

#[test]
fn four_visual_negative_controls_exceed_local_roi_thresholds() {
    fn render_scene(
        include_hairline: bool,
        glyph_dx: f64,
        corrupt_mask: bool,
        break_clip: bool,
    ) -> Vec<u8> {
        let mut p = WindowedPlayer::new(256, 256);
        register_glyph(&mut p, 1, 1, 1);
        let mut ops = Vec::new();
        if include_hairline {
            ops.push(SceneDeltaOp::InsertNode(node(
                1,
                0,
                1,
                Rect::new(10.0, 10.0, 100.0, 1.0),
                DrawOp::StrokeRect {
                    rect: Rect::new(10.0, 10.0, 100.0, 20.0),
                    stroke_w: 1.0,
                    color: Rgba8::new(0, 0, 0, 255),
                    raster_mode: RasterMode::Integer,
                },
            )));
        }
        ops.push(SceneDeltaOp::InsertNode(node(
            2,
            0,
            2,
            Rect::new(10.0, 50.0, 60.0, 50.0),
            DrawOp::Glyphs {
                face_id: 1,
                face_ver: 1,
                font_size: 32.0,
                color: Rgba8::new(10, 10, 10, 255),
                integer_snap: true,
                glyphs: vec![GlyphPos {
                    glyph_id: 1,
                    x: 20.0 + glyph_dx,
                    y: 90.0,
                }],
            },
        )));
        ops.push(SceneDeltaOp::InsertNode(node(
            3,
            0,
            3,
            Rect::new(10.0, 110.0, 80.0, 60.0),
            DrawOp::Mask {
                mask_kind: MaskKind::Luminosity,
                mask_bounds: Rect::new(10.0, 110.0, 80.0, 60.0),
                prims: vec![MaskPrim::Rect {
                    rect: Rect::new(10.0, 110.0, 80.0, 60.0),
                    color: if corrupt_mask {
                        Rgba8::new(20, 20, 20, 255)
                    } else {
                        Rgba8::new(255, 255, 255, 255)
                    },
                }],
            },
        )));
        ops.push(SceneDeltaOp::InsertNode(node(
            4,
            0,
            4,
            Rect::new(10.0, 110.0, 80.0, 60.0),
            DrawOp::FillRect {
                rect: Rect::new(10.0, 110.0, 80.0, 60.0),
                color: Rgba8::new(220, 50, 50, 255),
            },
        )));
        ops.push(SceneDeltaOp::InsertNode(node(
            5,
            0,
            5,
            Rect::new(0.0, 0.0, 0.0, 0.0),
            DrawOp::Restore,
        )));
        if !break_clip {
            ops.push(SceneDeltaOp::InsertNode(node(
                6,
                0,
                6,
                Rect::new(140.0, 10.0, 40.0, 60.0),
                DrawOp::ClipRect(Rect::new(140.0, 10.0, 40.0, 60.0)),
            )));
        }
        ops.push(SceneDeltaOp::InsertNode(node(
            7,
            0,
            7,
            Rect::new(140.0, 10.0, 90.0, 60.0),
            DrawOp::FillRect {
                rect: Rect::new(140.0, 10.0, 90.0, 60.0),
                color: Rgba8::new(40, 110, 230, 255),
            },
        )));
        if !break_clip {
            ops.push(SceneDeltaOp::InsertNode(node(
                8,
                0,
                8,
                Rect::new(0.0, 0.0, 0.0, 0.0),
                DrawOp::Restore,
            )));
        }
        p.apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: vec![],
            ops,
        })
        .unwrap();
        p.presented_rgba().to_vec()
    }

    let baseline = render_scene(true, 0.0, false, false);
    // 1. Remove 1px hairline
    let m1 = render_scene(false, 0.0, false, false);
    let d1 = compare_rgba_roi(&m1, &baseline, 256, 256, Some(PixelRoi { x: 8, y: 8, w: 106, h: 26 })).unwrap();
    assert!(d1.diff_pixels > 100 && d1.max_channel_diff > 200, "hairline mutation missed: {d1:?}");
    // 2. Shift glyph by 4px
    let m2 = render_scene(true, 4.0, false, false);
    let d2 = compare_rgba_roi(&m2, &baseline, 256, 256, Some(PixelRoi { x: 16, y: 60, w: 40, h: 35 })).unwrap();
    assert!(d2.diff_pixels > 50 && d2.max_channel_diff > 200, "glyph shift mutation missed: {d2:?}");
    // 3. Corrupt mask
    let m3 = render_scene(true, 0.0, true, false);
    let d3 = compare_rgba_roi(&m3, &baseline, 256, 256, Some(PixelRoi { x: 10, y: 110, w: 80, h: 60 })).unwrap();
    assert!(d3.changed_ratio > 0.9 && d3.mae > 50.0, "mask mutation missed: {d3:?}");
    // 4. Break cross-object clip
    let m4 = render_scene(true, 0.0, false, true);
    let d4 = compare_rgba_roi(&m4, &baseline, 256, 256, Some(PixelRoi { x: 185, y: 10, w: 45, h: 60 })).unwrap();
    assert!(d4.changed_ratio > 0.9 && d4.max_channel_diff > 150, "clip mutation missed: {d4:?}");
}

#[test]
fn waiting_for_resource_stale_gen_need_resync_and_dangling_ref_do_not_mutate() {
    let mut player = WindowedPlayer::new(128, 128);
    let wait = player
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::InsertNode(node(
                1,
                0,
                1,
                Rect::new(0.0, 0.0, 16.0, 16.0),
                DrawOp::Image {
                    rect: Rect::new(0.0, 0.0, 16.0, 16.0),
                    img_id: 55,
                    img_ver: 2,
                    sample_mode: SampleMode::Auto,
                },
            ))],
        })
        .unwrap();
    assert!(matches!(wait, ApplyOutcome::WaitingForResource { .. }));
    assert_eq!(player.presented_generation(), 0);
    assert_eq!(player.resident_nodes(), 0);

    // Register image and retry -> applies cleanly.
    player
        .assets
        .register_image_rgba(55, 2, 1, 1, vec![10, 20, 30, 255])
        .unwrap();
    let ok = player
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: vec![ResourceRef::image(55, 2)],
            ops: vec![SceneDeltaOp::InsertNode(node(
                1,
                0,
                1,
                Rect::new(0.0, 0.0, 16.0, 16.0),
                DrawOp::Image {
                    rect: Rect::new(0.0, 0.0, 16.0, 16.0),
                    img_id: 55,
                    img_ver: 2,
                    sample_mode: SampleMode::Auto,
                },
            ))],
        })
        .unwrap();
    assert!(matches!(ok, ApplyOutcome::Applied { generation: 1, .. }));

    // Stale generation
    let stale = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 0,
            target_generation: 1,
            doc_version: 2,
            required_resources: vec![],
            ops: vec![],
        })
        .unwrap();
    assert!(matches!(stale, ApplyOutcome::NeedResync { .. }));

    // Missing intermediate frame
    let gap = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 5,
            target_generation: 6,
            doc_version: 2,
            required_resources: vec![],
            ops: vec![],
        })
        .unwrap();
    assert!(matches!(
        gap,
        ApplyOutcome::NeedResync {
            expected_base: 1,
            got_base: 5
        }
    ));

    // Dangling spatial ref
    let bad = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 1,
            target_generation: 2,
            doc_version: 2,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::InsertNode(DrawNode {
                id: 2,
                region_id: 0,
                spatial_id: 99,
                clip_id: 0,
                style_id: 0,
                z_order: 2,
                bounds: Rect::new(0.0, 0.0, 10.0, 10.0),
                resource_refs: vec![],
                op: DrawOp::Restore,
            })],
        })
        .unwrap();
    assert!(matches!(bad, ApplyOutcome::Rejected { .. }));
    assert_eq!(player.presented_generation(), 1);
    assert_eq!(player.resident_nodes(), 1);
}

#[test]
fn gradient_halfplane_clips_outside_axis_span_and_all_7_blend_modes_render() {
    let mut player = WindowedPlayer::new(128, 128);
    let mut ops = vec![
        // Gradient axis spans x=30..70 inside rect x=10..90 with halfplane clipping.
        SceneDeltaOp::InsertNode(node(
            1,
            0,
            1,
            Rect::new(10.0, 10.0, 80.0, 20.0),
            DrawOp::GradientRect {
                rect: Rect::new(10.0, 10.0, 80.0, 20.0),
                x0: 30.0,
                y0: 20.0,
                x1: 70.0,
                y1: 20.0,
                has_clip_halfplane: true,
                stops: vec![
                    GradientStop { offset: 0.0, color: Rgba8::new(255, 0, 0, 255) },
                    GradientStop { offset: 1.0, color: Rgba8::new(0, 0, 255, 255) },
                ],
            },
        )),
    ];
    let modes = [
        BlendMode::Normal,
        BlendMode::Multiply,
        BlendMode::Difference,
        BlendMode::Overlay,
        BlendMode::Darken,
        BlendMode::SoftLight,
        BlendMode::Color,
    ];
    let mut nid = 2u64;
    for (i, mode) in modes.iter().enumerate() {
        let x = 10.0 + i as f64 * 16.0;
        ops.push(SceneDeltaOp::InsertNode(node(
            nid,
            0,
            nid as i32,
            Rect::new(x, 50.0, 12.0, 20.0),
            DrawOp::Layer {
                opacity: 0.65,
                blend_mode: *mode,
                clip_bounds: Rect::new(x, 50.0, 12.0, 20.0),
            },
        )));
        nid += 1;
        ops.push(SceneDeltaOp::InsertNode(node(
            nid,
            0,
            nid as i32,
            Rect::new(x, 50.0, 12.0, 20.0),
            DrawOp::FillRect {
                rect: Rect::new(x, 50.0, 12.0, 20.0),
                color: Rgba8::new(220, 80, 40, 255),
            },
        )));
        nid += 1;
        ops.push(SceneDeltaOp::InsertNode(node(
            nid,
            0,
            nid as i32,
            Rect::new(0.0, 0.0, 0.0, 0.0),
            DrawOp::Restore,
        )));
        nid += 1;
    }
    player
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: vec![],
            ops,
        })
        .unwrap();
    let rgba = player.presented_rgba().to_vec();
    let px = |x: usize, y: usize| {
        let i = (y * 128 + x) * 4;
        [rgba[i], rgba[i + 1], rgba[i + 2], rgba[i + 3]]
    };
    // Outside gradient half-plane (x=15 and x=85) must remain white background!
    assert_eq!(px(15, 20), [255, 255, 255, 255]);
    assert_eq!(px(85, 20), [255, 255, 255, 255]);
    // Inside gradient span (x=50) must be painted!
    assert_ne!(px(50, 20), [255, 255, 255, 255]);
    // Exact parity vs cold full redraw.
    let (cold, _) = player.render_full_cold().unwrap();
    let diff = compare_rgba_roi(&rgba, &cold, 128, 128, None).unwrap();
    assert_eq!(diff.diff_pixels, 0);
}

#[test]
fn reset_zero_generation_is_rejected_and_stale_reset_returns_need_resync_without_mutation() {
    let mut player = WindowedPlayer::new(64, 64);

    // Zero-generation Reset on empty player is rejected with zero mutation.
    let zero_empty = player
        .apply_frame(&SceneFrame::Reset {
            generation: 0,
            doc_version: 1,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::InsertNode(node(
                1,
                0,
                1,
                Rect::new(0.0, 0.0, 20.0, 20.0),
                DrawOp::FillRect {
                    rect: Rect::new(0.0, 0.0, 20.0, 20.0),
                    color: Rgba8::new(200, 10, 10, 255),
                },
            ))],
        })
        .unwrap();
    assert_eq!(
        zero_empty,
        ApplyOutcome::Rejected {
            reason: "reset_zero_generation".into(),
        }
    );
    assert_eq!(player.presented_generation(), 0);
    assert_eq!(player.resident_nodes(), 0);

    // Commit generation 2 cleanly.
    let ok = player
        .apply_frame(&SceneFrame::Reset {
            generation: 2,
            doc_version: 10,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::InsertNode(node(
                1,
                0,
                1,
                Rect::new(4.0, 4.0, 20.0, 20.0),
                DrawOp::FillRect {
                    rect: Rect::new(4.0, 4.0, 20.0, 20.0),
                    color: Rgba8::new(20, 120, 220, 255),
                },
            ))],
        })
        .unwrap();
    assert!(matches!(
        ok,
        ApplyOutcome::Applied {
            generation: 2,
            doc_version: 10,
            resident_nodes: 1,
            ..
        }
    ));
    let before_rgba = player.presented_rgba().to_vec();

    // Zero-generation Reset after commit is still rejected without mutating state.
    let zero_after = player
        .apply_frame(&SceneFrame::Reset {
            generation: 0,
            doc_version: 11,
            required_resources: vec![],
            ops: vec![],
        })
        .unwrap();
    assert_eq!(
        zero_after,
        ApplyOutcome::Rejected {
            reason: "reset_zero_generation".into(),
        }
    );
    assert_eq!(player.presented_generation(), 2);
    assert_eq!(player.presented_doc_version(), 10);
    assert_eq!(player.resident_nodes(), 1);
    assert_eq!(player.presented_rgba(), before_rgba.as_slice());

    // Equal-generation and lower-generation Resets return NeedResync without mutation.
    for stale_gen in [1u64, 2u64] {
        let stale = player
            .apply_frame(&SceneFrame::Reset {
                generation: stale_gen,
                doc_version: 99,
                required_resources: vec![],
                ops: vec![],
            })
            .unwrap();
        assert_eq!(
            stale,
            ApplyOutcome::NeedResync {
                expected_base: 2,
                got_base: 0,
            }
        );
        assert_eq!(player.presented_generation(), 2);
        assert_eq!(player.presented_doc_version(), 10);
        assert_eq!(player.resident_nodes(), 1);
        assert_eq!(player.presented_rgba(), before_rgba.as_slice());
    }

    // Higher generation Reset succeeds.
    let next = player
        .apply_frame(&SceneFrame::Reset {
            generation: 3,
            doc_version: 12,
            required_resources: vec![],
            ops: vec![],
        })
        .unwrap();
    assert!(matches!(
        next,
        ApplyOutcome::Applied {
            generation: 3,
            doc_version: 12,
            resident_nodes: 0,
            ..
        }
    ));
}
