//! Round 3 integration tests for R11 (immutable `(id, version)` resources + SHA-256 chunks),
//! R12 (hard single-image & active resource budget admission), and R13 (zero-clone overlay-only
//! fast path + 4-stage node/sort cost telemetry).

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

fn solid_rgba(w: u16, h: u16, rgba: [u8; 4]) -> Vec<u8> {
    let n = usize::from(w) * usize::from(h);
    let mut out = Vec::with_capacity(n * 4);
    for _ in 0..n {
        out.extend_from_slice(&rgba);
    }
    out
}

fn tiny_ttf(units_per_em: u16) -> Vec<u8> {
    let mut head = vec![0u8; 54];
    head[18..20].copy_from_slice(&units_per_em.to_be_bytes());
    let mut maxp = vec![0u8; 6];
    maxp[4..6].copy_from_slice(&2u16.to_be_bytes());
    let loca = vec![0u8; 6]; // short format, 2 glyphs
    let glyf = vec![0u8; 4];
    let tables: [(&[u8; 4], &[u8]); 4] = [
        (b"glyf", &glyf),
        (b"head", &head),
        (b"loca", &loca),
        (b"maxp", &maxp),
    ];
    let mut out = Vec::new();
    out.extend_from_slice(&0x0001_0000u32.to_be_bytes());
    out.extend_from_slice(&(tables.len() as u16).to_be_bytes());
    out.extend_from_slice(&64u16.to_be_bytes());
    out.extend_from_slice(&2u16.to_be_bytes());
    out.extend_from_slice(&0u16.to_be_bytes());
    let mut off = 12 + tables.len() * 16;
    let mut body = Vec::new();
    for (tag, data) in tables {
        out.extend_from_slice(tag);
        out.extend_from_slice(&0u32.to_be_bytes());
        out.extend_from_slice(&(off as u32).to_be_bytes());
        out.extend_from_slice(&(data.len() as u32).to_be_bytes());
        body.extend_from_slice(data);
        off += data.len();
    }
    out.extend_from_slice(&body);
    out
}

