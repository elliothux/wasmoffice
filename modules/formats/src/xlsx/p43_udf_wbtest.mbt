///|
fn p43_spec(
  ns : String,
  name : String,
  version~ : String = "1.0.0",
  min_args~ : Int32 = 1,
  max_args~ : Int32 = 1,
  variadic~ : Bool = false,
  accept_ranges~ : Bool = false,
  return_kind~ : UdfReturnKind = AnyReturn,
  is_volatile~ : Bool = false,
  allow_persistent_cache~ : Bool = false,
  has_implementation~ : Bool = true,
  params~ : Array[UdfParamSpec] = [],
) -> UdfFunctionSpec {
  {
    format: "xlsx",
    ns,
    name,
    version,
    minArgs: min_args,
    maxArgs: max_args,
    variadic,
    acceptRanges: accept_ranges,
    returnKind: return_kind,
    is_volatile,
    allowPersistentCache: allow_persistent_cache,
    hasImplementation: has_implementation,
    description: "Test UDF " + name,
    params,
  }
}

///|
fn p43_open_sheet(sheet_xml : String, workbook_pr~ : String = "") -> Session {
  let bytes = wb_p33_p34_build_zip(
    [("xl/worksheets/sheet1.xml", "Sheet1", sheet_xml)],
    workbook_pr~,
  )
  Session::open(bytes, @archive.Budget::default()) catch {
    @failure.Failure(code~, message~, ..) =>
      abort("open failed: \{code}: \{message}")
  }
}

///|
fn p43_sheet_xml(rows : String) -> String {
  "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
  "<sheetFormatPr defaultRowHeight=\"15\" defaultColWidth=\"8\"/>" +
  "<sheetData>" +
  rows +
  "</sheetData></worksheet>"
}

///|
fn p43_expect_err(
  f : () -> Unit raise @failure.Failure,
  expected_code? : String,
) -> Bool {
  try {
    f()
    false
  } catch {
    @failure.Failure(code~, ..) =>
      match expected_code {
        Some(want) => code == want
        None => true
      }
  }
}

///|
fn p43_calls(resp : Json) -> (Int32, String, Int32, Array[Json]) {
  guard resp
    is {
      "status": String("udf-required"),
      "sessionId": String(sid),
      "revision": Number(rev, ..),
      "generation": Number(gen, ..),
      "calls": Array(calls),
      ..
    } else {
    abort("expected udf-required response, got: " + resp.stringify())
  }
  (rev.to_int(), sid, gen.to_int(), calls)
}

///|
fn p43_call_field(call : Json, key : String) -> String {
  guard call is Object(map) && map.get(key) is Some(String(s)) else {
    abort("missing string field " + key + " in " + call.stringify())
  }
  s
}

///|
fn p43_assert_cell(
  session : Session,
  addr : String,
  want : Value,
) -> Unit raise {
  let got = match session.sheets[0].cells.get(addr) {
    Some(cell) => cell.value
    None => Blank
  }
  if got != want {
    fail(
      "cell " +
      addr +
      " mismatch: got " +
      ToJson::to_json(got).stringify() +
      " want " +
      ToJson::to_json(want).stringify(),
    )
  }
}

