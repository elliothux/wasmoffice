///|
test "candidate_fingerprint canonicalizes object keys and preserves attachment boundaries" {
  let fp1 = candidate_fingerprint([{ "b": 2, "a": 1 }], [b"ab", b"c"], {
    "y": "2",
    "x": "1",
  })
  let fp2 = candidate_fingerprint([{ "a": 1, "b": 2 }], [b"ab", b"c"], {
    "x": "1",
    "y": "2",
  })
  let fp_split = candidate_fingerprint([{ "a": 1, "b": 2 }], [b"a", b"bc"], {
    "x": "1",
    "y": "2",
  })
  let fp_order = candidate_fingerprint([{ "a": 1, "b": 2 }], [b"c", b"ab"], {
    "x": "1",
    "y": "2",
  })
  assert_eq(fp1, fp2)
  assert_not_eq(fp1, fp_split)
  assert_not_eq(fp1, fp_order)
}

///|
test "CandidateCache verify rejects mismatch without evicting and evicts on stale revision" {
  let cache = CandidateCache::new()
  let fp = candidate_fingerprint([{ "op": "set" }], [], { "label": "t" })
  let cid = cache.store(3, b"bytes-1", { "changed": true }, fp, true)
  // Mismatch raises candidate-mismatch and leaves entry intact.
  let mut err_code = ""
  ignore(cache.verify(cid, 3, "wrong-fp")) catch {
    @failure.Failure(code~, ..) => err_code = code
  }
  assert_eq(err_code, "candidate-mismatch")
  assert_true(cache.get(cid) is Some(_))
  // Matching verify succeeds and stores output digest.
  let entry = cache.verify(cid, 3, fp)
  assert_eq(entry.output_digest, bytes_digest(b"bytes-1"))
  // Stale revision evicts entry.
  err_code = ""
  ignore(cache.verify(cid, 4, fp)) catch {
    @failure.Failure(code~, ..) => err_code = code
  }
  assert_eq(err_code, "stale-revision")
  assert_true(cache.get(cid) is None)
  // Subsequent lookup reports stale-candidate.
  err_code = ""
  ignore(cache.verify(cid, 3, fp)) catch {
    @failure.Failure(code~, ..) => err_code = code
  }
  assert_eq(err_code, "stale-candidate")
}
