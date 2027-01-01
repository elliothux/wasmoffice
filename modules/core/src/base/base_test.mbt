///|
test "identity types support value, next, checked_next, ordering, hashing, and formatting" {
  let doc = @base.DocumentId::new(1UL)
  let node = @base.NodeId::new(10UL)
  let nrev = @base.NodeRev::new(2UL)
  let ver = @base.VersionId::new(3UL)
  let rev = @base.Revision::new(4UL)
  let crev = @base.ContentRevision::new(5UL)
  let res = @base.ResourceId::new(6UL)
  assert_eq(doc.value(), 1UL)
  assert_eq(doc.next().value(), 2UL)
  assert_eq(doc.checked_next(), Some(@base.DocumentId::new(2UL)))
  assert_eq(doc.to_string(), "doc:1")
  assert_eq(node.next().value(), 11UL)
  assert_eq(node.to_string(), "node:10")
  assert_eq(nrev.next().value(), 3UL)
  assert_eq(nrev.to_string(), "nrev:2")
  assert_eq(ver.next().value(), 4UL)
  assert_eq(ver.to_string(), "ver:3")
  assert_eq(rev.next().value(), 5UL)
  assert_eq(rev.to_string(), "rev:4")
  assert_eq(crev.next().value(), 6UL)
  assert_eq(crev.to_string(), "crev:5")
  assert_eq(res.next().value(), 7UL)
  assert_eq(res.to_string(), "res:6")
  let max_raw = 0xFFFF_FFFF_FFFF_FFFFUL
  assert_eq(@base.DocumentId::new(max_raw).checked_next(), None)
  assert_eq(@base.NodeId::new(max_raw).checked_next(), None)
  assert_eq(@base.NodeRev::new(max_raw).checked_next(), None)
  assert_eq(@base.VersionId::new(max_raw).checked_next(), None)
  assert_eq(@base.Revision::new(max_raw).checked_next(), None)
  assert_eq(@base.ContentRevision::new(max_raw).checked_next(), None)
  assert_eq(@base.ResourceId::new(max_raw).checked_next(), None)
  let index : Map[@base.NodeId, String] = Map([])
  index[node] = "p1"
  index[node.next()] = "p2"
  assert_eq(index.get(node), Some("p1"))
  assert_eq(index.get(@base.NodeId::new(11UL)), Some("p2"))
  assert_true(node < node.next())
  assert_true(rev < rev.next())
  assert_true(crev < crev.next())
}

///|
test "panic NodeId::next aborts instead of wrapping on UInt64 max" {
  ignore(@base.NodeId::new(0xFFFF_FFFF_FFFF_FFFFUL).next())
}

///|
test "LogicalResourceRef validates fields and isolates identical digests by origin and export policy" {
  let r1 = @base.LogicalResourceRef::new(
    id=@base.ResourceId::new(1UL),
    content_digest="sha256:abc",
    byte_length=128,
    origin=@base.EmbeddedOriginal("word/media/image1.png"),
    export_policy=@base.Allowed,
    reconstructible=false,
  )
  let r_same_domain = @base.LogicalResourceRef::new(
    id=@base.ResourceId::new(2UL),
    content_digest="sha256:abc",
    byte_length=128,
    origin=@base.EmbeddedOriginal("word/media/image1.png"),
    export_policy=@base.Allowed,
    reconstructible=true,
  )
  let r_diff_origin = @base.LogicalResourceRef::new(
    id=@base.ResourceId::new(3UL),
    content_digest="sha256:abc",
    byte_length=128,
    origin=@base.UserUpload("upload-1.png"),
    export_policy=@base.Allowed,
    reconstructible=false,
  )
  let r_diff_policy = @base.LogicalResourceRef::new(
    id=@base.ResourceId::new(4UL),
    content_digest="sha256:abc",
    byte_length=128,
    origin=@base.EmbeddedOriginal("word/media/image1.png"),
    export_policy=@base.Restricted(reason="drm"),
    reconstructible=false,
  )
  let r_diff_reason = @base.LogicalResourceRef::new(
    id=@base.ResourceId::new(5UL),
    content_digest="sha256:abc",
    byte_length=128,
    origin=@base.EmbeddedOriginal("word/media/image1.png"),
    export_policy=@base.Restricted(reason="confidential"),
    reconstructible=false,
  )
  assert_eq(r1.id(), @base.ResourceId::new(1UL))
  assert_eq(r1.content_digest(), "sha256:abc")
  assert_eq(r1.byte_length(), 128)
  assert_eq(r1.origin(), @base.EmbeddedOriginal("word/media/image1.png"))
  assert_eq(r1.export_policy(), @base.Allowed)
  assert_eq(r1.reconstructible(), false)
  assert_true(r1.can_export())
  assert_false(r_diff_policy.can_export())
  assert_true(@base.same_isolation_domain(r1, r_same_domain))
  assert_false(@base.same_isolation_domain(r1, r_diff_origin))
  assert_false(@base.same_isolation_domain(r1, r_diff_policy))
  assert_false(@base.same_isolation_domain(r_diff_policy, r_diff_reason))
  try
    @base.LogicalResourceRef::new(
      id=@base.ResourceId::new(9UL),
      content_digest="",
      byte_length=10,
      origin=@base.DerivedCache("thumb"),
      export_policy=@base.Allowed,
      reconstructible=true,
    )
  catch {
    err =>
      assert_eq(
        err,
        @base.ResourceViolation(
          reason="content digest must not be empty",
          resource=Some(@base.ResourceId::new(9UL)),
        ),
      )
  } noraise {
    _ => fail("expected ResourceViolation for empty digest")
  }
  try
    @base.LogicalResourceRef::new(
      id=@base.ResourceId::new(10UL),
      content_digest="sha256:def",
      byte_length=-1,
      origin=@base.DerivedCache("thumb"),
      export_policy=@base.Allowed,
      reconstructible=true,
    )
  catch {
    err =>
      assert_eq(
        err,
        @base.ResourceViolation(
          reason="byte length must be non-negative",
          resource=Some(@base.ResourceId::new(10UL)),
        ),
      )
  } noraise {
    _ => fail("expected ResourceViolation for negative byte length")
  }
}