///|
test "p43.1 udf registry validation, collisions, assistance, and read-only lift" {
  let xml = p43_sheet_xml(
    "<row r=\"1\"><c r=\"A1\"><v>7</v></c><c r=\"B1\"><f>DBL(A1)</f></c></row>",
  )
  let session = p43_open_sheet(xml)
  defer session.close()

  // Opening with an unregistered UDF sets read-only protection cleanly.
  assert_true(session.read_only.has_prefix("Unsupported function:"))
  // Saving while unregistered still succeeds safely.
  let saved_without_plugin = session.save()
  assert_true(saved_without_plugin.length() > 0)

  // Reject built-in collisions, missing implementation, illegal arg specs, bad format, and cell-address names.
  assert_true(
    p43_expect_err(
      () => ignore(session.register_functions([p43_spec("acme", "SUM")])),
      expected_code="invalid-operation",
    ),
  )
  assert_true(
    p43_expect_err(
      () => ignore(session.register_functions([p43_spec("acme", "xlookup")])),
      expected_code="invalid-operation",
    ),
  )
  assert_true(
    p43_expect_err(
      () => {
        ignore(
          session.register_functions([
            p43_spec("acme", "NOIMPL", has_implementation=false),
          ]),
        )
      },
      expected_code="invalid-operation",
    ),
  )
  assert_true(
    p43_expect_err(
      () => {
        ignore(
          session.register_functions([
            p43_spec("acme", "BADARGS", min_args=3, max_args=1),
          ]),
        )
      },
      expected_code="invalid-operation",
    ),
  )
  assert_true(
    p43_expect_err(
      () => {
        ignore(
          session.register_functions([
            p43_spec("acme", "BADVAR", min_args=0, max_args=0, variadic=true),
          ]),
        )
      },
      expected_code="invalid-operation",
    ),
  )
  assert_true(
    p43_expect_err(
      () => ignore(session.register_functions([p43_spec("acme", "B2")])),
      expected_code="invalid-operation",
    ),
  )
  assert_true(
    p43_expect_err(
      () => {
        ignore(
          session.register_functions([
            { ..p43_spec("acme", "BADFMT"), format: "docx", },
          ]),
        )
      },
      expected_code="invalid-operation",
    ),
  )
  assert_true(
    p43_expect_err(
      () => {
        ignore(
          session.register_functions([
            p43_spec("acme", "BADPARAM", min_args=1, max_args=2, params=[
              {
                name: "opt",
                description: "",
                optional: true,
                acceptRange: false,
              },
              {
                name: "req",
                description: "",
                optional: false,
                acceptRange: false,
              },
            ]),
          ]),
        )
      },
      expected_code="invalid-operation",
    ),
  )

  // Register valid function and verify read-only is lifted.
  let reg = session.register_functions([
    p43_spec("acme", "DBL", params=[
      {
        name: "value",
        description: "input",
        optional: false,
        acceptRange: false,
      },
    ]),
  ])
  guard reg is { "functions": Array(fns), .. } else {
    fail("expected functions array")
  }
  assert_eq(fns.length(), 1)
  assert_eq(session.read_only, "")

  // Reject duplicate registration and conflicting short name across namespaces.
  assert_true(
    p43_expect_err(
      () => ignore(session.register_functions([p43_spec("acme", "dbl")])),
      expected_code="invalid-operation",
    ),
  )
  assert_true(
    p43_expect_err(
      () => ignore(session.register_functions([p43_spec("other", "DBL")])),
      expected_code="invalid-operation",
    ),
  )

  // Atomic batch failure must not partially register entries.
  assert_true(
    p43_expect_err(
      () => {
        ignore(
          session.register_functions([
            p43_spec("acme", "GOOD_ONE"),
            p43_spec("acme", "SUM"),
          ]),
        )
      },
      expected_code="invalid-operation",
    ),
  )
  guard session.list_functions() is { "functions": Array(after_fail), .. } else {
    fail("list failed")
  }
  assert_eq(after_fail.length(), 1)

  // Enforce maxFunctions budget.
  ignore(
    session.set_udf_cache_policy(
      budgets=Some({ ..UdfBudgets::default(), maxFunctions: 1, }),
    ),
  )
  assert_true(
    p43_expect_err(
      () => ignore(session.register_functions([p43_spec("acme", "CUSTOM_TWO")])),
      expected_code="limit-exceeded",
    ),
  )

  // Formula assistance exposes completion and call hints for registered UDFs.
  let comp = session.formula_assistance(0, "xl/worksheets/sheet1.xml", "=DB", 3)
  guard comp is { "completion": { "functions": Array(c_fns), .. }, .. } else {
    fail("expected completion for DBL, got: " + comp.stringify())
  }
  assert_true(c_fns.any(item => item is { "name": String("DBL"), .. }))
  let q_comp = session.formula_assistance(
    0, "xl/worksheets/sheet1.xml", "=ACME.D", 7,
  )
  guard q_comp is { "completion": { "functions": Array(qc_fns), .. }, .. } else {
    fail("expected qualified completion, got: " + q_comp.stringify())
  }
  assert_true(qc_fns.any(item => item is { "name": String("ACME.DBL"), .. }))
  let hint = session.formula_assistance(
    0, "xl/worksheets/sheet1.xml", "=dbl(A1", 7,
  )
  guard hint
    is {
      "call": {
        "signature": { "name": String("DBL"), "parameters": Array(params), .. },
        "argument": Number(0.0, ..),
        ..
      },
      ..
    } else {
    fail("expected call hint for DBL, got: " + hint.stringify())
  }
  assert_eq(params, [Json("value")])

  // Dependency index tracks UDF arguments explicitly.
  let expr = parse_formula("DBL(A1)")
  let deps : Array[Dependency] = []
  udf_argument_dependencies(
    expr,
    session.sheets,
    0,
    session.formula_work(),
    deps,
    0,
  )
  assert_eq(deps.length(), 1)
  assert_eq(deps[0].range.name(), "A1")

  // Unregister clears registration cleanly.
  guard session.unregister_functions(ns=Some("acme"))
    is { "functions": Array(empty), .. } else {
    fail("unregister failed")
  }
  assert_eq(empty.length(), 0)
}

