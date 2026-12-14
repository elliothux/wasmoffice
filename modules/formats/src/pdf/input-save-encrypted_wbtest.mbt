///|
test "PDF AESV2 save-as authenticates both passwords and preserves source history" {
  let original = recovery_test_pdf(annotation="/Resources <<>>")
  let session = PdfSession::open(original, PdfBudget::default())
  defer session.close()
  let entropy = Bytes::makei(PdfEncryptionEntropyBytes, i => {
    (i * 17 + 3).to_byte()
  })
  let encrypted = session.save_encrypted(
    0,
    "fixture-user",
    "fixture-owner",
    [Edit, Assemble],
    entropy,
  )
  assert_eq(session.save(0), original)
  assert_false(encrypted == original)
  for password in [None, Some("fixture-wrong")] {
    try PdfSession::open(encrypted, PdfBudget::default(), password~) catch {
      @failure.Failure(code="pdf-password-required", ..) => ()
      error => raise error
    } noraise {
      _ => fail("Encrypted file opened with a missing or wrong password")
    }
  }
  for password in ["fixture-user", "fixture-owner"] {
    let reopened = PdfSession::open(
      encrypted,
      PdfBudget::default(),
      password=Some(password),
    )
    defer reopened.close()
    assert_eq(reopened.pages.length(), session.pages.length())
    assert_eq(reopened.readOnlyReason, "Encrypted PDF is read-only")
    assert_eq(reopened.save(0), encrypted)
  }
  if @env.get_env_var("WASMOFFICE_ENCRYPTION_FIXTURE") is Some(path) {
    @fs.write_bytes_to_file(path, encrypted)
  }
}

///|
fn p18_assert_encrypted_save_protected(original : Bytes) -> Unit raise {
  let session = PdfSession::open(original, PdfBudget::default())
  defer session.close()
  assert_false(session.readOnlyReason.is_empty())
  let entropy = Bytes::make(PdfEncryptionEntropyBytes, 1)
  try
    session.save_encrypted(0, "fixture-user", "fixture-owner", [], entropy)
  catch {
    @failure.Failure(code="protected-content", ..) => ()
    error => raise error
  } noraise {
    _ => fail("Protected PDF allowed an encrypted copy")
  }
  assert_eq(session.save(0), original)
}

///|
test "PDF encrypted save-as refuses recovered and signed sources" {
  p18_assert_encrypted_save_protected(recovery_test_pdf(include_xref=false))
  if @env.get_env_var("WASMOFFICE_P18_GOLDEN") is Some(root) {
    p18_assert_encrypted_save_protected(
      @fs.read_file_to_bytes(
        root + "/core/xmlsecurity/qa/unit/pdfsigning/data/name-bracket.pdf",
      ),
    )
  }
}
