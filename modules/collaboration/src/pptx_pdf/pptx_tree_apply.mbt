///|
fn PptxCollabEngine::apply_op_to_state(
  self : PptxCollabEngine,
  state : TreeSnapshot,
  op : PptxLogOp,
  raise_on_limit~ : Bool,
) -> Array[PptxConflict] raise PptxPdfError {
  let op_key = op.id.key()
  let out_conflicts : Array[PptxConflict] = []
  match op.kind {
    CreateNode(
      node_id~,
      kind~,
      parent_id~,
      before_id~,
      transform~,
      fill~,
      rel_id~,
      asset_sha256~,
      connector_start~,
      connector_end~,
      master_ref~,
      layout_ref~,
    ) => {
      transform.validate()
      if !asset_sha256.is_empty() {
        self.assets.verify_digest(asset_sha256)
      }
      self.check_dep(master_ref)
      self.check_dep(layout_ref)
      if node_id == parent_id {
        raise PptxPdfError(code=Conflict, message="Self-loop parent forbidden")
      }
      if state.nodes.contains(node_id) {
        out_conflicts.push(
          PptxCollabEngine::record_conflict(
            state,
            op_key,
            node_id,
            parent_id,
            "duplicate-node-id",
            "Node '\{node_id}' already exists",
            Some(transform),
          ),
        )
        return out_conflicts
      }
      let parent = match state.nodes.get(parent_id) {
        Some(p) if p.alive => p
        _ => {
          out_conflicts.push(
            PptxCollabEngine::record_conflict(
              state,
              op_key,
              node_id,
              parent_id,
              "deleted-parent",
              "Parent '\{parent_id}' is missing or deleted",
              Some(transform),
            ),
          )
          return out_conflicts
        }
      }
      guard can_parent(parent.kind, kind) else {
        raise PptxPdfError(
          code=Unsupported,
          message="Invalid parent-child node type pairing",
        )
      }
      if kind != Slide && kind != Root {
        let new_depth = node_depth(state, parent_id) + 1
        if new_depth > self.max_group_depth {
          if raise_on_limit {
            raise PptxPdfError(
              code=LimitExceeded,
              message="Group depth \{new_depth} exceeds limit \{self.max_group_depth}",
            )
          }
          out_conflicts.push(
            PptxCollabEngine::record_conflict(
              state,
              op_key,
              node_id,
              parent_id,
              "depth-limit-exceeded",
              "Group depth \{new_depth} exceeds \{self.max_group_depth}",
              Some(transform),
            ),
          )
          return out_conflicts
        }
      }
      if kind == Connector {
        let p_slide = node_slide_id(state, parent_id)
        if !connector_start.is_empty() &&
          node_slide_id(state, connector_start) != p_slide {
          raise PptxPdfError(
            code=Conflict,
            message="Connector start endpoint references another slide",
          )
        }
        if !connector_end.is_empty() &&
          node_slide_id(state, connector_end) != p_slide {
          raise PptxPdfError(
            code=Conflict,
            message="Connector end endpoint references another slide",
          )
        }
      }
      match insert_child(parent, node_id, before_id) {
        Err(msg) => {
          out_conflicts.push(
            PptxCollabEngine::record_conflict(
              state,
              op_key,
              node_id,
              parent_id,
              "invalid-anchor",
              msg,
              Some(transform),
            ),
          )
          return out_conflicts
        }
        Ok(_) => ()
      }
      let node : PptxNode = {
        node_id,
        kind,
        parent_id,
        children: [],
        transform: transform.quantize(),
        revision: op_key,
        alive: true,
        fill,
        rel_id,
        asset_sha256,
        connector_start,
        connector_end,
        master_ref,
        layout_ref,
        notes_ref: "",
        anim_ref: "",
        paragraph_props: DrawingParagraphProps::default(),
        created_by: op.author_id,
        last_writer: op.author_id,
        deleted_by: "",
        deleted_at_op: "",
      }
      state.nodes[node_id] = node
      state.last_geom_writer[node_id] = (op_key, node.transform)
      if parent.kind == Group && op.author_id != parent.created_by {
        match state.group_added_by_peer.get(parent_id) {
          Some(list) => list.push((node_id, op.author_id))
          None =>
            state.group_added_by_peer[parent_id] = [(node_id, op.author_id)]
        }
      }
      parent.revision = op_key
    }
    MoveNode(m) => {
      m.transform.validate()
      if m.node_id == m.parent_id {
        raise PptxPdfError(
          code=Conflict,
          message="Self-loop move on '\{m.node_id}' is forbidden",
        )
      }
      if m.before_id == Some(m.node_id) {
        raise PptxPdfError(
          code=Conflict,
          message="Sibling anchor cannot reference moved node itself",
        )
      }
      let node = match state.nodes.get(m.node_id) {
        Some(n) if n.alive => n
        _ => {
          out_conflicts.push(
            PptxCollabEngine::record_conflict(
              state,
              op_key,
              m.node_id,
              m.parent_id,
              "deleted-node",
              "Moved node '\{m.node_id}' is missing or deleted",
              Some(m.transform),
            ),
          )
          return out_conflicts
        }
      }
      let new_parent = match state.nodes.get(m.parent_id) {
        Some(p) if p.alive => p
        _ => {
          out_conflicts.push(
            PptxCollabEngine::record_conflict(
              state,
              op_key,
              m.node_id,
              m.parent_id,
              "deleted-parent",
              "Target parent '\{m.parent_id}' is missing or deleted",
              Some(m.transform),
            ),
          )
          return out_conflicts
        }
      }
      if !can_parent(new_parent.kind, node.kind) {
        out_conflicts.push(
          PptxCollabEngine::record_conflict(
            state,
            op_key,
            m.node_id,
            m.parent_id,
            "invalid-parent-type",
            "Parent type cannot hold child type",
            Some(m.transform),
          ),
        )
        return out_conflicts
      }
      if is_ancestor(state, m.node_id, m.parent_id) {
        out_conflicts.push(
          PptxCollabEngine::record_conflict(
            state,
            op_key,
            m.node_id,
            m.parent_id,
            "cycle-detected",
            "Moving '\{m.node_id}' under '\{m.parent_id}' would create a cycle",
            Some(m.transform),
          ),
        )
        return out_conflicts
      }
      match m.expected_parent_world {
        Some(ew) => {
          let actual_w = world_transform(state, m.parent_id)
          validate_parent_transform_revision(
            m.parent_revision,
            new_parent.revision,
            Some(ew),
            actual_w,
          )
        }
        None => ()
      }
      if node.kind != Slide {
        let old_slide = node_slide_id(state, m.node_id)
        let new_slide = node_slide_id(state, m.parent_id)
        if old_slide != new_slide {
          match new_slide {
            Some(ns) if has_cross_slide_connector_ref(state, m.node_id, ns) => {
              out_conflicts.push(
                PptxCollabEngine::record_conflict(
                  state,
                  op_key,
                  m.node_id,
                  m.parent_id,
                  "cross-slide-ref",
                  "Moving '\{m.node_id}' across slides would dangle connector endpoints",
                  Some(m.transform),
                ),
              )
              return out_conflicts
            }
            _ => ()
          }
        }
        let max_new_depth = node_depth(state, m.parent_id) +
          1 +
          subtree_height(state, m.node_id)
        if max_new_depth > self.max_group_depth {
          if raise_on_limit {
            raise PptxPdfError(
              code=LimitExceeded,
              message="Move would produce group depth \{max_new_depth} > \{self.max_group_depth}",
            )
          }
          out_conflicts.push(
            PptxCollabEngine::record_conflict(
              state,
              op_key,
              m.node_id,
              m.parent_id,
              "depth-limit-exceeded",
              "Move would produce group depth \{max_new_depth} > \{self.max_group_depth}",
              Some(m.transform),
            ),
          )
          return out_conflicts
        }
      }
      match m.before_id {
        Some(bid) =>
          if !new_parent.children.iter().any(c => c == bid) {
            out_conflicts.push(
              PptxCollabEngine::record_conflict(
                state,
                op_key,
                m.node_id,
                m.parent_id,
                "invalid-anchor",
                "Sibling anchor '\{bid}' is not a live child of '\{m.parent_id}'",
                Some(m.transform),
              ),
            )
            return out_conflicts
          }
        None => ()
      }
      // Concurrent geometry field group conflict check (move & scale share it).
      match state.last_geom_writer.get(m.node_id) {
        Some((prev_op, prev_xf)) =>
          if !self.is_causal_ancestor(prev_op, op_key) &&
            (!prev_xf.approx_eq(m.transform) || node.parent_id != m.parent_id) {
            out_conflicts.push(
              PptxCollabEngine::record_conflict(
                state,
                op_key,
                m.node_id,
                m.parent_id,
                "concurrent-geometry-conflict",
                "Concurrent incompatible transform/move against op '\{prev_op}'",
                Some(m.transform),
              ),
            )
            return out_conflicts
          }
        None => ()
      }
      // Atomic unlink + relink.
      let old_parent = state.nodes.get(node.parent_id)
      match old_parent {
        Some(op_parent) => remove_child(op_parent, m.node_id)
        None => ()
      }
      let _ = insert_child(new_parent, m.node_id, m.before_id)
      node.parent_id = m.parent_id
      node.transform = m.transform.quantize()
      node.revision = op_key
      node.last_writer = op.author_id
      new_parent.revision = op_key
      state.last_geom_writer[m.node_id] = (op_key, node.transform)
      if new_parent.kind == Group && op.author_id != new_parent.created_by {
        match state.group_added_by_peer.get(m.parent_id) {
          Some(list) => list.push((m.node_id, op.author_id))
          None =>
            state.group_added_by_peer[m.parent_id] = [(m.node_id, op.author_id)]
        }
      }
    }
    DeleteNode(node_id~) =>
      match state.nodes.get(node_id) {
        Some(n) if n.alive && n.kind != Root => {
          n.alive = false
          n.deleted_by = op.author_id
          n.deleted_at_op = op_key
          if !state.deleted_nodes.contains(node_id) {
            state.deleted_nodes[node_id] = []
          }
          match state.nodes.get(n.parent_id) {
            Some(p) => {
              remove_child(p, node_id)
              p.revision = op_key
            }
            None => ()
          }
        }
        _ =>
          out_conflicts.push(
            PptxCollabEngine::record_conflict(
              state,
              op_key,
              node_id,
              "",
              "already-deleted",
              "Node '\{node_id}' is missing or already deleted",
              None,
            ),
          )
      }
    SetFill(node_id~, fill~) =>
      // Fill merges independently from geometry and text.
      match state.nodes.get(node_id) {
        Some(n) if n.alive => {
          n.fill = fill
          n.last_writer = op.author_id
        }
        Some(n) => {
          n.fill = fill
          out_conflicts.push(
            PptxCollabEngine::record_conflict(
              state,
              op_key,
              node_id,
              "",
              "delete-vs-edit",
              "Fill update applied to deleted node '\{node_id}'",
              None,
            ),
          )
        }
        None =>
          out_conflicts.push(
            PptxCollabEngine::record_conflict(
              state,
              op_key,
              node_id,
              "",
              "missing-node",
              "Node '\{node_id}' not found",
              None,
            ),
          )
      }
    SetGeometry(node_id~, transform~, parent_revision~) => {
      transform.validate()
      let node = match state.nodes.get(node_id) {
        Some(n) if n.alive => n
        _ => {
          out_conflicts.push(
            PptxCollabEngine::record_conflict(
              state,
              op_key,
              node_id,
              "",
              "deleted-node",
              "Geometry update target '\{node_id}' is missing or deleted",
              Some(transform),
            ),
          )
          return out_conflicts
        }
      }
      match state.nodes.get(node.parent_id) {
        Some(parent) =>
          if !parent_revision.is_empty() && parent.revision != parent_revision {
            out_conflicts.push(
              PptxCollabEngine::record_conflict(
                state,
                op_key,
                node_id,
                node.parent_id,
                "stale-parent-revision",
                "Expected parent revision '\{parent_revision}', saw '\{parent.revision}'",
                Some(transform),
              ),
            )
            return out_conflicts
          }
        None => ()
      }
      match state.last_geom_writer.get(node_id) {
        Some((prev_op, prev_xf)) =>
          if !self.is_causal_ancestor(prev_op, op_key) &&
            !prev_xf.approx_eq(transform) {
            out_conflicts.push(
              PptxCollabEngine::record_conflict(
                state,
                op_key,
                node_id,
                node.parent_id,
                "concurrent-geometry-conflict",
                "Concurrent incompatible scale/transform against op '\{prev_op}'",
                Some(transform),
              ),
            )
            return out_conflicts
          }
        None => ()
      }
      node.transform = transform.quantize()
      node.revision = op_key
      node.last_writer = op.author_id
      state.last_geom_writer[node_id] = (op_key, node.transform)
    }
    TextEdit(node_id~, update_v1~, paragraph_props~) => {
      if !update_v1.is_empty() && !self.applied_text_ops.contains(op_key) {
        ignore(
          self.text_doc.apply_update_v1(update_v1) catch {
            @crdt.CrdtError(code~, message~) =>
              raise PptxPdfError(code~, message~)
          },
        )
        self.applied_text_ops[op_key] = true
      }
      match state.nodes.get(node_id) {
        Some(n) => {
          match paragraph_props {
            Some(pp) => n.paragraph_props = pp
            None => ()
          }
          if !n.alive {
            match state.deleted_nodes.get(node_id) {
              Some(list) => list.push(op_key)
              None => state.deleted_nodes[node_id] = [op_key]
            }
            out_conflicts.push(
              PptxCollabEngine::record_conflict(
                state,
                op_key,
                node_id,
                "",
                "delete-vs-edit",
                "Concurrent text edit preserved on deleted node '\{node_id}'",
                None,
              ),
            )
          } else {
            n.last_writer = op.author_id
          }
        }
        None =>
          out_conflicts.push(
            PptxCollabEngine::record_conflict(
              state,
              op_key,
              node_id,
              "",
              "missing-node",
              "Text edit target '\{node_id}' not found",
              None,
            ),
          )
      }
    }
    GroupNodes(
      group_id~,
      parent_id~,
      before_id~,
      member_ids~,
      group_world_transform~,
      member_world_transforms~,
      parent_revision~,
    ) => {
      group_world_transform.validate()
      guard member_ids.length() == member_world_transforms.length() else {
        raise PptxPdfError(
          code=Unsupported,
          message="GroupNodes member_ids and member_world_transforms lengths differ",
        )
      }
      let parent = match state.nodes.get(parent_id) {
        Some(p) if p.alive => p
        _ =>
          raise PptxPdfError(
            code=Conflict,
            message="Group target parent '\{parent_id}' is missing or deleted",
          )
      }
      let parent_w = world_transform(state, parent_id)
      validate_parent_transform_revision(
        parent_revision,
        parent.revision,
        None,
        parent_w,
      )
      let group_local = world_to_local(parent_w, group_world_transform)
      let member_locals : Array[Affine2D] = []
      for i in 0..<member_ids.length() {
        let local_xf = world_to_local(
          group_world_transform,
          member_world_transforms[i],
        )
        member_locals.push(local_xf)
      }
      let g_depth = node_depth(state, parent_id) + 1
      for mid in member_ids {
        guard state.nodes.get(mid) is Some(mnode) && mnode.alive else {
          raise PptxPdfError(
            code=Conflict,
            message="Group member '\{mid}' is missing or deleted",
          )
        }
        let m_max = g_depth + 1 + subtree_height(state, mid)
        if m_max > self.max_group_depth {
          raise PptxPdfError(
            code=LimitExceeded,
            message="Grouping would exceed depth limit \{self.max_group_depth}",
          )
        }
      }
      match insert_child(parent, group_id, before_id) {
        Err(msg) => raise PptxPdfError(code=Conflict, message=msg)
        Ok(_) => ()
      }
      let grp : PptxNode = {
        node_id: group_id,
        kind: Group,
        parent_id,
        children: [],
        transform: group_local,
        revision: op_key,
        alive: true,
        fill: "",
        rel_id: "",
        asset_sha256: "",
        connector_start: "",
        connector_end: "",
        master_ref: "",
        layout_ref: "",
        notes_ref: "",
        anim_ref: "",
        paragraph_props: DrawingParagraphProps::default(),
        created_by: op.author_id,
        last_writer: op.author_id,
        deleted_by: "",
        deleted_at_op: "",
      }
      state.nodes[group_id] = grp
      for i in 0..<member_ids.length() {
        let mid = member_ids[i]
        let mnode = state.nodes.get(mid).unwrap()
        match state.nodes.get(mnode.parent_id) {
          Some(old_p) => remove_child(old_p, mid)
          None => ()
        }
        grp.children.push(mid)
        mnode.parent_id = group_id
        mnode.transform = member_locals[i]
        mnode.revision = op_key
        mnode.last_writer = op.author_id
        state.last_geom_writer[mid] = (op_key, mnode.transform)
      }
      parent.revision = op_key
      state.last_geom_writer[group_id] = (op_key, grp.transform)
      state.group_members_at_create[group_id] = member_ids.copy()
      state.group_added_by_peer[group_id] = []
    }
    UngroupNode(group_id~, target_parent_id~, before_id~, parent_revision~) => {
      let grp = match state.nodes.get(group_id) {
        Some(g) if g.alive && g.kind == Group => g
        _ => {
          out_conflicts.push(
            PptxCollabEngine::record_conflict(
              state,
              op_key,
              group_id,
              target_parent_id,
              "invalid-group",
              "Group '\{group_id}' is missing or deleted",
              None,
            ),
          )
          return out_conflicts
        }
      }
      let target = match state.nodes.get(target_parent_id) {
        Some(p) if p.alive => p
        _ =>
          raise PptxPdfError(
            code=Conflict,
            message="Ungroup target parent '\{target_parent_id}' is missing or deleted",
          )
      }
      let grp_w = world_transform(state, group_id)
      let target_w = world_transform(state, target_parent_id)
      validate_parent_transform_revision(
        parent_revision,
        target.revision,
        None,
        target_w,
      )
      let children = grp.children.copy()
      for cid in children {
        let ch = state.nodes.get(cid).unwrap()
        let ch_world = local_to_world(grp_w, ch.transform)
        let ch_local = world_to_local(target_w, ch_world)
        remove_child(grp, cid)
        let _ = insert_child(target, cid, before_id)
        ch.parent_id = target_parent_id
        ch.transform = ch_local
        ch.revision = op_key
        state.last_geom_writer[cid] = (op_key, ch.transform)
      }
      match state.nodes.get(grp.parent_id) {
        Some(gp) => remove_child(gp, group_id)
        None => ()
      }
      grp.alive = false
      grp.deleted_by = op.author_id
      grp.deleted_at_op = op_key
      target.revision = op_key
    }
    DuplicateSubtree(
      source_root_id~,
      new_parent_id~,
      before_id~,
      id_map~,
      rel_id_map~,
    ) => {
      guard state.nodes.get(source_root_id) is Some(src) && src.alive else {
        raise PptxPdfError(
          code=Conflict,
          message="Duplicate source '\{source_root_id}' is missing or deleted",
        )
      }
      guard state.nodes.get(new_parent_id) is Some(dest) && dest.alive else {
        raise PptxPdfError(
          code=Conflict,
          message="Duplicate destination '\{new_parent_id}' is missing or deleted",
        )
      }
      let node_map : Map[String, String] = Map([])
      for pair in id_map {
        node_map[pair.0] = pair.1
      }
      let rel_map : Map[String, String] = Map([])
      for pair in rel_id_map {
        rel_map[pair.0] = pair.1
      }
      fn clone_rec(
        old_id : String,
        parent_id : String,
        anchor : String?,
      ) -> Unit raise PptxPdfError {
        let orig = state.nodes.get(old_id).unwrap()
        let fresh_id = match node_map.get(old_id) {
          Some(f) => f
          None =>
            raise PptxPdfError(
              code=Unsupported,
              message="Missing fresh ID mapping for duplicated node '\{old_id}'",
            )
        }
        guard !state.nodes.contains(fresh_id) else {
          raise PptxPdfError(
            code=Conflict,
            message="Duplicate fresh ID '\{fresh_id}' already exists",
          )
        }
        let fresh_rel = if orig.rel_id.is_empty() {
          ""
        } else {
          rel_map.get(orig.rel_id).unwrap_or(orig.rel_id + ":dup:" + op_key)
        }
        let fresh_start = node_map
          .get(orig.connector_start)
          .unwrap_or(orig.connector_start)
        let fresh_end = node_map
          .get(orig.connector_end)
          .unwrap_or(orig.connector_end)
        let cloned : PptxNode = {
          node_id: fresh_id,
          kind: orig.kind,
          parent_id,
          children: [],
          transform: orig.transform,
          revision: op_key,
          alive: true,
          fill: orig.fill,
          rel_id: fresh_rel,
          asset_sha256: orig.asset_sha256,
          connector_start: fresh_start,
          connector_end: fresh_end,
          master_ref: orig.master_ref,
          layout_ref: orig.layout_ref,
          notes_ref: orig.notes_ref,
          anim_ref: orig.anim_ref,
          paragraph_props: orig.paragraph_props,
          created_by: op.author_id,
          last_writer: op.author_id,
          deleted_by: "",
          deleted_at_op: "",
        }
        let p = state.nodes.get(parent_id).unwrap()
        match insert_child(p, fresh_id, anchor) {
          Err(msg) => raise PptxPdfError(code=Conflict, message=msg)
          Ok(_) => ()
        }
        state.nodes[fresh_id] = cloned
        state.last_geom_writer[fresh_id] = (op_key, cloned.transform)
        for cid in orig.children {
          match state.nodes.get(cid) {
            Some(ch) if ch.alive => clone_rec(cid, fresh_id, None)
            _ => ()
          }
        }
      }
      clone_rec(source_root_id, new_parent_id, before_id)
      dest.revision = op_key
    }
    SetDependencies(node_id~, master_ref~, layout_ref~, notes_ref~, anim_ref~) => {
      self.check_dep(master_ref)
      self.check_dep(layout_ref)
      self.check_dep(notes_ref)
      self.check_dep(anim_ref)
      match state.nodes.get(node_id) {
        Some(n) if n.alive => {
          n.master_ref = master_ref
          n.layout_ref = layout_ref
          n.notes_ref = notes_ref
          n.anim_ref = anim_ref
        }
        _ =>
          out_conflicts.push(
            PptxCollabEngine::record_conflict(
              state,
              op_key,
              node_id,
              "",
              "deleted-node",
              "Dependency update target '\{node_id}' is missing or deleted",
              None,
            ),
          )
      }
    }
  }
  out_conflicts
}