///|
test "p43.2 100 independent rows batch in 1 round with out-of-order pairing" {
  let rows = StringBuilder()
  for r in 1..<=100 {
    rows.write_string(
      "<row r=\"\{r}\"><c r=\"A\{r}\"><v>\{r}</v></c><c r=\"B\{r}\"><f>DBL(A\{r})</f></c></row>",
    )
  }
  let session = p43_open_sheet(p43_sheet_xml(rows.to_string()))
  defer session.close()
  ignore(session.register_functions([p43_spec("acme", "DBL")]))

  let paused = session.recalculate(0)
  let (rev, sid, gen, calls) = p43_calls(paused)
  assert_eq(rev, 0)
  assert_eq(calls.length(), 100)
  // Committed state remains untouched while suspended.
  assert_eq(session.current_revision(), 0)
  p43_assert_cell(session, "B1", Blank)

  // Return results in reverse (out-of-order) order paired strictly by callId.
  let results : Array[UdfCallResultEntry] = []
  for i in 0..<calls.length() {
    let call = calls[calls.length() - 1 - i]
    let cid = p43_call_field(call, "callId")
    let origin = p43_call_field(call, "originCell")
    let row_num = Address::parse(origin).row
    results.push({
      callId: cid,
      result: ScalarResult(Number((row_num * 2).to_double())),
    })
  }
  let done = session.resume_udf_calculation(
    rev,
    gen,
    results,
    session_id=Some(sid),
  )
  guard done is { "status": String("ok"), "round": Number(1.0, ..), .. } else {
    fail("expected ok after 1 round, got: " + done.stringify())
  }
  assert_eq(session.current_revision(), 1)
  p43_assert_cell(session, "B1", Number(2))
  p43_assert_cell(session, "B50", Number(100))
  p43_assert_cell(session, "B100", Number(200))
}

