//! Round 5 performance and correctness tests for `P1-01` (local dirty-tile CPU staging &
//! commit) and `P1-02` (persistent draw order, tile-bucket index, and `O(Δ)` local deltas).

use wasmoffice_raster::*;

fn node(id: u64, region_id: u64, z: i32, rect: Rect, color: Rgba8) -> DrawNode {
    DrawNode {
        id,
        region_id,
        spatial_id: 0,
        clip_id: 0,
        style_id: 0,
        z_order: z,
        bounds: rect,
        resource_refs: Vec::new(),
        op: DrawOp::FillRect { rect, color },
    }
}

fn node_with_op(id: u64, region_id: u64, z: i32, bounds: Rect, op: DrawOp) -> DrawNode {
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

fn solid_rgba(w: u16, h: u16, rgba: [u8; 4]) -> Vec<u8> {
    let n = usize::from(w) * usize::from(h);
    let mut out = Vec::with_capacity(n * 4);
    for _ in 0..n {
        out.extend_from_slice(&rgba);
    }
    out
}

fn assert_cold_diff_zero(player: &mut WindowedPlayer) {
    let w = player.width();
    let h = player.height();
    let (content_cold, presented_cold, _) = player.render_full_cold_split().unwrap();
    let content_diff =
        compare_rgba_roi(player.presented_content_rgba(), &content_cold, w, h, None).unwrap();
    assert_eq!(content_diff.diff_pixels, 0, "content buffer cold diff > 0");
    let presented_diff =
        compare_rgba_roi(player.presented_rgba(), &presented_cold, w, h, None).unwrap();
    assert_eq!(
        presented_diff.diff_pixels, 0,
        "presented buffer cold diff > 0"
    );
}

#[test]
fn p1_01_4k_single_tile_edit_avoids_whole_frame_copies() {
    let mut player = WindowedPlayer::new(3840, 2160);
    let r1 = Rect::new(16.0, 16.0, 80.0, 60.0);
    let r2 = Rect::new(3000.0, 1500.0, 120.0, 80.0);
    let init = SceneFrame::Reset {
        generation: 1,
        doc_version: 1,
        required_resources: vec![],
        ops: vec![
            SceneDeltaOp::InsertNode(node(1, 1, 1, r1, Rgba8::new(20, 80, 200, 255))),
            SceneDeltaOp::InsertNode(node(2, 2, 2, r2, Rgba8::new(40, 160, 80, 255))),
        ],
    };
    assert!(matches!(
        player.apply_frame(&init).unwrap(),
        ApplyOutcome::Applied { generation: 1, .. }
    ));

    let edit = SceneFrame::Delta {
        base_generation: 1,
        target_generation: 2,
        doc_version: 2,
        required_resources: vec![],
        ops: vec![SceneDeltaOp::UpdateNode(node(
            1,
            1,
            1,
            r1,
            Rgba8::new(220, 40, 40, 255),
        ))],
    };
    let staged = player.stage_and_render_frame(&edit).unwrap();
    match staged {
        StageRenderOutcome::Ready {
            dirty_tiles,
            copied_bytes,
            peak_staging_bytes,
            prepare_visited_nodes,
            dirty_sorted_nodes,
            raster_visited_nodes,
            ..
        } => {
            assert_eq!(dirty_tiles, 1);
            assert!(
                copied_bytes <= 524_288,
                "4K single-tile copied_bytes={copied_bytes} > 524288"
            );
            assert!(
                peak_staging_bytes <= 524_288,
                "4K single-tile peak_staging_bytes={peak_staging_bytes} > 524288"
            );
            assert_eq!(prepare_visited_nodes, 1);
            assert_eq!(dirty_sorted_nodes, 0);
            assert_eq!(raster_visited_nodes, 1);
            println!(
                "4K single-tile: dirty_tiles={dirty_tiles} copied_bytes={copied_bytes} peak_staging_bytes={peak_staging_bytes} prepare={prepare_visited_nodes} sort={dirty_sorted_nodes} raster={raster_visited_nodes}"
            );
        }
        other => panic!("expected Ready, got {other:?}"),
    }
    assert!(player.pending_rgba().is_none());
    let patches = player
        .pending_overlay_patches()
        .expect("PartialTiles exposes dirty-tile patches");
    assert_eq!(patches.len(), 1);
    assert_eq!((patches[0].0, patches[0].1, patches[0].2, patches[0].3), (0, 0, 256, 256));

    let committed = player.commit_pending().unwrap();
    assert!(matches!(
        committed,
        ApplyOutcome::Applied {
            generation: 2,
            dirty_tiles: 1,
            ..
        }
    ));
    assert_cold_diff_zero(&mut player);
}

#[test]
fn p1_02_single_node_edit_scales_o_delta_across_10_to_10000_nodes() {
    for count in [10u64, 100, 1_000, 10_000] {
        let mut player = WindowedPlayer::new(1024, 256);
        let mut ops = Vec::with_capacity(count as usize);
        let edited_rect = Rect::new(16.0, 20.0, 48.0, 48.0);
        ops.push(SceneDeltaOp::InsertNode(node(
            1,
            1,
            1,
            edited_rect,
            Rgba8::new(30, 90, 210, 255),
        )));
        for i in 2..=count {
            let tile_idx = (i % 3) + 1; // Tiles (1,0), (2,0), (3,0); tile (0,0) keeps only node 1.
            let x = f64::from((tile_idx as u32) * 256 + 16 + ((i % 32) as u32) * 4);
            let y = f64::from(16 + (((i / 32) % 32) as u32) * 4);
            ops.push(SceneDeltaOp::InsertNode(node(
                i,
                2,
                i as i32,
                Rect::new(x, y, 8.0, 8.0),
                Rgba8::new((i % 250) as u8, ((i * 7) % 250) as u8, 120, 255),
            )));
        }
        assert!(matches!(
            player
                .apply_frame(&SceneFrame::Reset {
                    generation: 1,
                    doc_version: 1,
                    required_resources: vec![],
                    ops,
                })
                .unwrap(),
            ApplyOutcome::Applied { generation: 1, .. }
        ));

        let delta = SceneFrame::Delta {
            base_generation: 1,
            target_generation: 2,
            doc_version: 2,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateNode(node(
                1,
                1,
                1,
                edited_rect,
                Rgba8::new(230, 50, 30, 255),
            ))],
        };
        let out = player.apply_frame(&delta).unwrap();
        match out {
            ApplyOutcome::Applied {
                dirty_tiles,
                prepare_visited_nodes,
                dirty_sorted_nodes,
                raster_visited_nodes,
                visited_nodes,
                sorted_nodes,
                resident_nodes,
                ..
            } => {
                assert_eq!(resident_nodes, count as usize);
                assert_eq!(dirty_tiles, 1, "count={count}");
                assert_eq!(prepare_visited_nodes, 1, "count={count}");
                assert_eq!(dirty_sorted_nodes, 0, "count={count}");
                assert_eq!(sorted_nodes, 0, "count={count}");
                assert_eq!(raster_visited_nodes, 1, "count={count}");
                assert_eq!(visited_nodes, 2, "count={count}");
                println!(
                    "nodes={count}: dirty_tiles={dirty_tiles} prepare={prepare_visited_nodes} sort={dirty_sorted_nodes} raster={raster_visited_nodes} visited={visited_nodes}"
                );
            }
            other => panic!("count={count}: expected Applied, got {other:?}"),
        }
        assert_cold_diff_zero(&mut player);
    }
}