#[test]
fn immutable_resources_reject_conflicts_allow_idempotent_and_new_version() {
    // FIPS 180-4 SHA-256 chunking matches single-slice hex output across 64-byte boundaries.
    let split_a = vec![b'a'; 70];
    let split_b = vec![b'b'; 55];
    let mut combined = split_a.clone();
    combined.extend_from_slice(&split_b);
    let digest = sha256_chunks(&[&split_a[..3], &split_a[3..], &split_b]);
    let digest_hex: String = digest.iter().map(|b| format!("{b:02x}")).collect();
    assert_eq!(digest_hex, sha256_hex(&combined));
    assert_eq!(
        sha256_chunks(&[b"abc"])
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect::<String>(),
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    );

    // Images: 4x4 RGBA = 64 straight + 64 premul = 128 B each.
    let mut player = WindowedPlayer::new(128, 128);
    player.set_asset_budget(AssetBudget {
        max_image_bytes: 128,
        max_glyph_entries: 16,
    });
    let img_a = solid_rgba(4, 4, [10, 120, 220, 255]);
    let img_b = solid_rgba(4, 4, [230, 30, 40, 255]);

    player
        .assets
        .register_image_rgba(10, 1, 4, 4, img_a.clone())
        .unwrap();
    assert_eq!(player.asset_stats().current_image_bytes, 128);

    // Idempotent re-register: Ok, no double count.
    player
        .assets
        .register_image_rgba(10, 1, 4, 4, img_a.clone())
        .unwrap();
    assert_eq!(player.asset_stats().current_image_bytes, 128);

    // Conflicting resident image: Err(ResourceConflict), zero mutation.
    let err = player
        .assets
        .register_image_rgba(10, 1, 4, 4, img_b.clone())
        .unwrap_err();
    assert!(matches!(err, RasterError::ResourceConflict(_)), "{err:?}");
    assert_eq!(player.assets.image(10, 1).unwrap().straight_rgba, img_a);
    assert_eq!(player.asset_stats().current_image_bytes, 128);

    // Same id, new version: Ok; committing frame using (10, 2) evicts (10, 1).
    player
        .assets
        .register_image_rgba(10, 2, 4, 4, img_b.clone())
        .unwrap();
    let frame_v2 = SceneFrame::Reset {
        generation: 1,
        doc_version: 1,
        required_resources: vec![ResourceRef::image(10, 2)],
        ops: vec![SceneDeltaOp::InsertNode(node(
            1,
            0,
            1,
            Rect::new(8.0, 8.0, 16.0, 16.0),
            DrawOp::Image {
                rect: Rect::new(8.0, 8.0, 16.0, 16.0),
                img_id: 10,
                img_ver: 2,
                sample_mode: SampleMode::Nearest,
            },
        ))],
    };
    assert!(matches!(
        player.apply_frame(&frame_v2).unwrap(),
        ApplyOutcome::Applied { .. }
    ));
    assert!(!player.assets.has_image(10, 1));

    // Evicted image conflict MUST still reject with ResourceConflict.
    let ev_err = player
        .assets
        .register_image_rgba(10, 1, 4, 4, img_b)
        .unwrap_err();
    assert!(matches!(ev_err, RasterError::ResourceConflict(_)), "{ev_err:?}");
    assert!(!player.assets.has_image(10, 1));

    // Evicted image with matching original content re-inserts cleanly.
    player.assets.register_image_rgba(10, 1, 4, 4, img_a).unwrap();
    assert!(player.assets.has_image(10, 1));

    // Fonts: same (id, ver) + different bytes -> ResourceConflict; same bytes -> idempotent Ok.
    let ttf_1000 = tiny_ttf(1000);
    let ttf_2048 = tiny_ttf(2048);
    player
        .assets
        .register_font_ttf(7, 1, ttf_1000.clone())
        .unwrap();
    player.assets.register_font_ttf(7, 1, ttf_1000).unwrap();
    let f_err = player
        .assets
        .register_font_ttf(7, 1, ttf_2048.clone())
        .unwrap_err();
    assert!(matches!(f_err, RasterError::ResourceConflict(_)), "{f_err:?}");
    player.assets.register_font_ttf(7, 2, ttf_2048).unwrap();

    // Glyph outlines: same key + different path or upem -> ResourceConflict; same -> idempotent Ok.
    let mut p_a = BezPath::new();
    p_a.move_to((0.0, 0.0));
    p_a.line_to((400.0, 0.0));
    p_a.line_to((400.0, 700.0));
    p_a.close_path();
    let mut p_b = BezPath::new();
    p_b.move_to((0.0, 0.0));
    p_b.line_to((600.0, 0.0));
    p_b.line_to((600.0, 700.0));
    p_b.close_path();
    let gkey = DesignOutlineKey {
        face_id: 9,
        face_version: 1,
        glyph_id: 1,
        var_coords_hash: 0,
    };
    player
        .assets
        .register_glyph_outline(gkey, p_a.clone(), 1000)
        .unwrap();
    player
        .assets
        .register_glyph_outline(gkey, p_a.clone(), 1000)
        .unwrap();
    let g_err = player
        .assets
        .register_glyph_outline(gkey, p_b, 1000)
        .unwrap_err();
    assert!(matches!(g_err, RasterError::ResourceConflict(_)), "{g_err:?}");
    let upem_err = player
        .assets
        .register_glyph_outline(gkey, p_a, 2048)
        .unwrap_err();
    assert!(
        matches!(upem_err, RasterError::ResourceConflict(_)),
        "{upem_err:?}"
    );

    // Render glyph + image and assert 0px diff vs cold redraw.
    let frame_v3 = SceneFrame::Reset {
        generation: 2,
        doc_version: 2,
        required_resources: vec![ResourceRef::image(10, 1)],
        ops: vec![
            SceneDeltaOp::InsertNode(node(
                10,
                0,
                1,
                Rect::new(8.0, 8.0, 16.0, 16.0),
                DrawOp::Image {
                    rect: Rect::new(8.0, 8.0, 16.0, 16.0),
                    img_id: 10,
                    img_ver: 1,
                    sample_mode: SampleMode::Nearest,
                },
            )),
            SceneDeltaOp::InsertNode(node(
                11,
                0,
                2,
                Rect::new(40.0, 20.0, 40.0, 40.0),
                DrawOp::Glyphs {
                    face_id: 9,
                    face_ver: 1,
                    font_size: 24.0,
                    color: Rgba8::new(20, 20, 20, 255),
                    integer_snap: true,
                    glyphs: vec![GlyphPos {
                        glyph_id: 1,
                        x: 48.0,
                        y: 50.0,
                    }],
                },
            )),
        ],
    };
    assert!(matches!(
        player.apply_frame(&frame_v3).unwrap(),
        ApplyOutcome::Applied { .. }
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
fn hard_active_resource_budget_rejects_oversized_single_and_active_sets() {
    let mut player = WindowedPlayer::new(256, 128);
    // 32x32 RGBA uses 4096 straight + 4096 premul = 8192 B.
    player.set_asset_budget(AssetBudget {
        max_image_bytes: 8_192,
        max_glyph_entries: 2,
    });

    // Single 64x64 image (32,768 B) exceeds 8,192 B budget immediately.
    let single_err = player
        .assets
        .register_image_rgba(99, 1, 64, 64, solid_rgba(64, 64, [100, 100, 100, 255]))
        .unwrap_err();
    assert!(
        matches!(single_err, RasterError::BudgetExceeded(_)),
        "{single_err:?}"
    );

    // Register image #1 and commit baseline generation 1 referencing only image #1.
    player
        .assets
        .register_image_rgba(1, 1, 32, 32, solid_rgba(32, 32, [40, 90, 180, 255]))
        .unwrap();
    let ok = player
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: vec![ResourceRef::image(1, 1)],
            ops: vec![SceneDeltaOp::InsertNode(node(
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
        })
        .unwrap();
    assert!(matches!(ok, ApplyOutcome::Applied { generation: 1, .. }));
    let gen1_pixels = player.presented_rgba().to_vec();

    // Prefetch 4 more individual 32x32 images (each 8,192 B <= budget) before generation 2.
    for i in 2u64..=5 {
        player
            .assets
            .register_image_rgba(
                i,
                1,
                32,
                32,
                solid_rgba(32, 32, [(i * 40) as u8, 90, 180, 255]),
            )
            .unwrap();
    }

    // Frame referencing 5 simultaneously active 32x32 images (40,960 B > 8,192 B) must reject.
    let ops5: Vec<SceneDeltaOp> = (1u64..=5)
        .map(|i| {
            let x = ((i - 1) * 40) as f64;
            SceneDeltaOp::InsertNode(node(
                i,
                0,
                i as i32,
                Rect::new(x, 0.0, 32.0, 32.0),
                DrawOp::Image {
                    rect: Rect::new(x, 0.0, 32.0, 32.0),
                    img_id: i,
                    img_ver: 1,
                    sample_mode: SampleMode::Nearest,
                },
            ))
        })
        .collect();
    let img_reject = player
        .apply_frame(&SceneFrame::Reset {
            generation: 2,
            doc_version: 2,
            required_resources: (1u64..=5).map(|i| ResourceRef::image(i, 1)).collect(),
            ops: ops5,
        })
        .unwrap();
    match img_reject {
        ApplyOutcome::Rejected { reason } => {
            assert!(
                reason.starts_with("active_image_budget_exceeded:"),
                "{reason}"
            );
        }
        other => panic!("expected Rejected, got {other:?}"),
    }
    assert_eq!(player.presented_generation(), 1);
    assert_eq!(player.presented_rgba(), gen1_pixels.as_slice());

    // Glyph budget: register 3 glyphs; 3 unique active glyphs > budget 2 must reject.
    for gid in 1u32..=3 {
        let mut bp = BezPath::new();
        bp.move_to((0.0, 0.0));
        bp.line_to((300.0 + f64::from(gid) * 50.0, 0.0));
        bp.line_to((300.0, 600.0));
        bp.close_path();
        player
            .assets
            .register_glyph_outline(
                DesignOutlineKey {
                    face_id: 5,
                    face_version: 1,
                    glyph_id: gid,
                    var_coords_hash: 0,
                },
                bp,
                1000,
            )
            .unwrap();
    }
    let glyph_reject = player
        .apply_frame(&SceneFrame::Reset {
            generation: 2,
            doc_version: 2,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::InsertNode(node(
                20,
                0,
                1,
                Rect::new(0.0, 0.0, 120.0, 40.0),
                DrawOp::Glyphs {
                    face_id: 5,
                    face_ver: 1,
                    font_size: 16.0,
                    color: Rgba8::new(0, 0, 0, 255),
                    integer_snap: true,
                    glyphs: vec![
                        GlyphPos {
                            glyph_id: 1,
                            x: 10.0,
                            y: 20.0,
                        },
                        GlyphPos {
                            glyph_id: 2,
                            x: 24.0,
                            y: 20.0,
                        },
                        GlyphPos {
                            glyph_id: 3,
                            x: 38.0,
                            y: 20.0,
                        },
                    ],
                },
            ))],
        })
        .unwrap();
    match glyph_reject {
        ApplyOutcome::Rejected { reason } => {
            assert!(
                reason.starts_with("active_glyph_budget_exceeded:"),
                "{reason}"
            );
        }
        other => panic!("expected Rejected, got {other:?}"),
    }
    assert_eq!(player.presented_generation(), 1);
    assert_eq!(player.presented_rgba(), gen1_pixels.as_slice());
    // Rejection reconciles unpinned glyphs back to budget=2, evicting LRU gid=1 while keeping 2 & 3.
    assert!(player.asset_stats().glyph_cache_entries <= 2);
    assert!(!player.assets.glyphs.has_glyph(5, 1, 1));

    // Repeated instances of 2 unique resident glyphs fit within budget 2.
    let glyph_ok = player
        .apply_frame(&SceneFrame::Reset {
            generation: 2,
            doc_version: 2,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::InsertNode(node(
                21,
                0,
                1,
                Rect::new(0.0, 0.0, 120.0, 40.0),
                DrawOp::Glyphs {
                    face_id: 5,
                    face_ver: 1,
                    font_size: 16.0,
                    color: Rgba8::new(0, 0, 0, 255),
                    integer_snap: true,
                    glyphs: vec![
                        GlyphPos {
                            glyph_id: 2,
                            x: 10.0,
                            y: 20.0,
                        },
                        GlyphPos {
                            glyph_id: 3,
                            x: 24.0,
                            y: 20.0,
                        },
                        GlyphPos {
                            glyph_id: 2,
                            x: 38.0,
                            y: 20.0,
                        },
                    ],
                },
            ))],
        })
        .unwrap();
    assert!(matches!(
        glyph_ok,
        ApplyOutcome::Applied { generation: 2, .. }
    ));
}

#[test]
fn overlay_only_and_content_telemetry_report_exact_four_stage_counts() {
    let mut player = WindowedPlayer::new(1024, 256);
    let init_ops: Vec<SceneDeltaOp> = (0u64..4)
        .map(|i| {
            let x = (i * 256 + 16) as f64;
            SceneDeltaOp::InsertNode(node(
                i + 1,
                0,
                (i + 1) as i32,
                Rect::new(x, 20.0, 40.0, 40.0),
                DrawOp::FillRect {
                    rect: Rect::new(x, 20.0, 40.0, 40.0),
                    color: Rgba8::new(30, 80, 180, 255),
                },
            ))
        })
        .collect();
    let r1 = player
        .apply_frame(&SceneFrame::Reset {
            generation: 1,
            doc_version: 1,
            required_resources: vec![],
            ops: init_ops,
        })
        .unwrap();
    match r1 {
        ApplyOutcome::Applied {
            overlay_only,
            prepare_visited_nodes,
            dirty_sorted_nodes,
            raster_visited_nodes,
            visited_nodes,
            sorted_nodes,
            ..
        } => {
            assert!(!overlay_only);
            assert_eq!(prepare_visited_nodes, 4);
            assert_eq!(dirty_sorted_nodes, 4);
            assert_eq!(sorted_nodes, 4);
            assert!(raster_visited_nodes > 0);
            assert_eq!(visited_nodes, prepare_visited_nodes + raster_visited_nodes);
        }
        other => panic!("expected Applied, got {other:?}"),
    }

    // Invalid NaN overlay rect on overlay-only delta is rejected with zero mutation.
    let bad_ov = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 1,
            target_generation: 2,
            doc_version: 1,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateOverlay(vec![OverlayItem {
                kind: OverlayKind::Caret,
                rect: Rect::new(f64::NAN, 10.0, 2.0, 20.0),
                color: Rgba8::new(0, 0, 0, 255),
            }])],
        })
        .unwrap();
    assert!(matches!(bad_ov, ApplyOutcome::Rejected { .. }));
    assert_eq!(player.presented_generation(), 1);

    // Pure overlay-only delta reports exact zeros across all 4 stage counters.
    let r2 = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 1,
            target_generation: 2,
            doc_version: 1,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateOverlay(vec![OverlayItem {
                kind: OverlayKind::Caret,
                rect: Rect::new(20.0, 20.0, 2.0, 24.0),
                color: Rgba8::new(0, 0, 0, 255),
            }])],
        })
        .unwrap();
    match r2 {
        ApplyOutcome::Applied {
            overlay_only,
            prepare_visited_nodes,
            dirty_sorted_nodes,
            raster_visited_nodes,
            visited_nodes,
            sorted_nodes,
            ..
        } => {
            assert!(overlay_only);
            assert_eq!(prepare_visited_nodes, 0);
            assert_eq!(dirty_sorted_nodes, 0);
            assert_eq!(raster_visited_nodes, 0);
            assert_eq!(visited_nodes, 0);
            assert_eq!(sorted_nodes, 0);
        }
        other => panic!("expected Applied, got {other:?}"),
    }

    // Incremental content delta (local-delta fast path: 1 visited node, 0 sorts, 1 tile node).
    let r3 = player
        .apply_frame(&SceneFrame::Delta {
            base_generation: 2,
            target_generation: 3,
            doc_version: 2,
            required_resources: vec![],
            ops: vec![SceneDeltaOp::UpdateNode(node(
                1,
                0,
                1,
                Rect::new(16.0, 20.0, 40.0, 40.0),
                DrawOp::FillRect {
                    rect: Rect::new(16.0, 20.0, 40.0, 40.0),
                    color: Rgba8::new(220, 40, 40, 255),
                },
            ))],
        })
        .unwrap();
    match r3 {
        ApplyOutcome::Applied {
            overlay_only,
            dirty_tiles,
            prepare_visited_nodes,
            dirty_sorted_nodes,
            raster_visited_nodes,
            visited_nodes,
            sorted_nodes,
            ..
        } => {
            assert!(!overlay_only);
            assert_eq!(dirty_tiles, 1);
            assert_eq!(prepare_visited_nodes, 1);
            assert_eq!(dirty_sorted_nodes, 0);
            assert_eq!(sorted_nodes, 0);
            assert_eq!(raster_visited_nodes, 1);
            assert_eq!(visited_nodes, prepare_visited_nodes + raster_visited_nodes);
            let stats = player.stats();
            assert_eq!(stats.last_prepare_visited_nodes, prepare_visited_nodes);
            assert_eq!(stats.last_dirty_sorted_nodes, dirty_sorted_nodes);
            assert_eq!(stats.last_raster_visited_nodes, raster_visited_nodes);
            assert_eq!(stats.last_visited_nodes, visited_nodes);
            assert_eq!(stats.last_sorted_nodes, sorted_nodes);
        }
        other => panic!("expected Applied, got {other:?}"),
    }
}