///|
test "p43.2 chained topological rounds, nested calls, and IF short-circuit" {
  let xml = p43_sheet_xml(
    "<row r=\"1\"><c r=\"A1\"><v>3</v></c><c r=\"B1\"><f>DBL(A1)</f></c><c r=\"C1\"><f>DBL(B1)</f></c><c r=\"D1\"><f>DBL(C1)</f></c><c r=\"E1\"><f>IF(A1=3,99,DBL(A1))</f></c></row>",
  )
  let session = p43_open_sheet(xml)
  defer session.close()
  ignore(session.register_functions([p43_spec("acme", "DBL")]))

  // Round 1: only B1 is ready; E1 short-circuits to 99 without calling DBL.
  let r1 = session.recalculate(0)
  let (rev1, sid, gen, c1) = p43_calls(r1)
  assert_eq(c1.length(), 1)
  assert_eq(p43_call_field(c1[0], "originCell"), "B1")
  let r2 = session.resume_udf_calculation(
    rev1,
    gen,
    [
      {
        callId: p43_call_field(c1[0], "callId"),
        result: ScalarResult(Number(6)),
      },
    ],
    session_id=Some(sid),
  )

  // Round 2: only C1 is ready.
  let (_, _, gen2, c2) = p43_calls(r2)
  assert_eq(gen2, gen)
  assert_eq(c2.length(), 1)
  assert_eq(p43_call_field(c2[0], "originCell"), "C1")
  let r3 = session.resume_udf_calculation(
    rev1,
    gen2,
    [
      {
        callId: p43_call_field(c2[0], "callId"),
        result: ScalarResult(Number(12)),
      },
    ],
    session_id=Some(sid),
  )

  // Round 3: only D1 is ready.
  let (_, _, gen3, c3) = p43_calls(r3)
  assert_eq(c3.length(), 1)
  assert_eq(p43_call_field(c3[0], "originCell"), "D1")
  let done = session.resume_udf_calculation(
    rev1,
    gen3,
    [
      {
        callId: p43_call_field(c3[0], "callId"),
        result: ScalarResult(Number(24)),
      },
    ],
    session_id=Some(sid),
  )
  guard done is { "status": String("ok"), "round": Number(3.0, ..), .. } else {
    fail("expected ok after 3 rounds, got: " + done.stringify())
  }
  p43_assert_cell(session, "B1", Number(6))
  p43_assert_cell(session, "C1", Number(12))
  p43_assert_cell(session, "D1", Number(24))
  p43_assert_cell(session, "E1", Number(99))
}

///|
test "p43.2 nested UDF inside one cell resolves across 2 rounds" {
  let xml = p43_sheet_xml(
    "<row r=\"1\"><c r=\"A1\"><v>4</v></c><c r=\"B1\"><f>DBL(DBL(A1))</f></c></row>",
  )
  let session = p43_open_sheet(xml)
  defer session.close()
  ignore(session.register_functions([p43_spec("acme", "DBL")]))

  let r1 = session.recalculate(0)
  let (rev, sid, gen, c1) = p43_calls(r1)
  assert_eq(c1.length(), 1)
  let r2 = session.resume_udf_calculation(
    rev,
    gen,
    [
      {
        callId: p43_call_field(c1[0], "callId"),
        result: ScalarResult(Number(8)),
      },
    ],
    session_id=Some(sid),
  )
  let (_, _, _, c2) = p43_calls(r2)
  assert_eq(c2.length(), 1)
  let done = session.resume_udf_calculation(
    rev,
    gen,
    [
      {
        callId: p43_call_field(c2[0], "callId"),
        result: ScalarResult(Number(16)),
      },
    ],
    session_id=Some(sid),
  )
  guard done is { "status": String("ok"), .. } else {
    fail("expected ok, got: " + done.stringify())
  }
  p43_assert_cell(session, "B1", Number(16))
}

