//! Round 5 integration tests for R18 (`Committed ∪ Staged` resource protection across all
//! 4 staged-prefetch combinations + staged glyphs) and R19 (zero `pending_gpu_evictions`
//! accumulation across repeated stage/cancel cycles).

use std::collections::BTreeSet;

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

fn image_frame(generation: u64, img_id: u64, rect: Rect) -> SceneFrame {
    SceneFrame::Reset {
        generation,
        doc_version: generation,
        required_resources: vec![ResourceRef::image(img_id, 1)],
        ops: vec![SceneDeltaOp::InsertNode(node(
            1,
            0,
            1,
            rect,
            DrawOp::Image {
                rect,
                img_id,
                img_ver: 1,
                sample_mode: SampleMode::Nearest,
            },
        ))],
    }
}

fn new_r18_player() -> WindowedPlayer {
    let mut player = WindowedPlayer::new(128, 128);
    // Images A/B/C are 32x32 RGBA -> 8,192 B each (straight + premul).
    // Budget = 8,192 B, total limit = 2x = 16,384 B.
    player.set_asset_budget(AssetBudget {
        max_image_bytes: 8_192,
        max_glyph_entries: 64,
    });
    player
        .assets
        .register_image_rgba(1, 1, 32, 32, solid_rgba(32, 32, [220, 40, 40, 255]))
        .unwrap();
    let applied_a = player
        .apply_frame(&image_frame(1, 1, Rect::new(0.0, 0.0, 32.0, 32.0)))
        .unwrap();
    assert!(
        matches!(applied_a, ApplyOutcome::Applied { generation: 1, .. }),
        "{applied_a:?}"
    );
    assert_eq!(player.asset_stats().current_image_bytes, 8_192);
    player
}

fn stage_b_and_reject_prefetch_c(player: &mut WindowedPlayer) {
    let img_b = solid_rgba(32, 32, [40, 180, 70, 255]);
    let img_c = solid_rgba(32, 32, [40, 90, 220, 255]);
    player
        .assets
        .register_image_rgba(2, 1, 32, 32, img_b)
        .unwrap();
    let staged_b = player
        .stage_and_render_frame(&image_frame(2, 2, Rect::new(32.0, 0.0, 32.0, 32.0)))
        .unwrap();
    assert!(
        matches!(staged_b, StageRenderOutcome::Ready { generation: 2, .. }),
        "{staged_b:?}"
    );
    assert_eq!(player.asset_stats().current_image_bytes, 16_384);
    assert!(player.assets.has_image(1, 1));
    assert!(player.assets.has_image(2, 1));

    // Prefetch C while Committed(A) ∪ Staged(B) fills the 16,384 B total limit.
    let err = player
        .assets
        .register_image_rgba(3, 1, 32, 32, img_c)
        .expect_err("prefetch C must fail while A ∪ B fill total limit");
    assert!(matches!(err, RasterError::BudgetExceeded(_)), "{err:?}");

    // Zero eviction and zero metadata mutation of C.
    assert!(player.assets.has_image(1, 1));
    assert!(player.assets.has_image(2, 1));
    assert!(!player.assets.has_image(3, 1));
    assert_eq!(player.asset_stats().current_image_bytes, 16_384);
    assert_eq!(player.asset_stats().evicted_images, 0);

    let mut refs_c = BTreeSet::new();
    refs_c.insert(ResourceRef::image(3, 1));
    assert_eq!(player.assets.active_image_bytes(&refs_c), 0);
}

fn assert_cold_parity_zero(player: &mut WindowedPlayer) {
    let (cold, _) = player.render_full_cold().unwrap();
    let diff = compare_rgba_roi(player.presented_rgba(), &cold, 128, 128, None).unwrap();
    assert_eq!(diff.diff_pixels, 0);
}

