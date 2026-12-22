///|
let core_props_rel = "http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties"

///|
let extended_props_rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties"

///|
let dc_uri = "http://purl.org/dc/elements/1.1/"

///|
let dcterms_uri = "http://purl.org/dc/terms/"

///|
let cp_uri = "http://schemas.openxmlformats.org/package/2006/metadata/core-properties"

///|
let inspect_diagnostic_limit : Int32 = 256

///|
const QuickMaxMetadataInflateBytes : Int64 = 262_144L

///|
const QuickMaxReadBytes : Int64 = 1_048_576L

///|
#derive(ToJson)
priv struct InspectCapability {
  action : String
  status : String
  reason : String
  scope : String
  requiredResources : Array[String]
}

///|
#derive(ToJson)
priv struct InspectRisk {
  kind : String
  severity : String
  part : String
  message : String
}

///|
#derive(ToJson)
priv struct InspectDiagnostic {
  code : String
  part : String
  action : String
  message : String
}

///|
fn push_inspect_diagnostic(
  diagnostics : Array[InspectDiagnostic],
  truncated : Ref[Bool],
  code : String,
  part : String,
  action : String,
  message : String,
) -> Unit {
  if diagnostics
    .iter()
    .any(d => d.code == code && d.part == part && d.message == message) {
    return
  }
  if diagnostics.length() >= inspect_diagnostic_limit {
    truncated.val = true
    return
  }
  diagnostics.push({ code, part, action, message, })
}

///|
fn push_inspect_risk(
  risks : Array[InspectRisk],
  kind : String,
  severity : String,
  part : String,
  message : String,
) -> Unit {
  if risks
    .iter()
    .any(r => r.kind == kind && r.part == part && r.message == message) {
    return
  }
  risks.push({ kind, severity, part, message, })
}

///|
fn empty_doc_props_metadata() -> Json {
  {
    "title": Json::null(),
    "author": Json::null(),
    "subject": Json::null(),
    "description": Json::null(),
    "keywords": Json::null(),
    "lastModifiedBy": Json::null(),
    "created": Json::null(),
    "modified": Json::null(),
    "category": Json::null(),
    "contentStatus": Json::null(),
    "language": Json::null(),
    "application": Json::null(),
    "appVersion": Json::null(),
    "company": Json::null(),
    "manager": Json::null(),
    "template": Json::null(),
    "sources": Json::array([]),
  }
}

///|
fn collect_doc_props_metadata(
  session : Session,
  diagnostics : Array[InspectDiagnostic],
  truncated : Ref[Bool],
  inflate_limit : Int64?,
  read_limit : Int64?,
) -> (Json, Int64, Array[String]) raise @failure.Failure {
  let mut inflated_bytes = 0L
  let mut read_bytes = 0L
  let missing : Array[String] = []
  let mut title : String? = None
  let mut author : String? = None
  let mut subject : String? = None
  let mut description : String? = None
  let mut keywords : String? = None
  let mut last_modified_by : String? = None
  let mut created : String? = None
  let mut modified : String? = None
  let mut category : String? = None
  let mut content_status : String? = None
  let mut language : String? = None
  let mut application : String? = None
  let mut app_version : String? = None
  let mut company : String? = None
  let mut manager : String? = None
  let mut template : String? = None
  let sources : Array[String] = []
  let links = session.relationships() catch {
    @failure.Failure(code="source-range-required", ..) as err => raise err
    @failure.Failure(code~, message~, part~, ..) => {
      push_inspect_diagnostic(
        diagnostics, truncated, code, part, "check-package", message,
      )
      return (empty_doc_props_metadata(), inflated_bytes, missing)
    }
  }
  fn non_empty(node : @xml.Node) -> String? {
    let text = node.text.trim().to_owned()
    if text.is_empty() {
      None
    } else {
      Some(text)
    }
  }
  let read_prop_xml = fn(
    target : String,
  ) -> @xml.Document? raise @failure.Failure {
    if target == session.main || session.parts.contains(target) {
      return Some(session.part_xml(target))
    }
    let identity = session.opc.entry_identity(target)
    let over_inflate = match inflate_limit {
      Some(lim) => identity.decoded > lim - inflated_bytes
      None => false
    }
    let over_read = match read_limit {
      Some(lim) => identity.compressed > lim - read_bytes
      None => false
    }
    if over_inflate || over_read {
      if !missing.contains(target) {
        missing.push(target)
      }
      return None
    }
    let doc = session.part_xml(target)
    inflated_bytes += identity.decoded
    read_bytes += identity.compressed
    Some(doc)
  }
  for rel in links {
    if rel.owner.is_empty() && !rel.external && rel.kind == core_props_rel {
      try {
        guard read_prop_xml(rel.target) is Some(doc) else { continue }
        sources.push(rel.target)
        for node in doc.nodes() {
          if node.parent != 0 {
            continue
          }
          if node.uri == dc_uri {
            match node.name {
              "title" => title = non_empty(node)
              "creator" => author = non_empty(node)
              "subject" => subject = non_empty(node)
              "description" => description = non_empty(node)
              "language" => language = non_empty(node)
              _ => ()
            }
          } else if node.uri == cp_uri {
            match node.name {
              "keywords" => keywords = non_empty(node)
              "lastModifiedBy" => last_modified_by = non_empty(node)
              "category" => category = non_empty(node)
              "contentStatus" => content_status = non_empty(node)
              _ => ()
            }
          } else if node.uri == dcterms_uri {
            match node.name {
              "created" => created = non_empty(node)
              "modified" => modified = non_empty(node)
              _ => ()
            }
          }
        }
      } catch {
        @failure.Failure(code="source-range-required", ..) as err => raise err
        @failure.Failure(code~, message~, ..) =>
          push_inspect_diagnostic(
            diagnostics,
            truncated,
            code,
            rel.target,
            "check-metadata",
            message,
          )
      }
    }
    if rel.owner.is_empty() && !rel.external && rel.kind == extended_props_rel {
      try {
        guard read_prop_xml(rel.target) is Some(doc) else { continue }
        sources.push(rel.target)
        for node in doc.nodes() {
          if node.parent != 0 {
            continue
          }
          // Never read package-reported Pages/Words/Characters/Paragraphs/Lines counts.
          match node.name {
            "Application" => application = non_empty(node)
            "AppVersion" => app_version = non_empty(node)
            "Company" => company = non_empty(node)
            "Manager" => manager = non_empty(node)
            "Template" => template = non_empty(node)
            _ => ()
          }
        }
      } catch {
        @failure.Failure(code="source-range-required", ..) as err => raise err
        @failure.Failure(code~, message~, ..) =>
          push_inspect_diagnostic(
            diagnostics,
            truncated,
            code,
            rel.target,
            "check-metadata",
            message,
          )
      }
    }
  }
  fn opt(value : String?) -> Json {
    match value {
      Some(s) => Json(s)
      None => Json::null()
    }
  }
  let metadata : Json = {
    "title": opt(title),
    "author": opt(author),
    "subject": opt(subject),
    "description": opt(description),
    "keywords": opt(keywords),
    "lastModifiedBy": opt(last_modified_by),
    "created": opt(created),
    "modified": opt(modified),
    "category": opt(category),
    "contentStatus": opt(content_status),
    "language": opt(language),
    "application": opt(application),
    "appVersion": opt(app_version),
    "company": opt(company),
    "manager": opt(manager),
    "template": opt(template),
    "sources": sources,
  }
  (metadata, inflated_bytes, missing)
}