fn load_noto_sans_regular() -> Vec<u8> {
    let path = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../../internal/test-lab/fixtures/fonts/noto-fonts/NotoSans-Regular.ttf"
    );
    std::fs::read(path).expect("read NotoSans-Regular.ttf fixture")
}

#[test]
fn r15_unified_immutable_identity_blocks_ttf_and_explicit_outline_mixing() {
    let noto = load_noto_sans_regular();
    let mut player = WindowedPlayer::new(128, 128);
    player
        .assets
        .register_font_ttf(1, 1, noto.clone())
        .unwrap();

    let frame = SceneFrame::Reset {
        generation: 1,
        doc_version: 1,
        required_resources: vec![ResourceRef::font_face(1, 1)],
        ops: vec![SceneDeltaOp::InsertNode(node(
            1,
            0,
            1,
            Rect::new(10.0, 10.0, 60.0, 60.0),
            DrawOp::Glyphs {
                face_id: 1,
                face_ver: 1,
                font_size: 32.0,
                color: Rgba8::new(15, 25, 45, 255),
                integer_snap: true,
                glyphs: vec![GlyphPos {
                    glyph_id: 36,
                    x: 20.0,
                    y: 56.0,
                }],
            },
        ))],
    };
    assert!(matches!(
        player.apply_frame(&frame).unwrap(),
        ApplyOutcome::Applied { generation: 1, .. }
    ));

    let mut alt_path = BezPath::new();
    alt_path.move_to((0.0, 0.0));
    alt_path.line_to((800.0, 0.0));
    alt_path.line_to((400.0, 900.0));
    alt_path.close_path();

    // TTF-backed (1, 1) must reject explicit outline override for same (1, 1, 36) with zero mutation.
    let err_override = player
        .assets
        .register_glyph_outline(
            DesignOutlineKey {
                face_id: 1,
                face_version: 1,
                glyph_id: 36,
                var_coords_hash: 0,
            },
            alt_path.clone(),
            1000,
        )
        .unwrap_err();
    assert!(
        matches!(err_override, RasterError::ResourceConflict(_)),
        "{err_override:?}"
    );
    let (cold, _) = player.render_full_cold().unwrap();
    assert_eq!(
        compare_rgba_roi(player.presented_rgba(), &cold, 128, 128, None)
            .unwrap()
            .diff_pixels,
        0
    );

    // Reverse direction: explicit outline face (2, 1) must reject binding TTF to (2, 1).
    player
        .assets
        .register_glyph_outline(
            DesignOutlineKey {
                face_id: 2,
                face_version: 1,
                glyph_id: 1,
                var_coords_hash: 0,
            },
            alt_path,
            1000,
        )
        .unwrap();
    let err_bind = player.assets.register_font_ttf(2, 1, noto).unwrap_err();
    assert!(
        matches!(err_bind, RasterError::ResourceConflict(_)),
        "{err_bind:?}"
    );
    assert!(!player.assets.glyphs.has_font(2, 1));
}

