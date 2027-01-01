//! Round 2 integration tests for R02 (effective transform dirty rects), R03 (two-phase
//! stage/discard/commit), R04 (fresh Delta NeedResync), R07 (4K overlay patch bytes), and
//! R08 (LRU residency budget across 50 scroll windows + reverse-scroll recovery).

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

#[test]
fn fresh_player_delta_returns_need_resync_without_mutation() {
    let mut player = WindowedPlayer::new(128, 128);
    let out = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 0,
            target_generation: 1,
            doc_version: 1,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateOverlay(vec![])],
        })
        .unwrap();
    assert_eq!(
        out,
        ApplyOutcome::NeedResync {
            expected_base: 0,
            got_base: 0,
        }
    );
    assert!(!player.has_frame());
    assert_eq!(player.presented_generation(), 0);
}

#[test]
fn effective_transform_dirty_rect_update_remove_nested_and_cross_tile_move() {
    // Reproduces Transform(translateX=512) -> FillRect(10,10,40,40,black) -> Restore.
    let mut player = WindowedPlayer::new(1024, 256);
    player
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: vec![],
            ops: vec![
                SceneDeltaOp::InsertNode(node(
                    1,
                    0,
                    1,
                    Rect::new(0.0, 0.0, 0.0, 0.0),
                    DrawOp::Transform(Mat2D::translate(512.0, 0.0)),
                )),
                SceneDeltaOp::InsertNode(node(
                    2,
                    0,
                    2,
                    Rect::new(10.0, 10.0, 40.0, 40.0),
                    DrawOp::FillRect {
                        rect: Rect::new(10.0, 10.0, 40.0, 40.0),
                        color: Rgba8::new(0, 0, 0, 255),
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
        })
        .unwrap();

    // UpdateNode black -> red inside Transform(512, 0): must repaint tile (2, 0) only!
    let upd = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 1,
            target_generation: 2,
            doc_version: 2,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateNode(node(
                2,
                0,
                2,
                Rect::new(10.0, 10.0, 40.0, 40.0),
                DrawOp::FillRect {
                    rect: Rect::new(10.0, 10.0, 40.0, 40.0),
                    color: Rgba8::new(220, 20, 20, 255),
                },
            ))],
        })
        .unwrap();
    assert!(matches!(upd, ApplyOutcome::Applied { dirty_tiles: 1, .. }));
    let (cold, _) = player.render_full_cold().unwrap();
    assert_eq!(
        compare_rgba_roi(player.presented_rgba(), &cold, 1024, 256, None)
            .unwrap()
            .diff_pixels,
        0
    );

    // Move rect across tile boundary (tile 2 -> tile 3).
    let mov = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 2,
            target_generation: 3,
            doc_version: 3,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateNode(node(
                2,
                0,
                2,
                Rect::new(300.0, 10.0, 40.0, 40.0),
                DrawOp::FillRect {
                    rect: Rect::new(300.0, 10.0, 40.0, 40.0),
                    color: Rgba8::new(20, 180, 40, 255),
                },
            ))],
        })
        .unwrap();
    assert!(matches!(mov, ApplyOutcome::Applied { dirty_tiles: 2, .. }));
    let (cold, _) = player.render_full_cold().unwrap();
    assert_eq!(
        compare_rgba_roi(player.presented_rgba(), &cold, 1024, 256, None)
            .unwrap()
            .diff_pixels,
        0
    );

    // RemoveNode inside Transform must clear tile 3 cleanly.
    let rem = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 3,
            target_generation: 4,
            doc_version: 4,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::RemoveNode(2)],
        })
        .unwrap();
    assert!(matches!(rem, ApplyOutcome::Applied { dirty_tiles: 1, .. }));
    let (cold, _) = player.render_full_cold().unwrap();
    assert_eq!(
        compare_rgba_roi(player.presented_rgba(), &cold, 1024, 256, None)
            .unwrap()
            .diff_pixels,
        0
    );

    // Nested double-Transform + scale: UpdateNode produces 0px diff vs cold.
    player
        .apply_frame(&SceneFrame::Reset {
            generation: 5,
            doc_version: 5,
            required_resources: vec![],
            ops: vec![
                SceneDeltaOp::InsertNode(node(
                    10,
                    0,
                    1,
                    Rect::new(0.0, 0.0, 0.0, 0.0),
                    DrawOp::Transform(Mat2D::translate(100.0, 20.0)),
                )),
                SceneDeltaOp::InsertNode(node(
                    11,
                    0,
                    2,
                    Rect::new(0.0, 0.0, 0.0, 0.0),
                    DrawOp::Transform(Mat2D::scale(3.0, 2.0)),
                )),
                SceneDeltaOp::InsertNode(node(
                    12,
                    0,
                    3,
                    Rect::new(200.0, 10.0, 20.0, 20.0),
                    DrawOp::StrokeRect {
                        rect: Rect::new(200.0, 10.0, 20.0, 20.0),
                        stroke_w: 8.0,
                        color: Rgba8::new(10, 10, 200, 255),
                        raster_mode: RasterMode::Fractional,
                    },
                )),
                SceneDeltaOp::InsertNode(node(
                    13,
                    0,
                    4,
                    Rect::new(0.0, 0.0, 0.0, 0.0),
                    DrawOp::Restore,
                )),
                SceneDeltaOp::InsertNode(node(
                    14,
                    0,
                    5,
                    Rect::new(0.0, 0.0, 0.0, 0.0),
                    DrawOp::Restore,
                )),
            ],
        })
        .unwrap();
    player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 5,
            target_generation: 6,
            doc_version: 6,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateNode(node(
                12,
                0,
                3,
                Rect::new(200.0, 10.0, 20.0, 20.0),
                DrawOp::StrokeRect {
                    rect: Rect::new(200.0, 10.0, 20.0, 20.0),
                    stroke_w: 8.0,
                    color: Rgba8::new(230, 80, 10, 255),
                    raster_mode: RasterMode::Fractional,
                },
            ))],
        })
        .unwrap();
    let (cold, _) = player.render_full_cold().unwrap();
    assert_eq!(
        compare_rgba_roi(player.presented_rgba(), &cold, 1024, 256, None)
            .unwrap()
            .diff_pixels,
        0
    );
}

