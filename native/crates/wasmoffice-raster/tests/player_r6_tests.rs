//! Round 6 regression tests for:
//! - P0-01: conservative style-aware stroke bounds (miter, square cap, scale/shear/rotation,
//!   custom miter_limit, DrawOp::Style overrides, cubic control points, overflow guards)
//! - P1-01: zero-work empty Delta fast path preserving overlays
//! - P1-02: linear 4-way sorted merge without `sort_unstable()` and per-tile upsert bucketing

use wasmoffice_raster::*;

fn make_node(
    id: u64,
    z_order: i32,
    spatial_id: u32,
    style_id: u32,
    bounds: Rect,
    op: DrawOp,
) -> DrawNode {
    DrawNode {
        id,
        region_id: 0,
        spatial_id,
        clip_id: 0,
        style_id,
        z_order,
        bounds,
        resource_refs: Vec::new(),
        op,
    }
}

fn sharp_chevron_segs(apex_x: f64, apex_y: f64, leg_dx: f64, leg_dy: f64) -> Vec<PathSeg> {
    vec![
        PathSeg::Move {
            x: apex_x - leg_dx,
            y: apex_y - leg_dy,
        },
        PathSeg::Line {
            x: apex_x,
            y: apex_y,
        },
        PathSeg::Line {
            x: apex_x - leg_dx,
            y: apex_y + leg_dy,
        },
    ]
}

fn assert_cold_parity_zero(player: &mut WindowedPlayer, label: &str) {
    let (cold, _) = player.render_full_cold().unwrap();
    let diff =
        compare_rgba_roi(player.presented_rgba(), &cold, player.width(), player.height(), None)
            .unwrap();
    assert_eq!(diff.diff_pixels, 0, "{label}: cold parity mismatch ({diff:?})");
}

fn assert_solid_clear(player: &WindowedPlayer, clear: [u8; 4], label: &str) {
    let px = player.presented_rgba();
    for (idx, chunk) in px.as_chunks::<4>().0.iter().enumerate() {
        assert_eq!(chunk, &clear, "{label}: residual pixel at index {idx}: {chunk:?}");
    }
}

fn apply_delta_checked(player: &mut WindowedPlayer, base: u64, target: u64, ops: Vec<SceneDeltaOp>) -> ApplyOutcome {
    let frame = SceneFrame::Delta {
        base_generation: base,
        target_generation: target,
        doc_version: target,
        required_resources: Vec::new(),
        ops,
    };
    let out = player.apply_frame(&frame).unwrap();
    assert!(
        matches!(out, ApplyOutcome::Applied { generation, .. } if generation == target),
        "expected Applied gen={target}, got {out:?}"
    );
    out
}

