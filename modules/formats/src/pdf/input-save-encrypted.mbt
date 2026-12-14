///|
pub const PdfEncryptionEntropyBytes : Int32 = 48

///|
#derive(@json.FromJson)
pub(all) enum PdfSaveRestriction {
  Edit
  Annotate
  FillForms
  Assemble
}

///|
fn encryption_password(password : String) -> Bytes raise @failure.Failure {
  guard !password.is_empty() && password.length() <= 32 else {
    @failure.reject(
      "invalid-operation", "PDF password requires 1 to 32 PDFDocEncoding bytes",
    )
  }
  let bytes = @pdflite.pdf_pdfdocstring_of_utf8(@utf8.encode(password)) catch {
    _ =>
      @failure.reject(
        "invalid-operation", "PDF password must use PDFDocEncoding",
      )
  }
  guard !bytes.has_prefix(b"\xfe\xff") else {
    @failure.reject("invalid-operation", "PDF password must use PDFDocEncoding")
  }
  bytes
}

///|
/// Derive an AESV2 PDF without replacing the active source or recording passwords.
/// `entropy` must contain 48 fresh bytes from the host's cryptographic RNG.
pub fn PdfSession::save_encrypted(
  self : PdfSession,
  revision : Int32,
  user_password : String,
  owner_password : String,
  restrictions : Array[PdfSaveRestriction],
  entropy : Bytes,
) -> Bytes raise @failure.Failure {
  self.check(revision)
  guard entropy.length() == PdfEncryptionEntropyBytes &&
    restrictions.length() <= 4 else {
    @failure.reject("invalid-operation", "Invalid PDF encryption parameters")
  }
  let user = encryption_password(user_password)
  let owner = encryption_password(owner_password)
  guard user != owner else {
    @failure.reject(
      "invalid-operation", "PDF user and owner passwords must differ",
    )
  }
  self.check_source_write()
  guard self.nextObject <= self.budget.objectNumber &&
    self.document.object_count() < self.budget.objects else {
    @failure.reject(
      "limit-exceeded", "PDF encryption dictionary exceeds object budget",
    )
  }
  let denied : Array[@crypt_core.PdfPermission] = restrictions.map(restriction => {
    match restriction {
      Edit => PdfNoEdit
      Annotate => PdfNoAnnot
      FillForms => PdfNoForms
      Assemble => PdfNoAssemble
    }
  })
  pdf_bound(self.budget, () => {
    let document = self.source_write_view()
    check_source_output_size(document, self.budget, self.nextObject + 1)
    let file_id = entropy[:16]
    let iv_key = entropy[16:]
    let encrypted = document.sdk_encrypt_128bit_aesv2(
      user,
      owner,
      denied,
      (object, generation, index) => {
        let address : FixedArray[Byte] = FixedArray::make(12, 0)
        for field, value in [object, generation, index] {
          for byte in 0..<4 {
            address[field * 4 + byte] = (value >> (byte * 8)).to_byte()
          }
        }
        let hash = @crypto.hmac(
          @crypto.SHA256::new(),
          iv_key,
          Bytes::from_array(address),
        )
        Bytes::from_array(hash[:16])
      },
      file_id~,
    )
    write_source_pdf(encrypted, self.budget, self.nextObject + 1)
  })
}
