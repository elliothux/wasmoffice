///|
/// White-box tests for internal SHA-256 vectors and checked sequence overflow.

///|
fn ascii_bytes(s : String) -> Bytes {
  Bytes::makei(s.length(), i => s.code_unit_at(i).to_int().to_byte())
}

///|
test "sha256 matches FIPS 180-4 test vectors" {
  assert_eq(
    sha256_prefixed_hex(Bytes::make(0, b'\x00')),
    "sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
  )
  assert_eq(
    sha256_prefixed_hex(ascii_bytes("abc")),
    "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  )
  assert_eq(
    sha256_prefixed_hex(
      ascii_bytes("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
    ),
    "sha256:248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1",
  )
  let block_56 = ascii_bytes("a".repeat(56))
  assert_eq(
    sha256_prefixed_hex(block_56),
    "sha256:b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a",
  )
  let block_64 = ascii_bytes("a".repeat(64))
  assert_eq(
    sha256_prefixed_hex(block_64),
    "sha256:ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb",
  )
  let mutated = ascii_bytes("abd")
  assert_not_eq(
    sha256_prefixed_hex(ascii_bytes("abc")),
    sha256_prefixed_hex(mutated),
  )
}

///|
test "prepare_save rejects request sequence overflow without mutating state" {
  let doc_id = @base.DocumentId::new(9UL)
  let session : @transaction.DomainSession[String, String] = @transaction.DomainSession::new(
    doc_id~,
    origin_digest="sha256:origin",
    initial_state="hello",
    initial_state_digest="text:hello",
  )
  let snap = session.snapshot()
  let coord = SaveCoordinator::new(
    doc_id~,
    source_id="src-overflow",
    source_version=1UL,
    primary_target_id="main.docx",
    initial_version=snap.version_id(),
    initial_content_revision=snap.content_revision(),
    initial_state_identity=snap.state_identity(),
  )
  coord.next_request_seq = 0xFFFF_FFFF_FFFF_FFFFUL
  let cancel = @base.CancellationToken::new()
  try
    ignore(
      coord.prepare_save(
        target=Primary("main.docx"),
        output_bytes=ascii_bytes("v1"),
        current_source_version=1UL,
        cancel~,
      ),
    )
  catch {
    @base.BudgetExceeded(kind~, ..) => assert_eq(kind, "save_request_seq")
    err => fail("expected BudgetExceeded, got \{Repr(err)}")
  } noraise {
    _ => fail("expected overflow rejection")
  }
  assert_eq(coord.next_request_seq, 0xFFFF_FFFF_FFFF_FFFFUL)
  assert_eq(coord.pending_request_count(), 0)
}
