///|
/// P50 PPTX movable-tree collaboration tests (blackbox against public API).

///|
struct PptxRng {
  mut state : UInt64
}

///|
fn PptxRng::new(seed : UInt64) -> PptxRng {
  { state: seed, }
}

///|
fn PptxRng::next(self : PptxRng) -> UInt64 {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  self.state = x
  x
}

///|
fn PptxRng::next_int(self : PptxRng, bound : Int32) -> Int32 {
  (self.next() % bound.to_uint64()).to_int()
}

///|
fn oid(r : String, c : UInt64, s~ : UInt32 = 0U) -> @crdt.OpId {
  { replica_id: r, counter: c, step: s, }
}

///|
fn mk_create(
  id : @crdt.OpId,
  lamport : UInt64,
  preds : Array[@crdt.OpId],
  author : String,
  node_id : String,
  kind : @pptx_pdf.PptxNodeKind,
  parent_id : String,
  before_id~ : String? = None,
  transform~ : @pptx_pdf.Affine2D = @pptx_pdf.Affine2D::identity(),
  fill~ : String = "",
  rel_id~ : String = "",
  asset_sha256~ : String = "",
  connector_start~ : String = "",
  connector_end~ : String = "",
) -> @pptx_pdf.PptxLogOp {
  {
    id,
    lamport,
    preds,
    author_id: author,
    kind: @pptx_pdf.PptxOpKind::CreateNode(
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
      master_ref="",
      layout_ref="",
    ),
    batch_id: id.key(),
  }
}

///|
fn mk_move(
  id : @crdt.OpId,
  lamport : UInt64,
  preds : Array[@crdt.OpId],
  author : String,
  node_id : String,
  parent_id : String,
  before_id~ : String? = None,
  transform~ : @pptx_pdf.Affine2D = @pptx_pdf.Affine2D::identity(),
  parent_revision~ : String = "",
  expected_parent_world~ : @pptx_pdf.Affine2D? = None,
) -> @pptx_pdf.PptxLogOp {
  {
    id,
    lamport,
    preds,
    author_id: author,
    kind: @pptx_pdf.PptxOpKind::MoveNode({
      op_id: id,
      node_id,
      parent_id,
      before_id,
      transform,
      parent_revision,
      expected_parent_world,
    }),
    batch_id: id.key(),
  }
}

///|
fn expect_pptx_err(
  f : () -> Unit raise @pptx_pdf.PptxPdfError,
  expected : @protocol.CollabErrorCode,
) -> Unit raise {
  let mut got : @protocol.CollabErrorCode? = None
  f() catch {
    @pptx_pdf.PptxPdfError(code~, ..) => got = Some(code)
  }
  assert_eq(got, Some(expected))
}

///|
fn base_deck_ops() -> Array[@pptx_pdf.PptxLogOp] {
  let o1 = oid("sys", 1UL)
  let o2 = oid("sys", 2UL)
  let o3 = oid("sys", 3UL)
  [
    mk_create(o1, 1UL, [], "sys", "s1", @pptx_pdf.PptxNodeKind::Slide, "root"),
    mk_create(o2, 2UL, [o1], "sys", "g1", @pptx_pdf.PptxNodeKind::Group, "s1"),
    mk_create(o3, 2UL, [o1], "sys", "g2", @pptx_pdf.PptxNodeKind::Group, "s1"),
  ]
}