#[test]
fn p1_02_move_z_order_remove_and_same_id_collapse_match_cold() {
    let mut player = WindowedPlayer::new(768, 256);
    let r_a = Rect::new(20.0, 20.0, 60.0, 60.0);
    let r_b = Rect::new(300.0, 20.0, 60.0, 60.0);
    let r_overlap = Rect::new(40.0, 40.0, 60.0, 60.0);
    player
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: vec![],
            ops: vec![
                SceneDeltaOp::InsertNode(node(1, 1, 1, r_a, Rgba8::new(220, 30, 30, 255))),
                SceneDeltaOp::InsertNode(node(2, 1, 2, r_overlap, Rgba8::new(30, 180, 50, 255))),
            ],
        })
        .unwrap();

    // Move node 1 from tile (0,0) to tile (1,0).
    let moved = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 1,
            target_generation: 2,
            doc_version: 2,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateNode(node(
                1,
                1,
                1,
                r_b,
                Rgba8::new(220, 30, 30, 255),
            ))],
        })
        .unwrap();
    assert!(matches!(
        moved,
        ApplyOutcome::Applied {
            dirty_tiles: 2,
            prepare_visited_nodes: 1,
            dirty_sorted_nodes: 0,
            ..
        }
    ));
    assert_cold_diff_zero(&mut player);

    // Move node 1 back overlapping node 2 and raise z_order above node 2.
    let z_changed = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 2,
            target_generation: 3,
            doc_version: 3,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateNode(node(
                1,
                1,
                10,
                r_a,
                Rgba8::new(220, 30, 30, 255),
            ))],
        })
        .unwrap();
    assert!(matches!(
        z_changed,
        ApplyOutcome::Applied {
            dirty_tiles: 2,
            prepare_visited_nodes: 1,
            dirty_sorted_nodes: 1,
            ..
        }
    ));
    assert_cold_diff_zero(&mut player);

    // Remove node 1 + collapse Remove+Insert on node 2 + Insert+Remove transient node 99.
    let collapsed = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 3,
            target_generation: 4,
            doc_version: 4,
            required_resources: vec![],
            ops: vec![
                SceneDeltaOp::RemoveNode(1),
                SceneDeltaOp::RemoveNode(2),
                SceneDeltaOp::InsertNode(node(2, 1, 2, r_overlap, Rgba8::new(20, 60, 220, 255))),
                SceneDeltaOp::InsertNode(node(99, 1, 5, r_b, Rgba8::new(0, 0, 0, 255))),
                SceneDeltaOp::RemoveNode(99),
            ],
        })
        .unwrap();
    assert!(matches!(
        collapsed,
        ApplyOutcome::Applied {
            resident_nodes: 1,
            dirty_tiles: 1,
            prepare_visited_nodes: 2,
            dirty_sorted_nodes: 1,
            ..
        }
    ));
    assert_cold_diff_zero(&mut player);
}