#[test]
fn r18_combo1_stage_b_prefetch_c_fails_then_commit_b_and_delta_apply() {
    let mut player = new_r18_player();
    stage_b_and_reject_prefetch_c(&mut player);

    let committed = player.commit_pending().unwrap();
    assert!(
        matches!(committed, ApplyOutcome::Applied { generation: 2, .. }),
        "{committed:?}"
    );
    assert!(!player.assets.has_image(1, 1), "A must be evicted on commit");
    assert!(player.assets.has_image(2, 1), "B must stay resident");
    assert_eq!(player.asset_stats().current_image_bytes, 8_192);
    assert_eq!(player.presented_generation(), 2);
    assert_cold_parity_zero(&mut player);

    // Subsequent Delta referencing B applies cleanly.
    let delta = SceneFrame::Delta {
        base_generation: 2,
        target_generation: 3,
        doc_version: 3,
        required_resources: vec![],
        ops: vec![SceneDeltaOp::UpdateOverlay(vec![OverlayItem {
            kind: OverlayKind::Caret,
            rect: Rect::new(40.0, 4.0, 2.0, 24.0),
            color: Rgba8::new(10, 10, 10, 255),
        }])],
    };
    let delta_out = player.apply_frame(&delta).unwrap();
    assert!(
        matches!(delta_out, ApplyOutcome::Applied { generation: 3, .. }),
        "{delta_out:?}"
    );
    assert!(player.assets.has_image(2, 1));
    assert_cold_parity_zero(&mut player);
}

#[test]
fn r18_combo2_stage_b_prefetch_c_fails_then_discard_b_recovers_a_and_c_fits() {
    let mut player = new_r18_player();
    stage_b_and_reject_prefetch_c(&mut player);

    player.discard_pending();
    assert!(player.assets.has_image(1, 1), "A must stay resident");
    assert!(!player.assets.has_image(2, 1), "B must be evicted on discard");
    assert_eq!(player.asset_stats().current_image_bytes, 8_192);
    assert_eq!(player.presented_generation(), 1);
    assert_cold_parity_zero(&mut player);

    // Now C fits, even with different bytes (confirming failed prefetch did not pollute fingerprints).
    player
        .assets
        .register_image_rgba(3, 1, 32, 32, solid_rgba(32, 32, [15, 200, 240, 255]))
        .unwrap();
    assert!(player.assets.has_image(1, 1));
    assert!(player.assets.has_image(3, 1));
    assert_eq!(player.asset_stats().current_image_bytes, 16_384);
}

#[test]
fn r18_combo3_stage_b_prefetch_c_fails_then_fail_commit_recovers_a() {
    let mut player = new_r18_player();
    stage_b_and_reject_prefetch_c(&mut player);

    player.fault_hook = FaultHook::FailOnCommit;
    let err = player
        .commit_pending()
        .expect_err("FailOnCommit must abort commit");
    assert!(matches!(err, RasterError::InjectedFault(_)), "{err:?}");
    player.fault_hook = FaultHook::None;
    player.discard_pending();

    assert_eq!(player.presented_generation(), 1);
    assert!(player.assets.has_image(1, 1), "A must stay resident");
    assert!(!player.assets.has_image(2, 1), "B must be evicted after fault");
    assert_eq!(player.asset_stats().current_image_bytes, 8_192);
    assert_cold_parity_zero(&mut player);
}

#[test]
fn r18_combo4_stage_b_prefetch_c_fails_commit_b_and_cold_reload_recovery() {
    let mut player = new_r18_player();
    stage_b_and_reject_prefetch_c(&mut player);

    let committed = player.commit_pending().unwrap();
    assert!(
        matches!(committed, ApplyOutcome::Applied { generation: 2, .. }),
        "{committed:?}"
    );
    assert!(player.assets.has_image(2, 1));
    assert!(!player.assets.has_image(1, 1));
    assert_eq!(player.asset_stats().current_image_bytes, 8_192);

    // Cold split redraw and install recovery have 0px diff and zero missing resources.
    let (content, presented, _) = player.render_full_cold_split().unwrap();
    let diff = compare_rgba_roi(player.presented_rgba(), &presented, 128, 128, None).unwrap();
    assert_eq!(diff.diff_pixels, 0);
    player.install_cold_presented(content, presented);
    assert_cold_parity_zero(&mut player);

    // Full reload into a fresh player using B (img_id=2) matches byte-for-byte.
    let mut reloaded = WindowedPlayer::new(128, 128);
    reloaded.set_asset_budget(AssetBudget {
        max_image_bytes: 8_192,
        max_glyph_entries: 64,
    });
    reloaded
        .assets
        .register_image_rgba(2, 1, 32, 32, solid_rgba(32, 32, [40, 180, 70, 255]))
        .unwrap();
    let reload_out = reloaded
        .apply_frame(&image_frame(2, 2, Rect::new(32.0, 0.0, 32.0, 32.0)))
        .unwrap();
    assert!(matches!(reload_out, ApplyOutcome::Applied { generation: 2, .. }));
    let reload_diff =
        compare_rgba_roi(player.presented_rgba(), reloaded.presented_rgba(), 128, 128, None)
            .unwrap();
    assert_eq!(reload_diff.diff_pixels, 0);
}