///|
test "ByteRange and ByteSlice enforce bounds, overflow safety, and logical equality" {
  let full = @base.ByteSlice::from_bytes(b"abcdef")
  assert_eq(full.length(), 6)
  assert_false(full.is_empty())
  let sub = full.subslice(offset=2, length=3)
  assert_eq(sub.range(), @base.ByteRange::new(offset=2, length=3))
  assert_eq(sub.range().offset(), 2)
  assert_eq(sub.range().length(), 3)
  assert_eq(sub.range().end(), 5)
  assert_false(sub.range().is_empty())
  assert_eq(sub.to_bytes(), b"cde")
  assert_eq(sub.get(0), Some(b'c'))
  assert_eq(sub.get(2), Some(b'e'))
  assert_eq(sub.get(-1), None)
  assert_eq(sub.get(3), None)
  let other = @base.ByteSlice::from_bytes(b"cde")
  assert_eq(sub, other)
  let nested = sub.subslice(offset=1, length=2)
  assert_eq(nested.to_bytes(), b"de")
  assert_eq(nested.view().length(), 2)
  assert_true(sub.subslice(offset=3, length=0).is_empty())
  try @base.ByteRange::new(offset=2147483640, length=100) catch {
    @base.OutOfBounds(_) => ()
    err => fail("unexpected error: \{Debug::to_repr(err)}")
  } noraise {
    _ => fail("expected OutOfBounds on Int32 overflow")
  }
  try @base.ByteSlice::new(b"abc", offset=2, length=2) catch {
    err => assert_eq(err, @base.OutOfBounds(index=4, len=3))
  } noraise {
    _ => fail("expected OutOfBounds on slice overflow")
  }
  try sub.subslice(offset=2, length=2) catch {
    err => assert_eq(err, @base.OutOfBounds(index=4, len=3))
  } noraise {
    _ => fail("expected OutOfBounds on subslice overflow")
  }
  let r = @base.ByteRange::new(offset=1, length=2)
  assert_eq(@base.ByteSlice::from_range(b"wxyz", r).to_bytes(), b"xy")
  try @base.ByteSlice::from_range(b"x", r) catch {
    err => assert_eq(err, @base.OutOfBounds(index=3, len=1))
  } noraise {
    _ => fail("expected OutOfBounds for from_range")
  }
}

///|
test "PermissionSet supports queries, updates, and structured PermissionDenied" {
  assert_true(@base.PermissionSet::none().is_empty())
  let ro = @base.PermissionSet::read_only()
  assert_true(ro.allows(@base.Read))
  assert_false(ro.allows(@base.EditContent))
  ro.require(@base.Read, detail="read title")
  try ro.require(@base.EditContent, detail="edit paragraph") catch {
    err =>
      assert_eq(
        err,
        @base.PermissionDenied(
          permission=@base.EditContent,
          detail="edit paragraph",
        ),
      )
  } noraise {
    _ => fail("expected PermissionDenied")
  }
  let custom = @base.PermissionSet::from_array([
    @base.Read,
    @base.EditContent,
    @base.ManageResources,
  ])
  assert_true(custom.allows(@base.ManageResources))
  assert_false(custom.allows(@base.EditStructure))
  let granted = custom.grant(@base.EditStructure)
  assert_true(granted.allows(@base.EditStructure))
  assert_false(custom.allows(@base.EditStructure))
  let all = @base.PermissionSet::all()
  assert_true(all.allows(@base.ExportResources))
  let no_export = all.without(@base.ExportResources)
  assert_false(no_export.allows(@base.ExportResources))
  assert_true(no_export.allows(@base.EditContent))
}