#[test]
fn p1_02_global_large_node_plus_foreground_edit_matches_cold() {
    // 5 x 4 = 20 tiles (> MAX_INDEXED_NODE_TILES = 16).
    let mut player = WindowedPlayer::new(1280, 1024);
    let bg = Rect::new(0.0, 0.0, 1280.0, 1024.0);
    let fg = Rect::new(32.0, 32.0, 48.0, 48.0);
    let off_tile = Rect::new(600.0, 600.0, 48.0, 48.0);
    player
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: vec![],
            ops: vec![
                SceneDeltaOp::InsertNode(node(1, 1, 0, bg, Rgba8::new(240, 236, 224, 255))),
                SceneDeltaOp::InsertNode(node(2, 2, 1, fg, Rgba8::new(20, 80, 200, 255))),
                SceneDeltaOp::InsertNode(node(3, 3, 2, off_tile, Rgba8::new(40, 180, 80, 255))),
            ],
        })
        .unwrap();

    let out = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 1,
            target_generation: 2,
            doc_version: 2,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateNode(node(
                2,
                2,
                1,
                fg,
                Rgba8::new(220, 40, 60, 255),
            ))],
        })
        .unwrap();
    assert!(matches!(
        out,
        ApplyOutcome::Applied {
            dirty_tiles: 1,
            prepare_visited_nodes: 1,
            dirty_sorted_nodes: 0,
            raster_visited_nodes: 2, // global bg + fg
            ..
        }
    ));
    assert_cold_diff_zero(&mut player);
}