#[test]
fn p0_01_all_seven_codex_sharp_miter_cases_zero_cold_diff() {
    let cases: [(f64, f64); 7] = [
        (180.0, 30.0),
        (229.0, 30.0),
        (229.0, 45.0),
        (229.0, 60.0),
        (230.0, 21.0),
        (240.0, 30.0),
        (270.0, 30.0),
    ];
    let clear = Rgba8::new(255, 255, 255, 255);
    let empty_rect = Rect::new(0.0, 0.0, 0.0, 0.0);

    for (idx, (ax, ay)) in cases.into_iter().enumerate() {
        let mut player = WindowedPlayer::new(512, 256).with_clear_color(clear);
        let segs = sharp_chevron_segs(ax, ay, 50.0, 6.0);
        let stroke_node = make_node(
            1,
            1,
            0,
            0,
            empty_rect,
            DrawOp::Path {
                is_stroke: true,
                even_odd: false,
                stroke_w: 8.0,
                color: Rgba8::new(200, 20, 40, 255),
                segs,
            },
        );
        let reset = SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: Vec::new(),
            ops: vec![SceneDeltaOp::InsertNode(stroke_node.clone())],
        };
        let out = player.apply_frame(&reset).unwrap();
        assert!(matches!(out, ApplyOutcome::Applied { generation: 1, .. }));
        assert_cold_parity_zero(&mut player, &format!("reset case {idx} ({ax},{ay})"));

        // Delta update moving apex by +1px, then back, then RemoveNode.
        let mut moved = stroke_node.clone();
        moved.op = DrawOp::Path {
            is_stroke: true,
            even_odd: false,
            stroke_w: 8.0,
            color: Rgba8::new(20, 90, 210, 255),
            segs: sharp_chevron_segs(ax + 1.0, ay, 50.0, 6.0),
        };
        apply_delta_checked(&mut player, 1, 2, vec![SceneDeltaOp::UpdateNode(moved)]);
        assert_cold_parity_zero(&mut player, &format!("delta update case {idx} ({ax},{ay})"));

        apply_delta_checked(&mut player, 2, 3, vec![SceneDeltaOp::RemoveNode(1)]);
        assert_cold_parity_zero(&mut player, &format!("delta remove case {idx} ({ax},{ay})"));
        assert_solid_clear(&player, clear.to_array(), &format!("remove clear case {idx} ({ax},{ay})"));
    }

    // Confirm a Delta inserting (229, 30) directly marks both tiles across x=256.
    let mut player = WindowedPlayer::new(512, 256).with_clear_color(clear);
    let init = SceneFrame::Reset {
        generation: 1,
        doc_version: 1,
        required_resources: Vec::new(),
        ops: Vec::new(),
    };
    player.apply_frame(&init).unwrap();
    let miter_node = make_node(
        10,
        1,
        0,
        0,
        empty_rect,
        DrawOp::Path {
            is_stroke: true,
            even_odd: false,
            stroke_w: 8.0,
            color: Rgba8::new(0, 0, 0, 255),
            segs: sharp_chevron_segs(229.0, 30.0, 50.0, 6.0),
        },
    );
    let out = apply_delta_checked(&mut player, 1, 2, vec![SceneDeltaOp::InsertNode(miter_node)]);
    assert!(
        matches!(out, ApplyOutcome::Applied { dirty_tiles: 2, .. }),
        "miter apex (229,30) must dirty both tiles across x=256: {out:?}"
    );
    assert_cold_parity_zero(&mut player, "delta insert (229,30)");
}

#[test]
fn p0_01_post_cold_rebuild_remove_leaves_zero_residual() {
    let clear = Rgba8::new(250, 250, 252, 255);
    let mut player = WindowedPlayer::new(512, 256).with_clear_color(clear);
    let miter = make_node(
        42,
        1,
        0,
        0,
        Rect::new(0.0, 0.0, 0.0, 0.0),
        DrawOp::Path {
            is_stroke: true,
            even_odd: false,
            stroke_w: 8.0,
            color: Rgba8::new(180, 0, 60, 255),
            segs: sharp_chevron_segs(229.0, 45.0, 50.0, 6.0),
        },
    );
    player
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: Vec::new(),
            ops: vec![SceneDeltaOp::InsertNode(miter)],
        })
        .unwrap();

    // Ensure pixels really spilled into tile (1, 0) at x >= 256 before cold install.
    let mut spilled_to_right_tile = false;
    for y in 0..256usize {
        for x in 256..512usize {
            let off = (y * 512 + x) * 4;
            if player.presented_rgba()[off..off + 4] != clear.to_array() {
                spilled_to_right_tile = true;
                break;
            }
        }
        if spilled_to_right_tile {
            break;
        }
    }
    assert!(spilled_to_right_tile, "sharp miter must render pixels at x >= 256");

    let (cold_content, cold_presented, _) = player.render_full_cold_split().unwrap();
    player.install_cold_presented(cold_content, cold_presented);
    assert_cold_parity_zero(&mut player, "after install_cold_presented");

    apply_delta_checked(&mut player, 1, 2, vec![SceneDeltaOp::RemoveNode(42)]);
    assert_cold_parity_zero(&mut player, "after remove post-cold-rebuild");
    assert_solid_clear(&player, clear.to_array(), "empty residual after remove");
}