#[test]
fn two_phase_stage_discard_and_commit_preserve_atomicity_and_4k_overlay_patch_bytes() {
    let mut player = WindowedPlayer::new(3840, 2160);
    let init = encode_wosc_frame(&SceneFrame::Reset {
        generation: 1,
        doc_version: 1,
        required_resources: vec![],
        ops: vec![SceneDeltaOp::InsertNode(node(
            1,
            0,
            1,
            Rect::new(100.0, 100.0, 120.0, 60.0),
            DrawOp::FillRect {
                rect: Rect::new(100.0, 100.0, 120.0, 60.0),
                color: Rgba8::new(40, 100, 220, 255),
            },
        ))],
    })
    .unwrap();
    let staged = player.stage_and_render_wosc_bytes(&init).unwrap();
    assert!(matches!(
        staged,
        StageRenderOutcome::Ready {
            generation: 1,
            gpu_redrawn_pixels: 0,
            ..
        }
    ));
    assert!(player.pending_rgba().is_some());
    assert_eq!(player.presented_generation(), 0);
    assert!(!player.has_frame());

    // Discard leaves presented untouched.
    player.discard_pending();
    assert!(player.pending_rgba().is_none());
    assert_eq!(player.presented_generation(), 0);

    // Stage again and commit.
    player.stage_and_render_wosc_bytes(&init).unwrap();
    let applied = player.commit_pending().unwrap();
    assert!(matches!(
        applied,
        ApplyOutcome::Applied {
            generation: 1,
            gpu_redrawn_pixels: 0,
            ..
        }
    ));
    assert_eq!(player.presented_generation(), 1);

    // Overlay-only caret update on 4K canvas copies O(caret area), NOT 31.64 MiB!
    let ov_wire = encode_wosc_frame(&SceneFrame::Delta {
        base_generation: 1,
        target_generation: 2,
        doc_version: 1,
        required_resources: vec![],
        ops: vec![SceneDeltaOp::UpdateOverlay(vec![OverlayItem {
            kind: OverlayKind::Caret,
            rect: Rect::new(120.0, 104.0, 2.0, 30.0),
            color: Rgba8::new(0, 0, 0, 255),
        }])],
    })
    .unwrap();
    let ov_stage = player.stage_and_render_wosc_bytes(&ov_wire).unwrap();
    assert!(player.pending_rgba().is_none());
    assert!(player.pending_overlay_patches().is_some());
    match ov_stage {
        StageRenderOutcome::Ready {
            overlay_only: true,
            redrawn_pixels: 0,
            gpu_redrawn_pixels: 0,
            copied_bytes,
            visited_nodes: 0,
            sorted_nodes: 0,
            peak_staging_bytes,
            ..
        } => {
            assert!(
                copied_bytes < 4_096,
                "expected O(caret) copied_bytes, got {copied_bytes}"
            );
            assert!(
                peak_staging_bytes < 4_096,
                "expected O(caret) staging, got {peak_staging_bytes}"
            );
        }
        other => panic!("unexpected overlay stage outcome: {other:?}"),
    }
    let ov_commit = player.commit_pending().unwrap();
    assert!(matches!(
        ov_commit,
        ApplyOutcome::Applied {
            generation: 2,
            overlay_only: true,
            ..
        }
    ));
    let (cold, _) = player.render_full_cold().unwrap();
    assert_eq!(
        compare_rgba_roi(player.presented_rgba(), &cold, 3840, 2160, None)
            .unwrap()
            .diff_pixels,
        0
    );
}