#[test]
fn p1_01_simultaneous_content_and_overlay_updates_match_cold() {
    let mut player = WindowedPlayer::new(768, 256);
    let r1 = Rect::new(20.0, 20.0, 60.0, 60.0);
    player
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: vec![],
            ops: vec![
                SceneDeltaOp::InsertNode(node(1, 1, 1, r1, Rgba8::new(40, 100, 220, 255))),
                SceneDeltaOp::UpdateOverlay(vec![OverlayItem {
                    kind: OverlayKind::Selection,
                    rect: Rect::new(300.0, 20.0, 120.0, 40.0),
                    color: Rgba8::new(20, 120, 255, 96),
                }]),
            ],
        })
        .unwrap();

    // Update tile (0,0) while moving overlay from tile (1,0) to overlap tile (0,0) & (1,0).
    let out = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 1,
            target_generation: 2,
            doc_version: 2,
            required_resources: vec![],
            ops: vec![
                SceneDeltaOp::UpdateNode(node(1, 1, 1, r1, Rgba8::new(220, 80, 20, 255))),
                SceneDeltaOp::UpdateOverlay(vec![OverlayItem {
                    kind: OverlayKind::Selection,
                    rect: Rect::new(240.0, 30.0, 40.0, 40.0),
                    color: Rgba8::new(255, 200, 0, 128),
                }]),
            ],
        })
        .unwrap();
    assert!(matches!(
        out,
        ApplyOutcome::Applied {
            generation: 2,
            dirty_tiles: 1,
            overlay_only: false,
            ..
        }
    ));
    assert_cold_diff_zero(&mut player);

    // Content edit in tile (0,0) with unchanged overlapping overlay still composites overlay.
    player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 2,
            target_generation: 3,
            doc_version: 3,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateNode(node(
                1,
                1,
                1,
                r1,
                Rgba8::new(30, 190, 90, 255),
            ))],
        })
        .unwrap();
    assert_cold_diff_zero(&mut player);

    // Simultaneous content edit + clearing overlay restores clean pixels everywhere.
    player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 3,
            target_generation: 4,
            doc_version: 4,
            required_resources: vec![],
            ops: vec![
                SceneDeltaOp::UpdateNode(node(1, 1, 1, r1, Rgba8::new(10, 10, 10, 255))),
                SceneDeltaOp::UpdateOverlay(vec![]),
            ],
        })
        .unwrap();
    assert_cold_diff_zero(&mut player);
}

#[test]
fn p1_02_state_op_fallback_and_recovery_to_local_delta() {
    let mut player = WindowedPlayer::new(768, 256);
    let r1 = Rect::new(16.0, 16.0, 40.0, 40.0);
    let r2 = Rect::new(300.0, 16.0, 40.0, 40.0);
    player
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: vec![],
            ops: vec![
                SceneDeltaOp::InsertNode(node(1, 1, 1, r1, Rgba8::new(20, 80, 200, 255))),
                SceneDeltaOp::InsertNode(node(2, 2, 2, r2, Rgba8::new(40, 180, 60, 255))),
            ],
        })
        .unwrap();

    // Insert Layer + Restore state ops -> falls back to full shadow path.
    let pushed = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 1,
            target_generation: 2,
            doc_version: 2,
            required_resources: vec![],
            ops: vec![
                SceneDeltaOp::InsertNode(node_with_op(
                    10,
                    1,
                    0,
                    Rect::new(0.0, 0.0, 0.0, 0.0),
                    DrawOp::Layer {
                        opacity: 0.5,
                        blend_mode: BlendMode::Normal,
                        clip_bounds: Rect::new(0.0, 0.0, 768.0, 256.0),
                    },
                )),
                SceneDeltaOp::InsertNode(node_with_op(
                    11,
                    1,
                    100,
                    Rect::new(0.0, 0.0, 0.0, 0.0),
                    DrawOp::Restore,
                )),
            ],
        })
        .unwrap();
    assert!(matches!(
        pushed,
        ApplyOutcome::Applied {
            prepare_visited_nodes: 4,
            ..
        }
    ));
    assert_cold_diff_zero(&mut player);

    // While state_op_count > 0, editing node 1 stays on full shadow path.
    let while_state = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 2,
            target_generation: 3,
            doc_version: 3,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateNode(node(
                1,
                1,
                1,
                r1,
                Rgba8::new(220, 40, 40, 255),
            ))],
        })
        .unwrap();
    assert!(matches!(
        while_state,
        ApplyOutcome::Applied {
            prepare_visited_nodes: 4,
            ..
        }
    ));
    assert_cold_diff_zero(&mut player);

    // Remove state ops -> next edit resumes LocalDelta (prepare_visited_nodes == 1, sorted == 0).
    player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 3,
            target_generation: 4,
            doc_version: 4,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::RemoveNode(10), SceneDeltaOp::RemoveNode(11)],
        })
        .unwrap();
    let resumed = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 4,
            target_generation: 5,
            doc_version: 5,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateNode(node(
                1,
                1,
                1,
                r1,
                Rgba8::new(10, 140, 220, 255),
            ))],
        })
        .unwrap();
    assert!(matches!(
        resumed,
        ApplyOutcome::Applied {
            dirty_tiles: 1,
            prepare_visited_nodes: 1,
            dirty_sorted_nodes: 0,
            raster_visited_nodes: 1,
            ..
        }
    ));
    assert_cold_diff_zero(&mut player);
}