///|
test "PPTX concurrent reverse move G1->G2 vs G2->G1 converges under all orders" {
  let init = base_deck_ops()
  let last_g1 = oid("sys", 2UL)
  let last_g2 = oid("sys", 3UL)
  let op_a = mk_move(
    oid("repA", 1UL),
    3UL,
    [last_g1, last_g2],
    "alice",
    "g1",
    "g2",
  )
  let op_b = mk_move(
    oid("repB", 1UL),
    3UL,
    [last_g1, last_g2],
    "bob",
    "g2",
    "g1",
  )
  let op_after = mk_create(
    oid("repC", 1UL),
    4UL,
    [op_b.id],
    "carol",
    "box1",
    @pptx_pdf.PptxNodeKind::Shape,
    "s1",
  )
  let e1 = @pptx_pdf.PptxCollabEngine::new("r1", 1UL)
  let _ = e1.submit_batch(init)
  let _ = e1.submit_op(op_a)
  let _ = e1.submit_op(op_b)
  let _ = e1.submit_op(op_after)

  let e2 = @pptx_pdf.PptxCollabEngine::new("r2", 2UL)
  let _ = e2.submit_batch(init)
  let _ = e2.submit_op(op_b)
  let r_late = e2.submit_op(op_a)
  assert_true(r_late.rolled_back_to is Some(_))
  let _ = e2.submit_op(op_after)

  let e3 = @pptx_pdf.PptxCollabEngine::new("r3", 3UL)
  let _ = e3.submit_batch(init)
  let r_q = e3.submit_op(op_after)
  assert_eq(r_q.quarantined.length(), 1)
  let _ = e3.submit_op(op_b)
  assert_eq(e3.quarantined_count(), 0)
  let _ = e3.submit_op(op_a)

  assert_eq(e1.verify_invariants(), Ok(()))
  assert_eq(e2.verify_invariants(), Ok(()))
  assert_eq(e3.verify_invariants(), Ok(()))
  assert_eq(e1.get_node("g1").unwrap().parent_id, "g2")
  assert_eq(e1.get_node("g2").unwrap().parent_id, "s1")
  assert_eq(e1.conflicts().length(), 1)
  assert_eq(e1.conflicts()[0].reason, "cycle-detected")
  assert_eq(e1.canonical_state_digest(), e2.canonical_state_digest())
  assert_eq(e1.canonical_state_digest(), e3.canonical_state_digest())
}

///|
test "PPTX slide reorder during concurrent edit preserves target slide identity" {
  let e1 = @pptx_pdf.PptxCollabEngine::new("r1", 1UL)
  let e2 = @pptx_pdf.PptxCollabEngine::new("r2", 2UL)
  let s1 = oid("sys", 1UL)
  let s2 = oid("sys", 2UL)
  let t1 = oid("sys", 3UL)
  let init = [
    mk_create(s1, 1UL, [], "sys", "s1", @pptx_pdf.PptxNodeKind::Slide, "root"),
    mk_create(s2, 2UL, [s1], "sys", "s2", @pptx_pdf.PptxNodeKind::Slide, "root"),
    mk_create(
      t1,
      3UL,
      [s1],
      "sys",
      "txt1",
      @pptx_pdf.PptxNodeKind::TextBox,
      "s1",
    ),
  ]
  let _ = e1.submit_batch(init)
  let _ = e2.submit_batch(init)
  let upd = e2.text_document().insert_text("pptx:txt1", 0, "hello slide 1")
  let reorder = mk_move(oid("repA", 1UL), 4UL, [s1, s2], "alice", "s1", "root")
  let props : @pptx_pdf.DrawingParagraphProps = {
    align: "ctr",
    line_spacing_pct: 120,
    space_before_pt: 4.0,
    space_after_pt: 6.0,
    indent_pt: 12.0,
    bullet: "•",
    rtl: false,
  }
  let edit : @pptx_pdf.PptxLogOp = {
    id: oid("repB", 1UL),
    lamport: 4UL,
    preds: [t1],
    author_id: "bob",
    kind: @pptx_pdf.PptxOpKind::TextEdit(
      node_id="txt1",
      update_v1=upd,
      paragraph_props=Some(props),
    ),
    batch_id: "edit1",
  }
  let _ = e1.submit_op(reorder)
  let _ = e1.submit_op(edit)
  let _ = e2.submit_op(edit)
  let _ = e2.submit_op(reorder)
  assert_eq(e1.slide_order(), ["s2", "s1"])
  assert_eq(e1.get_text("txt1"), "hello slide 1")
  assert_eq(e1.get_node("txt1").unwrap().parent_id, "s1")
  assert_eq(e1.get_node("txt1").unwrap().paragraph_props.align, "ctr")
  assert_eq(e1.canonical_state_digest(), e2.canonical_state_digest())
}