#[test]
fn r16_exact_active_glyph_pinning_bounds_same_font_scroll_and_reverse_recovers() {
    let noto = load_noto_sans_regular();
    let mut player = WindowedPlayer::new(128, 128);
    player.set_asset_budget(AssetBudget {
        max_image_bytes: 8_192,
        max_glyph_entries: 2,
    });
    player.assets.register_font_ttf(1, 1, noto).unwrap();

    let glyph_frame = |generation: u64, gid: u32| SceneFrame::Reset {
        generation,
        doc_version: generation,
        required_resources: vec![ResourceRef::font_face(1, 1)],
        ops: vec![SceneDeltaOp::InsertNode(node(
            generation,
            0,
            1,
            Rect::new(10.0, 10.0, 60.0, 60.0),
            DrawOp::Glyphs {
                face_id: 1,
                face_ver: 1,
                font_size: 32.0,
                color: Rgba8::new(20, 20, 20, 255),
                integer_snap: true,
                glyphs: vec![GlyphPos {
                    glyph_id: gid,
                    x: 20.0,
                    y: 56.0,
                }],
            },
        ))],
    };

    for i in 0u32..32 {
        let generation = u64::from(i) + 1;
        let out = player.apply_frame(&glyph_frame(generation, 36 + i)).unwrap();
        assert!(matches!(out, ApplyOutcome::Applied { .. }), "{out:?}");
        let entries = player.asset_stats().glyph_cache_entries;
        assert!(
            entries <= 2,
            "window {generation}: glyph_cache_entries={entries} > 2"
        );
    }
    assert!(
        player.asset_stats().evicted_glyphs >= 30,
        "expected >= 30 glyph evictions, got {}",
        player.asset_stats().evicted_glyphs
    );

    // Reverse-scroll back to Window 1 (gid = 36): re-extracts transparently with 0px cold diff.
    let back = player.apply_frame(&glyph_frame(33, 36)).unwrap();
    assert!(matches!(back, ApplyOutcome::Applied { generation: 33, .. }));
    assert!(player.asset_stats().glyph_cache_entries <= 2);
    let (cold, _) = player.render_full_cold().unwrap();
    assert_eq!(
        compare_rgba_roi(player.presented_rgba(), &cold, 128, 128, None)
            .unwrap()
            .diff_pixels,
        0
    );
}