#[test]
fn p0_01_shear_scale_rotation_square_cap_custom_miter_and_style_op() {
    let clear = Rgba8::new(255, 255, 255, 255);
    let empty_rect = Rect::new(0.0, 0.0, 0.0, 0.0);

    // 1. Non-uniform scale + shear + rotation sharp miter stroke across x=256.
    let angle = 22.0_f64.to_radians();
    let (s, c) = angle.sin_cos();
    let rot = Mat2D { a: c, b: s, c: -s, d: c, e: 0.0, f: 0.0 };
    let shear = Mat2D { a: 1.0, b: 0.35, c: 0.9, d: 1.0, e: 0.0, f: 0.0 };
    let scale = Mat2D { a: 1.6, b: 0.0, c: 0.0, d: 0.65, e: 20.0, f: 35.0 };
    let combined = Mat2D::translate(115.0, 55.0).multiply(rot.multiply(shear.multiply(scale)));
    let mut player = WindowedPlayer::new(512, 256).with_clear_color(clear);
    let transformed_miter = make_node(
        1,
        1,
        1,
        0,
        empty_rect,
        DrawOp::Path {
            is_stroke: true,
            even_odd: false,
            stroke_w: 10.0,
            color: Rgba8::new(20, 120, 80, 255),
            segs: sharp_chevron_segs(60.0, 10.0, 45.0, 6.0),
        },
    );
    player
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: Vec::new(),
            ops: vec![
                SceneDeltaOp::UpsertSpatial { spatial_id: 1, matrix: combined },
                SceneDeltaOp::InsertNode(transformed_miter),
            ],
        })
        .unwrap();
    assert_cold_parity_zero(&mut player, "scale+shear+rotation miter reset");
    apply_delta_checked(&mut player, 1, 2, vec![SceneDeltaOp::RemoveNode(1)]);
    assert_solid_clear(&player, clear.to_array(), "scale+shear+rotation miter remove");

    // 2. Cap::Square diagonal stroke where 0.5 * w stays < 256 while 0.5 * SQRT_2 * w crosses 256.
    let mut player_cap = WindowedPlayer::new(512, 256).with_clear_color(clear);
    let square_style = StyleSpec { cap: 2, join: 0, miter_limit: 4.0, ..StyleSpec::default() };
    let cap_node = make_node(
        2,
        1,
        0,
        1,
        empty_rect,
        DrawOp::Path {
            is_stroke: true,
            even_odd: false,
            stroke_w: 20.0,
            color: Rgba8::new(90, 40, 200, 255),
            segs: vec![
                PathSeg::Move { x: 180.0, y: 120.0 },
                PathSeg::Line { x: 244.0, y: 120.0 },
            ],
        },
    );
    let cap_diag = make_node(
        3,
        2,
        0,
        1,
        empty_rect,
        DrawOp::Path {
            is_stroke: true,
            even_odd: false,
            stroke_w: 24.0,
            color: Rgba8::new(220, 100, 20, 255),
            segs: vec![
                PathSeg::Move { x: 180.0, y: 60.0 },
                PathSeg::Line { x: 242.0, y: 122.0 },
            ],
        },
    );
    player_cap
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: Vec::new(),
            ops: vec![
                SceneDeltaOp::UpsertStyle { style_id: 1, style: square_style },
                SceneDeltaOp::InsertNode(cap_node),
                SceneDeltaOp::InsertNode(cap_diag),
            ],
        })
        .unwrap();
    assert_cold_parity_zero(&mut player_cap, "Cap::Square reset");
    apply_delta_checked(&mut player_cap, 1, 2, vec![SceneDeltaOp::RemoveNode(3)]);
    assert_cold_parity_zero(&mut player_cap, "Cap::Square remove diag");

    // 3. Custom miter_limit = 20.0 extending past default miter_limit = 10.0 across x=256.
    let mut player_ml = WindowedPlayer::new(512, 256).with_clear_color(clear);
    let ml_style = StyleSpec { miter_limit: 20.0, join: 0, cap: 0, ..StyleSpec::default() };
    let long_miter = make_node(
        4,
        1,
        0,
        2,
        empty_rect,
        DrawOp::OutlinedPath {
            stroke_w: 10.0,
            fill: Rgba8::new(0, 0, 0, 0),
            stroke: Rgba8::new(200, 30, 30, 255),
            even_odd: false,
            segs: sharp_chevron_segs(180.0, 90.0, 50.0, 3.0),
        },
    );
    player_ml
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: Vec::new(),
            ops: vec![
                SceneDeltaOp::UpsertStyle { style_id: 2, style: ml_style },
                SceneDeltaOp::InsertNode(long_miter),
            ],
        })
        .unwrap();
    assert_cold_parity_zero(&mut player_ml, "custom miter_limit=20 reset");
    apply_delta_checked(&mut player_ml, 1, 2, vec![SceneDeltaOp::RemoveNode(4)]);
    assert_solid_clear(&player_ml, clear.to_array(), "custom miter_limit=20 remove");

    // 4. DrawOp::Style state-op override + leaf style_id override + Restore + cubic control points.
    let mut player_st = WindowedPlayer::new(512, 256).with_clear_color(clear);
    let ops = vec![
        SceneDeltaOp::UpsertStyle {
            style_id: 7,
            style: StyleSpec {
                fill_alpha: 1.0,
                stroke_alpha: 0.9,
                blend_mode: BlendMode::Multiply,
                line_width: 1.0,
                miter_limit: 20.0,
                cap: 2,
                join: 0,
            },
        },
        SceneDeltaOp::InsertNode(make_node(
            10,
            1,
            0,
            0,
            empty_rect,
            DrawOp::Transform(Mat2D::translate(0.0, 0.0)),
        )),
        SceneDeltaOp::InsertNode(make_node(
            11,
            2,
            0,
            0,
            empty_rect,
            DrawOp::Style {
                fill_alpha: 0.8,
                stroke_alpha: 0.5,
                blend_mode: BlendMode::Normal,
            },
        )),
        SceneDeltaOp::InsertNode(make_node(
            12,
            3,
            0,
            7,
            empty_rect,
            DrawOp::Path {
                is_stroke: true,
                even_odd: false,
                stroke_w: 10.0,
                color: Rgba8::new(10, 60, 220, 255),
                segs: sharp_chevron_segs(180.0, 120.0, 50.0, 3.0),
            },
        )),
        SceneDeltaOp::InsertNode(make_node(13, 4, 0, 0, empty_rect, DrawOp::Restore)),
        SceneDeltaOp::InsertNode(make_node(
            14,
            5,
            0,
            0,
            empty_rect,
            DrawOp::Path {
                is_stroke: true,
                even_odd: false,
                stroke_w: 8.0,
                color: Rgba8::new(20, 160, 40, 255),
                segs: vec![
                    PathSeg::Move { x: 200.0, y: 180.0 },
                    PathSeg::Cubic {
                        x1: 310.0,
                        y1: 160.0,
                        x2: 310.0,
                        y2: 220.0,
                        x: 200.0,
                        y: 230.0,
                    },
                ],
            },
        )),
    ];
    player_st
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: Vec::new(),
            ops,
        })
        .unwrap();
    assert_cold_parity_zero(&mut player_st, "DrawOp::Style + style_id + cubic reset");

    // Non-finite miter_limit and overflowing transform produce finite conservative dirty bounds.
    let overflow_node = make_node(
        99,
        1,
        0,
        0,
        Rect::new(0.0, 0.0, 10.0, 10.0),
        DrawOp::StrokeRect {
            rect: Rect::new(0.0, 0.0, 10.0, 10.0),
            stroke_w: 5.0,
            color: Rgba8::new(0, 0, 0, 255),
            raster_mode: RasterMode::Fractional,
        },
    );
    let r_inf = node_effective_dirty_rect_with_style(
        &overflow_node,
        Mat2D::scale(1.0e200, 1.0e200),
        &StyleSpec { miter_limit: f64::INFINITY, ..StyleSpec::default() },
    );
    assert!(r_inf.is_finite());
    assert!(r_inf.intersects(Rect::new(0.0, 0.0, 512.0, 256.0)));
}