#[test]
fn p1_02_local_delta_enforces_r17_r18_budgets_and_extra_pins() {
    let mut player = WindowedPlayer::new(256, 256);
    // Each 32x32 image uses 8,192 B (straight + premul). Budget = 8,192 B, total limit = 16,384 B.
    player.set_asset_budget(AssetBudget {
        max_image_bytes: 8_192,
        max_glyph_entries: 1,
    });
    player
        .assets
        .register_image_rgba(1, 1, 32, 32, solid_rgba(32, 32, [200, 30, 30, 255]))
        .unwrap();
    player
        .assets
        .register_image_rgba(2, 1, 32, 32, solid_rgba(32, 32, [30, 180, 70, 255]))
        .unwrap();
    let img_rect = Rect::new(0.0, 0.0, 32.0, 32.0);
    player
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: vec![ResourceRef::image(1, 1)],
            ops: vec![SceneDeltaOp::InsertNode(node_with_op(
                1,
                1,
                1,
                img_rect,
                DrawOp::Image {
                    rect: img_rect,
                    img_id: 1,
                    img_ver: 1,
                    sample_mode: SampleMode::Nearest,
                },
            ))],
        })
        .unwrap();

    // Adding a second active image without removing image 1 exceeds active_image_bytes budget.
    let over_img = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 1,
            target_generation: 2,
            doc_version: 2,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::InsertNode(node_with_op(
                2,
                1,
                2,
                Rect::new(40.0, 0.0, 32.0, 32.0),
                DrawOp::Image {
                    rect: Rect::new(40.0, 0.0, 32.0, 32.0),
                    img_id: 2,
                    img_ver: 1,
                    sample_mode: SampleMode::Nearest,
                },
            ))],
        })
        .unwrap();
    assert!(matches!(over_img, ApplyOutcome::Rejected { .. }), "{over_img:?}");
    assert_eq!(player.presented_generation(), 1);
    assert_eq!(player.resident_nodes(), 1);
    assert!(player.assets.has_image(1, 1));
    assert!(!player.assets.has_image(2, 1), "rejected delta reconciles unpinned image 2");

    // Re-register image 2, then replace image 1 with image 2 via LocalDelta; both stay protected while staged.
    player
        .assets
        .register_image_rgba(2, 1, 32, 32, solid_rgba(32, 32, [30, 180, 70, 255]))
        .unwrap();
    let stage_swap = player
        .stage_and_render_frame(&SceneFrame::Delta {
            base_generation: 1,
            target_generation: 2,
            doc_version: 2,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateNode(node_with_op(
                1,
                1,
                1,
                img_rect,
                DrawOp::Image {
                    rect: img_rect,
                    img_id: 2,
                    img_ver: 1,
                    sample_mode: SampleMode::Nearest,
                },
            ))],
        })
        .unwrap();
    assert!(matches!(stage_swap, StageRenderOutcome::Ready { generation: 2, .. }));
    let prefetch_err = player
        .assets
        .register_image_rgba(3, 1, 32, 32, solid_rgba(32, 32, [40, 80, 220, 255]))
        .expect_err("image 1 and staged image 2 must fill 2x total limit");
    assert!(matches!(prefetch_err, RasterError::BudgetExceeded(_)));
    player.commit_pending().unwrap();
    assert!(!player.assets.has_image(1, 1));
    assert!(player.assets.has_image(2, 1));
    assert_cold_diff_zero(&mut player);

    // Glyph budget rejection via LocalDelta leaves state untouched.
    let noto_path = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../../internal/test-lab/fixtures/fonts/noto-fonts/NotoSans-Regular.ttf"
    );
    let noto = std::fs::read(noto_path).expect("read NotoSans-Regular.ttf");
    player.assets.register_font_ttf(1, 1, noto).unwrap();
    let over_glyph = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 2,
            target_generation: 3,
            doc_version: 3,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::InsertNode(node_with_op(
                2,
                1,
                2,
                Rect::new(0.0, 40.0, 80.0, 40.0),
                DrawOp::Glyphs {
                    face_id: 1,
                    face_ver: 1,
                    font_size: 20.0,
                    color: Rgba8::new(0, 0, 0, 255),
                    integer_snap: true,
                    glyphs: vec![
                        GlyphPos {
                            glyph_id: 36,
                            x: 10.0,
                            y: 60.0,
                        },
                        GlyphPos {
                            glyph_id: 37,
                            x: 24.0,
                            y: 60.0,
                        },
                    ],
                },
            ))],
        })
        .unwrap();
    assert!(matches!(over_glyph, ApplyOutcome::Rejected { .. }), "{over_glyph:?}");
    assert_eq!(player.presented_generation(), 2);
    assert_eq!(player.resident_nodes(), 1);
    assert_cold_diff_zero(&mut player);

    // Unreferenced required_resources image stays pinned after Reset and unpins on next LocalDelta.
    player
        .assets
        .register_image_rgba(4, 1, 32, 32, solid_rgba(32, 32, [90, 90, 90, 255]))
        .unwrap();
    player
        .apply_frame(&SceneFrame::Reset {
            generation: 3,
            doc_version: 3,
            required_resources: vec![ResourceRef::image(4, 1)],
            ops: vec![SceneDeltaOp::InsertNode(node(
                10,
                1,
                1,
                Rect::new(0.0, 0.0, 20.0, 20.0),
                Rgba8::new(10, 20, 30, 255),
            ))],
        })
        .unwrap();
    assert!(player.assets.has_image(4, 1));
    // Register image 5 (8,192 B), then image 6 (8,192 B): unpinned 5 is evicted, extra-pinned 4 stays!
    player
        .assets
        .register_image_rgba(5, 1, 32, 32, solid_rgba(32, 32, [120, 40, 180, 255]))
        .unwrap();
    player
        .assets
        .register_image_rgba(6, 1, 32, 32, solid_rgba(32, 32, [10, 180, 180, 255]))
        .unwrap();
    assert!(player.assets.has_image(4, 1), "extra-pinned image 4 must resist eviction");
    assert!(!player.assets.has_image(5, 1), "unpinned image 5 must be evicted first");
    assert!(player.assets.has_image(6, 1));
    // Next LocalDelta drops extra pin on image 4 -> LRU evicts image 4 to fit budget (image 6 is newer).
    player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 3,
            target_generation: 4,
            doc_version: 4,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateNode(node(
                10,
                1,
                1,
                Rect::new(0.0, 0.0, 20.0, 20.0),
                Rgba8::new(40, 50, 60, 255),
            ))],
        })
        .unwrap();
    assert!(
        !player.assets.has_image(4, 1),
        "stale extra pin must be released and evicted under budget pressure"
    );
    assert!(player.assets.has_image(6, 1));
    assert_cold_diff_zero(&mut player);
}