///|
test "PPTX concurrent delete vs text edit preserves exportable branch and edit" {
  let e1 = @pptx_pdf.PptxCollabEngine::new("r1", 1UL)
  let e2 = @pptx_pdf.PptxCollabEngine::new("r2", 2UL)
  let s1 = oid("sys", 1UL)
  let t1 = oid("sys", 2UL)
  let init = [
    mk_create(s1, 1UL, [], "sys", "s1", @pptx_pdf.PptxNodeKind::Slide, "root"),
    mk_create(t1, 2UL, [s1], "sys", "tb", @pptx_pdf.PptxNodeKind::TextBox, "s1"),
  ]
  let _ = e1.submit_batch(init)
  let _ = e2.submit_batch(init)
  let upd = e2.text_document().insert_text("pptx:tb", 0, "important draft")
  let del_op : @pptx_pdf.PptxLogOp = {
    id: oid("repA", 1UL),
    lamport: 3UL,
    preds: [t1],
    author_id: "alice",
    kind: @pptx_pdf.PptxOpKind::DeleteNode(node_id="tb"),
    batch_id: "del",
  }
  let edit_op : @pptx_pdf.PptxLogOp = {
    id: oid("repB", 1UL),
    lamport: 3UL,
    preds: [t1],
    author_id: "bob",
    kind: @pptx_pdf.PptxOpKind::TextEdit(
      node_id="tb",
      update_v1=upd,
      paragraph_props=None,
    ),
    batch_id: "edit",
  }
  let _ = e1.submit_op(del_op)
  let _ = e1.submit_op(edit_op)
  let _ = e2.submit_op(edit_op)
  let _ = e2.submit_op(del_op)
  let branches = e1.deleted_branches()
  assert_eq(branches.length(), 1)
  assert_eq(branches[0].node_id, "tb")
  assert_eq(branches[0].preserved_text, "important draft")
  assert_eq(branches[0].concurrent_edit_ops.length(), 1)
  assert_eq(e1.canonical_state_digest(), e2.canonical_state_digest())
}

///|
test "PPTX regroup undo refused when peer added member to group" {
  let e = @pptx_pdf.PptxCollabEngine::new("r1", 1UL)
  let s1 = oid("sys", 1UL)
  let a = oid("sys", 2UL)
  let b = oid("sys", 3UL)
  let _ = e.submit_batch([
    mk_create(s1, 1UL, [], "sys", "s1", @pptx_pdf.PptxNodeKind::Slide, "root"),
    mk_create(a, 2UL, [s1], "sys", "a", @pptx_pdf.PptxNodeKind::Shape, "s1"),
    mk_create(b, 2UL, [s1], "sys", "b", @pptx_pdf.PptxNodeKind::Shape, "s1"),
  ])
  let grp_op : @pptx_pdf.PptxLogOp = {
    id: oid("alice", 1UL),
    lamport: 3UL,
    preds: [a, b],
    author_id: "alice",
    kind: @pptx_pdf.PptxOpKind::GroupNodes(
      group_id="grp1",
      parent_id="s1",
      before_id=None,
      member_ids=["a", "b"],
      group_world_transform=@pptx_pdf.Affine2D::translate(10.0, 20.0),
      member_world_transforms=[
        @pptx_pdf.Affine2D::translate(15.0, 25.0),
        @pptx_pdf.Affine2D::translate(30.0, 40.0),
      ],
      parent_revision="",
    ),
    batch_id: "grp",
  }
  let _ = e.submit_op(grp_op)
  assert_true(
    e.get_node("a").unwrap().transform.approx_eq(
      @pptx_pdf.Affine2D::translate(5.0, 5.0),
    ),
  )
  let _ = e.submit_op(
    mk_create(
      oid("bob", 1UL),
      4UL,
      [grp_op.id],
      "bob",
      "c",
      @pptx_pdf.PptxNodeKind::Shape,
      "grp1",
    ),
  )
  let undo_op : @pptx_pdf.PptxLogOp = {
    id: oid("alice", 2UL),
    lamport: 5UL,
    preds: [grp_op.id],
    author_id: "alice",
    kind: @pptx_pdf.PptxOpKind::UngroupNode(
      group_id="grp1",
      target_parent_id="s1",
      before_id=None,
      parent_revision="",
    ),
    batch_id: "undo",
  }
  assert_true(e.undo_group(undo_op, "grp1") is Err(_))
  assert_true(e.get_node("grp1").unwrap().alive)
  assert_eq(e.get_node("c").unwrap().parent_id, "grp1")
}

