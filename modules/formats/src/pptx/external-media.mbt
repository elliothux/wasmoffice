///|
priv struct ExternalMedia {
  size : Int64
  crc : UInt32
}

///|
fn Session::validate_package_changes(
  self : Session,
  replacements : Map[String, Bytes],
  removed : Array[String],
) -> Unit raise @failure.Failure {
  if self.external_media.is_empty() {
    self.opc.validate_changes(replacements, removed~)
  } else {
    ignore(
      self.opc.start_stream(
        replacements,
        removed~,
        external=self.external_parts(),
      ),
    )
  }
}

///|
fn Session::external_parts(self : Session) -> Map[String, (Int64, UInt32)] {
  Map::from_iter(
    self.external_media.iter().map(pair => (pair.0, (pair.1.size, pair.1.crc))),
  )
}

///|
fn Session::add_external(
  self : Session,
  created : Map[String, ExternalMedia],
) -> Unit raise @failure.Failure {
  let added : Array[String] = []
  try {
    for name, item in created {
      guard !self.external_media.contains(name) else {
        @failure.reject(
          "invalid-operation",
          "External media path already exists",
          part=name,
        )
      }
      guard item.size > 0L && item.size <= MediaStoredBytes else {
        @failure.reject(
          "limit-exceeded",
          "Media input must contain 1 to 2147483648 bytes",
          part=name,
        )
      }
      self.external_media[name] = item
      added.push(name)
    }
  } catch {
    @failure.Failure(_) as error => {
      for name in added {
        self.external_media.remove(name)
      }
      raise error
    }
  }
}

///|
fn Session::drop_external(
  self : Session,
  created : Map[String, ExternalMedia],
) -> Unit {
  for name, _ in created {
    self.external_media.remove(name)
  }
}

///|
fn valid_media_token(token : String) -> Bool {
  if token.length() < 1 || token.length() > 80 {
    return false
  }
  for char in token {
    let allowed = ('0' <= char && char <= '9') ||
      ('a' <= char && char <= 'z') ||
      ('A' <= char && char <= 'Z') ||
      char == '-' ||
      char == '_'
    if !allowed {
      return false
    }
  }
  true
}

///|
pub fn media_checksum(value : Int64) -> UInt32 raise @failure.Failure {
  guard value >= 0L && value <= 4294967295L else {
    @failure.reject("invalid-operation", "Invalid media checksum")
  }
  let mut out = 0U
  for i in 0..<4 {
    let byte = ((value >> (i * 8)) & 0xffL).to_int()
    out = out | (byte.reinterpret_as_uint() << (i * 8))
  }
  out
}

///|
fn Session::external_edit(
  self : Session,
  change : ObjectEdit,
) -> Json? raise @failure.Failure {
  match change {
    InsertExternalMedia(
      kind,
      content_type,
      size,
      crc,
      token,
      header,
      poster,
      x,
      y,
      width,
      height,
    ) =>
      Some(
        self.write_external_media(
          kind,
          content_type,
          size,
          crc,
          token,
          header,
          poster,
          Some((x, y, width, height)),
        ),
      )
    FillExternalMedia(kind, content_type, size, crc, token, header, poster) =>
      Some(
        self.write_external_media(
          kind,
          content_type,
          size,
          crc,
          token,
          header,
          poster,
          None,
        ),
      )
    _ => None
  }
}

///|
fn Session::write_external_media(
  self : Session,
  kind : String,
  content_type : String,
  size : Int64,
  crc : UInt32,
  token : String,
  header : Bytes,
  poster : Bytes,
  placement : (Double, Double, Double, Double)?,
) -> Json raise @failure.Failure {
  guard size > 0L && size <= MediaStoredBytes else {
    @failure.reject(
      "limit-exceeded", "Media input must contain 1 to 2147483648 bytes",
    )
  }
  guard size > MediaInputBytes.to_int64() else {
    @failure.reject(
      "invalid-operation", "Media that fits in memory must use the byte insert",
    )
  }
  guard valid_media_token(token) else {
    @failure.reject("invalid-operation", "Invalid external media token")
  }
  ignore(check_media_input(kind, content_type, header))
  self.write_image(
    poster,
    placement,
    clip=Some((kind, content_type, header)),
    external=Some((size, crc, token)),
  )
}