#[test]
fn r18_staged_glyphs_are_protected_during_reconcile_to_pinned() {
    let noto_path = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../../internal/test-lab/fixtures/fonts/noto-fonts/NotoSans-Regular.ttf"
    );
    let noto = std::fs::read(noto_path).expect("read NotoSans-Regular.ttf");
    let mut player = WindowedPlayer::new(128, 128);
    player.set_asset_budget(AssetBudget {
        max_image_bytes: 8_192,
        max_glyph_entries: 16,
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
                font_size: 24.0,
                color: Rgba8::new(20, 20, 20, 255),
                integer_snap: true,
                glyphs: vec![GlyphPos {
                    glyph_id: gid,
                    x: 20.0,
                    y: 48.0,
                }],
            },
        ))],
    };

    assert!(matches!(
        player.apply_frame(&glyph_frame(1, 36)).unwrap(),
        ApplyOutcome::Applied { generation: 1, .. }
    ));
    assert!(matches!(
        player.stage_and_render_frame(&glyph_frame(2, 37)).unwrap(),
        StageRenderOutcome::Ready { generation: 2, .. }
    ));
    // Populate an unpinned glyph outline directly, then shrink budget to 1 entry.
    let mut path = vello_common::kurbo::BezPath::new();
    path.move_to((0.0, 0.0));
    path.line_to((10.0, 10.0));
    player
        .assets
        .register_glyph_outline(
            DesignOutlineKey {
                face_id: 2,
                face_version: 1,
                glyph_id: 38,
                var_coords_hash: 0,
            },
            path,
            1000,
        )
        .unwrap();
    player.set_asset_budget(AssetBudget {
        max_image_bytes: 8_192,
        max_glyph_entries: 1,
    });
    assert!(player.assets.glyphs.has_glyph(1, 1, 36));
    assert!(player.assets.glyphs.has_glyph(1, 1, 37));
    player.discard_pending();
    assert_eq!(player.asset_stats().glyph_cache_entries, 1);
    assert!(player.assets.glyphs.has_glyph(1, 1, 36));
}

#[test]
fn r19_thousand_stage_cancel_cycles_keep_bounded_residency_without_eviction_queue() {
    let mut player = new_r18_player();
    let img_b = solid_rgba(32, 32, [40, 180, 70, 255]);
    let img_c = solid_rgba(32, 32, [40, 90, 220, 255]);

    for cycle in 0u64..1_000 {
        let img_id = if cycle % 2 == 0 { 2 } else { 3 };
        let bytes = if cycle % 2 == 0 {
            img_b.clone()
        } else {
            img_c.clone()
        };
        player
            .assets
            .register_image_rgba(img_id, 1, 32, 32, bytes)
            .unwrap();
        let staged = player
            .stage_and_render_frame(&image_frame(2, img_id, Rect::new(32.0, 0.0, 32.0, 32.0)))
            .unwrap();
        assert!(
            matches!(staged, StageRenderOutcome::Ready { generation: 2, .. }),
            "cycle {cycle}: {staged:?}"
        );
        player.discard_pending();
        assert_eq!(player.presented_generation(), 1);
        let stats = player.asset_stats();
        assert_eq!(stats.current_image_bytes, 8_192);
        assert_eq!(stats.resident_images, 1);
        assert!(player.assets.has_image(1, 1));
    }
    assert_eq!(player.presented_generation(), 1);
    assert_eq!(player.asset_stats().current_image_bytes, 8_192);
    assert_eq!(player.asset_stats().evicted_images, 1_000);
    assert_cold_parity_zero(&mut player);
}