///|
test "PPTX duplicate subtree remaps internal connector endpoints and relIds" {
  let e = @pptx_pdf.PptxCollabEngine::new("r1", 1UL)
  let s1 = oid("sys", 1UL)
  let g = oid("sys", 2UL)
  let a = oid("sys", 3UL)
  let b = oid("sys", 4UL)
  let c = oid("sys", 5UL)
  let _ = e.submit_batch([
    mk_create(s1, 1UL, [], "sys", "s1", @pptx_pdf.PptxNodeKind::Slide, "root"),
    mk_create(g, 2UL, [s1], "sys", "g", @pptx_pdf.PptxNodeKind::Group, "s1"),
    mk_create(
      a,
      3UL,
      [g],
      "sys",
      "a",
      @pptx_pdf.PptxNodeKind::Shape,
      "g",
      rel_id="rId1",
    ),
    mk_create(
      b,
      3UL,
      [g],
      "sys",
      "b",
      @pptx_pdf.PptxNodeKind::Shape,
      "g",
      rel_id="rId2",
    ),
    mk_create(
      c,
      4UL,
      [a, b],
      "sys",
      "conn",
      @pptx_pdf.PptxNodeKind::Connector,
      "g",
      connector_start="a",
      connector_end="b",
    ),
  ])
  let _ = e.submit_op({
    id: oid("r1", 1UL),
    lamport: 5UL,
    preds: [c],
    author_id: "alice",
    kind: @pptx_pdf.PptxOpKind::DuplicateSubtree(
      source_root_id="g",
      new_parent_id="s1",
      before_id=None,
      id_map=[
        ("g", "g_dup"),
        ("a", "a_dup"),
        ("b", "b_dup"),
        ("conn", "conn_dup"),
      ],
      rel_id_map=[("rId1", "rId10"), ("rId2", "rId11")],
    ),
    batch_id: "dup",
  })
  assert_eq(e.get_node("conn_dup").unwrap().connector_start, "a_dup")
  assert_eq(e.get_node("conn_dup").unwrap().connector_end, "b_dup")
  assert_eq(e.get_node("a_dup").unwrap().rel_id, "rId10")
  assert_eq(e.get_node("b_dup").unwrap().rel_id, "rId11")
  assert_eq(e.get_node("conn").unwrap().connector_start, "a")
  assert_eq(e.get_node("a").unwrap().rel_id, "rId1")
  assert_eq(e.verify_invariants(), Ok(()))
}

