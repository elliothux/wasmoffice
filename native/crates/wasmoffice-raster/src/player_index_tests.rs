//! Unit tests for `SceneIndex::gather_all_sorted_nodes`.

use super::*;

fn make_rect_node(id: u64, z_order: i32, color: Rgba8) -> DrawNode {
    let rect = Rect::new(0.0, 0.0, 10.0, 10.0);
    DrawNode {
        id,
        region_id: 0,
        spatial_id: 0,
        clip_id: 0,
        style_id: 0,
        z_order,
        bounds: rect,
        resource_refs: Vec::new(),
        op: DrawOp::FillRect { rect, color },
    }
}

fn brute_force_sorted_keys(
    nodes: &BTreeMap<u64, DrawNode>,
    delta: &StagedLocalDelta,
) -> Vec<(i32, u64)> {
    let mut keys: Vec<(i32, u64)> = nodes
        .iter()
        .filter(|(id, _)| !delta.node_removals.contains(id) && !delta.node_upserts.contains_key(id))
        .map(|(&id, n)| (n.z_order, id))
        .chain(delta.node_upserts.iter().map(|(&id, n)| (n.z_order, id)))
        .collect();
    keys.sort_unstable();
    keys
}

#[test]
fn gather_all_sorted_nodes_single_and_batch_match_brute_force_on_10k_scene() {
    let spatials = BTreeMap::new();
    let clips = BTreeMap::new();
    let styles = BTreeMap::new();
    let assets = AssetStore::default();
    let base_color = Rgba8::new(10, 20, 30, 255);
    let updated_color = Rgba8::new(200, 100, 50, 255);

    let nodes: BTreeMap<u64, DrawNode> = (1..=10_000u64)
        .map(|id| {
            let z = ((id * 37) % 101) as i32 - 50;
            (id, make_rect_node(id, z, base_color))
        })
        .collect();
    let mut order: Vec<(i32, u64)> = nodes.iter().map(|(&id, n)| (n.z_order, id)).collect();
    order.sort_unstable();
    let order: Vec<u64> = order.into_iter().map(|(_, id)| id).collect();
    let mut index = SceneIndex::default();
    index.rebuild(&order, &nodes, &spatials, &styles, &assets, 256, 256, &[]);

    // Single-node same-z update must not sort and must report 0 sorted inputs.
    let single_frame = SceneFrame::Delta {
        base_generation: 1,
        target_generation: 2,
        doc_version: 2,
        required_resources: Vec::new(),
        ops: vec![SceneDeltaOp::UpdateNode(make_rect_node(
            5_000,
            nodes[&5_000].z_order,
            updated_color,
        ))],
    };
    let single_out = prepare_local_delta(
        &nodes,
        &spatials,
        &clips,
        &styles,
        &index,
        &assets,
        256,
        256,
        &single_frame,
    )
    .expect("single-node local delta should prepare");
    let (single_nodes, single_sorted) = index.gather_all_sorted_nodes(&nodes, &single_out.delta);
    assert_eq!(single_sorted, 0);
    assert_eq!(single_out.dirty_sorted_nodes.max(single_sorted), 0);
    let single_keys: Vec<(i32, u64)> = single_nodes.iter().map(|n| (n.z_order, n.id)).collect();
    assert_eq!(single_keys, brute_force_sorted_keys(&nodes, &single_out.delta));
    let updated_5000 = single_nodes.iter().find(|n| n.id == 5_000).unwrap();
    assert_eq!(
        updated_5000.op,
        DrawOp::FillRect {
            rect: Rect::new(0.0, 0.0, 10.0, 10.0),
            color: updated_color,
        }
    );

    // Multi-node batch (inserts before/middle/after + z-order changes + same-z update + removals).
    let batch_frame = SceneFrame::Delta {
        base_generation: 1,
        target_generation: 2,
        doc_version: 2,
        required_resources: Vec::new(),
        ops: vec![
            SceneDeltaOp::InsertNode(make_rect_node(10_001, -60, updated_color)),
            SceneDeltaOp::InsertNode(make_rect_node(10_002, 0, updated_color)),
            SceneDeltaOp::InsertNode(make_rect_node(10_003, 60, updated_color)),
            SceneDeltaOp::UpdateNode(make_rect_node(100, 99, updated_color)),
            SceneDeltaOp::UpdateNode(make_rect_node(9_000, -99, updated_color)),
            SceneDeltaOp::UpdateNode(make_rect_node(
                4_321,
                nodes[&4_321].z_order,
                updated_color,
            )),
            SceneDeltaOp::RemoveNode(2),
            SceneDeltaOp::RemoveNode(5_001),
            SceneDeltaOp::RemoveNode(9_999),
        ],
    };
    let batch_out = prepare_local_delta(
        &nodes,
        &spatials,
        &clips,
        &styles,
        &index,
        &assets,
        256,
        256,
        &batch_frame,
    )
    .expect("batch local delta should prepare");
    let (batch_nodes, batch_sorted) = index.gather_all_sorted_nodes(&nodes, &batch_out.delta);
    assert_eq!(batch_sorted as usize, batch_out.delta.node_upserts.len());
    assert_eq!(batch_sorted, 6);
    assert_eq!(batch_out.dirty_sorted_nodes.max(batch_sorted), 8);
    let batch_keys: Vec<(i32, u64)> = batch_nodes.iter().map(|n| (n.z_order, n.id)).collect();
    assert_eq!(batch_keys, brute_force_sorted_keys(&nodes, &batch_out.delta));
    assert_eq!(batch_nodes.len(), 10_000);
    for &upserted_id in batch_out.delta.node_upserts.keys() {
        let node = batch_nodes.iter().find(|n| n.id == upserted_id).unwrap();
        assert_eq!(
            node.op,
            DrawOp::FillRect {
                rect: Rect::new(0.0, 0.0, 10.0, 10.0),
                color: updated_color,
            }
        );
    }

    // Removals-only delta must sort 0 keys while keeping staged dirty_sorted_nodes honest.
    let removal_frame = SceneFrame::Delta {
        base_generation: 1,
        target_generation: 2,
        doc_version: 2,
        required_resources: Vec::new(),
        ops: vec![
            SceneDeltaOp::RemoveNode(1),
            SceneDeltaOp::RemoveNode(10_000),
        ],
    };
    let removal_out = prepare_local_delta(
        &nodes,
        &spatials,
        &clips,
        &styles,
        &index,
        &assets,
        256,
        256,
        &removal_frame,
    )
    .expect("removal local delta should prepare");
    let (removal_nodes, removal_sorted) =
        index.gather_all_sorted_nodes(&nodes, &removal_out.delta);
    assert_eq!(removal_sorted, 0);
    assert_eq!(removal_out.dirty_sorted_nodes.max(removal_sorted), 2);
    let removal_keys: Vec<(i32, u64)> = removal_nodes.iter().map(|n| (n.z_order, n.id)).collect();
    assert_eq!(
        removal_keys,
        brute_force_sorted_keys(&nodes, &removal_out.delta)
    );
}