#[test]
fn r17_total_resident_image_budget_bounds_rejections_and_bare_registrations() {
    let mut player = WindowedPlayer::new(128, 128);
    // Each 32x32 RGBA image uses 8,192 B (straight + premul); total limit is 2x = 16,384 B.
    player.set_asset_budget(AssetBudget {
        max_image_bytes: 8_192,
        max_glyph_entries: 64,
    });
    player
        .assets
        .register_image_rgba(1, 1, 32, 32, solid_rgba(32, 32, [20, 120, 220, 255]))
        .unwrap();
    assert!(matches!(
        player
            .apply_frame(&SceneFrame::Reset {
                generation: 1,
                doc_version: 1,
                required_resources: vec![ResourceRef::image(1, 1)],
                ops: vec![SceneDeltaOp::InsertNode(node(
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
            })
            .unwrap(),
        ApplyOutcome::Applied { generation: 1, .. }
    ));

    for i in 2u64..=33 {
        player
            .assets
            .register_image_rgba(
                i,
                1,
                32,
                32,
                solid_rgba(32, 32, [(i * 7) as u8, 90, 180, 255]),
            )
            .unwrap();
        let out = player
            .apply_frame(&SceneFrame::Reset {
                generation: i,
                doc_version: i,
                required_resources: vec![ResourceRef::image(1, 1), ResourceRef::image(i, 1)],
                ops: vec![
                    SceneDeltaOp::InsertNode(node(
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
                    SceneDeltaOp::InsertNode(node(
                        2,
                        0,
                        2,
                        Rect::new(40.0, 0.0, 32.0, 32.0),
                        DrawOp::Image {
                            rect: Rect::new(40.0, 0.0, 32.0, 32.0),
                            img_id: i,
                            img_ver: 1,
                            sample_mode: SampleMode::Nearest,
                        },
                    )),
                ],
            })
            .unwrap();
        match out {
            ApplyOutcome::Rejected { reason } => {
                assert!(
                    reason.starts_with("active_image_budget_exceeded:"),
                    "iter {i}: {reason}"
                );
            }
            other => panic!("iter {i}: expected Rejected, got {other:?}"),
        }
        assert_eq!(player.presented_generation(), 1);
        let stats = player.asset_stats();
        assert!(
            stats.current_image_bytes <= 8_192,
            "iter {i}: current_image_bytes={} > 8192",
            stats.current_image_bytes
        );
        assert!(
            stats.peak_image_bytes <= 16_384,
            "iter {i}: peak_image_bytes={} > 16384",
            stats.peak_image_bytes
        );
    }

    // 32 bare registrations without committing stay bounded at <= 2x budget (16,384 B).
    let mut bare = WindowedPlayer::new(128, 128);
    bare.set_asset_budget(AssetBudget {
        max_image_bytes: 8_192,
        max_glyph_entries: 64,
    });
    for i in 1u64..=32 {
        bare.assets
            .register_image_rgba(
                i,
                1,
                32,
                32,
                solid_rgba(32, 32, [(i * 11) as u8, 40, 160, 255]),
            )
            .unwrap();
        let stats = bare.asset_stats();
        assert!(
            stats.current_image_bytes <= 16_384,
            "bare {i}: current_image_bytes={} > 16384",
            stats.current_image_bytes
        );
    }
    assert!(bare.asset_stats().peak_image_bytes <= 16_384);
}