///|
test "p43.2 matrix spill, #SPILL! blocking, and error propagation" {
  let clear_xml = p43_sheet_xml(
    "<row r=\"1\"><c r=\"A1\"><v>1</v></c><c r=\"B1\"><f>MAT(A1)</f></c><c r=\"E1\"><f>SUM(B1:C2)</f></c></row>",
  )
  let s1 = p43_open_sheet(clear_xml)
  defer s1.close()
  ignore(
    s1.register_functions([p43_spec("acme", "MAT", return_kind=MatrixReturn)]),
  )
  let r1 = s1.recalculate(0)
  let (rev, sid, gen, calls) = p43_calls(r1)
  let done = s1.resume_udf_calculation(
    rev,
    gen,
    [
      {
        callId: p43_call_field(calls[0], "callId"),
        result: MatrixResult([
          [Number(10), Number(20)],
          [Number(30), Number(40)],
        ]),
      },
    ],
    session_id=Some(sid),
  )
  guard done is { "status": String("ok"), .. } else {
    fail("spill failed: " + done.stringify())
  }
  p43_assert_cell(s1, "B1", Number(10))
  p43_assert_cell(s1, "C1", Number(20))
  p43_assert_cell(s1, "B2", Number(30))
  p43_assert_cell(s1, "C2", Number(40))
  p43_assert_cell(s1, "E1", Number(100))

  // Blocked spill yields #SPILL!, preserves blocker, and propagates error downstream.
  let blocked_xml = p43_sheet_xml(
    "<row r=\"1\"><c r=\"A1\"><v>1</v></c><c r=\"B1\"><f>MAT(A1)</f></c><c r=\"C1\" t=\"inlineStr\"><is><t>BLOCK</t></is></c><c r=\"D1\"><f>B1+1</f></c></row>",
  )
  let s2 = p43_open_sheet(blocked_xml)
  defer s2.close()
  ignore(
    s2.register_functions([p43_spec("acme", "MAT", return_kind=MatrixReturn)]),
  )
  let b1 = s2.recalculate(0)
  let (brev, bsid, bgen, bcalls) = p43_calls(b1)
  ignore(
    s2.resume_udf_calculation(
      brev,
      bgen,
      [
        {
          callId: p43_call_field(bcalls[0], "callId"),
          result: MatrixResult([
            [Number(10), Number(20)],
            [Number(30), Number(40)],
          ]),
        },
      ],
      session_id=Some(bsid),
    ),
  )
  p43_assert_cell(s2, "B1", Error("#SPILL!"))
  p43_assert_cell(s2, "C1", Text("BLOCK"))
  p43_assert_cell(s2, "D1", Error("#SPILL!"))

  // Scalar error propagation.
  let err_xml = p43_sheet_xml(
    "<row r=\"1\"><c r=\"A1\"><v>1</v></c><c r=\"B1\"><f>ERRFN(A1)</f></c><c r=\"C1\"><f>B1+10</f></c></row>",
  )
  let s3 = p43_open_sheet(err_xml)
  defer s3.close()
  ignore(
    s3.register_functions([p43_spec("acme", "ERRFN", return_kind=ScalarReturn)]),
  )
  let e1 = s3.recalculate(0)
  let (erev, esid, egen, ecalls) = p43_calls(e1)
  ignore(
    s3.resume_udf_calculation(
      erev,
      egen,
      [
        {
          callId: p43_call_field(ecalls[0], "callId"),
          result: ScalarResult(Error("#DIV/0!")),
        },
      ],
      session_id=Some(esid),
    ),
  )
  p43_assert_cell(s3, "B1", Error("#DIV/0!"))
  p43_assert_cell(s3, "C1", Error("#DIV/0!"))
}