///|
test "PPTX affine math, stale/singular/shear rejection, fill independent vs geom conflict" {
  let parent = @pptx_pdf.Affine2D::new(0.0, 2.0, -2.0, 0.0, 100.0, 50.0)
  let child_w = @pptx_pdf.Affine2D::new(2.0, 0.0, 0.0, 2.0, 110.0, 70.0)
  let child_l = @pptx_pdf.world_to_local(parent, child_w)
  assert_true(@pptx_pdf.local_to_world(parent, child_l).approx_eq(child_w))
  expect_pptx_err(
    () => {
      let _ = @pptx_pdf.Affine2D::new(1.0, 2.0, 2.0, 4.0, 0.0, 0.0).inverse()
    },
    @protocol.CollabErrorCode::Unsupported,
  )
  expect_pptx_err(
    () => @pptx_pdf.Affine2D::new(1.0, 0.0, 0.5, 1.0, 0.0, 0.0).validate(),
    @protocol.CollabErrorCode::Unsupported,
  )
  expect_pptx_err(
    () => @pptx_pdf.Affine2D::new(1.0 / 0.0, 0.0, 0.0, 1.0, 0.0, 0.0).validate(),
    @protocol.CollabErrorCode::Unsupported,
  )
  expect_pptx_err(
    () => @pptx_pdf.validate_parent_transform_revision("r1", "r2", None, parent),
    @protocol.CollabErrorCode::Conflict,
  )
  let e = @pptx_pdf.PptxCollabEngine::new("r1", 1UL)
  let s1 = oid("sys", 1UL)
  let sh = oid("sys", 2UL)
  let _ = e.submit_batch([
    mk_create(s1, 1UL, [], "sys", "s1", @pptx_pdf.PptxNodeKind::Slide, "root"),
    mk_create(
      sh,
      2UL,
      [s1],
      "sys",
      "sh",
      @pptx_pdf.PptxNodeKind::Shape,
      "s1",
      fill="ffffff",
    ),
  ])
  let _ = e.submit_op({
    id: oid("a", 1UL),
    lamport: 3UL,
    preds: [sh],
    author_id: "alice",
    kind: @pptx_pdf.PptxOpKind::SetFill(node_id="sh", fill="ff0000"),
    batch_id: "fill",
  })
  let _ = e.submit_op({
    id: oid("a", 2UL),
    lamport: 3UL,
    preds: [sh],
    author_id: "alice",
    kind: @pptx_pdf.PptxOpKind::SetGeometry(
      node_id="sh",
      transform=@pptx_pdf.Affine2D::translate(10.0, 0.0),
      parent_revision="",
    ),
    batch_id: "g1",
  })
  let _ = e.submit_op({
    id: oid("b", 1UL),
    lamport: 3UL,
    preds: [sh],
    author_id: "bob",
    kind: @pptx_pdf.PptxOpKind::SetGeometry(
      node_id="sh",
      transform=@pptx_pdf.Affine2D::translate(50.0, 0.0),
      parent_revision="",
    ),
    batch_id: "g2",
  })
  assert_eq(e.get_node("sh").unwrap().fill, "ff0000")
  assert_true(
    e.get_node("sh").unwrap().transform.approx_eq(
      @pptx_pdf.Affine2D::translate(10.0, 0.0),
    ),
  )
  assert_eq(e.conflicts().length(), 1)
  assert_eq(e.conflicts()[0].reason, "concurrent-geometry-conflict")
}