#[test]
fn p1_01_p1_02_fault_hooks_preserve_presented_buffers_atomically() {
    let mut player = WindowedPlayer::new(512, 256);
    let r1 = Rect::new(16.0, 16.0, 64.0, 64.0);
    player
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::InsertNode(node(
                1,
                7,
                1,
                r1,
                Rgba8::new(30, 100, 220, 255),
            ))],
        })
        .unwrap();
    let saved_content = player.presented_content_rgba().to_vec();
    let saved_presented = player.presented_rgba().to_vec();
    let bad_edit = SceneFrame::Delta {
        base_generation: 1,
        target_generation: 2,
        doc_version: 2,
        required_resources: vec![],
        ops: vec![SceneDeltaOp::UpdateNode(node(
            1,
            7,
            1,
            r1,
            Rgba8::new(250, 10, 10, 255),
        ))],
    };

    for hook in [
        FaultHook::FailOnAlloc,
        FaultHook::FailOnRegionDraw(7),
        FaultHook::FailOnCommit,
    ] {
        player.fault_hook = hook;
        let res = player.apply_frame(&bad_edit);
        assert!(matches!(res, Err(RasterError::InjectedFault(_))), "{hook:?}: {res:?}");
        assert_eq!(player.presented_generation(), 1, "{hook:?}");
        assert_eq!(player.presented_content_rgba(), saved_content.as_slice(), "{hook:?}");
        assert_eq!(player.presented_rgba(), saved_presented.as_slice(), "{hook:?}");
        assert!(!player.has_pending(), "{hook:?}");
    }

    // Recovery edit after clearing fault succeeds cleanly with 0px cold diff.
    player.fault_hook = FaultHook::None;
    let ok = player.apply_frame(&bad_edit).unwrap();
    assert!(matches!(ok, ApplyOutcome::Applied { generation: 2, .. }));
    assert_cold_diff_zero(&mut player);
}