#[test]
fn p1_01_empty_delta_is_zero_work_and_preserves_overlays() {
    let overlay = vec![OverlayItem {
        kind: OverlayKind::Selection,
        rect: Rect::new(20.0, 20.0, 40.0, 24.0),
        color: Rgba8::new(20, 100, 240, 160),
    }];

    for count in [10usize, 100, 1_000, 10_000] {
        let mut player = WindowedPlayer::new(512, 256);
        let mut ops = Vec::with_capacity(count + 1);
        for i in 0..count {
            let x = ((i * 7) % 480) as f64;
            let y = ((i * 13) % 224) as f64;
            let rect = Rect::new(x, y, 20.0, 20.0);
            ops.push(SceneDeltaOp::InsertNode(make_node(
                (i + 1) as u64,
                i as i32,
                0,
                0,
                rect,
                DrawOp::FillRect {
                    rect,
                    color: Rgba8::new((i % 250) as u8, ((i * 3) % 250) as u8, 120, 255),
                },
            )));
        }
        ops.push(SceneDeltaOp::UpdateOverlay(overlay.clone()));
        player
            .apply_frame(&SceneFrame::Reset {
                generation: 1,
                doc_version: 1,
                required_resources: Vec::new(),
                ops,
            })
            .unwrap();
        let before = player.presented_rgba().to_vec();

        // Stage empty Delta and verify pending_is_noop() + fault hooks.
        let empty_delta = SceneFrame::Delta {
            base_generation: 1,
            target_generation: 2,
            doc_version: 2,
            required_resources: Vec::new(),
            ops: Vec::new(),
        };
        player.fault_hook = FaultHook::FailOnAlloc;
        assert!(matches!(
            player.stage_and_render_frame(&empty_delta),
            Err(RasterError::InjectedFault(_))
        ));
        player.fault_hook = FaultHook::FailOnCommit;
        assert!(matches!(
            player.stage_and_render_frame(&empty_delta),
            Err(RasterError::InjectedFault(_))
        ));
        player.fault_hook = FaultHook::None;
        assert_eq!(player.presented_generation(), 1);
        assert_eq!(player.presented_rgba(), before.as_slice());

        let staged = player.stage_and_render_frame(&empty_delta).unwrap();
        assert!(matches!(
            staged,
            StageRenderOutcome::Ready {
                generation: 2,
                doc_version: 2,
                resident_nodes,
                dirty_tiles: 0,
                redrawn_pixels: 0,
                gpu_redrawn_pixels: 0,
                copied_bytes: 0,
                visited_nodes: 0,
                sorted_nodes: 0,
                prepare_visited_nodes: 0,
                dirty_sorted_nodes: 0,
                raster_visited_nodes: 0,
                overlay_only: false,
                peak_mask_bytes: 0,
                peak_staging_bytes: 0,
                peak_alloc_bytes: 0,
                ..
            } if resident_nodes == count
        ), "count={count}: {staged:?}");
        assert!(player.pending_is_noop());
        assert!(player.pending_rgba().is_none());
        assert!(player.pending_overlay_patches().is_none());

        let applied = player.commit_pending().unwrap();
        assert!(matches!(
            applied,
            ApplyOutcome::Applied {
                generation: 2,
                doc_version: 2,
                resident_nodes,
                dirty_tiles: 0,
                redrawn_pixels: 0,
                copied_bytes: 0,
                visited_nodes: 0,
                sorted_nodes: 0,
                prepare_visited_nodes: 0,
                dirty_sorted_nodes: 0,
                raster_visited_nodes: 0,
                overlay_only: false,
                peak_mask_bytes: 0,
                peak_staging_bytes: 0,
                peak_alloc_bytes: 0,
                ..
            } if resident_nodes == count
        ), "count={count}: {applied:?}");
        assert_eq!(player.presented_generation(), 2);
        assert_eq!(player.presented_doc_version(), 2);
        assert_eq!(
            player.presented_rgba(),
            before.as_slice(),
            "empty Delta must preserve overlays and pixels for count={count}"
        );

        // Contrast with UpdateOverlay([]): explicitly clears overlays and changes pixels.
        if count == 10 {
            let clear_ov = apply_delta_checked(
                &mut player,
                2,
                3,
                vec![SceneDeltaOp::UpdateOverlay(Vec::new())],
            );
            assert!(matches!(
                clear_ov,
                ApplyOutcome::Applied { overlay_only: true, .. }
            ));
            let diff = compare_rgba_roi(&before, player.presented_rgba(), 512, 256, None).unwrap();
            assert!(diff.diff_pixels > 0, "UpdateOverlay([]) must clear active overlay pixels");
        }
    }
}

