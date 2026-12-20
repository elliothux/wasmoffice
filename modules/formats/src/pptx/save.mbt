///|
pub fn Session::save(
  self : Session,
  revision : Int32,
) -> Bytes raise @failure.Failure {
  let bytes = self.start_save(revision).archive.finish()
  let checked = @opc.Package::open(bytes, self.budget)
  checked.close()
  bytes
}

///|
pub struct PresentationWriter {
  priv session : Session
  priv revision : Int32
  priv archive : @archive.Writer
}

///|
pub fn Session::start_stream_save(
  self : Session,
  revision : Int32,
) -> @archive.StreamWriter raise @failure.Failure {
  self.check_revision(revision)
  self.check_candidate_idle()
  let replacements = self.replacements(self.main, self.slides, self.parts)
  let writer = self.opc.start_stream(
    replacements,
    removed=self.removed,
    external=self.external_parts(),
  )
  self.input_group = None
  writer
}

///|
pub fn Session::start_save(
  self : Session,
  revision : Int32,
) -> PresentationWriter raise @failure.Failure {
  self.check_revision(revision)
  self.check_candidate_idle()
  guard self.external_media.length() == 0 else {
    @failure.reject(
      "limit-exceeded", "In-memory save cannot hold this package; use streaming save",
    )
  }
  let replacements = self.replacements(self.main, self.slides, self.parts)
  let archive = self.opc.start_save(replacements, removed=self.removed)
  self.input_group = None
  { session: self, revision, archive, }
}

///|
pub fn PresentationWriter::finish(
  self : PresentationWriter,
  checkpoint : () -> Unit,
) -> Bytes raise @failure.Failure {
  self.session.check_revision(self.revision)
  self.session.check_candidate_idle()
  let bytes = self.archive.finish(checkpoint~)
  self.session.opc.verify_output(bytes, Map([]))
  bytes
}