#[test]
fn lru_asset_budget_bounds_50_window_scroll_and_reverse_scroll_recovers() {
    let mut player = WindowedPlayer::new(128, 128);
    // Each 32x32 image uses 4096 straight + 4096 premul = 8192 bytes.
    // Allow at most 4 images (32768 bytes) resident at once.
    let img_px = 32u16;
    let max_bytes = 4 * usize::from(img_px) * usize::from(img_px) * 4 * 2;
    player.set_asset_budget(AssetBudget {
        max_image_bytes: max_bytes,
        max_glyph_entries: 64,
    });

    let make_rgba = |idx: u64| -> Vec<u8> {
        let r = ((idx * 37) % 256) as u8;
        let g = ((idx * 73) % 256) as u8;
        let b = ((idx * 109) % 256) as u8;
        let mut out = Vec::with_capacity(usize::from(img_px) * usize::from(img_px) * 4);
        for _ in 0..usize::from(img_px) * usize::from(img_px) {
            out.extend_from_slice(&[r, g, b, 255]);
        }
        out
    };

    for i in 1u64..=50 {
        player
            .assets
            .register_image_rgba(i, 1, img_px, img_px, make_rgba(i))
            .unwrap();
        let frame = SceneFrame::Reset {
            generation: i,
            doc_version: i,
            required_resources: vec![ResourceRef::image(i, 1)],
            ops: vec![SceneDeltaOp::InsertNode(node(
                i,
                0,
                1,
                Rect::new(16.0, 16.0, 32.0, 32.0),
                DrawOp::Image {
                    rect: Rect::new(16.0, 16.0, 32.0, 32.0),
                    img_id: i,
                    img_ver: 1,
                    sample_mode: SampleMode::Nearest,
                },
            ))],
        };
        assert!(matches!(
            player.apply_frame(&frame).unwrap(),
            ApplyOutcome::Applied { .. }
        ));
    }

    let stats = player.asset_stats();
    assert!(
        stats.current_image_bytes <= max_bytes,
        "current_image_bytes={} > budget={max_bytes}",
        stats.current_image_bytes
    );
    assert!(
        stats.peak_image_bytes <= max_bytes + 8_192,
        "peak_image_bytes={} exceeded budget+1",
        stats.peak_image_bytes
    );
    assert!(
        stats.evicted_images >= 46,
        "expected >=46 evictions, got {}",
        stats.evicted_images
    );

    // Reverse-scroll back to evicted window #1 -> WaitingForResource!
    let back_frame = SceneFrame::Reset {
        generation: 51,
        doc_version: 51,
        required_resources: vec![ResourceRef::image(1, 1)],
        ops: vec![SceneDeltaOp::InsertNode(node(
            1,
            0,
            1,
            Rect::new(16.0, 16.0, 32.0, 32.0),
            DrawOp::Image {
                rect: Rect::new(16.0, 16.0, 32.0, 32.0),
                img_id: 1,
                img_ver: 1,
                sample_mode: SampleMode::Nearest,
            },
        ))],
    };
    let wait = player.apply_frame(&back_frame).unwrap();
    assert_eq!(
        wait,
        ApplyOutcome::WaitingForResource {
            missing: vec![ResourceRef::image(1, 1)],
        }
    );

    // Re-register image #1 and retry -> Applied with 0px diff vs cold redraw!
    player
        .assets
        .register_image_rgba(1, 1, img_px, img_px, make_rgba(1))
        .unwrap();
    assert!(matches!(
        player.apply_frame(&back_frame).unwrap(),
        ApplyOutcome::Applied { generation: 51, .. }
    ));
    let (cold, _) = player.render_full_cold().unwrap();
    assert_eq!(
        compare_rgba_roi(player.presented_rgba(), &cold, 128, 128, None)
            .unwrap()
            .diff_pixels,
        0
    );
}