#[test]
fn p1_02_dense_tile_linear_merge_and_multitile_batch_upserts() {
    // 1,000 overlapping nodes inside tile (0, 0) on 512x256.
    let mut player = WindowedPlayer::new(512, 256);
    let mut ops = Vec::with_capacity(1_000);
    for i in 0..1_000usize {
        let off = (i % 40) as f64;
        let rect = Rect::new(10.0 + off, 10.0 + off, 80.0, 60.0);
        ops.push(SceneDeltaOp::InsertNode(make_node(
            (i + 1) as u64,
            (i * 2) as i32,
            0,
            0,
            rect,
            DrawOp::FillRect {
                rect,
                color: Rgba8::new((i % 256) as u8, ((i * 5) % 256) as u8, ((i * 11) % 256) as u8, 220),
            },
        )));
    }
    player
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: Vec::new(),
            ops,
        })
        .unwrap();

    // Single-node same-z_order update uses linear 4-way merge with zero sort work.
    let upd_rect = Rect::new(20.0, 20.0, 90.0, 70.0);
    let upd = make_node(
        500,
        499 * 2,
        0,
        0,
        upd_rect,
        DrawOp::FillRect {
            rect: upd_rect,
            color: Rgba8::new(255, 20, 20, 255),
        },
    );
    let out = apply_delta_checked(&mut player, 1, 2, vec![SceneDeltaOp::UpdateNode(upd)]);
    assert!(matches!(
        out,
        ApplyOutcome::Applied {
            dirty_tiles: 1,
            prepare_visited_nodes: 1,
            dirty_sorted_nodes: 0,
            ..
        }
    ), "dense tile single update: {out:?}");
    assert_cold_parity_zero(&mut player, "dense tile single update");

    // Multi-tile batch upserts (insert, update with z-order change, remove, and cross-tile stroke)
    // across a 512x512 canvas with a global node (> 16 tiles on 1280x1280).
    let mut big = WindowedPlayer::new(1280, 1280);
    let mut big_ops = Vec::new();
    for ty in 0..5u32 {
        for tx in 0..5u32 {
            let id = u64::from(ty * 5 + tx + 1);
            let rect = Rect::new(f64::from(tx * 256 + 16), f64::from(ty * 256 + 16), 80.0, 80.0);
            big_ops.push(SceneDeltaOp::InsertNode(make_node(
                id,
                (id * 10) as i32,
                0,
                0,
                rect,
                DrawOp::FillRect {
                    rect,
                    color: Rgba8::new((tx * 45) as u8, (ty * 45) as u8, 180, 220),
                },
            )));
        }
    }
    big.apply_frame(&SceneFrame::Reset {
        generation: 1,
        doc_version: 1,
        required_resources: Vec::new(),
        ops: big_ops,
    })
    .unwrap();

    let batch_ops = vec![
        // Global node covering all 25 tiles (> MAX_INDEXED_NODE_TILES = 16).
        SceneDeltaOp::InsertNode(make_node(
            100,
            55,
            0,
            0,
            Rect::new(0.0, 0.0, 1280.0, 1280.0),
            DrawOp::FillRect {
                rect: Rect::new(0.0, 0.0, 1280.0, 1280.0),
                color: Rgba8::new(120, 180, 240, 48),
            },
        )),
        SceneDeltaOp::UpdateNode(make_node(
            1,
            300,
            0,
            0,
            Rect::new(200.0, 200.0, 140.0, 140.0),
            DrawOp::FillRect {
                rect: Rect::new(200.0, 200.0, 140.0, 140.0),
                color: Rgba8::new(240, 50, 50, 230),
            },
        )),
        SceneDeltaOp::RemoveNode(13),
        SceneDeltaOp::InsertNode(make_node(
            101,
            250,
            0,
            0,
            Rect::new(0.0, 0.0, 0.0, 0.0),
            DrawOp::Path {
                is_stroke: true,
                even_odd: false,
                stroke_w: 8.0,
                color: Rgba8::new(10, 10, 10, 255),
                segs: sharp_chevron_segs(229.0, 30.0, 50.0, 6.0),
            },
        )),
    ];
    apply_delta_checked(&mut big, 1, 2, batch_ops);
    assert_cold_parity_zero(&mut big, "multi-tile + global batch upserts");
}