///|
test "Budget and BudgetUsage reject negative limits, negative actuals, and overages" {
  try
    @base.Budget::new(max_ops=-1, max_nodes=10, max_bytes=100, max_resources=2)
  catch {
    err =>
      assert_eq(
        err,
        @base.BudgetExceeded(kind="negative_limit:ops", actual=-1, limit=0),
      )
  } noraise {
    _ => fail("expected BudgetExceeded for negative max_ops")
  }
  let budget = @base.Budget::new(
    max_ops=5,
    max_nodes=10,
    max_bytes=100,
    max_resources=2,
  )
  assert_eq(budget.max_ops(), 5)
  assert_eq(budget.max_nodes(), 10)
  assert_eq(budget.max_bytes(), 100)
  assert_eq(budget.max_resources(), 2)
  let usage = @base.BudgetUsage::new(budget)
  assert_eq(usage.budget(), budget)
  usage.check_all(ops=5, nodes=10, bytes=100, resources=2)
  try usage.check_ops(6) catch {
    err => assert_eq(err, @base.BudgetExceeded(kind="ops", actual=6, limit=5))
  } noraise {
    _ => fail("expected BudgetExceeded for ops")
  }
  try usage.check_nodes(11) catch {
    err =>
      assert_eq(err, @base.BudgetExceeded(kind="nodes", actual=11, limit=10))
  } noraise {
    _ => fail("expected BudgetExceeded for nodes")
  }
  try usage.check_bytes(101) catch {
    err =>
      assert_eq(err, @base.BudgetExceeded(kind="bytes", actual=101, limit=100))
  } noraise {
    _ => fail("expected BudgetExceeded for bytes")
  }
  try usage.check_resources(3) catch {
    err =>
      assert_eq(
        err,
        @base.BudgetExceeded(kind="resources", actual=3, limit=2),
      )
  } noraise {
    _ => fail("expected BudgetExceeded for resources")
  }
  try usage.check_bytes(-1) catch {
    err =>
      assert_eq(
        err,
        @base.BudgetExceeded(kind="negative_actual:bytes", actual=-1, limit=0),
      )
  } noraise {
    _ => fail("expected BudgetExceeded for negative actual bytes")
  }
}

///|
test "CancellationToken shares state and preserves the first cancellation reason" {
  let token = @base.CancellationToken::new()
  let shared = token
  assert_false(token.is_cancelled())
  assert_eq(token.reason(), None)
  token.check()
  shared.cancel(reason="user aborted")
  shared.cancel(reason="timeout")
  assert_true(token.is_cancelled())
  assert_eq(token.reason(), Some("user aborted"))
  try token.check() catch {
    err => assert_eq(err, @base.Cancelled(reason="user aborted"))
  } noraise {
    _ => fail("expected Cancelled")
  }
}

///|
test "CoreError variants carry structured payloads and compare cleanly" {
  let n1 = @base.NodeId::new(1UL)
  let r1 = @base.NodeRev::new(10UL)
  let r2 = @base.NodeRev::new(11UL)
  let res = @base.ResourceId::new(7UL)
  let errors : Array[@base.CoreError] = [
    @base.CandidateConflict(
      reason="stale revision",
      target=Some(n1),
      expected_rev=Some(r1),
      actual_rev=Some(r2),
    ),
    @base.InvalidAnchor(reason="deleted node", node=n1),
    @base.InvalidTarget(reason="missing target"),
    @base.PermissionDenied(permission=@base.ExportResources, detail="restricted"),
    @base.BudgetExceeded(kind="ops", actual=10, limit=5),
    @base.Cancelled(reason="stopped"),
    @base.ReplayMismatch(reason="wrong origin"),
    @base.ResourceViolation(reason="missing bytes", resource=Some(res)),
    @base.OutOfBounds(index=4, len=3),
  ]
  assert_eq(errors.length(), 9)
  assert_eq(
    errors[0],
    @base.CandidateConflict(
      reason="stale revision",
      target=Some(n1),
      expected_rev=Some(r1),
      actual_rev=Some(r2),
    ),
  )
  assert_eq(errors[1], @base.InvalidAnchor(reason="deleted node", node=n1))
  assert_eq(errors[2], @base.InvalidTarget(reason="missing target"))
  assert_eq(errors[6], @base.ReplayMismatch(reason="wrong origin"))
}