///|
test "PPTX limits: depth 64/65, moves 256/257, asset 16MiB/+1, missing asset, cancel atomicity" {
  let reg = @pptx_pdf.AssetRegistry::new()
  assert_eq(
    @pptx_pdf.sha256_hex(b""),
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
  )
  let ok_asset = reg.register_bytes(b"hello-png", "image/png")
  let big_sha = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  let _ = reg.register_digest(big_sha, @pptx_pdf.PptxMaxAssetBytes, "image/png")
  expect_pptx_err(
    () => {
      let _ = reg.register_digest(
        big_sha,
        @pptx_pdf.PptxMaxAssetBytes + 1L,
        "image/png",
      )
    },
    @protocol.CollabErrorCode::LimitExceeded,
  )
  let e = @pptx_pdf.PptxCollabEngine::new("r1", 1UL, assets=reg)
  let s1 = oid("sys", 1UL)
  let _ = e.submit_op(
    mk_create(s1, 1UL, [], "sys", "s1", @pptx_pdf.PptxNodeKind::Slide, "root"),
  )
  let _ = e.submit_op(
    mk_create(
      oid("r1", 1UL),
      2UL,
      [s1],
      "alice",
      "img1",
      @pptx_pdf.PptxNodeKind::Image,
      "s1",
      asset_sha256=ok_asset.sha256,
    ),
  )
  let miss_sha = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  expect_pptx_err(
    () => {
      let _ = e.submit_batch([
        mk_create(
          oid("r1", 2UL),
          3UL,
          [s1],
          "alice",
          "sh_tmp",
          @pptx_pdf.PptxNodeKind::Shape,
          "s1",
        ),
        mk_create(
          oid("r1", 3UL),
          3UL,
          [s1],
          "alice",
          "img_miss",
          @pptx_pdf.PptxNodeKind::Image,
          "s1",
          asset_sha256=miss_sha,
        ),
      ])
    },
    @protocol.CollabErrorCode::MissingDependency,
  )
  assert_true(e.get_node("sh_tmp") is None)
  expect_pptx_err(
    () => {
      let _ = e.submit_batch(
        [
          mk_create(
            oid("r1", 4UL),
            3UL,
            [s1],
            "alice",
            "sh_cancel",
            @pptx_pdf.PptxNodeKind::Shape,
            "s1",
          ),
        ],
        cancelled=true,
      )
    },
    @protocol.CollabErrorCode::Conflict,
  )
  assert_true(e.get_node("sh_cancel") is None)
  expect_pptx_err(
    () => {
      let _ = e.submit_op(
        mk_move(oid("r1", 5UL), 3UL, [s1], "alice", "s1", "s1"),
      )
    },
    @protocol.CollabErrorCode::Conflict,
  )
  // Depth 64 pass / 65 fail
  let ed = @pptx_pdf.PptxCollabEngine::new("rd", 10UL)
  let ds1 = oid("sys", 1UL)
  let _ = ed.submit_op(
    mk_create(ds1, 1UL, [], "sys", "s1", @pptx_pdf.PptxNodeKind::Slide, "root"),
  )
  let mut prev_parent = "s1"
  let mut prev_op = ds1
  for d in 1..<=64 {
    let gid = "g\{d}"
    let op = mk_create(
      oid("sys", d.to_uint64() + 1UL),
      d.to_uint64() + 1UL,
      [prev_op],
      "sys",
      gid,
      @pptx_pdf.PptxNodeKind::Group,
      prev_parent,
    )
    let _ = ed.submit_op(op)
    prev_parent = gid
    prev_op = op.id
  }
  expect_pptx_err(
    () => {
      let _ = ed.submit_op(
        mk_create(
          oid("sys", 66UL),
          66UL,
          [prev_op],
          "sys",
          "g65",
          @pptx_pdf.PptxNodeKind::Group,
          "g64",
        ),
      )
    },
    @protocol.CollabErrorCode::LimitExceeded,
  )
  assert_true(ed.get_node("g65") is None)
  assert_eq(ed.verify_invariants(), Ok(()))
  // 256 moves pass / 257 fail
  let em = @pptx_pdf.PptxCollabEngine::new("rm", 11UL)
  let ms1 = oid("sys", 1UL)
  let msh = oid("sys", 2UL)
  let _ = em.submit_batch([
    mk_create(ms1, 1UL, [], "sys", "s1", @pptx_pdf.PptxNodeKind::Slide, "root"),
    mk_create(msh, 2UL, [ms1], "sys", "sh", @pptx_pdf.PptxNodeKind::Shape, "s1"),
  ])
  let ok_moves : Array[@pptx_pdf.PptxLogOp] = []
  let mut last_m = msh
  for i in 1..<=256 {
    let op = mk_move(
      oid("m", i.to_uint64()),
      (i + 2).to_uint64(),
      [last_m],
      "alice",
      "sh",
      "s1",
      transform=@pptx_pdf.Affine2D::translate(i.to_double(), 0.0),
    )
    ok_moves.push(op)
    last_m = op.id
  }
  let _ = em.submit_batch(ok_moves)
  let too_many : Array[@pptx_pdf.PptxLogOp] = []
  for i in 1..<=257 {
    too_many.push(
      mk_move(oid("x", i.to_uint64()), 500UL, [last_m], "alice", "sh", "s1"),
    )
  }
  expect_pptx_err(
    () => {
      let _ = em.submit_batch(too_many)
    },
    @protocol.CollabErrorCode::LimitExceeded,
  )
  assert_eq(em.verify_invariants(), Ok(()))
}

///|
test "PPTX cross-slide connector ref rejection" {
  let e = @pptx_pdf.PptxCollabEngine::new("r1", 1UL)
  let s1 = oid("sys", 1UL)
  let s2 = oid("sys", 2UL)
  let a = oid("sys", 3UL)
  let b = oid("sys", 4UL)
  let _ = e.submit_batch([
    mk_create(s1, 1UL, [], "sys", "s1", @pptx_pdf.PptxNodeKind::Slide, "root"),
    mk_create(s2, 1UL, [], "sys", "s2", @pptx_pdf.PptxNodeKind::Slide, "root"),
    mk_create(a, 2UL, [s1], "sys", "a", @pptx_pdf.PptxNodeKind::Shape, "s1"),
    mk_create(b, 2UL, [s2], "sys", "b", @pptx_pdf.PptxNodeKind::Shape, "s2"),
  ])
  expect_pptx_err(
    () => {
      let _ = e.submit_op(
        mk_create(
          oid("r1", 1UL),
          3UL,
          [a, b],
          "alice",
          "c_bad",
          @pptx_pdf.PptxNodeKind::Connector,
          "s1",
          connector_start="a",
          connector_end="b",
        ),
      )
    },
    @protocol.CollabErrorCode::Conflict,
  )
}

