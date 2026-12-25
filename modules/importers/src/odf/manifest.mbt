///|
fn read_odf_manifest(
  zip : @common.SafeZip,
  expected_prefix : String,
  template_mime : String,
  collector : @common.ImportCollector,
) -> Bool raise @failure.Failure {
  let mime_text = match zip.read_ci("mimetype") {
    Some(bytes) => {
      let text = @utf8.decode(bytes[:]) catch { _ => "" }
      text.trim(chars=" \t\r\n").to_owned().to_lower()
    }
    None => ""
  }
  let mut root_mt = mime_text
  if zip.read_xml_ci("META-INF/manifest.xml") is Some(doc) {
    for node in doc.nodes() {
      if node.name == "encryption-data" {
        @failure.reject(
          "encrypted-package",
          "ODF package is encrypted and cannot be imported without decryption",
          part="META-INF/manifest.xml",
        )
      }
      if node.name == "file-entry" {
        if @common.xml_attr(node, "full-path") is Some(fp) {
          let mt = @common.xml_attr(node, "media-type").unwrap_or("")
          if fp == "/" {
            let lower_mt = mt.trim(chars=" \t\r\n").to_owned().to_lower()
            if !mime_text.is_empty() &&
              !lower_mt.is_empty() &&
              mime_text != lower_mt {
              @failure.reject(
                "conflict",
                "ODF mimetype entry conflicts with META-INF/manifest.xml",
                part="META-INF/manifest.xml",
              )
            }
            if root_mt.is_empty() {
              root_mt = lower_mt
            }
          } else if fp.contains("..") || fp.has_prefix("/") || fp.contains("\\") {
            @failure.reject(
              "malformed-package",
              "Unsafe full-path in ODF manifest",
              part=fp,
            )
          }
        }
      }
    }
  } else {
    collector.warn(
      "missing-manifest", "META-INF/manifest.xml", "ODF package has no META-INF/manifest.xml; relying on ZIP entries",
    )
  }
  if !root_mt.is_empty() &&
    root_mt != expected_prefix &&
    root_mt != template_mime {
    @failure.reject(
      "unsupported-format",
      "Unexpected ODF media type: \{root_mt}",
      part="mimetype",
    )
  }
  root_mt == template_mime
}