#[test]
fn degenerate_horizontal_and_vertical_stroked_lines_invalidate_dirty_tiles() {
    let mut player = WindowedPlayer::new(1024, 256);
    let h_line = |color: Rgba8| DrawOp::Path {
        is_stroke: true,
        even_odd: false,
        stroke_w: 4.0,
        color,
        segs: vec![
            PathSeg::Move { x: 10.0, y: 50.0 },
            PathSeg::Line { x: 200.0, y: 50.0 },
        ],
    };
    let v_rule = |color: Rgba8| DrawOp::TextRule {
        x0: 60.0,
        y0: 20.0,
        x1: 60.0,
        y1: 140.0,
        thickness: 3.0,
        color,
        integer_snap: true,
    };
    player
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: vec![],
            ops: vec![
                SceneDeltaOp::InsertNode(node(
                    1,
                    0,
                    1,
                    Rect::new(0.0, 0.0, 0.0, 0.0),
                    DrawOp::Transform(Mat2D::translate(512.0, 0.0)),
                )),
                SceneDeltaOp::InsertNode(node(
                    2,
                    0,
                    2,
                    Rect::new(0.0, 0.0, 0.0, 0.0),
                    h_line(Rgba8::new(10, 10, 10, 255)),
                )),
                SceneDeltaOp::InsertNode(node(
                    3,
                    0,
                    3,
                    Rect::new(0.0, 0.0, 0.0, 0.0),
                    v_rule(Rgba8::new(20, 40, 200, 255)),
                )),
                SceneDeltaOp::InsertNode(node(4, 0, 4, Rect::new(0.0, 0.0, 0.0, 0.0), DrawOp::Restore)),
            ],
        })
        .unwrap();

    // Update both degenerate lines to red -> must mark dirty tiles and match cold redraw (0px).
    let upd = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 1,
            target_generation: 2,
            doc_version: 2,
            required_resources: vec![],
            ops: vec![
                SceneDeltaOp::UpdateNode(node(
                    2,
                    0,
                    2,
                    Rect::new(0.0, 0.0, 0.0, 0.0),
                    h_line(Rgba8::new(220, 30, 30, 255)),
                )),
                SceneDeltaOp::UpdateNode(node(
                    3,
                    0,
                    3,
                    Rect::new(0.0, 0.0, 0.0, 0.0),
                    v_rule(Rgba8::new(220, 30, 30, 255)),
                )),
            ],
        })
        .unwrap();
    match upd {
        ApplyOutcome::Applied { dirty_tiles, .. } => assert!(dirty_tiles > 0),
        other => panic!("expected Applied, got {other:?}"),
    }
    let (cold_upd, _) = player.render_full_cold().unwrap();
    assert_eq!(
        compare_rgba_roi(player.presented_rgba(), &cold_upd, 1024, 256, None)
            .unwrap()
            .diff_pixels,
        0
    );

    // Remove both degenerate lines -> must leave zero stale pixels vs cold redraw.
    let rem = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 2,
            target_generation: 3,
            doc_version: 3,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::RemoveNode(2), SceneDeltaOp::RemoveNode(3)],
        })
        .unwrap();
    match rem {
        ApplyOutcome::Applied { dirty_tiles, .. } => assert!(dirty_tiles > 0),
        other => panic!("expected Applied, got {other:?}"),
    }
    let (cold_rem, _) = player.render_full_cold().unwrap();
    assert_eq!(
        compare_rgba_roi(player.presented_rgba(), &cold_rem, 1024, 256, None)
            .unwrap()
            .diff_pixels,
        0
    );
}