///|
test "PPTX 3-human + 1-agent fixed-seed fuzz convergence" {
  let rng = PptxRng::new(0x5046_4654_5035_3001UL)
  let peers = ["h1", "h2", "h3", "agent"]
  let engines : Array[@pptx_pdf.PptxCollabEngine] = []
  let ops : Array[@pptx_pdf.PptxLogOp] = []
  let init_s = oid("sys", 1UL)
  let init_g1 = oid("sys", 2UL)
  let init_g2 = oid("sys", 3UL)
  let init_sh = oid("sys", 4UL)
  let init_ops = [
    mk_create(
      init_s,
      1UL,
      [],
      "sys",
      "s1",
      @pptx_pdf.PptxNodeKind::Slide,
      "root",
    ),
    mk_create(
      init_g1,
      2UL,
      [init_s],
      "sys",
      "g1",
      @pptx_pdf.PptxNodeKind::Group,
      "s1",
    ),
    mk_create(
      init_g2,
      2UL,
      [init_s],
      "sys",
      "g2",
      @pptx_pdf.PptxNodeKind::Group,
      "s1",
    ),
    mk_create(
      init_sh,
      2UL,
      [init_s],
      "sys",
      "sh1",
      @pptx_pdf.PptxNodeKind::Shape,
      "s1",
    ),
  ]
  for i in 0..<4 {
    let eng = @pptx_pdf.PptxCollabEngine::new(peers[i], (i + 1).to_uint64())
    let _ = eng.submit_batch(init_ops)
    engines.push(eng)
  }
  let colors = ["ff0000", "00ff00", "0000ff", "ffff00"]
  for i in 0..<32 {
    let p = peers[rng.next_int(4)]
    let c = (i + 1).to_uint64()
    let mode = rng.next_int(4)
    let op : @pptx_pdf.PptxLogOp = if mode == 0 {
      let target = if rng.next_int(2) == 0 { "g1" } else { "g2" }
      let par = if target == "g1" { "g2" } else { "g1" }
      mk_move(oid(p, c), 3UL, [init_g1, init_g2], p, target, par)
    } else if mode == 1 {
      {
        id: oid(p, c),
        lamport: 3UL,
        preds: [init_sh],
        author_id: p,
        kind: @pptx_pdf.PptxOpKind::SetFill(
          node_id="sh1",
          fill=colors[rng.next_int(4)],
        ),
        batch_id: "f\{i}",
      }
    } else if mode == 2 {
      mk_move(
        oid(p, c),
        3UL,
        [init_sh, init_g1, init_g2],
        p,
        "sh1",
        if rng.next_int(2) == 0 {
          "g1"
        } else {
          "g2"
        },
        transform=@pptx_pdf.Affine2D::translate(
          rng.next_int(100).to_double(),
          0.0,
        ),
      )
    } else {
      mk_create(
        oid(p, c),
        3UL,
        [init_s],
        p,
        "n\{i}",
        @pptx_pdf.PptxNodeKind::Shape,
        "s1",
      )
    }
    ops.push(op)
  }
  for e_idx in 0..<4 {
    let perm = ops.copy()
    for i in 0..<perm.length() {
      let j = rng.next_int(perm.length())
      let tmp = perm[i]
      perm[i] = perm[j]
      perm[j] = tmp
    }
    for op in perm {
      let _ = engines[e_idx].submit_op(op)
      if rng.next_int(4) == 0 {
        let _ = engines[e_idx].submit_op(op)
      }
    }
    assert_eq(engines[e_idx].verify_invariants(), Ok(()))
  }
  let base_digest = engines[0].canonical_state_digest()
  for i in 1..<4 {
    assert_eq(engines[i].canonical_state_digest(), base_digest)
  }
}