///|
test "p43.2 circular dependency, rejections, budgets, and cancel" {
  // Non-iterative circular dependency fails before suspending.
  let circ_xml = p43_sheet_xml(
    "<row r=\"1\"><c r=\"A1\"><f>DBL(B1)</f></c><c r=\"B1\"><f>DBL(A1)</f></c></row>",
  )
  let sc = p43_open_sheet(circ_xml)
  defer sc.close()
  ignore(sc.register_functions([p43_spec("acme", "DBL")]))
  assert_true(
    p43_expect_err(
      () => ignore(sc.recalculate(0)),
      expected_code="circular-reference",
    ),
  )
  assert_true(sc.udf.pending is None)

  // Resume validation checks: missing, duplicate, unknown, stale, ragged, returnKind, budgets.
  let xml = p43_sheet_xml(
    "<row r=\"1\"><c r=\"A1\"><v>2</v></c><c r=\"B1\"><f>DBL(A1)</f></c><c r=\"C1\"><f>DBL(A1)</f></c></row>",
  )
  let s = p43_open_sheet(xml)
  defer s.close()
  ignore(
    s.register_functions([p43_spec("acme", "DBL", return_kind=ScalarReturn)]),
  )
  let paused = s.recalculate(0)
  let (rev, sid, gen, calls) = p43_calls(paused)
  let id0 = p43_call_field(calls[0], "callId")
  let id1 = p43_call_field(calls[1], "callId")

  // Missing callId.
  assert_true(
    p43_expect_err(
      () => {
        ignore(
          s.resume_udf_calculation(
            rev,
            gen,
            [{ callId: id0, result: ScalarResult(Number(4)), }],
            session_id=Some(sid),
          ),
        )
      },
      expected_code="invalid-operation",
    ),
  )
  // Duplicate callId.
  assert_true(
    p43_expect_err(
      () => {
        ignore(
          s.resume_udf_calculation(
            rev,
            gen,
            [
              { callId: id0, result: ScalarResult(Number(4)), },
              { callId: id0, result: ScalarResult(Number(4)), },
            ],
            session_id=Some(sid),
          ),
        )
      },
      expected_code="invalid-operation",
    ),
  )
  // Unknown callId.
  assert_true(
    p43_expect_err(
      () => {
        ignore(
          s.resume_udf_calculation(
            rev,
            gen,
            [
              { callId: id0, result: ScalarResult(Number(4)), },
              { callId: "udf-unknown", result: ScalarResult(Number(4)), },
            ],
            session_id=Some(sid),
          ),
        )
      },
      expected_code="invalid-operation",
    ),
  )
  // Stale generation, revision, and session.
  assert_true(
    p43_expect_err(
      () => {
        ignore(
          s.resume_udf_calculation(rev, gen + 1, [
            { callId: id0, result: ScalarResult(Number(4)), },
            { callId: id1, result: ScalarResult(Number(4)), },
          ]),
        )
      },
      expected_code="revision-conflict",
    ),
  )
  assert_true(
    p43_expect_err(
      () => {
        ignore(
          s.resume_udf_calculation(rev + 1, gen, [
            { callId: id0, result: ScalarResult(Number(4)), },
            { callId: id1, result: ScalarResult(Number(4)), },
          ]),
        )
      },
      expected_code="revision-conflict",
    ),
  )
  assert_true(
    p43_expect_err(
      () => {
        ignore(
          s.resume_udf_calculation(
            rev,
            gen,
            [
              { callId: id0, result: ScalarResult(Number(4)), },
              { callId: id1, result: ScalarResult(Number(4)), },
            ],
            session_id=Some("wrong-session"),
          ),
        )
      },
      expected_code="revision-conflict",
    ),
  )
  // Ragged matrix and scalar returnKind violation.
  assert_true(
    p43_expect_err(
      () => {
        ignore(
          s.resume_udf_calculation(rev, gen, [
            {
              callId: id0,
              result: MatrixResult([[Number(1), Number(2)], [Number(3)]]),
            },
            { callId: id1, result: ScalarResult(Number(4)), },
          ]),
        )
      },
      expected_code="invalid-operation",
    ),
  )
  assert_true(
    p43_expect_err(
      () => {
        ignore(
          s.resume_udf_calculation(rev, gen, [
            { callId: id0, result: MatrixResult([[Number(1), Number(2)]]), },
            { callId: id1, result: ScalarResult(Number(4)), },
          ]),
        )
      },
      expected_code="invalid-operation",
    ),
  )
  // Non-finite number rejected.
  assert_true(
    p43_expect_err(
      () => {
        ignore(
          s.resume_udf_calculation(rev, gen, [
            { callId: id0, result: ScalarResult(Number(0.0 / 0.0)), },
            { callId: id1, result: ScalarResult(Number(4)), },
          ]),
        )
      },
      expected_code="invalid-operation",
    ),
  )
  // Pending calculation remains intact after failed resumes, then cancels cleanly.
  let cancelled = s.cancel_udf_calculation(rev, gen, session_id=Some(sid))
  assert_eq(cancelled, { "cancelled": true, "revision": 0, "generation": gen })
  assert_true(s.udf.pending is None)
  assert_eq(s.current_revision(), 0)
  assert_eq(s.history.length(), 0)
  p43_assert_cell(s, "B1", Blank)

  // maxCallsPerRound budget enforced.
  ignore(
    s.set_udf_cache_policy(
      budgets=Some({ ..UdfBudgets::default(), maxCallsPerRound: 1, }),
    ),
  )
  assert_true(
    p43_expect_err(
      () => ignore(s.recalculate(0)),
      expected_code="limit-exceeded",
    ),
  )
}