#[test]
fn r8_separates_dirty_sorted_nodes_from_actual_sort_inputs() {
    let node_count = 10usize;
    let mut player = WindowedPlayer::new(512, 256);
    let ops: Vec<SceneDeltaOp> = (0..node_count)
        .map(|i| {
            let rect = Rect::new((i as f64) * 32.0 + 8.0, 20.0, 24.0, 24.0);
            SceneDeltaOp::InsertNode(make_node(
                (i + 1) as u64,
                (i * 10) as i32,
                0,
                0,
                rect,
                DrawOp::FillRect {
                    rect,
                    color: Rgba8::new((i * 20) as u8, 120, 200, 255),
                },
            ))
        })
        .collect();

    // Reset of N nodes sorts all N nodes on the full-shadow Content path.
    let reset_out = player
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: Vec::new(),
            ops,
        })
        .unwrap();
    assert!(
        matches!(
            reset_out,
            ApplyOutcome::Applied {
                generation: 1,
                dirty_sorted_nodes,
                sorted_nodes,
                ..
            } if dirty_sorted_nodes == node_count as u32 && sorted_nodes == node_count as u32
        ),
        "reset must report dirty_sorted_nodes==N and sorted_nodes==N: {reset_out:?}"
    );
    assert_cold_parity_zero(&mut player, "r8 reset");

    // Removing 3 nodes mutates draw-order membership (3) with 0 sort-algorithm inputs on CPU LocalDelta.
    let remove_out = apply_delta_checked(
        &mut player,
        1,
        2,
        vec![
            SceneDeltaOp::RemoveNode(2),
            SceneDeltaOp::RemoveNode(5),
            SceneDeltaOp::RemoveNode(9),
        ],
    );
    assert!(
        matches!(
            remove_out,
            ApplyOutcome::Applied {
                dirty_sorted_nodes: 3,
                sorted_nodes: 0,
                ..
            }
        ),
        "removing 3 nodes must report dirty_sorted_nodes==3, sorted_nodes==0: {remove_out:?}"
    );
    assert_cold_parity_zero(&mut player, "r8 remove 3");

    // Changing 1 node's z_order mutates draw-order membership (1) with 0 sort-algorithm inputs on CPU LocalDelta.
    let moved_rect = Rect::new(8.0, 20.0, 24.0, 24.0);
    let z_out = apply_delta_checked(
        &mut player,
        2,
        3,
        vec![SceneDeltaOp::UpdateNode(make_node(
            1,
            500,
            0,
            0,
            moved_rect,
            DrawOp::FillRect {
                rect: moved_rect,
                color: Rgba8::new(240, 60, 40, 255),
            },
        ))],
    );
    assert!(
        matches!(
            z_out,
            ApplyOutcome::Applied {
                dirty_sorted_nodes: 1,
                sorted_nodes: 0,
                ..
            }
        ),
        "changing 1 node z_order must report dirty_sorted_nodes==1, sorted_nodes==0: {z_out:?}"
    );
    assert_cold_parity_zero(&mut player, "r8 z_order change");
}
